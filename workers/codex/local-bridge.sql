-- Optional. Install as lab_owner only in a quarantined database after 001 and grants.
BEGIN;
CREATE SCHEMA lab_local;
REVOKE ALL ON SCHEMA lab_local FROM PUBLIC;
CREATE TABLE lab_local.delivery (
    task_id uuid PRIMARY KEY REFERENCES lab.tasks,
    snapshot jsonb NOT NULL,
    digest text NOT NULL CHECK (digest ~ '^[0-9a-f]{64}$'),
    expires bigint NOT NULL,
    operator_name name NOT NULL DEFAULT session_user,
    notification jsonb NOT NULL,
    claimed_fence bigint
);
REVOKE ALL ON lab_local.delivery FROM PUBLIC;

CREATE FUNCTION lab_local.preview(id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE item lab.tasks;
BEGIN
    PERFORM lab.require_principal('operator');
    IF session_user <> 'lab_operator_login' THEN RAISE EXCEPTION 'wrong operator'; END IF;
    PERFORM lab.lock_policy(false);
    SELECT * INTO STRICT item FROM lab.tasks
    WHERE task_id = id AND status = 'accepted' AND source_ref = 'telegram-primary'
        AND requested_worker_profile = 'coding' AND worker_profile IS NULL
        AND approved_at IS NULL AND approval_required AND attempt_count = 0
        AND dispatch_generation = 0 AND lab.policy_is_current(id)
        AND NOT EXISTS (SELECT FROM lab_local.delivery WHERE task_id = id)
    FOR UPDATE;
    RETURN jsonb_build_object('envelope', item.envelope, 'policy', item.policy_version::text);
END;
$$;

CREATE FUNCTION lab_local.approve(id uuid, expected jsonb, token text, expiry bigint)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE notice jsonb;
BEGIN
    IF lab_local.preview(id) IS DISTINCT FROM expected OR
        expiry NOT BETWEEN extract(epoch FROM clock_timestamp()) AND extract(epoch FROM clock_timestamp()) + 300
    THEN RAISE EXCEPTION 'stale review'; END IF;
    IF lab.assign_task_profile(id,'coding') IS NOT TRUE THEN RAISE EXCEPTION 'assignment denied'; END IF;
    IF lab.approve_task(id) IS NOT TRUE THEN RAISE EXCEPTION 'approval denied'; END IF;
    -- Transfer the new pending notification before any dispatcher can see it.
    DELETE FROM lab.task_outbox o WHERE task_id = id AND dispatch_generation = 1
        AND status = 'pending' AND lifetime_attempts = 0 RETURNING to_jsonb(o) INTO STRICT notice;
    INSERT INTO lab_local.delivery(task_id,snapshot,digest,expires,notification)
        VALUES(id,expected,token,expiry,notice);
    RETURN true;
END;
$$;

-- Legacy claim_task must not claim or retry a reserved local delivery.
CREATE FUNCTION lab_local.guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
BEGIN
    IF EXISTS (SELECT FROM lab_local.delivery d WHERE d.task_id = NEW.task_id
        AND (NEW.status = 'queued' OR d.claimed_fence IS DISTINCT FROM NEW.fence))
    THEN RAISE EXCEPTION 'reserved local task'; END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER local_only BEFORE UPDATE OF status ON lab.tasks FOR EACH ROW
    WHEN (NEW.status IN ('running','queued') AND OLD.status <> NEW.status)
    EXECUTE FUNCTION lab_local.guard();

CREATE FUNCTION lab_local.claim(id uuid, token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, lab, pg_temp AS $$
DECLARE item lab.tasks; d lab_local.delivery; receipt record;
BEGIN
    PERFORM lab.require_principal('worker');
    IF session_user <> 'lab_worker_coding' THEN RAISE EXCEPTION 'wrong worker'; END IF;
    PERFORM lab.lock_policy(false);
    SELECT * INTO STRICT item FROM lab.tasks WHERE task_id = id AND status = 'queued'
        AND worker_profile = 'coding' AND approval_required AND approved_at IS NOT NULL
        AND dispatch_generation = 1 AND attempt_count = 0 AND source_ref = 'telegram-primary' FOR UPDATE;
    UPDATE lab_local.delivery SET claimed_fence = item.fence + 1
    WHERE task_id = id AND digest = token AND expires > extract(epoch FROM clock_timestamp())
        AND claimed_fence IS NULL AND operator_name = item.approved_by
        AND snapshot = jsonb_build_object('envelope',item.envelope,'policy',item.policy_version::text)
    RETURNING * INTO STRICT d;
    SELECT * INTO STRICT receipt FROM lab.claim_task(id,session_user::text,60);
    RETURN jsonb_build_object('snapshot',d.snapshot,'expiry',d.expires,'worker',session_user,
        'fence',receipt.fence::text,'profile',receipt.assigned_worker_profile);
END;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA lab_local FROM PUBLIC;
GRANT USAGE ON SCHEMA lab_local TO lab_operator, lab_worker;
GRANT EXECUTE ON FUNCTION lab_local.preview(uuid), lab_local.approve(uuid,jsonb,text,bigint) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab_local.claim(uuid,text) TO lab_worker;
COMMIT;
