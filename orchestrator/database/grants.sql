-- Provision these NOLOGIN group roles separately; grant them to the intended
-- runtime identities only after reviewing inherited privileges and ownership.
BEGIN;
GRANT USAGE ON SCHEMA lab TO lab_intake, lab_worker, lab_dispatcher, lab_recovery, lab_operator, lab_result_reader;
GRANT EXECUTE ON FUNCTION lab.intake(text, bigint, jsonb, integer) TO lab_intake;
GRANT EXECUTE ON FUNCTION lab.get_task_status(uuid) TO lab_intake, lab_operator;
GRANT EXECUTE ON FUNCTION lab.claim_task(uuid, text, integer) TO lab_worker;
GRANT EXECUTE ON FUNCTION lab.renew_lease(uuid, text, bigint, integer) TO lab_worker;
GRANT EXECUTE ON FUNCTION lab.complete_task(uuid, text, bigint, jsonb) TO lab_worker;
GRANT EXECUTE ON FUNCTION lab.claim_outbox(integer) TO lab_dispatcher;
GRANT EXECUTE ON FUNCTION lab.finish_outbox(bigint, bigint, text) TO lab_dispatcher;
GRANT EXECUTE ON FUNCTION lab.expired_tasks(integer) TO lab_recovery;
GRANT EXECUTE ON FUNCTION lab.recover_expired_task(uuid) TO lab_recovery;
GRANT EXECUTE ON FUNCTION lab.requeue_task(uuid, integer) TO lab_recovery, lab_operator;
GRANT EXECUTE ON FUNCTION lab.approve_task(uuid) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab.assign_task_profile(uuid, text) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab.reevaluate_task_policy(uuid) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab.cancel_task(uuid) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab.failed_outbox(integer) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab.redrive_outbox(bigint) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab.authorize_result_reader(uuid, uuid) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab.revoke_result_reader(uuid, uuid) TO lab_operator;
GRANT EXECUTE ON FUNCTION lab.get_task_result(uuid, integer) TO lab_result_reader;
SELECT lab.assert_runtime_privileges('lab_intake', ARRAY['intake']);
SELECT lab.assert_runtime_privileges('lab_worker', ARRAY['worker']);
SELECT lab.assert_runtime_privileges('lab_dispatcher', ARRAY['dispatcher']);
SELECT lab.assert_runtime_privileges('lab_recovery', ARRAY['recovery']);
SELECT lab.assert_runtime_privileges('lab_operator', ARRAY['operator']);
SELECT lab.assert_runtime_privileges('lab_result_reader', ARRAY['result_reader']);
SELECT lab.assert_runtime_logins(ARRAY['lab_intake', 'lab_worker', 'lab_dispatcher',
    'lab_recovery', 'lab_operator', 'lab_result_reader']::name[]);
COMMIT;
