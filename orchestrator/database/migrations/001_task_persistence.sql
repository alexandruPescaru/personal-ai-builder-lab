BEGIN;

DO $$
DECLARE
    v_acl aclitem[];
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles r
        WHERE pg_has_role(current_user::regrole, r.oid, 'MEMBER')
            AND (r.rolsuper OR r.rolcreaterole OR r.rolcreatedb OR r.rolreplication OR r.rolbypassrls)) THEN
        RAISE EXCEPTION 'migration owner must be an unprivileged dedicated role';
    END IF;
    SELECT d.defaclacl INTO v_acl FROM pg_default_acl d
        WHERE d.defaclrole = current_user::regrole AND d.defaclnamespace = 0 AND d.defaclobjtype = 'f';
    IF v_acl IS NULL THEN v_acl := acldefault('f', current_user::regrole); END IF;
    IF EXISTS (SELECT 1 FROM aclexplode(v_acl) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE') THEN
        RAISE EXCEPTION 'migration owner must revoke default PUBLIC function execution';
    END IF;
END;
$$;

CREATE SCHEMA lab;
REVOKE ALL ON SCHEMA lab FROM PUBLIC;

CREATE TABLE lab.schema_migrations (
    version integer PRIMARY KEY,
    applied_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE lab.migration_dependencies (
    classid oid NOT NULL,
    objid oid NOT NULL,
    objsubid integer NOT NULL,
    refobjid oid NOT NULL,
    refobjsubid integer NOT NULL,
    deptype "char" NOT NULL,
    identity text,
    PRIMARY KEY (classid, objid, objsubid, refobjid, refobjsubid, deptype)
);

CREATE TABLE lab.principals (
    principal_id uuid PRIMARY KEY,
    login_name name NOT NULL UNIQUE,
    runtime_profiles text[] NOT NULL CHECK (cardinality(runtime_profiles) > 0
        AND runtime_profiles <@ ARRAY['intake', 'worker', 'dispatcher', 'recovery', 'operator', 'result_reader']::text[]
        AND array_position(runtime_profiles, NULL) IS NULL
        AND NOT (runtime_profiles @> ARRAY['worker', 'operator']::text[])),
    worker_profile text CHECK (worker_profile IN ('light', 'standard', 'coding')),
    intake_source text CHECK (intake_source ~ '^[a-z][a-z0-9_-]{0,63}$'),
    enabled boolean NOT NULL DEFAULT false,
    bound_login_oid oid,
    CHECK (('worker' = ANY(runtime_profiles)) = (worker_profile IS NOT NULL)),
    CHECK (('intake' = ANY(runtime_profiles)) = (intake_source IS NOT NULL)),
    CHECK (NOT enabled OR bound_login_oid IS NOT NULL)
);

CREATE TABLE lab.runtime_control (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    is_open boolean NOT NULL DEFAULT false
);
INSERT INTO lab.runtime_control (singleton) VALUES (true);

CREATE TABLE lab.runtime_control_events (
    event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_type text NOT NULL CHECK (event_type IN ('quarantined', 'opened')),
    actor name NOT NULL,
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE lab.policy_guard (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton)
);
INSERT INTO lab.policy_guard (singleton) VALUES (true);

CREATE TABLE lab.intake_policies (
    bot_ref text NOT NULL CHECK (bot_ref ~ '^[a-z][a-z0-9_-]{0,63}$'),
    task_type text NOT NULL CHECK (task_type IN ('research', 'product', 'validation', 'architecture', 'coding', 'qa', 'evaluation')),
    version bigint NOT NULL CHECK (version > 0),
    enabled boolean NOT NULL,
    base_requires_approval boolean NOT NULL,
    permission_rules jsonb NOT NULL,
    PRIMARY KEY (bot_ref, task_type),
    CHECK ((jsonb_typeof(permission_rules) = 'object'
        AND permission_rules ?& ARRAY['repo:read', 'repo:branch-write', 'repo:pull-request',
            'artifact:read', 'artifact:write', 'web:research', 'model:inference']
        AND permission_rules - ARRAY['repo:read', 'repo:branch-write', 'repo:pull-request',
            'artifact:read', 'artifact:write', 'web:research', 'model:inference'] = '{}'::jsonb
        AND jsonb_typeof(permission_rules->'repo:read') = 'boolean'
        AND jsonb_typeof(permission_rules->'repo:branch-write') = 'boolean'
        AND jsonb_typeof(permission_rules->'repo:pull-request') = 'boolean'
        AND jsonb_typeof(permission_rules->'artifact:read') = 'boolean'
        AND jsonb_typeof(permission_rules->'artifact:write') = 'boolean'
        AND jsonb_typeof(permission_rules->'web:research') = 'boolean'
        AND jsonb_typeof(permission_rules->'model:inference') = 'boolean') IS TRUE)
);

CREATE TABLE lab.intake_policy_events (
    event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bot_ref text NOT NULL,
    task_type text NOT NULL,
    version bigint NOT NULL,
    enabled boolean NOT NULL,
    base_requires_approval boolean NOT NULL,
    permission_rules jsonb NOT NULL,
    actor name NOT NULL,
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE lab.tasks (
    task_id uuid PRIMARY KEY,
    source_ref text NOT NULL CHECK (source_ref ~ '^[a-z][a-z0-9_-]{0,63}$'),
    schema_version text NOT NULL CHECK (schema_version = '1.0'),
    envelope jsonb NOT NULL,
    status text NOT NULL CHECK (status IN
        ('accepted', 'queued', 'running', 'succeeded', 'failed', 'timed_out', 'cancelled', 'needs_approval')),
    attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    failure_count integer NOT NULL DEFAULT 0 CHECK (failure_count >= 0 AND failure_count <= attempt_count),
    max_failures integer NOT NULL DEFAULT 3 CHECK (max_failures BETWEEN 1 AND 100),
    requested_worker_profile text CHECK (requested_worker_profile IN ('light', 'standard', 'coding')),
    worker_profile text CHECK (worker_profile IN ('light', 'standard', 'coding')),
    profile_assigned_at timestamptz,
    profile_assigned_by name,
    requested_approval boolean NOT NULL,
    policy_version bigint CHECK (policy_version > 0),
    policy_requires_approval boolean,
    approval_required boolean NOT NULL DEFAULT false,
    approved_at timestamptz,
    approved_by name,
    fence bigint NOT NULL DEFAULT 0 CHECK (fence >= 0),
    dispatch_generation bigint NOT NULL DEFAULT 0 CHECK (dispatch_generation >= 0),
    lease_owner text,
    lease_principal uuid REFERENCES lab.principals(principal_id),
    lease_expires_at timestamptz,
    execution_deadline timestamptz,
    next_eligible_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK ((jsonb_typeof(envelope) = 'object'
        AND jsonb_typeof(envelope->'task_id') = 'string'
        AND (envelope->>'task_id')::uuid = task_id
        AND envelope->>'schema_version' = schema_version
        AND jsonb_typeof(envelope->'created_at') = 'string'
        AND jsonb_typeof(envelope->'requested_by') = 'string'
        AND length(envelope->>'requested_by') BETWEEN 1 AND 128
        AND envelope->>'task_type' IN ('research', 'product', 'validation', 'architecture', 'coding', 'qa', 'evaluation')
        AND jsonb_typeof(envelope->'objective') = 'string'
        AND length(envelope->>'objective') BETWEEN 1 AND 12000
        AND envelope->>'execution_mode' IN ('interactive', 'autonomous')
        AND jsonb_typeof(envelope->'timeout_seconds') = 'number'
        AND (envelope->>'timeout_seconds')::numeric BETWEEN 30 AND 7200
        AND (envelope->>'timeout_seconds')::numeric = trunc((envelope->>'timeout_seconds')::numeric)
        AND jsonb_typeof(envelope->'permissions') = 'array'
        AND ((NOT envelope ? 'worker_profile' AND requested_worker_profile IS NULL)
            OR (jsonb_typeof(envelope->'worker_profile') = 'string'
                AND envelope->>'worker_profile' = requested_worker_profile))) IS TRUE),
    CHECK ((status = 'running' AND lease_owner IS NOT NULL AND length(lease_owner) BETWEEN 1 AND 128 AND lease_principal IS NOT NULL
            AND lease_expires_at IS NOT NULL AND execution_deadline IS NOT NULL
            AND lease_expires_at <= execution_deadline)
        OR (status <> 'running' AND lease_owner IS NULL AND lease_principal IS NULL AND lease_expires_at IS NULL AND execution_deadline IS NULL)),
    CHECK ((approved_at IS NULL) = (approved_by IS NULL)),
    CHECK ((profile_assigned_at IS NULL) = (profile_assigned_by IS NULL)),
    CHECK ((worker_profile IS NULL) = (profile_assigned_at IS NULL)),
    CHECK ((policy_version IS NULL) = (policy_requires_approval IS NULL)),
    CHECK (approval_required = (requested_approval OR coalesce(policy_requires_approval, false))),
    CHECK (status NOT IN ('queued', 'running') OR
        (worker_profile IS NOT NULL AND policy_version IS NOT NULL
            AND (NOT approval_required OR approved_at IS NOT NULL)))
);

CREATE TABLE lab.task_events (
    event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    task_id uuid NOT NULL REFERENCES lab.tasks(task_id),
    event_type text NOT NULL CHECK (event_type IN
        ('accepted', 'queued', 'claimed', 'completed', 'cancelled', 'lease_expired', 'outbox_redriven', 'approved',
         'profile_assigned', 'policy_invalidated', 'policy_evaluated')),
    previous_status text,
    new_status text,
    attempt_number integer CHECK (attempt_number >= 0),
    dispatch_generation bigint CHECK (dispatch_generation > 0),
    worker_profile text CHECK (worker_profile IN ('light', 'standard', 'coding')),
    policy_version bigint CHECK (policy_version > 0),
    actor name,
    actor_principal uuid REFERENCES lab.principals(principal_id),
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK ((event_type = 'profile_assigned') = (worker_profile IS NOT NULL))
);

CREATE TABLE lab.task_results (
    task_id uuid NOT NULL REFERENCES lab.tasks(task_id),
    attempt_number integer NOT NULL CHECK (attempt_number > 0),
    status text NOT NULL CHECK (status IN ('succeeded', 'failed', 'timed_out', 'cancelled', 'needs_approval')),
    envelope jsonb NOT NULL,
    completed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (task_id, attempt_number),
    CHECK ((jsonb_typeof(envelope) = 'object'
        AND envelope->>'schema_version' = '1.0'
        AND jsonb_typeof(envelope->'task_id') = 'string'
        AND (envelope->>'task_id')::uuid = task_id
        AND envelope->>'status' = status
        AND jsonb_typeof(envelope->'worker_id') = 'string'
        AND length(envelope->>'worker_id') BETWEEN 1 AND 128
        AND jsonb_typeof(envelope->'completed_at') = 'string') IS TRUE)
);

CREATE TABLE lab.task_result_access (
    task_id uuid NOT NULL REFERENCES lab.tasks(task_id),
    principal_id uuid NOT NULL REFERENCES lab.principals(principal_id),
    granted_by name NOT NULL,
    granted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (task_id, principal_id)
);

CREATE TABLE lab.telegram_updates (
    bot_ref text NOT NULL CHECK (bot_ref ~ '^[a-z][a-z0-9_-]{0,63}$'),
    update_id bigint NOT NULL CHECK (update_id >= 0),
    task_id uuid NOT NULL REFERENCES lab.tasks(task_id) DEFERRABLE INITIALLY DEFERRED,
    received_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (bot_ref, update_id),
    UNIQUE (task_id)
);

CREATE TABLE lab.task_outbox (
    outbox_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    task_id uuid NOT NULL REFERENCES lab.tasks(task_id),
    schema_version text NOT NULL CHECK (schema_version = '1.0'),
    dispatch_generation bigint NOT NULL CHECK (dispatch_generation > 0),
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'in_flight', 'sent', 'failed')),
    delivery_cycle integer NOT NULL DEFAULT 1 CHECK (delivery_cycle > 0),
    attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    lifetime_attempts bigint NOT NULL DEFAULT 0 CHECK (lifetime_attempts >= attempts),
    max_attempts integer NOT NULL DEFAULT 5 CHECK (max_attempts BETWEEN 1 AND 100),
    claim_token bigint NOT NULL DEFAULT 0 CHECK (claim_token >= 0),
    claim_expires_at timestamptz,
    next_attempt_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    failure_code text CHECK (failure_code IN ('transient', 'permanent', 'claim_expired')),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (task_id, dispatch_generation),
    CHECK ((status = 'in_flight') = (claim_expires_at IS NOT NULL))
);

CREATE INDEX tasks_status_eligible_idx ON lab.tasks (status, next_eligible_at);
CREATE INDEX tasks_expired_lease_idx ON lab.tasks (lease_expires_at) WHERE status = 'running';
CREATE INDEX task_events_task_idx ON lab.task_events (task_id, event_id);
CREATE INDEX task_outbox_pending_idx ON lab.task_outbox (next_attempt_at, outbox_id) WHERE status = 'pending';
CREATE INDEX task_outbox_expired_idx ON lab.task_outbox (claim_expires_at) WHERE status = 'in_flight';

CREATE FUNCTION lab.lock_policy(p_exclusive boolean)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    IF p_exclusive IS NULL THEN RAISE EXCEPTION 'invalid policy lock'; END IF;
    IF p_exclusive THEN
        PERFORM 1 FROM lab.policy_guard WHERE singleton FOR UPDATE;
    ELSE
        PERFORM 1 FROM lab.policy_guard WHERE singleton FOR SHARE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'policy guard unavailable'; END IF;
END;
$$;

CREATE FUNCTION lab.require_runtime_open()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM 1 FROM lab.runtime_control WHERE singleton AND is_open FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'runtime is quarantined';
    END IF;
END;
$$;

CREATE FUNCTION lab.lock_runtime_control()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM 1 FROM lab.runtime_control WHERE singleton FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'runtime control unavailable'; END IF;
END;
$$;

CREATE FUNCTION lab.evaluate_intake_policy(p_bot_ref text, p_task_type text, p_permissions jsonb)
RETURNS TABLE (version bigint, requires_approval boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    IF jsonb_typeof(p_permissions) IS DISTINCT FROM 'array' THEN RETURN; END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_permissions) permission
        WHERE jsonb_typeof(permission) <> 'string'
            OR (permission #>> '{}') <> ALL (ARRAY['repo:read', 'repo:branch-write', 'repo:pull-request',
                'artifact:read', 'artifact:write', 'web:research', 'model:inference'])
    ) THEN RETURN; END IF;
    RETURN QUERY SELECT p.version, p.base_requires_approval OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_permissions) permission
        WHERE (p.permission_rules->>(permission #>> '{}'))::boolean
    ) FROM lab.intake_policies p
    WHERE p.bot_ref = p_bot_ref AND p.task_type = p_task_type AND p.enabled;
END;
$$;

CREATE FUNCTION lab.policy_is_current(p_task_id uuid)
RETURNS boolean
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM lab.tasks t JOIN lab.intake_policies p
        ON p.bot_ref = t.source_ref AND p.task_type = t.envelope->>'task_type'
        WHERE t.task_id = p_task_id AND p.enabled AND p.version = t.policy_version)
