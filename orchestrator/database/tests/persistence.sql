\set ON_ERROR_STOP on
BEGIN;

CREATE FUNCTION pg_temp.assert_true(value boolean, message text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    IF value IS DISTINCT FROM true THEN RAISE EXCEPTION 'assertion failed: %', message; END IF;
END;
$$;

CREATE FUNCTION pg_temp.task(p_id uuid) RETURNS jsonb
LANGUAGE sql AS $$
    SELECT jsonb_build_object('schema_version', '1.0', 'task_id', p_id::text,
        'created_at', '2026-01-01T00:00:00Z', 'requested_by', 'test-user',
        'task_type', 'validation', 'objective', 'validate', 'execution_mode', 'autonomous',
        'worker_profile', 'light', 'timeout_seconds', 60, 'permissions', '[]'::jsonb)
$$;

CREATE FUNCTION pg_temp.claim(p_task uuid, p_worker text, p_seconds integer)
RETURNS TABLE (fence bigint) LANGUAGE plpgsql AS $$
BEGIN
    EXECUTE format('SET SESSION AUTHORIZATION %I', current_setting('lab.test_worker'));
    RETURN QUERY SELECT c.fence FROM lab.claim_task(p_task, p_worker, p_seconds) c;
    RESET SESSION AUTHORIZATION;
EXCEPTION WHEN OTHERS THEN
    RESET SESSION AUTHORIZATION;
    RAISE;
END;
$$;

CREATE FUNCTION pg_temp.renew(p_task uuid, p_worker text, p_fence bigint, p_seconds integer)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE v_result boolean;
BEGIN
    EXECUTE format('SET SESSION AUTHORIZATION %I', current_setting('lab.test_worker'));
    v_result := lab.renew_lease(p_task, p_worker, p_fence, p_seconds);
    RESET SESSION AUTHORIZATION;
    RETURN v_result;
EXCEPTION WHEN OTHERS THEN
    RESET SESSION AUTHORIZATION;
    RAISE;
END;
$$;

CREATE FUNCTION pg_temp.complete(p_task uuid, p_worker text, p_fence bigint, p_result jsonb)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE v_result boolean;
BEGIN
    EXECUTE format('SET SESSION AUTHORIZATION %I', current_setting('lab.test_worker'));
    v_result := lab.complete_task(p_task, p_worker, p_fence, p_result);
    RESET SESSION AUTHORIZATION;
    RETURN v_result;
EXCEPTION WHEN OTHERS THEN
    RESET SESSION AUTHORIZATION;
    RAISE;
END;
$$;

CREATE FUNCTION pg_temp.operator_action(p_action text, p_task uuid)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE v_result boolean;
BEGIN
    EXECUTE format('SET SESSION AUTHORIZATION %I', current_setting('lab.test_operator'));
    CASE p_action
        WHEN 'assign' THEN v_result := lab.assign_task_profile(p_task, 'light');
        WHEN 'approve' THEN v_result := lab.approve_task(p_task);
        WHEN 'cancel' THEN v_result := lab.cancel_task(p_task);
        ELSE RAISE EXCEPTION 'invalid test action';
    END CASE;
    RESET SESSION AUTHORIZATION;
    RETURN v_result;
EXCEPTION WHEN OTHERS THEN
    RESET SESSION AUTHORIZATION;
    RAISE;
END;
$$;

CREATE FUNCTION pg_temp.redrive(p_id bigint)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE v_result boolean;
BEGIN
    EXECUTE format('SET SESSION AUTHORIZATION %I', current_setting('lab.test_operator'));
    v_result := lab.redrive_outbox(p_id);
    RESET SESSION AUTHORIZATION;
    RETURN v_result;
EXCEPTION WHEN OTHERS THEN
    RESET SESSION AUTHORIZATION;
    RAISE;
END;
$$;

CREATE FUNCTION pg_temp.failed_outbox_count()
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_result bigint;
BEGIN
    EXECUTE format('SET SESSION AUTHORIZATION %I', current_setting('lab.test_operator'));
    SELECT count(*) INTO v_result FROM lab.failed_outbox(10);
    RESET SESSION AUTHORIZATION;
    RETURN v_result;
EXCEPTION WHEN OTHERS THEN
    RESET SESSION AUTHORIZATION;
    RAISE;
END;
$$;

DO $$
DECLARE
    a uuid := '00000000-0000-4000-8000-000000000001';
    b uuid := '00000000-0000-4000-8000-000000000002';
    c uuid := '00000000-0000-4000-8000-000000000003';
    d uuid := '00000000-0000-4000-8000-000000000004';
    e uuid := '00000000-0000-4000-8000-000000000005';
    f uuid := '00000000-0000-4000-8000-000000000006';
    g uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    h uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    v_id uuid;
    v_created boolean;
    v_fence bigint;
    v_old_fence bigint;
    v_outbox bigint;
    v_token bigint;
    v_profile text;
    v_result jsonb;
    v_delay double precision;
    v_detail text;
    v_message text;
    v_role text := 'lab_test_' || pg_backend_pid();
BEGIN
    SELECT task_id, created INTO v_id, v_created FROM lab.intake('test-bot', 1, pg_temp.task(a), 3);
    PERFORM pg_temp.assert_true(v_id = a AND v_created, 'first intake');
    PERFORM pg_temp.assert_true((SELECT status = 'accepted' FROM lab.tasks WHERE task_id = a)
        AND NOT EXISTS (SELECT 1 FROM lab.task_outbox WHERE task_id = a), 'intake awaits profile authorization');
    PERFORM pg_temp.assert_true(pg_temp.operator_action('assign', a), 'assign first profile');
    SELECT task_id, created INTO v_id, v_created FROM lab.intake('test-bot', 1, pg_temp.task(b), 3);
    PERFORM pg_temp.assert_true(v_id = a AND NOT v_created, 'duplicate returns original');
    PERFORM pg_temp.assert_true((SELECT count(*) = 1 FROM lab.tasks), 'duplicate did not create task');
    PERFORM pg_temp.assert_true((SELECT count(*) = 1 FROM lab.task_outbox), 'intake creates outbox');
    BEGIN
        PERFORM lab.intake('test-bot', 2, (pg_temp.task(b) - 'objective') || '{"untrusted":"sample-marker"}'::jsonb, 3);
        RAISE EXCEPTION 'invalid envelope was accepted';
    EXCEPTION WHEN invalid_parameter_value THEN
        GET STACKED DIAGNOSTICS v_detail = PG_EXCEPTION_DETAIL, v_message = MESSAGE_TEXT;
        PERFORM pg_temp.assert_true(v_message = 'invalid task intake' AND coalesce(v_detail, '') = '',
            'invalid intake error is sanitized');
    END;
    PERFORM pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM lab.telegram_updates WHERE update_id = 2),
        'failed intake rolls back dedup reservation');

    SELECT fence INTO v_fence FROM pg_temp.claim(a, current_setting('lab.test_worker'), 30);
    PERFORM pg_temp.assert_true(v_fence = 1, 'first claim fence');
    PERFORM pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM pg_temp.claim(a, current_setting('lab.test_worker'), 30)), 'second claim rejected');
    PERFORM pg_temp.assert_true(pg_temp.renew(a, current_setting('lab.test_worker'), v_fence, 30), 'valid renewal');
    PERFORM pg_temp.assert_true(NOT pg_temp.renew(a, 'worker-b', v_fence, 30), 'wrong owner rejected');
    UPDATE lab.tasks SET lease_expires_at = clock_timestamp() - interval '1 second' WHERE task_id = a;
    PERFORM pg_temp.assert_true(NOT pg_temp.renew(a, current_setting('lab.test_worker'), v_fence, 30), 'expired lease cannot renew');
    PERFORM pg_temp.assert_true(lab.recover_expired_task(a), 'expired lease recovered');
    PERFORM pg_temp.assert_true(lab.requeue_task(a, 0), 'failed task requeued');
    PERFORM pg_temp.assert_true((SELECT count(*) = 2 FROM lab.task_outbox WHERE task_id = a), 'retry creates generation');
    SELECT extract(epoch FROM (next_eligible_at - updated_at)) INTO v_delay FROM lab.tasks WHERE task_id = a;
    PERFORM pg_temp.assert_true(v_delay >= 15 AND v_delay <= 30, 'task retry uses equal jitter');
    PERFORM pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM pg_temp.claim(a, current_setting('lab.test_worker'), 30)), 'retry waits for eligibility');
    UPDATE lab.tasks SET next_eligible_at = clock_timestamp() - interval '1 second' WHERE task_id = a;
    v_old_fence := v_fence;
    SELECT fence INTO v_fence FROM pg_temp.claim(a, current_setting('lab.test_worker'), 30);
    PERFORM pg_temp.assert_true(v_fence = v_old_fence + 1, 'fence increases across claims');
    v_result := jsonb_build_object('schema_version', '1.0', 'task_id', a::text, 'worker_id', current_setting('lab.test_worker'),
        'completed_at', '2026-01-01T00:00:00Z', 'status', 'succeeded');
    PERFORM pg_temp.assert_true(NOT pg_temp.complete(a, current_setting('lab.test_worker'), v_old_fence, v_result), 'old fence cannot complete');
    PERFORM pg_temp.assert_true(pg_temp.operator_action('cancel', a), 'running cancellation');
    PERFORM pg_temp.assert_true(NOT pg_temp.complete(a, current_setting('lab.test_worker'), v_fence, v_result), 'cancelled worker cannot complete');
    PERFORM pg_temp.assert_true(NOT lab.recover_expired_task(a) AND NOT lab.requeue_task(a, 0), 'cancelled task cannot recover');

    PERFORM lab.intake('test-bot', 3, pg_temp.task(c), 3);
    PERFORM pg_temp.operator_action('assign', c);
    SELECT fence INTO v_fence FROM pg_temp.claim(c, current_setting('lab.test_worker'), 30);
    v_result := jsonb_build_object('schema_version', '1.0', 'task_id', b::text, 'worker_id', current_setting('lab.test_worker'),
        'completed_at', '2026-01-01T00:00:00Z', 'status', 'succeeded');
    BEGIN
        PERFORM pg_temp.complete(c, current_setting('lab.test_worker'), v_fence, v_result);
        RAISE EXCEPTION 'invalid result was accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    PERFORM pg_temp.assert_true((SELECT status = 'running' FROM lab.tasks WHERE task_id = c), 'invalid result rolls back state');
    v_result := jsonb_set(v_result, '{task_id}', to_jsonb(c::text));
    PERFORM pg_temp.assert_true(pg_temp.complete(c, current_setting('lab.test_worker'), v_fence, v_result), 'valid result completes');
    PERFORM pg_temp.assert_true(NOT pg_temp.operator_action('cancel', c), 'terminal state cannot cancel');
    PERFORM pg_temp.assert_true((SELECT count(*) = 1 FROM lab.task_results WHERE task_id = c), 'result persisted');

    PERFORM lab.intake('test-bot', 5, pg_temp.task(e), 2);
    PERFORM pg_temp.operator_action('assign', e);
    SELECT fence INTO v_fence FROM pg_temp.claim(e, current_setting('lab.test_worker'), 30);
    v_result := jsonb_build_object('schema_version', '1.0', 'task_id', e::text, 'worker_id', current_setting('lab.test_worker'),
        'completed_at', '2026-01-01T00:00:00Z', 'status', 'needs_approval');
    PERFORM pg_temp.assert_true(pg_temp.complete(e, current_setting('lab.test_worker'), v_fence, v_result), 'approval result persisted');
    PERFORM pg_temp.assert_true(NOT lab.requeue_task(e, 0), 'retry cannot bypass approval');
    PERFORM pg_temp.assert_true(pg_temp.operator_action('approve', e), 'approval can requeue');
    SELECT fence INTO v_fence FROM pg_temp.claim(e, current_setting('lab.test_worker'), 30);
    PERFORM pg_temp.assert_true(pg_temp.complete(e, current_setting('lab.test_worker'), v_fence, v_result), 'second attempt result persisted');
    PERFORM pg_temp.assert_true(pg_temp.operator_action('approve', e), 'approval resumptions do not exhaust failure budget');
    PERFORM pg_temp.assert_true((SELECT count(*) = 2 FROM lab.task_results WHERE task_id = e), 'results retained by attempt');

    PERFORM lab.intake('test-bot', 6, pg_temp.task(f), 3);
    PERFORM pg_temp.operator_action('assign', f);
    PERFORM pg_temp.claim(f, current_setting('lab.test_worker'), 30);
    UPDATE lab.tasks SET lease_expires_at = clock_timestamp() - interval '2 seconds',
        execution_deadline = clock_timestamp() - interval '1 second' WHERE task_id = f;
    PERFORM pg_temp.assert_true(EXISTS (SELECT 1 FROM lab.expired_tasks(10) WHERE task_id = f), 'expired tasks discoverable');
    PERFORM pg_temp.assert_true(lab.recover_expired_task(f), 'deadline expiry recovered');
    PERFORM pg_temp.assert_true((SELECT status = 'timed_out' FROM lab.tasks WHERE task_id = f), 'deadline produces timeout');

    PERFORM lab.intake('test-bot', 7, jsonb_set(jsonb_set(
        pg_temp.task(g), '{task_id}', to_jsonb(upper(g::text))),
        '{approval}', '{"required_before_execution":true}'::jsonb) || '{"timeout_seconds":30.0}'::jsonb, 1);
    PERFORM pg_temp.assert_true((SELECT status = 'accepted' FROM lab.tasks WHERE task_id = g), 'approval-gated intake');
    PERFORM pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM lab.task_outbox WHERE task_id = g), 'no dispatch before approval');
    PERFORM pg_temp.assert_true(pg_temp.operator_action('assign', g), 'profile assignment succeeds');
    PERFORM pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM lab.task_outbox WHERE task_id = g), 'assignment does not bypass approval');
    PERFORM pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM pg_temp.claim(g, current_setting('lab.test_worker'), 30)), 'claim blocked before approval');
    PERFORM pg_temp.assert_true(pg_temp.operator_action('approve', g), 'initial approval succeeds');
    PERFORM pg_temp.assert_true(EXISTS (SELECT 1 FROM lab.task_events WHERE task_id = g AND event_type = 'approved'
        AND actor = current_setting('lab.test_operator')::name), 'approval records actor');
    PERFORM pg_temp.assert_true(
        (SELECT event_id FROM lab.task_events WHERE task_id = g AND event_type = 'approved')
        < (SELECT event_id FROM lab.task_events WHERE task_id = g AND event_type = 'queued'),
        'approval is audited before queueing');
    SELECT fence INTO v_fence FROM pg_temp.claim(g, current_setting('lab.test_worker'), 30);
    v_result := jsonb_build_object('schema_version', '1.0', 'task_id', upper(g::text), 'worker_id', current_setting('lab.test_worker'),
        'completed_at', '2026-01-01T00:00:00Z', 'status', 'succeeded');
    PERFORM pg_temp.assert_true(pg_temp.complete(g, current_setting('lab.test_worker'), v_fence, v_result), 'uppercase UUID result');

    PERFORM lab.intake('test-bot', 8, pg_temp.task(h), 1);
    PERFORM pg_temp.operator_action('assign', h);
    SELECT fence INTO v_fence FROM pg_temp.claim(h, current_setting('lab.test_worker'), 30);
    v_result := jsonb_build_object('schema_version', '1.0', 'task_id', h::text, 'worker_id', current_setting('lab.test_worker'),
        'completed_at', '2026-01-01T00:00:00Z', 'status', 'failed');
    PERFORM pg_temp.assert_true(pg_temp.complete(h, current_setting('lab.test_worker'), v_fence, v_result), 'failure recorded');
    PERFORM pg_temp.assert_true(NOT lab.requeue_task(h, 0), 'failure budget enforced');

    UPDATE lab.task_outbox SET status = 'sent' WHERE status = 'pending';
    PERFORM lab.intake('test-bot', 4, pg_temp.task(d), 3);
    PERFORM pg_temp.operator_action('assign', d);
    SELECT outbox_id, claim_token, assigned_worker_profile INTO v_outbox, v_token, v_profile FROM lab.claim_outbox(30);
    PERFORM pg_temp.assert_true(v_outbox IS NOT NULL AND v_token = 1 AND v_profile = 'light',
        'outbox claim exposes internal routing profile');
    PERFORM pg_temp.assert_true(NOT lab.finish_outbox(v_outbox, v_token + 1, 'sent'), 'invalid dispatcher token');
    PERFORM pg_temp.assert_true(lab.finish_outbox(v_outbox, v_token, 'transient'), 'transient failure recorded');
    SELECT extract(epoch FROM (next_attempt_at - updated_at)) INTO v_delay FROM lab.task_outbox WHERE outbox_id = v_outbox;
    PERFORM pg_temp.assert_true(v_delay >= 15 AND v_delay <= 30, 'equal jitter bounds');
    UPDATE lab.task_outbox SET next_attempt_at = clock_timestamp() - interval '1 second' WHERE outbox_id = v_outbox;
    SELECT claim_token INTO v_token FROM lab.claim_outbox(30);
    PERFORM pg_temp.assert_true(lab.finish_outbox(v_outbox, v_token, 'permanent'), 'permanent failure recorded');
    PERFORM pg_temp.assert_true((SELECT status = 'queued' FROM lab.tasks WHERE task_id = d), 'dispatch failure does not fail task');
    PERFORM pg_temp.assert_true(pg_temp.failed_outbox_count() = 1, 'failed dispatch observable');
    PERFORM pg_temp.assert_true(pg_temp.redrive(v_outbox), 'redrive succeeds');
    PERFORM pg_temp.assert_true((SELECT attempts = 0 AND lifetime_attempts = 2 AND delivery_cycle = 2
        FROM lab.task_outbox WHERE outbox_id = v_outbox), 'redrive preserves lifetime attempts');
    FOR i IN 1..5 LOOP
        IF i > 1 THEN
            PERFORM lab.claim_outbox(30);
            PERFORM pg_temp.assert_true((SELECT status = 'pending' AND failure_code = 'claim_expired'
                AND next_attempt_at > updated_at FROM lab.task_outbox WHERE outbox_id = v_outbox),
                'expired claim schedules backoff');
            UPDATE lab.task_outbox SET next_attempt_at = clock_timestamp() - interval '1 second' WHERE outbox_id = v_outbox;
        END IF;
        SELECT claim_token INTO v_token FROM lab.claim_outbox(30);
        PERFORM pg_temp.assert_true(v_token IS NOT NULL, 'claim before expiry');
        UPDATE lab.task_outbox SET claim_expires_at = clock_timestamp() - interval '1 second' WHERE outbox_id = v_outbox;
        PERFORM pg_temp.assert_true(NOT lab.finish_outbox(v_outbox, v_token, 'sent'), 'expired dispatcher cannot acknowledge');
    END LOOP;
    PERFORM lab.claim_outbox(30);
    PERFORM pg_temp.assert_true((SELECT status = 'failed' AND failure_code = 'claim_expired'
        FROM lab.task_outbox WHERE outbox_id = v_outbox), 'expired final claim fails visibly');

    EXECUTE format('CREATE ROLE %I NOLOGIN', v_role);
    EXECUTE format('GRANT USAGE ON SCHEMA lab TO %I', v_role);
    EXECUTE format('GRANT EXECUTE ON FUNCTION lab.claim_task(uuid, text, integer) TO %I', v_role);
    PERFORM pg_temp.assert_true(NOT has_table_privilege(v_role, 'lab.tasks', 'UPDATE'), 'runtime cannot update tasks');
    PERFORM pg_temp.assert_true(NOT has_function_privilege(v_role, 'lab.queue_task(uuid,integer,boolean)', 'EXECUTE'),
        'internal queue function is not public');
    PERFORM pg_temp.assert_true(has_function_privilege(v_role, 'lab.claim_task(uuid,text,integer)', 'EXECUTE'),
        'narrowly granted function is executable');
END;
$$;
ROLLBACK;
