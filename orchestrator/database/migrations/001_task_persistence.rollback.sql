-- Destructive: removes all Lab task data. Every drop uses RESTRICT.
BEGIN;
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM pg_depend d JOIN pg_class c ON c.oid = d.refobjid
            JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE d.refclassid = 'pg_class'::regclass AND n.nspname = 'lab'
            AND c.relkind IN ('r', 'p', 'S') AND d.deptype IN ('a', 'i')
            AND NOT EXISTS (SELECT 1 FROM lab.migration_dependencies m
                WHERE m.classid = d.classid AND m.objid = d.objid AND m.objsubid = d.objsubid
                    AND m.refobjid = d.refobjid AND m.refobjsubid = d.refobjsubid AND m.deptype = d.deptype
                    AND m.identity IS NOT DISTINCT FROM (pg_identify_object(d.classid, d.objid, d.objsubid)).identity)
    ) THEN
        RAISE EXCEPTION 'unexpected attached object prevents rollback';
    END IF;
END;
$$;
DROP FUNCTION lab.requeue_task(uuid, integer);
DROP FUNCTION lab.approve_task(uuid);
DROP FUNCTION lab.assign_task_profile(uuid, text);
DROP FUNCTION lab.reevaluate_task_policy(uuid);
DROP FUNCTION lab.queue_task(uuid, integer, boolean);
DROP FUNCTION lab.queue_accepted_task(uuid);
DROP FUNCTION lab.set_intake_policy(text, text, boolean, boolean, jsonb);
DROP FUNCTION lab.evaluate_intake_policy(text, text, jsonb);
DROP FUNCTION lab.policy_is_current(uuid);
DROP FUNCTION lab.lock_policy(boolean);
DROP FUNCTION lab.intake(text, bigint, jsonb, integer);
DROP FUNCTION lab.claim_task(uuid, text, integer);
DROP FUNCTION lab.renew_lease(uuid, text, bigint, integer);
DROP FUNCTION lab.complete_task(uuid, text, bigint, jsonb);
DROP FUNCTION lab.cancel_task(uuid);
DROP FUNCTION lab.recover_expired_task(uuid);
DROP FUNCTION lab.recover_quarantined_task(uuid);
DROP FUNCTION lab.recover_expired_task_internal(uuid);
DROP FUNCTION lab.claim_outbox(integer);
DROP FUNCTION lab.finish_outbox(bigint, bigint, text);
DROP FUNCTION lab.redrive_outbox(bigint);
DROP FUNCTION lab.get_task_status(uuid);
DROP FUNCTION lab.authorize_result_reader(uuid, uuid);
DROP FUNCTION lab.revoke_result_reader(uuid, uuid);
DROP FUNCTION lab.get_task_result(uuid, integer);
DROP FUNCTION lab.expired_tasks(integer);
DROP FUNCTION lab.failed_outbox(integer);
DROP FUNCTION lab.require_principal(text);
DROP FUNCTION lab.require_principal_any(text[]);
DROP FUNCTION lab.activate_principal(uuid);
DROP FUNCTION lab.validate_principal(uuid);
DROP FUNCTION lab.assert_runtime_logins(name[]);
DROP FUNCTION lab.open_runtime(jsonb, jsonb, name[]);
DROP FUNCTION lab.quarantine_runtime();
DROP FUNCTION lab.require_runtime_open();
DROP FUNCTION lab.lock_runtime_control();
DROP FUNCTION lab.assert_runtime_privileges(name, text[]);
DROP TABLE lab.task_result_access;
DROP TABLE lab.telegram_updates;
DROP TABLE lab.task_results;
DROP TABLE lab.task_events;
DROP TABLE lab.task_outbox;
DROP TABLE lab.tasks;
DROP TABLE lab.principals;
DROP TABLE lab.intake_policy_events;
DROP TABLE lab.intake_policies;
DROP TABLE lab.policy_guard;
DROP TABLE lab.runtime_control;
DROP TABLE lab.runtime_control_events;
DROP TABLE lab.schema_migrations;
DROP TABLE lab.migration_dependencies;
DROP SCHEMA lab;
COMMIT;