$$;

CREATE FUNCTION lab.set_intake_policy(p_bot_ref text, p_task_type text, p_enabled boolean,
    p_base_requires_approval boolean, p_permission_rules jsonb)
RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_version bigint;
BEGIN
    PERFORM lab.lock_runtime_control();
    PERFORM lab.lock_policy(true);
    INSERT INTO lab.intake_policies (bot_ref, task_type, version, enabled, base_requires_approval, permission_rules)
        VALUES (p_bot_ref, p_task_type, 1, p_enabled, p_base_requires_approval, p_permission_rules)
    ON CONFLICT (bot_ref, task_type) DO UPDATE SET version = lab.intake_policies.version + 1,
        enabled = EXCLUDED.enabled, base_requires_approval = EXCLUDED.base_requires_approval,
        permission_rules = EXCLUDED.permission_rules
    RETURNING version INTO v_version;
    INSERT INTO lab.intake_policy_events (bot_ref, task_type, version, enabled, base_requires_approval, permission_rules, actor)
        VALUES (p_bot_ref, p_task_type, v_version, p_enabled, p_base_requires_approval, p_permission_rules, session_user);
    PERFORM 1 FROM lab.tasks t WHERE t.source_ref = p_bot_ref AND t.envelope->>'task_type' = p_task_type
        AND t.status IN ('accepted', 'queued') ORDER BY t.task_id FOR UPDATE;
    WITH affected AS (
        SELECT t.task_id, t.status, t.dispatch_generation FROM lab.tasks t
        WHERE t.source_ref = p_bot_ref AND t.envelope->>'task_type' = p_task_type
            AND t.status IN ('accepted', 'queued')
    ), reset AS (
        UPDATE lab.tasks t SET status = 'accepted', worker_profile = NULL, profile_assigned_at = NULL,
            profile_assigned_by = NULL, policy_version = NULL, policy_requires_approval = NULL,
            approval_required = t.requested_approval, approved_at = NULL, approved_by = NULL,
            updated_at = clock_timestamp()
        FROM affected a WHERE t.task_id = a.task_id
        RETURNING t.task_id, a.status AS previous_status, a.dispatch_generation
    )
    INSERT INTO lab.task_events (task_id, event_type, previous_status, new_status, dispatch_generation, policy_version, actor)
        SELECT r.task_id, 'policy_invalidated', r.previous_status, 'accepted',
            nullif(r.dispatch_generation, 0), v_version, session_user FROM reset r;
    RETURN v_version;
