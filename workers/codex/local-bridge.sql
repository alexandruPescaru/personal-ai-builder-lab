-- Optional. Install as lab_owner only in a quarantined database after 001 and grants.
BEGIN;
SELECT lab.lock_runtime_control();
DO $$
BEGIN
    IF (SELECT is_open FROM lab.runtime_control WHERE singleton)
        OR EXISTS (SELECT FROM lab.principals WHERE enabled OR bound_login_oid IS NOT NULL)
        OR EXISTS (SELECT FROM lab.tasks WHERE status IN ('queued','running'))
    THEN RAISE EXCEPTION 'quarantine and drain before installation'; END IF;
END;
$$;
CREATE SCHEMA IF NOT EXISTS lab_local AUTHORIZATION lab_owner;
REVOKE ALL ON SCHEMA lab_local FROM PUBLIC;
CREATE TABLE IF NOT EXISTS lab_local.delivery (
    task_id uuid PRIMARY KEY REFERENCES lab.tasks,
    snapshot jsonb NOT NULL,
    digest text NOT NULL CHECK (digest ~ '^[0-9a-f]{64}$'),
    expires bigint NOT NULL,
    operator_name name NOT NULL DEFAULT session_user,
    notification jsonb NOT NULL,
    claimed_fence bigint
);
REVOKE ALL ON lab_local.delivery FROM PUBLIC;

-- Owner-only opt-in. Neither installation nor a runtime login enables intake.
CREATE OR REPLACE FUNCTION lab_local.configure_intake(enabled_flag boolean) RETURNS bigint
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    PERFORM lab.lock_runtime_control();
    IF current_user <> 'lab_owner' OR enabled_flag IS NULL
        OR (SELECT is_open FROM lab.runtime_control WHERE singleton)
        OR EXISTS (SELECT FROM lab.principals WHERE enabled OR bound_login_oid IS NOT NULL)
        OR EXISTS (SELECT FROM lab.tasks WHERE source_ref='operator-local'
            AND status IN ('accepted','queued','running','needs_approval'))
    THEN RAISE EXCEPTION 'drain local intake and quarantine first'; END IF;
    RETURN lab.set_intake_policy('operator-local','coding',enabled_flag,true,
        '{"repo:read":true,"web:research":false,"artifact:read":false,"artifact:write":true,
          "model:inference":true,"repo:branch-write":true,"repo:pull-request":false}'::jsonb);
END;
$$;

