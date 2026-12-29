\set ON_ERROR_STOP on

-- Run only as the trusted PostgreSQL administrator in aibuilder_lab.
-- This prepares a disabled coding principal and its approval-required intake
-- policy. It deliberately does not activate the principal or open the gate.
BEGIN;

DO $$
BEGIN
    IF (SELECT is_open FROM lab.runtime_control WHERE singleton) THEN
        RAISE EXCEPTION 'runtime must already be quarantined';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lab_worker' AND NOT rolcanlogin) THEN
        RAISE EXCEPTION 'expected least-privilege lab_worker group role is unavailable';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN (
        'lab_worker_coding', 'lab_principal_744ba08ad17b443f9be2e454b2ac7a62')) THEN
        RAISE EXCEPTION 'coding worker role name already exists; inspect it before proceeding';
    END IF;
    IF EXISTS (SELECT 1 FROM lab.principals
        WHERE principal_id = '744ba08a-d17b-443f-9be2-e454b2ac7a62'
           OR login_name = 'lab_worker_coding') THEN
        RAISE EXCEPTION 'coding worker principal already exists; inspect it before proceeding';
    END IF;
    IF EXISTS (SELECT 1 FROM lab.intake_policies
        WHERE bot_ref = 'telegram-primary' AND task_type = 'coding') THEN
        RAISE EXCEPTION 'coding intake policy already exists; inspect it before proceeding';
    END IF;
    IF EXISTS (SELECT 1 FROM lab.tasks
        WHERE source_ref = 'telegram-primary' AND envelope->>'task_type' = 'coding'
          AND status IN ('accepted', 'queued')) THEN
        RAISE EXCEPTION 'accepted coding tasks exist; inspect them before changing policy';
    END IF;
END;
$$;

CREATE ROLE lab_worker_coding LOGIN INHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE
    NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 1;
\password lab_worker_coding
CREATE ROLE lab_principal_744ba08ad17b443f9be2e454b2ac7a62 NOLOGIN;
GRANT lab_worker TO lab_worker_coding;
GRANT lab_principal_744ba08ad17b443f9be2e454b2ac7a62 TO lab_worker_coding;

INSERT INTO lab.principals (
    principal_id, login_name, runtime_profiles, worker_profile,
    intake_source, enabled, bound_login_oid
) VALUES (
    '744ba08a-d17b-443f-9be2-e454b2ac7a62', 'lab_worker_coding',
    ARRAY['worker'], 'coding', NULL, false, NULL
);

SELECT lab.set_intake_policy(
    'telegram-primary', 'coding', true, true,
    '{
      "repo:read": true,
      "repo:branch-write": true,
      "repo:pull-request": false,
      "artifact:read": false,
      "artifact:write": false,
      "web:research": false,
      "model:inference": true
    }'::jsonb
);

SELECT lab.assert_runtime_logins(ARRAY[
    'lab_intake', 'lab_worker', 'lab_dispatcher',
    'lab_recovery', 'lab_operator', 'lab_result_reader'
]::name[]);

COMMIT;

-- Required postconditions: gate remains closed; the new principal is disabled
-- and unbound. Principal activation and a controlled runtime test are separate
-- human-approved operations.
SELECT is_open FROM lab.runtime_control WHERE singleton;
SELECT login_name, runtime_profiles, worker_profile, enabled,
       bound_login_oid IS NOT NULL AS login_bound
FROM lab.principals WHERE login_name = 'lab_worker_coding';
SELECT bot_ref, task_type, version, enabled, base_requires_approval, permission_rules
FROM lab.intake_policies WHERE bot_ref = 'telegram-primary' AND task_type = 'coding';