END;
$$;

CREATE FUNCTION lab.intake(p_bot_ref text, p_update_id bigint, p_envelope jsonb, p_max_failures integer DEFAULT 3)
RETURNS TABLE (task_id uuid, created boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_id uuid;
    v_reserved uuid;
    v_approval boolean;
    v_policy_version bigint;
    v_policy_approval boolean;
    v_principal uuid;
BEGIN
    v_principal := lab.require_principal('intake');
    IF NOT EXISTS (SELECT 1 FROM lab.principals p
        WHERE p.principal_id = v_principal AND p.intake_source = p_bot_ref) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'intake source not authorized';
    END IF;
    PERFORM lab.lock_policy(false);
    v_id := (p_envelope->>'task_id')::uuid;
    IF v_id IS NULL THEN RAISE EXCEPTION 'task_id is required'; END IF;
    INSERT INTO lab.telegram_updates (bot_ref, update_id, task_id)
        VALUES (p_bot_ref, p_update_id, v_id)
        ON CONFLICT (bot_ref, update_id) DO NOTHING RETURNING telegram_updates.task_id INTO v_reserved;
    IF v_reserved IS NULL THEN
        RETURN QUERY SELECT u.task_id, false FROM lab.telegram_updates u
            WHERE u.bot_ref = p_bot_ref AND u.update_id = p_update_id;
        RETURN;
    END IF;
    v_approval := coalesce((p_envelope #>> '{approval,required_before_execution}')::boolean, false);
    SELECT p.version, p.requires_approval INTO v_policy_version, v_policy_approval
        FROM lab.evaluate_intake_policy(p_bot_ref, p_envelope->>'task_type', p_envelope->'permissions') p;
    INSERT INTO lab.tasks (task_id, source_ref, schema_version, envelope, status, max_failures,
        requested_approval, approval_required, policy_version, policy_requires_approval, requested_worker_profile)
        VALUES (v_id, p_bot_ref, p_envelope->>'schema_version', p_envelope, 'accepted', p_max_failures,
            v_approval, v_approval OR coalesce(v_policy_approval, false),
            v_policy_version, v_policy_approval, p_envelope->>'worker_profile');
    INSERT INTO lab.task_events (task_id, event_type, previous_status, new_status, dispatch_generation)
        VALUES (v_id, 'accepted', NULL, 'accepted', NULL);
    INSERT INTO lab.task_events (task_id, event_type, policy_version, actor, actor_principal)
        VALUES (v_id, 'policy_evaluated', v_policy_version, session_user, v_principal);
    RETURN QUERY SELECT v_id, true;
EXCEPTION WHEN check_violation OR not_null_violation OR invalid_text_representation
    OR numeric_value_out_of_range OR string_data_right_truncation THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'invalid task intake';
END;
$$;

CREATE FUNCTION lab.claim_task(p_task_id uuid, p_worker text, p_lease_seconds integer)
RETURNS TABLE (envelope jsonb, fence bigint, lease_expires_at timestamptz, assigned_worker_profile text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_now timestamptz;
    v_task lab.tasks%ROWTYPE;
    v_principal uuid;
BEGIN
    IF p_worker IS DISTINCT FROM session_user::text OR p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 1 AND 7200 THEN
        RAISE EXCEPTION 'invalid claim arguments';
    END IF;
    v_principal := lab.require_principal('worker');
    PERFORM lab.lock_policy(false);
    PERFORM 1 FROM lab.tasks t WHERE t.task_id = p_task_id FOR UPDATE;
    v_now := clock_timestamp();
    UPDATE lab.tasks t SET status = 'running', attempt_count = t.attempt_count + 1,
        fence = t.fence + 1, lease_owner = p_worker, lease_principal = v_principal,
        execution_deadline = v_now + make_interval(secs => (t.envelope->>'timeout_seconds')::numeric::integer),
        lease_expires_at = LEAST(v_now + make_interval(secs => p_lease_seconds),
            v_now + make_interval(secs => (t.envelope->>'timeout_seconds')::numeric::integer)),
        updated_at = v_now
    WHERE t.task_id = p_task_id AND t.status = 'queued' AND t.next_eligible_at <= v_now
        AND (NOT t.approval_required OR t.approved_at IS NOT NULL)
        AND lab.policy_is_current(t.task_id)
        AND EXISTS (SELECT 1 FROM lab.principals p
            WHERE p.principal_id = v_principal AND p.worker_profile = t.worker_profile)
    RETURNING t.* INTO v_task;
    IF NOT FOUND THEN RETURN; END IF;
    INSERT INTO lab.task_events (task_id, event_type, previous_status, new_status, attempt_number)
        VALUES (p_task_id, 'claimed', 'queued', 'running', v_task.attempt_count);
    RETURN QUERY SELECT v_task.envelope, v_task.fence, v_task.lease_expires_at, v_task.worker_profile;
END;
$$;

CREATE FUNCTION lab.renew_lease(p_task_id uuid, p_worker text, p_fence bigint, p_lease_seconds integer)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_now timestamptz;
    v_principal uuid;
BEGIN
    IF p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 1 AND 7200 THEN RAISE EXCEPTION 'invalid lease duration'; END IF;
    IF p_worker IS DISTINCT FROM session_user::text THEN RETURN false; END IF;
    v_principal := lab.require_principal('worker');
    PERFORM 1 FROM lab.tasks t WHERE t.task_id = p_task_id FOR UPDATE;
    v_now := clock_timestamp();
    UPDATE lab.tasks t SET lease_expires_at = LEAST(v_now + make_interval(secs => p_lease_seconds), t.execution_deadline),
        updated_at = v_now
    WHERE t.task_id = p_task_id AND t.status = 'running' AND t.lease_owner = p_worker
        AND t.lease_principal = v_principal AND t.fence = p_fence
        AND EXISTS (SELECT 1 FROM lab.principals p
            WHERE p.principal_id = v_principal AND p.worker_profile = t.worker_profile)
        AND t.lease_expires_at > v_now AND t.execution_deadline > v_now;
    RETURN FOUND;
END;
$$;

CREATE FUNCTION lab.complete_task(p_task_id uuid, p_worker text, p_fence bigint, p_result jsonb)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_now timestamptz;
    v_status text := p_result->>'status';
    v_attempt integer;
    v_principal uuid;
BEGIN
    IF v_status IS NULL OR v_status NOT IN ('succeeded', 'failed', 'timed_out', 'cancelled', 'needs_approval')
        OR (p_result->>'worker_id') IS DISTINCT FROM session_user::text THEN
        RAISE EXCEPTION 'invalid result';
    END IF;
    IF p_worker IS DISTINCT FROM session_user::text THEN RETURN false; END IF;
    v_principal := lab.require_principal('worker');
    PERFORM 1 FROM lab.tasks t WHERE t.task_id = p_task_id FOR UPDATE;
    v_now := clock_timestamp();
    UPDATE lab.tasks t SET status = v_status,
        failure_count = t.failure_count + CASE WHEN v_status IN ('failed', 'timed_out') THEN 1 ELSE 0 END,
        lease_owner = NULL, lease_principal = NULL, lease_expires_at = NULL,
        execution_deadline = NULL, updated_at = v_now
    WHERE t.task_id = p_task_id AND t.status = 'running' AND t.lease_owner = p_worker
        AND t.lease_principal = v_principal AND t.fence = p_fence
        AND EXISTS (SELECT 1 FROM lab.principals p
            WHERE p.principal_id = v_principal AND p.worker_profile = t.worker_profile)
        AND t.lease_expires_at > v_now AND t.execution_deadline > v_now
    RETURNING t.attempt_count INTO v_attempt;
    IF NOT FOUND THEN RETURN false; END IF;
    INSERT INTO lab.task_results (task_id, attempt_number, status, envelope)
        VALUES (p_task_id, v_attempt, v_status, p_result);
    INSERT INTO lab.task_events (task_id, event_type, previous_status, new_status, attempt_number)
        VALUES (p_task_id, 'completed', 'running', v_status, v_attempt);
    RETURN true;
EXCEPTION WHEN check_violation OR not_null_violation OR invalid_text_representation
    OR numeric_value_out_of_range OR string_data_right_truncation THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'invalid task result';
END;
$$;

CREATE FUNCTION lab.cancel_task(p_task_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_previous text;
    v_attempt integer;
    v_actor uuid;
BEGIN
    v_actor := lab.require_principal('operator');
    SELECT t.status, t.attempt_count INTO v_previous, v_attempt FROM lab.tasks t
        WHERE t.task_id = p_task_id AND t.status IN ('accepted', 'queued', 'running', 'needs_approval') FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    UPDATE lab.tasks SET status = 'cancelled', lease_owner = NULL, lease_principal = NULL, lease_expires_at = NULL,
        execution_deadline = NULL, updated_at = clock_timestamp() WHERE task_id = p_task_id;
    INSERT INTO lab.task_events (task_id, event_type, previous_status, new_status, attempt_number, actor, actor_principal)
        VALUES (p_task_id, 'cancelled', v_previous, 'cancelled', v_attempt, session_user, v_actor);
    RETURN true;
END;
$$;

CREATE FUNCTION lab.recover_expired_task_internal(p_task_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_now timestamptz;
    v_attempt integer;
    v_status text;
BEGIN
    PERFORM 1 FROM lab.tasks t WHERE t.task_id = p_task_id FOR UPDATE;
    v_now := clock_timestamp();
    UPDATE lab.tasks t SET status = CASE WHEN t.execution_deadline <= v_now THEN 'timed_out' ELSE 'failed' END,
        failure_count = t.failure_count + 1,
        lease_owner = NULL, lease_principal = NULL, lease_expires_at = NULL, execution_deadline = NULL, updated_at = v_now
    WHERE t.task_id = p_task_id AND t.status = 'running' AND t.lease_expires_at <= v_now
    RETURNING t.attempt_count, t.status INTO v_attempt, v_status;
    IF NOT FOUND THEN RETURN false; END IF;
    INSERT INTO lab.task_events (task_id, event_type, previous_status, new_status, attempt_number)
        VALUES (p_task_id, 'lease_expired', 'running', v_status, v_attempt);
    RETURN true;
END;
$$;

CREATE FUNCTION lab.recover_expired_task(p_task_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.require_principal('recovery');
    RETURN lab.recover_expired_task_internal(p_task_id);
END;
$$;

CREATE FUNCTION lab.recover_quarantined_task(p_task_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.lock_runtime_control();
    IF NOT EXISTS (SELECT 1 FROM lab.runtime_control WHERE singleton AND NOT is_open) THEN
        RAISE EXCEPTION 'runtime is not quarantined';
    END IF;
    RETURN lab.recover_expired_task_internal(p_task_id);
END;
$$;

CREATE FUNCTION lab.queue_accepted_task(p_task_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_generation bigint;
    v_version text;
    v_next timestamptz;
BEGIN
    PERFORM lab.lock_policy(false);
    UPDATE lab.tasks t SET status = 'queued', dispatch_generation = t.dispatch_generation + 1,
        next_eligible_at = GREATEST(t.next_eligible_at, clock_timestamp()), updated_at = clock_timestamp()
    WHERE t.task_id = p_task_id AND t.status = 'accepted' AND t.worker_profile IS NOT NULL
        AND (NOT t.approval_required OR t.approved_at IS NOT NULL)
        AND lab.policy_is_current(t.task_id)
    RETURNING t.dispatch_generation, t.schema_version, t.next_eligible_at INTO v_generation, v_version, v_next;
    IF NOT FOUND THEN RETURN false; END IF;
    INSERT INTO lab.task_events (task_id, event_type, previous_status, new_status, dispatch_generation)
        VALUES (p_task_id, 'queued', 'accepted', 'queued', v_generation);
    INSERT INTO lab.task_outbox (task_id, schema_version, dispatch_generation, next_attempt_at)
        VALUES (p_task_id, v_version, v_generation, v_next);
    RETURN true;
END;
$$;

CREATE FUNCTION lab.reevaluate_task_policy(p_task_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_actor uuid;
    v_task lab.tasks%ROWTYPE;
    v_version bigint;
    v_requires boolean;
BEGIN
    v_actor := lab.require_principal('operator');
    PERFORM lab.lock_policy(false);
    SELECT t.* INTO v_task FROM lab.tasks t
        WHERE t.task_id = p_task_id AND t.status IN ('accepted', 'failed', 'timed_out', 'needs_approval') FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    SELECT p.version, p.requires_approval INTO v_version, v_requires
        FROM lab.evaluate_intake_policy(v_task.source_ref, v_task.envelope->>'task_type',
            v_task.envelope->'permissions') p;
    UPDATE lab.tasks t SET policy_version = v_version, policy_requires_approval = v_requires,
        approval_required = t.requested_approval OR coalesce(v_requires, false),
        worker_profile = NULL, profile_assigned_at = NULL, profile_assigned_by = NULL,
        approved_at = NULL, approved_by = NULL, updated_at = clock_timestamp()
    WHERE t.task_id = p_task_id;
    INSERT INTO lab.task_events (task_id, event_type, policy_version, actor, actor_principal)
        VALUES (p_task_id, 'policy_evaluated', v_version, session_user, v_actor);
    RETURN v_version IS NOT NULL;
END;
$$;

CREATE FUNCTION lab.assign_task_profile(p_task_id uuid, p_profile text)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_actor uuid;
BEGIN
    v_actor := lab.require_principal('operator');
    PERFORM lab.lock_policy(false);
    IF p_profile IS NULL OR p_profile NOT IN ('light', 'standard', 'coding') THEN
        RAISE EXCEPTION 'invalid worker profile';
    END IF;
    UPDATE lab.tasks t SET worker_profile = p_profile, profile_assigned_at = clock_timestamp(),
        profile_assigned_by = session_user, updated_at = clock_timestamp()
    WHERE t.task_id = p_task_id AND t.status IN ('accepted', 'failed', 'timed_out', 'needs_approval')
        AND t.worker_profile IS NULL AND lab.policy_is_current(t.task_id);
    IF NOT FOUND THEN RETURN false; END IF;
    INSERT INTO lab.task_events (task_id, event_type, worker_profile, actor, actor_principal)
        VALUES (p_task_id, 'profile_assigned', p_profile, session_user, v_actor);
    PERFORM lab.queue_accepted_task(p_task_id);
    RETURN true;
END;
$$;

CREATE FUNCTION lab.queue_task(p_task_id uuid, p_delay_seconds integer, p_approval boolean)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_previous text;
    v_generation bigint;
    v_version text;
    v_now timestamptz;
    v_failures integer;
    v_delay double precision;
    v_actor uuid;
BEGIN
    PERFORM lab.require_runtime_open();
    PERFORM lab.lock_policy(false);
    IF p_delay_seconds IS NULL OR p_delay_seconds NOT BETWEEN 0 AND 86400 THEN RAISE EXCEPTION 'invalid retry delay'; END IF;
    SELECT t.status, t.failure_count INTO v_previous, v_failures FROM lab.tasks t
        WHERE t.task_id = p_task_id
            AND t.worker_profile IS NOT NULL AND lab.policy_is_current(t.task_id)
            AND (NOT t.approval_required OR t.approved_at IS NOT NULL)
            AND ((p_approval AND t.status = 'needs_approval')
                OR (NOT p_approval AND t.status IN ('failed', 'timed_out')
                    AND t.failure_count < t.max_failures)) FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    v_now := clock_timestamp();
    v_delay := p_delay_seconds;
    IF NOT p_approval THEN
        v_delay := GREATEST(v_delay, LEAST(900.0, 30.0 * power(2.0, LEAST(v_failures - 1, 5)))
            / 2.0 * (1.0 + random()));
    END IF;
    UPDATE lab.tasks t SET status = 'queued', dispatch_generation = t.dispatch_generation + 1,
        next_eligible_at = v_now + v_delay * interval '1 second', updated_at = v_now
        WHERE t.task_id = p_task_id RETURNING t.dispatch_generation, t.schema_version INTO v_generation, v_version;
    IF p_approval THEN
        v_actor := lab.require_principal('operator');
        INSERT INTO lab.task_events (task_id, event_type, attempt_number, dispatch_generation, actor, actor_principal)
            SELECT p_task_id, 'approved', t.attempt_count, v_generation, session_user, v_actor
            FROM lab.tasks t WHERE t.task_id = p_task_id;
    END IF;
    INSERT INTO lab.task_events (task_id, event_type, previous_status, new_status, dispatch_generation)
        VALUES (p_task_id, 'queued', v_previous, 'queued', v_generation);
    INSERT INTO lab.task_outbox (task_id, schema_version, dispatch_generation, next_attempt_at)
        VALUES (p_task_id, v_version, v_generation, v_now + v_delay * interval '1 second');
    RETURN true;
END;
$$;

CREATE FUNCTION lab.requeue_task(p_task_id uuid, p_delay_seconds integer DEFAULT 0)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.require_principal_any(ARRAY['recovery', 'operator']);
    RETURN lab.queue_task(p_task_id, p_delay_seconds, false);
END;
$$;

CREATE FUNCTION lab.approve_task(p_task_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_actor uuid;
    v_task lab.tasks%ROWTYPE;
BEGIN
    v_actor := lab.require_principal('operator');
    PERFORM lab.lock_policy(false);
    SELECT t.* INTO v_task FROM lab.tasks t
        WHERE t.task_id = p_task_id AND t.status IN ('accepted', 'failed', 'timed_out', 'needs_approval')
            AND lab.policy_is_current(t.task_id) FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    IF v_task.status = 'needs_approval' THEN
        IF v_task.worker_profile IS NULL THEN RETURN false; END IF;
        UPDATE lab.tasks SET approved_at = clock_timestamp(), approved_by = session_user,
            updated_at = clock_timestamp() WHERE task_id = p_task_id;
        RETURN lab.queue_task(p_task_id, 0, true);
    END IF;
    IF v_task.approval_required AND v_task.approved_at IS NULL THEN
        UPDATE lab.tasks SET approved_at = clock_timestamp(), approved_by = session_user,
            updated_at = clock_timestamp() WHERE task_id = p_task_id;
        INSERT INTO lab.task_events (task_id, event_type, actor, actor_principal)
            VALUES (p_task_id, 'approved', session_user, v_actor);
        PERFORM lab.queue_accepted_task(p_task_id);
        RETURN true;
    END IF;
    RETURN false;
END;
$$;

CREATE FUNCTION lab.claim_outbox(p_lease_seconds integer)
RETURNS TABLE (outbox_id bigint, task_id uuid, schema_version text, claim_token bigint, assigned_worker_profile text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_now timestamptz := clock_timestamp();
    v_entry lab.task_outbox%ROWTYPE;
BEGIN
    PERFORM lab.require_principal('dispatcher');
    PERFORM lab.lock_policy(false);
    v_now := clock_timestamp();
    IF p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 1 AND 7200 THEN RAISE EXCEPTION 'invalid outbox lease'; END IF;
    WITH expired AS (
        SELECT o.outbox_id FROM lab.task_outbox o WHERE o.status = 'in_flight' AND o.claim_expires_at <= v_now
        ORDER BY o.claim_expires_at, o.outbox_id FOR UPDATE SKIP LOCKED LIMIT 100
    )
    UPDATE lab.task_outbox o SET
        status = CASE WHEN o.attempts >= o.max_attempts THEN 'failed' ELSE 'pending' END,
        claim_expires_at = NULL, failure_code = 'claim_expired', updated_at = v_now,
        next_attempt_at = CASE WHEN o.attempts < o.max_attempts THEN
            v_now + (LEAST(900.0, 30.0 * power(2.0, LEAST(o.attempts - 1, 5))) / 2.0
                * (1.0 + random())) * interval '1 second'
            ELSE o.next_attempt_at END
    FROM expired e WHERE o.outbox_id = e.outbox_id;
    SELECT o.* INTO v_entry FROM lab.task_outbox o JOIN lab.tasks t ON t.task_id = o.task_id
        WHERE o.status = 'pending' AND o.next_attempt_at <= v_now
            AND t.status = 'queued' AND o.dispatch_generation = t.dispatch_generation
            AND lab.policy_is_current(t.task_id)
        ORDER BY o.next_attempt_at, o.outbox_id FOR UPDATE OF o, t SKIP LOCKED LIMIT 1;
    IF NOT FOUND THEN RETURN; END IF;
    v_now := clock_timestamp();
    UPDATE lab.task_outbox o SET status = 'in_flight', attempts = o.attempts + 1,
        lifetime_attempts = o.lifetime_attempts + 1, claim_token = o.claim_token + 1,
        claim_expires_at = v_now + make_interval(secs => p_lease_seconds), updated_at = v_now
        WHERE o.outbox_id = v_entry.outbox_id RETURNING o.* INTO v_entry;
    RETURN QUERY SELECT v_entry.outbox_id, v_entry.task_id, v_entry.schema_version, v_entry.claim_token, t.worker_profile
        FROM lab.tasks t WHERE t.task_id = v_entry.task_id;
END;
$$;

CREATE FUNCTION lab.finish_outbox(p_outbox_id bigint, p_claim_token bigint, p_outcome text)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_entry lab.task_outbox%ROWTYPE;
    v_now timestamptz;
    v_cap double precision;
BEGIN
    PERFORM lab.require_principal('dispatcher');
    IF p_outcome IS NULL OR p_outcome NOT IN ('sent', 'transient', 'permanent') THEN RAISE EXCEPTION 'invalid outbox outcome'; END IF;
    SELECT o.* INTO v_entry FROM lab.task_outbox o WHERE o.outbox_id = p_outbox_id FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    v_now := clock_timestamp();
    IF v_entry.status <> 'in_flight' OR v_entry.claim_token IS DISTINCT FROM p_claim_token
        OR v_entry.claim_expires_at <= v_now THEN RETURN false; END IF;
    v_cap := LEAST(900.0, 30.0 * power(2.0, LEAST(v_entry.attempts - 1, 5)));
    UPDATE lab.task_outbox SET
        status = CASE WHEN p_outcome = 'sent' THEN 'sent'
            WHEN p_outcome = 'permanent' OR v_entry.attempts >= v_entry.max_attempts THEN 'failed' ELSE 'pending' END,
        failure_code = CASE WHEN p_outcome = 'sent' THEN NULL ELSE p_outcome END,
        next_attempt_at = CASE WHEN p_outcome = 'transient' AND v_entry.attempts < v_entry.max_attempts
            THEN v_now + (v_cap / 2.0 + random() * v_cap / 2.0) * interval '1 second'
            ELSE next_attempt_at END,
        claim_expires_at = NULL, updated_at = v_now WHERE outbox_id = p_outbox_id;
    RETURN true;
END;
$$;

CREATE FUNCTION lab.redrive_outbox(p_outbox_id bigint)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_task_id uuid;
    v_generation bigint;
BEGIN
    PERFORM lab.require_principal('operator');
    PERFORM lab.lock_policy(false);
    UPDATE lab.task_outbox o SET status = 'pending', attempts = 0, delivery_cycle = o.delivery_cycle + 1,
        failure_code = NULL, next_attempt_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE o.outbox_id = p_outbox_id AND o.status = 'failed'
        AND EXISTS (SELECT 1 FROM lab.tasks t WHERE t.task_id = o.task_id AND t.status = 'queued'
            AND t.dispatch_generation = o.dispatch_generation AND lab.policy_is_current(t.task_id))
    RETURNING o.task_id, o.dispatch_generation INTO v_task_id, v_generation;
    IF NOT FOUND THEN RETURN false; END IF;
    INSERT INTO lab.task_events (task_id, event_type, dispatch_generation)
        VALUES (v_task_id, 'outbox_redriven', v_generation);
    RETURN true;
END;
$$;

CREATE FUNCTION lab.get_task_status(p_task_id uuid)
RETURNS TABLE (task_id uuid, status text, attempt_count integer, updated_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.require_principal_any(ARRAY['intake', 'operator']);
    RETURN QUERY SELECT t.task_id, t.status, t.attempt_count, t.updated_at FROM lab.tasks t WHERE t.task_id = p_task_id;
END;
$$;

CREATE FUNCTION lab.authorize_result_reader(p_task_id uuid, p_principal uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.require_principal('operator');
    IF NOT EXISTS (SELECT 1 FROM lab.principals p
        WHERE p.principal_id = p_principal AND 'result_reader' = ANY(p.runtime_profiles)) THEN
        RAISE EXCEPTION 'result reader must be a registered principal';
    END IF;
    INSERT INTO lab.task_result_access (task_id, principal_id, granted_by)
        VALUES (p_task_id, p_principal, session_user) ON CONFLICT DO NOTHING;
    RETURN FOUND;
END;
$$;

CREATE FUNCTION lab.revoke_result_reader(p_task_id uuid, p_principal uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.require_principal('operator');
    DELETE FROM lab.task_result_access a
        WHERE a.task_id = p_task_id AND a.principal_id = p_principal;
    RETURN FOUND;
END;
$$;

CREATE FUNCTION lab.get_task_result(p_task_id uuid, p_attempt integer)
RETURNS TABLE (attempt_number integer, envelope jsonb)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_principal uuid;
BEGIN
    IF p_attempt IS NULL OR p_attempt < 1 THEN RAISE EXCEPTION 'invalid attempt'; END IF;
    v_principal := lab.require_principal('result_reader');
    RETURN QUERY SELECT r.attempt_number, r.envelope FROM lab.task_results r
        JOIN lab.task_result_access a ON a.task_id = r.task_id
        WHERE r.task_id = p_task_id AND r.attempt_number = p_attempt AND a.principal_id = v_principal;
END;
$$;

CREATE FUNCTION lab.expired_tasks(p_limit integer)
RETURNS TABLE (task_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.require_principal('recovery');
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'invalid limit'; END IF;
    RETURN QUERY SELECT t.task_id FROM lab.tasks t WHERE t.status = 'running'
        AND t.lease_expires_at <= clock_timestamp() ORDER BY t.lease_expires_at LIMIT p_limit;
END;
$$;

CREATE FUNCTION lab.failed_outbox(p_limit integer)
RETURNS TABLE (outbox_id bigint, task_id uuid, dispatch_generation bigint, delivery_cycle integer,
    lifetime_attempts bigint, failure_code text, updated_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.require_principal('operator');
    IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'invalid limit'; END IF;
    RETURN QUERY SELECT o.outbox_id, o.task_id, o.dispatch_generation, o.delivery_cycle,
        o.lifetime_attempts, o.failure_code, o.updated_at FROM lab.task_outbox o
        WHERE o.status = 'failed' ORDER BY o.updated_at, o.outbox_id LIMIT p_limit;
END;
$$;

CREATE FUNCTION lab.assert_runtime_privileges(p_role name, p_profiles text[])
RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_oid oid;
    v_owner oid;
    v_acl aclitem[];
    v_profile text;
    v_allowed text[] := ARRAY[]::text[];
    v_member record;
    v_object record;
BEGIN
    SELECT r.oid INTO v_oid FROM pg_roles r WHERE r.rolname = p_role;
    IF NOT FOUND OR p_profiles IS NULL OR cardinality(p_profiles) = 0 THEN
        RAISE EXCEPTION 'invalid runtime privilege check';
    END IF;
    FOREACH v_profile IN ARRAY p_profiles LOOP
        CASE v_profile
            WHEN 'intake' THEN v_allowed := v_allowed || ARRAY['intake(text,bigint,jsonb,integer)', 'get_task_status(uuid)'];
            WHEN 'worker' THEN v_allowed := v_allowed || ARRAY['claim_task(uuid,text,integer)',
                'renew_lease(uuid,text,bigint,integer)', 'complete_task(uuid,text,bigint,jsonb)'];
            WHEN 'dispatcher' THEN v_allowed := v_allowed || ARRAY['claim_outbox(integer)', 'finish_outbox(bigint,bigint,text)'];
            WHEN 'recovery' THEN v_allowed := v_allowed || ARRAY['expired_tasks(integer)', 'recover_expired_task(uuid)',
                'requeue_task(uuid,integer)'];
            WHEN 'operator' THEN v_allowed := v_allowed || ARRAY['get_task_status(uuid)', 'requeue_task(uuid,integer)',
                'approve_task(uuid)', 'assign_task_profile(uuid,text)', 'reevaluate_task_policy(uuid)', 'cancel_task(uuid)',
                'failed_outbox(integer)', 'redrive_outbox(bigint)', 'authorize_result_reader(uuid,uuid)',
                'revoke_result_reader(uuid,uuid)'];
            WHEN 'result_reader' THEN v_allowed := v_allowed || ARRAY['get_task_result(uuid,integer)'];
            ELSE RAISE EXCEPTION 'unknown runtime profile';
        END CASE;
    END LOOP;
    SELECT n.nspowner INTO v_owner FROM pg_namespace n WHERE n.nspname = 'lab';
    SELECT d.defaclacl INTO v_acl FROM pg_default_acl d
        WHERE d.defaclrole = v_owner AND d.defaclnamespace = 0 AND d.defaclobjtype = 'f';
    IF v_acl IS NULL THEN v_acl := acldefault('f', v_owner); END IF;
    IF EXISTS (SELECT 1 FROM aclexplode(v_acl) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE') THEN
        RAISE EXCEPTION 'unsafe default privileges for runtime role';
    END IF;
    IF pg_has_role(v_oid, v_owner, 'MEMBER') THEN
        RAISE EXCEPTION 'runtime role has privileged membership or schema ownership';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles r WHERE pg_has_role(v_oid, r.oid, 'MEMBER')
            AND has_function_privilege(r.oid, 'lab.claim_task(uuid,text,integer)', 'EXECUTE'))
        AND EXISTS (SELECT 1 FROM pg_roles r WHERE pg_has_role(v_oid, r.oid, 'MEMBER')
            AND has_function_privilege(r.oid, 'lab.approve_task(uuid)', 'EXECUTE')) THEN
        RAISE EXCEPTION 'worker and approval privileges must be separated';
    END IF;
    FOR v_member IN SELECT r.* FROM pg_roles r WHERE pg_has_role(v_oid, r.oid, 'MEMBER') LOOP
        IF v_member.rolsuper OR v_member.rolcreaterole OR v_member.rolcreatedb
            OR v_member.rolreplication OR v_member.rolbypassrls
            OR has_schema_privilege(v_member.oid, 'lab', 'CREATE')
            OR EXISTS (SELECT 1 FROM pg_namespace n WHERE n.nspname = 'lab' AND n.nspowner = v_member.oid) THEN
            RAISE EXCEPTION 'runtime role has privileged membership or schema ownership';
        END IF;
        FOR v_object IN SELECT c.oid, c.relkind, c.relowner FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'lab' AND c.relkind IN ('r', 'p', 'v', 'm', 'S') LOOP
            IF v_object.relowner = v_member.oid THEN RAISE EXCEPTION 'runtime role owns a Lab object'; END IF;
            IF v_object.relkind = 'S' THEN
                IF has_sequence_privilege(v_member.oid, v_object.oid, 'SELECT,USAGE,UPDATE') THEN
                    RAISE EXCEPTION 'runtime role has sequence privileges';
                END IF;
            ELSIF has_table_privilege(v_member.oid, v_object.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
                RAISE EXCEPTION 'runtime role has direct table privileges';
            END IF;
        END LOOP;
        FOR v_object IN SELECT p.oid, p.proowner,
                p.proname || '(' || replace(oidvectortypes(p.proargtypes), ' ', '') || ')' AS signature
            FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'lab' LOOP
            IF v_object.proowner = v_member.oid THEN RAISE EXCEPTION 'runtime role owns a Lab function'; END IF;
            IF NOT (v_object.signature = ANY(v_allowed))
                AND has_function_privilege(v_member.oid, v_object.oid, 'EXECUTE') THEN
                RAISE EXCEPTION 'runtime role has unexpected function privileges';
            END IF;
        END LOOP;
        IF EXISTS (
            SELECT 1 FROM pg_default_acl d CROSS JOIN LATERAL aclexplode(d.defaclacl) a
            JOIN pg_namespace n ON n.nspname = 'lab'
            WHERE d.defaclrole = n.nspowner AND d.defaclnamespace IN (0, n.oid)
                AND d.defaclobjtype IN ('r', 'S', 'f')
                AND (a.grantee = 0 OR a.grantee = v_member.oid)
                AND a.grantee <> n.nspowner
        ) THEN RAISE EXCEPTION 'unsafe default privileges for runtime role'; END IF;
    END LOOP;
END;
$$;

CREATE FUNCTION lab.validate_principal(p_principal uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_principal lab.principals%ROWTYPE;
    v_marker oid;
    v_login oid;
BEGIN
    SELECT p.* INTO v_principal FROM lab.principals p WHERE p.principal_id = p_principal;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'principal unavailable'; END IF;
    SELECT r.oid INTO v_login FROM pg_roles r WHERE r.rolname = v_principal.login_name AND r.rolcanlogin;
    SELECT r.oid INTO v_marker FROM pg_roles r
        WHERE r.rolname = 'lab_principal_' || replace(v_principal.principal_id::text, '-', '')
            AND NOT r.rolcanlogin AND NOT r.rolsuper AND NOT r.rolcreaterole AND NOT r.rolcreatedb
            AND NOT r.rolbypassrls AND NOT r.rolreplication;
    IF v_login IS NULL OR v_marker IS NULL
        OR (SELECT count(*) FROM pg_auth_members m WHERE m.roleid = v_marker) <> 1
        OR (SELECT count(*) FROM pg_roles r
            WHERE r.rolname ~ '^lab_principal_[0-9a-f]{32}$' AND pg_has_role(v_login, r.oid, 'MEMBER')) <> 1
        OR NOT EXISTS (SELECT 1 FROM pg_auth_members m
            WHERE m.roleid = v_marker AND m.member = v_login AND NOT m.admin_option)
        OR EXISTS (SELECT 1 FROM pg_auth_members m WHERE m.member = v_marker)
        OR EXISTS (SELECT 1 FROM pg_shdepend d WHERE d.refclassid = 'pg_authid'::regclass
            AND d.refobjid = v_marker) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'invalid principal binding';
    END IF;
    PERFORM lab.assert_runtime_privileges(v_principal.login_name, v_principal.runtime_profiles);
END;
$$;

CREATE FUNCTION lab.activate_principal(p_principal uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.lock_runtime_control();
    PERFORM 1 FROM lab.principals p WHERE p.principal_id = p_principal FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'principal unavailable'; END IF;
    PERFORM lab.validate_principal(p_principal);
    UPDATE lab.principals p SET enabled = true, bound_login_oid = r.oid
        FROM pg_roles r WHERE p.principal_id = p_principal AND r.rolname = p.login_name;
END;
$$;

CREATE FUNCTION lab.require_principal_any(p_profiles text[])
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_principal lab.principals%ROWTYPE;
BEGIN
    PERFORM lab.require_runtime_open();
    SELECT p.* INTO v_principal FROM lab.principals p
        WHERE p.login_name = session_user AND p.enabled AND p.runtime_profiles && p_profiles FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'principal unavailable'; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles r WHERE r.rolname = session_user AND r.oid = v_principal.bound_login_oid) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'principal requires reactivation';
    END IF;
    PERFORM lab.validate_principal(v_principal.principal_id);
    RETURN v_principal.principal_id;
END;
$$;

CREATE FUNCTION lab.require_principal(p_profile text)
RETURNS uuid
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
    SELECT lab.require_principal_any(ARRAY[p_profile])
$$;

CREATE FUNCTION lab.assert_runtime_logins(p_groups name[])
RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_login record;
    v_profile text;
    v_profiles text[];
    v_group name;
    v_index integer;
BEGIN
    IF p_groups IS NULL OR cardinality(p_groups) <> 6 OR array_position(p_groups, NULL) IS NOT NULL
        OR (SELECT count(DISTINCT g) FROM unnest(p_groups) g) <> 6
        OR (SELECT count(*) FROM pg_roles r WHERE r.rolname = ANY(p_groups) AND NOT r.rolcanlogin) <> 6 THEN
        RAISE EXCEPTION 'invalid runtime groups';
    END IF;
    FOR v_login IN
        SELECT r.oid, r.rolname FROM pg_roles r
        WHERE r.rolcanlogin AND (
            EXISTS (SELECT 1 FROM lab.principals p WHERE p.login_name = r.rolname)
            OR (NOT r.rolsuper AND (
                EXISTS (SELECT 1 FROM pg_roles g WHERE g.rolname = ANY(p_groups)
                    AND pg_has_role(r.oid, g.oid, 'MEMBER'))
                OR (NOT pg_has_role(r.oid, (SELECT nspowner FROM pg_namespace WHERE nspname = 'lab'), 'MEMBER')
                    AND EXISTS (SELECT 1 FROM pg_proc f JOIN pg_namespace n ON n.oid = f.pronamespace
                        WHERE n.nspname = 'lab' AND has_function_privilege(r.oid, f.oid, 'EXECUTE')))))
        )
    LOOP
        v_profiles := ARRAY[]::text[];
        v_index := 0;
        FOREACH v_profile IN ARRAY ARRAY['intake', 'worker', 'dispatcher', 'recovery', 'operator', 'result_reader'] LOOP
            v_index := v_index + 1;
            v_group := p_groups[v_index];
            IF pg_has_role(v_login.oid, v_group, 'MEMBER') THEN
                v_profiles := array_append(v_profiles, v_profile);
            END IF;
        END LOOP;
        IF cardinality(v_profiles) = 0 THEN
            RAISE EXCEPTION 'runtime login has unclassified function privileges';
        END IF;
        PERFORM lab.assert_runtime_privileges(v_login.rolname, v_profiles);
        IF NOT EXISTS (SELECT 1 FROM lab.principals p
                WHERE p.login_name = v_login.rolname AND p.runtime_profiles @> v_profiles
                    AND p.runtime_profiles <@ v_profiles) THEN
            RAISE EXCEPTION 'runtime login has no matching registered principal';
        END IF;
        IF EXISTS (SELECT 1 FROM lab.principals p WHERE p.login_name = v_login.rolname) THEN
            PERFORM lab.validate_principal(p.principal_id) FROM lab.principals p WHERE p.login_name = v_login.rolname;
            IF EXISTS (SELECT 1 FROM lab.principals p
                WHERE p.login_name = v_login.rolname AND p.enabled AND p.bound_login_oid <> v_login.oid) THEN
                RAISE EXCEPTION 'runtime principal requires reactivation';
            END IF;
        END IF;
    END LOOP;
END;
$$;

CREATE FUNCTION lab.quarantine_runtime()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    UPDATE lab.runtime_control SET is_open = false WHERE singleton;
    IF NOT FOUND THEN RAISE EXCEPTION 'runtime control unavailable'; END IF;
    UPDATE lab.principals SET enabled = false, bound_login_oid = NULL;
    INSERT INTO lab.runtime_control_events (event_type, actor) VALUES ('quarantined', session_user);
END;
$$;

CREATE FUNCTION lab.open_runtime(p_principals jsonb, p_policies jsonb, p_groups name[])
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE
    v_principals jsonb;
    v_policies jsonb;
    v_id uuid;
BEGIN
    PERFORM 1 FROM lab.runtime_control WHERE singleton AND NOT is_open FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'runtime is not quarantined'; END IF;
    PERFORM lab.lock_policy(false);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'principal_id', p.principal_id, 'login_name', p.login_name, 'runtime_profiles', p.runtime_profiles,
        'worker_profile', p.worker_profile, 'intake_source', p.intake_source, 'enabled', p.enabled)
        ORDER BY p.principal_id), '[]'::jsonb) INTO v_principals FROM lab.principals p;
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'bot_ref', p.bot_ref, 'task_type', p.task_type, 'version', p.version, 'enabled', p.enabled,
        'base_requires_approval', p.base_requires_approval, 'permission_rules', p.permission_rules)
        ORDER BY p.bot_ref, p.task_type), '[]'::jsonb) INTO v_policies FROM lab.intake_policies p;
    IF p_principals IS DISTINCT FROM v_principals OR p_policies IS DISTINCT FROM v_policies THEN
        RAISE EXCEPTION 'runtime verification does not match expected configuration';
    END IF;
    IF EXISTS (SELECT 1 FROM lab.tasks WHERE status = 'running') THEN
        RAISE EXCEPTION 'running tasks must be recovered before reopening';
    END IF;
    FOR v_id IN SELECT p.principal_id FROM lab.principals p WHERE p.enabled LOOP
        PERFORM lab.validate_principal(v_id);
        IF NOT EXISTS (SELECT 1 FROM lab.principals p JOIN pg_roles r ON r.rolname = p.login_name
            WHERE p.principal_id = v_id AND p.bound_login_oid = r.oid) THEN
            RAISE EXCEPTION 'principal requires reactivation';
        END IF;
    END LOOP;
    PERFORM lab.assert_runtime_logins(p_groups);
    UPDATE lab.runtime_control SET is_open = true WHERE singleton;
    INSERT INTO lab.runtime_control_events (event_type, actor) VALUES ('opened', session_user);
END;
$$;

REVOKE ALL ON ALL TABLES IN SCHEMA lab FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA lab FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA lab FROM PUBLIC;
INSERT INTO lab.migration_dependencies (classid, objid, objsubid, refobjid, refobjsubid, deptype, identity)
SELECT DISTINCT d.classid, d.objid, d.objsubid, d.refobjid, d.refobjsubid, d.deptype,
    (pg_identify_object(d.classid, d.objid, d.objsubid)).identity
FROM pg_depend d JOIN pg_class c ON c.oid = d.refobjid
    JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE d.refclassid = 'pg_class'::regclass AND n.nspname = 'lab'
    AND c.relkind IN ('r', 'p', 'S') AND d.deptype IN ('a', 'i');
INSERT INTO lab.schema_migrations (version) VALUES (1);
COMMIT;