-- Authenticated operator intake. Never reserve a Telegram update ID.
CREATE OR REPLACE FUNCTION lab_local.submit(id uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE actor_id uuid; body jsonb; version_id bigint;
BEGIN
    actor_id := lab.require_principal('operator');
    IF session_user <> 'lab_operator_login' OR id IS NULL
        OR id::text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
    THEN RAISE EXCEPTION 'invalid operator submission'; END IF;
    PERFORM pg_advisory_xact_lock(209802, 2);
    IF EXISTS (SELECT FROM lab.principals WHERE (enabled OR bound_login_oid IS NOT NULL)
            AND principal_id <> actor_id)
        OR EXISTS (SELECT FROM lab.tasks WHERE status IN ('queued','running')
            OR (source_ref='operator-local' AND status='accepted' AND task_id<>id))
        OR EXISTS (SELECT FROM lab.task_outbox WHERE status IN ('pending','in_flight'))
    THEN RAISE EXCEPTION 'operator window not isolated'; END IF;
    PERFORM lab.lock_policy(false);
    SELECT version INTO STRICT version_id FROM lab.intake_policies
        WHERE bot_ref='operator-local' AND task_type='coding' AND enabled AND base_requires_approval
        AND permission_rules->>'artifact:write'='true';
    body := jsonb_build_object(
        'schema_version','1.0','task_id',id,'correlation_id',gen_random_uuid(),
        'created_at',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'requested_by','local:authorized-operator','task_type','coding','worker_profile','coding',
        'objective','Implement a pure JavaScript function that validates HTTPS portfolio project URLs. Include unit tests. Do not modify existing files, access GitHub or deploy anything.',
        'context',jsonb_build_object('project_id','personal-ai-builder-lab',
            'repository','alexandruPescaru/personal-ai-builder-lab','base_branch','project-orchestrator-dev'),
        'execution_mode','autonomous','timeout_seconds',1800,
        'permissions',jsonb_build_array('repo:read','repo:branch-write','model:inference','artifact:write'),
        'approval',jsonb_build_object('required_before_execution',true));
    INSERT INTO lab.tasks(task_id,source_ref,schema_version,envelope,status,max_failures,
        requested_approval,approval_required,policy_version,policy_requires_approval,requested_worker_profile)
        VALUES(id,'operator-local','1.0',body,'accepted',1,true,true,version_id,true,'coding')
        ON CONFLICT (task_id) DO NOTHING;
    IF NOT FOUND THEN
        IF NOT EXISTS (SELECT FROM lab.tasks WHERE task_id=id AND source_ref='operator-local')
        THEN RAISE EXCEPTION 'task id belongs to another source'; END IF;
        RETURN false;
    END IF;
    INSERT INTO lab.task_events(task_id,event_type,new_status,actor,actor_principal)
        VALUES(id,'accepted','accepted',session_user,actor_id);
    INSERT INTO lab.task_events(task_id,event_type,policy_version,actor,actor_principal)
        VALUES(id,'policy_evaluated',version_id,session_user,actor_id);
    RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION lab_local.snapshot(item lab.tasks) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE result jsonb;
BEGIN
    result := jsonb_build_object('envelope',item.envelope,'policy',item.policy_version::text);
    IF item.source_ref='telegram-primary' AND item.envelope->>'requested_by'='telegram:authorized-operator'
    THEN RETURN result; END IF;
    IF item.source_ref='operator-local' AND item.envelope->>'requested_by'='local:authorized-operator'
        AND item.envelope->'permissions'='["repo:read","repo:branch-write","model:inference","artifact:write"]'::jsonb
        AND item.max_failures=1 AND item.requested_approval AND item.policy_requires_approval
        AND EXISTS (SELECT FROM lab.task_events WHERE task_id=item.task_id AND event_type='accepted'
            AND actor='lab_operator_login' AND actor_principal IS NOT NULL)
    THEN RETURN result || jsonb_build_object('source',item.source_ref); END IF;
    RAISE EXCEPTION 'invalid task provenance';
END;
$$;

CREATE OR REPLACE FUNCTION lab_local.preview(id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE item lab.tasks;
BEGIN
    PERFORM lab.require_principal('operator');
    IF session_user <> 'lab_operator_login' THEN RAISE EXCEPTION 'wrong operator'; END IF;
    PERFORM lab.lock_policy(false);
    SELECT * INTO STRICT item FROM lab.tasks
    WHERE task_id = id AND status = 'accepted'
        AND requested_worker_profile = 'coding' AND worker_profile IS NULL
        AND approved_at IS NULL AND approval_required AND attempt_count = 0
        AND dispatch_generation = 0 AND lab.policy_is_current(id)
        AND NOT EXISTS (SELECT FROM lab_local.delivery WHERE task_id = id)
    FOR UPDATE;
    RETURN lab_local.snapshot(item);
END;
$$;

CREATE OR REPLACE FUNCTION lab_local.approve(id uuid, expected jsonb, token text, expiry bigint)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE notice jsonb;
BEGIN
    IF lab_local.preview(id) IS DISTINCT FROM expected OR
        expiry NOT BETWEEN extract(epoch FROM clock_timestamp()) AND extract(epoch FROM clock_timestamp()) + 300
    THEN RAISE EXCEPTION 'stale review'; END IF;
    -- Reserve before queuing. The placeholder is visible only in this transaction.
    INSERT INTO lab_local.delivery(task_id,snapshot,digest,expires,notification)
        VALUES(id,expected,token,expiry,'{}');
    IF lab.assign_task_profile(id,'coding') IS NOT TRUE THEN RAISE EXCEPTION 'assignment denied'; END IF;
    IF lab.approve_task(id) IS NOT TRUE THEN RAISE EXCEPTION 'approval denied'; END IF;
    -- Transfer the new pending notification before any dispatcher can see it.
    DELETE FROM lab.task_outbox o WHERE task_id = id AND dispatch_generation = 1
        AND status = 'pending' AND lifetime_attempts = 0 RETURNING to_jsonb(o) INTO STRICT notice;
    UPDATE lab_local.delivery SET notification=notice WHERE task_id=id;
    RETURN true;
END;
$$;

-- Legacy claim_task must not claim or retry a reserved local delivery.
CREATE OR REPLACE FUNCTION lab_local.guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    IF (NEW.status='queued' OR NEW.approved_at IS DISTINCT FROM OLD.approved_at)
        AND EXISTS (SELECT FROM lab_local.delivery d WHERE d.task_id=NEW.task_id
        AND d.notification='{}' AND d.claimed_fence IS NULL) THEN RETURN NEW; END IF;
    IF (NEW.source_ref='operator-local' AND (NEW.status='queued' OR NOT EXISTS
            (SELECT FROM lab_local.delivery d WHERE d.task_id=NEW.task_id))) OR
        EXISTS (SELECT FROM lab_local.delivery d WHERE d.task_id = NEW.task_id
        AND (NEW.status = 'queued' OR d.claimed_fence IS DISTINCT FROM NEW.fence))
    THEN RAISE EXCEPTION 'reserved local task'; END IF;
    RETURN NEW;
END;
$$;
CREATE OR REPLACE TRIGGER local_only BEFORE UPDATE OF status, approved_at ON lab.tasks FOR EACH ROW
    WHEN ((NEW.status IN ('running','queued') AND OLD.status <> NEW.status)
        OR (NEW.source_ref='operator-local' AND OLD.approved_at IS NULL AND NEW.approved_at IS NOT NULL))
    EXECUTE FUNCTION lab_local.guard();

CREATE OR REPLACE FUNCTION lab_local.claim(id uuid, token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE item lab.tasks; d lab_local.delivery; receipt record;
BEGIN
    PERFORM lab.require_principal('worker');
    IF session_user <> 'lab_worker_coding' THEN RAISE EXCEPTION 'wrong worker'; END IF;
    PERFORM lab.lock_policy(false);
    SELECT * INTO STRICT item FROM lab.tasks WHERE task_id = id AND status = 'queued'
        AND worker_profile = 'coding' AND approval_required AND approved_at IS NOT NULL
        AND dispatch_generation = 1 AND attempt_count = 0 AND lab.policy_is_current(id) FOR UPDATE;
    UPDATE lab_local.delivery SET claimed_fence = item.fence + 1
    WHERE task_id = id AND digest = token AND expires > extract(epoch FROM clock_timestamp())
        AND claimed_fence IS NULL AND operator_name = item.approved_by
        AND snapshot = lab_local.snapshot(item)
    RETURNING * INTO STRICT d;
    SELECT * INTO STRICT receipt FROM lab.claim_task(id,session_user::text,60);
    RETURN jsonb_build_object('snapshot',d.snapshot,'expiry',d.expires,'worker',session_user,
        'fence',receipt.fence::text,'profile',receipt.assigned_worker_profile);
END;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA lab_local FROM PUBLIC;
GRANT USAGE ON SCHEMA lab_local TO lab_operator, lab_worker;
GRANT EXECUTE ON FUNCTION lab_local.submit(uuid) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab_local.preview(uuid), lab_local.approve(uuid,jsonb,text,bigint) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab_local.claim(uuid,text) TO lab_worker;
COMMIT;
