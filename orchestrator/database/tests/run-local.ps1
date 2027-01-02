param(
    [string]$Container = "deployment-postgres-1"
)

$ErrorActionPreference = "Stop"
$database = "lab_persistence_test_" + [guid]::NewGuid().ToString("N")
$created = $false
$owner = "lab_test_owner_" + [guid]::NewGuid().ToString("N")
$ownerCreated = $false
$ownerParent = "lab_test_owner_parent_" + [guid]::NewGuid().ToString("N")
$ownerParentCreated = $false
$rolesCreated = $false
$createdRoles = @()
$jobs = @()

function Invoke-LocalSql([string]$Database, [string]$Sql) {
    $result = $Sql | docker exec -i $Container sh -c "exec psql -U `$POSTGRES_USER -d $Database -X -q -A -t -v ON_ERROR_STOP=1"
    if ($LASTEXITCODE -ne 0) { throw "Local PostgreSQL command failed." }
    return $result
}

function Start-LocalSql([string]$Sql) {
    Start-Job -ArgumentList $Container, $database, $Sql -ScriptBlock {
        param($ContainerName, $DatabaseName, $Query)
        $result = $Query | docker exec -i $ContainerName sh -c "exec psql -U `$POSTGRES_USER -d $DatabaseName -X -q -A -t -v ON_ERROR_STOP=1"
        if ($LASTEXITCODE -ne 0) { throw "Concurrent PostgreSQL command failed." }
        $result
    }
}

function Convert-TestIntakes([string]$Sql) {
    $helper = @'
CREATE FUNCTION pg_temp.test_intake(p_source text, p_update bigint, p_envelope jsonb, p_max integer DEFAULT 3)
RETURNS TABLE (task_id uuid, created boolean) LANGUAGE plpgsql AS $$
DECLARE v_login name;
BEGIN
    SELECT p.login_name INTO STRICT v_login FROM lab.principals p
        WHERE p.intake_source = p_source AND p.enabled;
    EXECUTE format('SET SESSION AUTHORIZATION %I', v_login);
    RETURN QUERY SELECT i.task_id, i.created FROM lab.intake(p_source, p_update, p_envelope, p_max) i;
    RESET SESSION AUTHORIZATION;
EXCEPTION WHEN OTHERS THEN
    RESET SESSION AUTHORIZATION;
    RAISE;
END;
$$;
'@
    return $helper + "`n" + $Sql.Replace("lab.intake(", "pg_temp.test_intake(")
}

function Convert-TestRuntime([string]$Sql) {
    $helper = @"
CREATE FUNCTION pg_temp.test_claim_outbox(p_lease integer)
RETURNS TABLE (outbox_id bigint, task_id uuid, schema_version text, claim_token bigint, assigned_worker_profile text)
LANGUAGE plpgsql AS `$`$
BEGIN
    SET SESSION AUTHORIZATION $dispatcher;
    RETURN QUERY SELECT * FROM lab.claim_outbox(p_lease);
    RESET SESSION AUTHORIZATION;
EXCEPTION WHEN OTHERS THEN RESET SESSION AUTHORIZATION; RAISE;
END;
`$`$;
CREATE FUNCTION pg_temp.test_finish_outbox(p_id bigint, p_token bigint, p_outcome text)
RETURNS boolean LANGUAGE plpgsql AS `$`$
DECLARE v_result boolean;
BEGIN
    SET SESSION AUTHORIZATION $dispatcher;
    v_result := lab.finish_outbox(p_id, p_token, p_outcome);
    RESET SESSION AUTHORIZATION;
    RETURN v_result;
EXCEPTION WHEN OTHERS THEN RESET SESSION AUTHORIZATION; RAISE;
END;
`$`$;
CREATE FUNCTION pg_temp.test_recover_expired_task(p_task uuid)
RETURNS boolean LANGUAGE plpgsql AS `$`$
DECLARE v_result boolean;
BEGIN
    SET SESSION AUTHORIZATION $recovery;
    v_result := lab.recover_expired_task(p_task);
    RESET SESSION AUTHORIZATION;
    RETURN v_result;
EXCEPTION WHEN OTHERS THEN RESET SESSION AUTHORIZATION; RAISE;
END;
`$`$;
CREATE FUNCTION pg_temp.test_requeue_task(p_task uuid, p_delay integer DEFAULT 0)
RETURNS boolean LANGUAGE plpgsql AS `$`$
DECLARE v_result boolean;
BEGIN
    SET SESSION AUTHORIZATION $recovery;
    v_result := lab.requeue_task(p_task, p_delay);
    RESET SESSION AUTHORIZATION;
    RETURN v_result;
EXCEPTION WHEN OTHERS THEN RESET SESSION AUTHORIZATION; RAISE;
END;
`$`$;
CREATE FUNCTION pg_temp.test_expired_tasks(p_limit integer)
RETURNS TABLE (task_id uuid) LANGUAGE plpgsql AS `$`$
BEGIN
    SET SESSION AUTHORIZATION $recovery;
    RETURN QUERY SELECT * FROM lab.expired_tasks(p_limit);
    RESET SESSION AUTHORIZATION;
EXCEPTION WHEN OTHERS THEN RESET SESSION AUTHORIZATION; RAISE;
END;
`$`$;
"@
    foreach ($name in @("claim_outbox", "finish_outbox", "recover_expired_task", "requeue_task", "expired_tasks")) {
        $Sql = $Sql.Replace("lab.$name(", "pg_temp.test_$name(")
    }
    return $helper + "`n" + $Sql
}

function Wait-LocalCondition([string]$Sql) {
    for ($i = 0; $i -lt 80; $i++) {
        if ((Invoke-LocalSql $database $Sql) -eq "t") { return }
        Start-Sleep -Milliseconds 100
    }
    throw "Concurrent database test did not reach its synchronization barrier."
}

function Assert-RollbackBlocked([string]$Sql) {
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $output = $Sql | docker exec -i $Container sh -c "exec psql -U `$POSTGRES_USER -d $database -X -q -A -t -v ON_ERROR_STOP=1" 2>&1
        $code = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $previous }
    if ($code -eq 0 -or ($output -join "`n") -notmatch 'other objects depend on it|unexpected attached object') {
        throw "Rollback did not fail for the expected dependency."
    }
    $intact = Invoke-LocalSql $database "SELECT to_regclass('lab.tasks') IS NOT NULL AND to_regprocedure('lab.claim_task(uuid,text,integer)') IS NOT NULL;"
    if ($intact -ne "t") { throw "Blocked rollback did not preserve the migration atomically." }
}

function Assert-MigrationOwnerBlocked([string]$Sql) {
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $output = ("SET ROLE $owner;`n" + $Sql) | docker exec -i $Container sh -c "exec psql -U `$POSTGRES_USER -d $database -X -q -A -t -v ON_ERROR_STOP=1" 2>&1
        $code = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $previous }
    if ($code -eq 0 -or ($output -join "`n") -notmatch 'migration owner must be an unprivileged dedicated role') {
        throw "Privileged migration owner was not rejected."
    }
    if ((Invoke-LocalSql $database "SELECT to_regnamespace('lab') IS NULL;") -ne "t") {
        throw "Rejected migration created the Lab schema."
    }
}

try {
    $running = docker inspect --format '{{.State.Running}}' $Container
    if ($LASTEXITCODE -ne 0 -or $running -ne "true") { throw "The specified local PostgreSQL container is not running." }
    Invoke-LocalSql "postgres" "CREATE DATABASE $database;" | Out-Null
    $created = $true
    Invoke-LocalSql "postgres" "CREATE ROLE $owner NOLOGIN;" | Out-Null
    $ownerCreated = $true
    Invoke-LocalSql $database "GRANT CREATE ON DATABASE $database TO $owner; ALTER DEFAULT PRIVILEGES FOR ROLE $owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;" | Out-Null
    $root = Split-Path -Parent $PSScriptRoot
    $migration = Get-Content -Raw (Join-Path $root "migrations\001_task_persistence.sql")
    Invoke-LocalSql "postgres" "CREATE ROLE $ownerParent NOLOGIN; GRANT $ownerParent TO $owner;" | Out-Null
    $ownerParentCreated = $true
    Invoke-LocalSql "postgres" "ALTER ROLE $owner REPLICATION;" | Out-Null
    Assert-MigrationOwnerBlocked $migration
    Invoke-LocalSql "postgres" "ALTER ROLE $owner NOREPLICATION CREATEDB;" | Out-Null
    Assert-MigrationOwnerBlocked $migration
    Invoke-LocalSql "postgres" "ALTER ROLE $owner NOCREATEDB; ALTER ROLE $ownerParent REPLICATION;" | Out-Null
    Assert-MigrationOwnerBlocked $migration
    Invoke-LocalSql "postgres" "ALTER ROLE $ownerParent NOREPLICATION CREATEDB;" | Out-Null
    Assert-MigrationOwnerBlocked $migration
    Invoke-LocalSql "postgres" "ALTER ROLE $ownerParent NOCREATEDB; REVOKE $ownerParent FROM $owner;" | Out-Null
    Invoke-LocalSql $database ("SET ROLE $owner;`n" + $migration) | Out-Null
    $rules = "'{`"repo:read`":false,`"repo:branch-write`":false,`"repo:pull-request`":false," +
        "`"artifact:read`":false,`"artifact:write`":false,`"web:research`":false,`"model:inference`":false}'::jsonb"
    foreach ($source in @("test-bot", "role-test", "race-bot")) {
        Invoke-LocalSql $database "SELECT lab.set_intake_policy('$source', 'validation', true, false, $rules);" | Out-Null
    }
    $rolePrefix = "labt_" + [guid]::NewGuid().ToString("N").Substring(0, 12)
    $roles = @{}
    foreach ($name in @("intake", "worker", "dispatcher", "recovery", "operator", "result_reader")) {
        $roles[$name] = $rolePrefix + "_" + $name
    }
    $workerA = $rolePrefix + "_worker_a"
    $workerB = $rolePrefix + "_worker_b"
    $workerC = $rolePrefix + "_worker_c"
    $operator = $rolePrefix + "_operator_login"
    $dispatcher = $rolePrefix + "_dispatcher_login"
    $recovery = $rolePrefix + "_recovery_login"
    $extra = $rolePrefix + "_extra"
    $principalA = [guid]::NewGuid().ToString()
    $principalB = [guid]::NewGuid().ToString()
    $principalC = [guid]::NewGuid().ToString()
    $principalOperator = [guid]::NewGuid().ToString()
    $principalDispatcher = [guid]::NewGuid().ToString()
    $principalRecovery = [guid]::NewGuid().ToString()
    $markers = @($principalA, $principalB, $principalC, $principalOperator, $principalDispatcher, $principalRecovery) |
        ForEach-Object { "lab_principal_" + $_.Replace("-", "") }
    $intakeSources = @("test-bot", "role-test", "race-bot", "protected-bot", "unconfigured-bot", "policy-race")
    $intakePrincipals = @()
    foreach ($source in $intakeSources) {
        $id = [guid]::NewGuid().ToString()
        $intakePrincipals += @{
            Source = $source
            Id = $id
            Login = $rolePrefix + "_intake_" + $intakePrincipals.Count
            Marker = "lab_principal_" + $id.Replace("-", "")
        }
    }
    $createdRoles = @($roles.Values) + @($workerA, $workerB, $workerC, $operator, $dispatcher, $recovery, $extra) + $markers
    foreach ($principal in $intakePrincipals) { $createdRoles += @($principal.Login, $principal.Marker) }
    $grants = Get-Content -Raw (Join-Path $root "grants.sql")
    $grants = $grants -replace '(?m)^BEGIN;\s*$', '' -replace '(?m)^COMMIT;\s*$', ''
    foreach ($name in $roles.Keys) { $grants = $grants -replace "\blab_$name\b", $roles[$name] }
    $setup = "BEGIN;`n"
    foreach ($role in @($roles.Values) + @($extra) + $markers) { $setup += "CREATE ROLE $role NOLOGIN;`n" }
    foreach ($role in @($workerA, $workerB, $workerC, $operator, $dispatcher, $recovery)) { $setup += "CREATE ROLE $role LOGIN;`n" }
    foreach ($principal in $intakePrincipals) {
        $setup += "CREATE ROLE $($principal.Marker) NOLOGIN; CREATE ROLE $($principal.Login) LOGIN;`n"
    }
    $setup += "SET LOCAL ROLE $owner;`n" + $grants + "`nRESET ROLE;`n"
    $setup += @"
GRANT $($roles.worker), $($roles.result_reader), $($markers[0]) TO $workerA;
GRANT $($roles.worker), $($roles.result_reader), $($markers[1]) TO $workerB;
GRANT $($roles.worker), $($markers[2]) TO $workerC;
GRANT $($roles.operator), $($markers[3]) TO $operator;
GRANT $($roles.dispatcher), $($markers[4]) TO $dispatcher;
GRANT $($roles.recovery), $($markers[5]) TO $recovery;
INSERT INTO lab.principals (principal_id, login_name, runtime_profiles, worker_profile) VALUES
    ('$principalA', '$workerA', ARRAY['worker','result_reader'], 'light'),
    ('$principalB', '$workerB', ARRAY['worker','result_reader'], 'light'),
    ('$principalC', '$workerC', ARRAY['worker'], 'coding'),
    ('$principalOperator', '$operator', ARRAY['operator'], NULL),
    ('$principalDispatcher', '$dispatcher', ARRAY['dispatcher'], NULL),
    ('$principalRecovery', '$recovery', ARRAY['recovery'], NULL);
SELECT lab.activate_principal('$principalA'), lab.activate_principal('$principalB'),
    lab.activate_principal('$principalC'), lab.activate_principal('$principalOperator'),
    lab.activate_principal('$principalDispatcher'), lab.activate_principal('$principalRecovery');
"@
    foreach ($principal in $intakePrincipals) {
        $setup += "GRANT $($roles.intake), $($principal.Marker) TO $($principal.Login);`n"
        $setup += "INSERT INTO lab.principals (principal_id, login_name, runtime_profiles, intake_source) VALUES ('$($principal.Id)', '$($principal.Login)', ARRAY['intake'], '$($principal.Source)');`n"
        $setup += "SELECT lab.activate_principal('$($principal.Id)');`n"
    }
    $setup += @"
SELECT lab.assert_runtime_logins(ARRAY['$($roles.intake)', '$($roles.worker)', '$($roles.dispatcher)',
    '$($roles.recovery)', '$($roles.operator)', '$($roles.result_reader)']::name[]);
SELECT lab.open_runtime(
    (SELECT coalesce(jsonb_agg(jsonb_build_object('principal_id', p.principal_id, 'login_name', p.login_name,
        'runtime_profiles', p.runtime_profiles, 'worker_profile', p.worker_profile,
        'intake_source', p.intake_source, 'enabled', p.enabled) ORDER BY p.principal_id), '[]'::jsonb) FROM lab.principals p),
    (SELECT coalesce(jsonb_agg(jsonb_build_object('bot_ref', p.bot_ref, 'task_type', p.task_type, 'version', p.version,
        'enabled', p.enabled, 'base_requires_approval', p.base_requires_approval,
        'permission_rules', p.permission_rules) ORDER BY p.bot_ref, p.task_type), '[]'::jsonb) FROM lab.intake_policies p),
    ARRAY['$($roles.intake)', '$($roles.worker)', '$($roles.dispatcher)', '$($roles.recovery)',
        '$($roles.operator)', '$($roles.result_reader)']::name[]);
COMMIT;
"@
    Invoke-LocalSql $database $setup | Out-Null
    $rolesCreated = $true
    $functional = "SET lab.test_worker = '$workerA'; SET lab.test_operator = '$operator';`n" +
        (Get-Content -Raw (Join-Path $PSScriptRoot "persistence.sql"))
    Invoke-LocalSql $database (Convert-TestRuntime (Convert-TestIntakes $functional)) | Out-Null

    $roleSql = "BEGIN;`n"
    $roleSql += @"

SELECT lab.assert_runtime_privileges('$workerA', ARRAY['worker', 'result_reader']);
ALTER ROLE $workerA REPLICATION;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$workerA', ARRAY['worker', 'result_reader']);
        RAISE EXCEPTION 'runtime login with replication was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime role has privileged membership or schema ownership' THEN RAISE; END IF;
    END;
END;
`$`$;
ALTER ROLE $workerA NOREPLICATION CREATEDB;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$workerA', ARRAY['worker', 'result_reader']);
        RAISE EXCEPTION 'runtime login with createdb was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime role has privileged membership or schema ownership' THEN RAISE; END IF;
    END;
END;
`$`$;
ALTER ROLE $workerA NOCREATEDB;
GRANT $extra TO $($roles.worker);
ALTER ROLE $($roles.worker) NOINHERIT;
ALTER ROLE $extra REPLICATION;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$workerA', ARRAY['worker', 'result_reader']);
        RAISE EXCEPTION 'assumable replication role was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime role has privileged membership or schema ownership' THEN RAISE; END IF;
    END;
END;
`$`$;
ALTER ROLE $extra NOREPLICATION CREATEDB;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$workerA', ARRAY['worker', 'result_reader']);
        RAISE EXCEPTION 'assumable createdb role was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime role has privileged membership or schema ownership' THEN RAISE; END IF;
    END;
END;
`$`$;
ALTER ROLE $extra NOCREATEDB;
ALTER ROLE $($roles.worker) INHERIT;
REVOKE $extra FROM $($roles.worker);
GRANT $($roles.operator) TO $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$workerA', ARRAY['worker', 'operator', 'result_reader']);
        RAISE EXCEPTION 'worker approval membership was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%worker and approval privileges%' THEN RAISE; END IF;
    END;
    BEGIN
        PERFORM lab.assert_runtime_logins(ARRAY['$($roles.intake)', '$($roles.worker)', '$($roles.dispatcher)',
            '$($roles.recovery)', '$($roles.operator)', '$($roles.result_reader)']::name[]);
        RAISE EXCEPTION 'conflicting actual login was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%worker and approval privileges%' THEN RAISE; END IF;
    END;
END;
`$`$;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_task('00000000-0000-4000-8000-000000000199', session_user::text, 30);
        RAISE EXCEPTION 'conflicted worker was allowed to claim';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%worker and approval privileges%' THEN RAISE; END IF;
    END;
    BEGIN
        PERFORM lab.approve_task('00000000-0000-4000-8000-000000000199');
        RAISE EXCEPTION 'conflicted worker was allowed to approve';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
REVOKE $($roles.operator) FROM $workerA;
GRANT $($markers[1]) TO $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.validate_principal('$principalA');
        RAISE EXCEPTION 'ambiguous principal was accepted';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM lab.validate_principal('$principalB');
        RAISE EXCEPTION 'shared marker was accepted';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
REVOKE $($markers[1]) FROM $workerA;
GRANT $extra TO $($markers[0]);
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.validate_principal('$principalA');
        RAISE EXCEPTION 'marker with inherited role was accepted';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
REVOKE $extra FROM $($markers[0]);
GRANT USAGE ON SCHEMA lab TO $($markers[0]);
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.validate_principal('$principalA');
        RAISE EXCEPTION 'marker with an explicit privilege was accepted';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
REVOKE USAGE ON SCHEMA lab FROM $($markers[0]);
CREATE TABLE lab.test_marker_policy (id integer);
CREATE POLICY test_marker_policy ON lab.test_marker_policy TO $($markers[0]) USING (true);
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.validate_principal('$principalA');
        RAISE EXCEPTION 'marker referenced by a policy was accepted';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
DROP TABLE lab.test_marker_policy;
DO `$`$
BEGIN
    IF has_table_privilege('$($roles.worker)', 'lab.tasks', 'UPDATE')
       OR has_function_privilege('$($roles.worker)', 'lab.queue_task(uuid,integer,boolean)', 'EXECUTE')
       OR has_function_privilege('$($roles.recovery)', 'lab.approve_task(uuid)', 'EXECUTE')
       OR NOT has_function_privilege('$($roles.worker)', 'lab.claim_task(uuid,text,integer)', 'EXECUTE')
       OR NOT has_function_privilege('$($roles.operator)', 'lab.approve_task(uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'runtime grants do not match the permission boundary';
    END IF;
END;
`$`$;
GRANT UPDATE ON lab.tasks TO $extra;
GRANT $extra TO $($roles.worker);
ALTER ROLE $($roles.worker) NOINHERIT;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$($roles.worker)', ARRAY['worker']);
        RAISE EXCEPTION 'inherited privileges were accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%direct table privileges%' THEN RAISE; END IF;
    END;
END;
`$`$;
REVOKE $extra FROM $($roles.worker);
ALTER DEFAULT PRIVILEGES FOR ROLE $owner GRANT SELECT ON TABLES TO $($roles.worker);
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$($roles.worker)', ARRAY['worker']);
        RAISE EXCEPTION 'unsafe defaults were accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%unsafe default privileges%' THEN RAISE; END IF;
    END;
END;
`$`$;
ALTER DEFAULT PRIVILEGES FOR ROLE $owner REVOKE SELECT ON TABLES FROM $($roles.worker);
ALTER DEFAULT PRIVILEGES FOR ROLE $owner GRANT EXECUTE ON FUNCTIONS TO PUBLIC;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$($roles.worker)', ARRAY['worker']);
        RAISE EXCEPTION 'default PUBLIC execution was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%unsafe default privileges%' THEN RAISE; END IF;
    END;
END;
`$`$;
ALTER DEFAULT PRIVILEGES FOR ROLE $owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
CREATE FUNCTION lab.claim_task(uuid) RETURNS boolean LANGUAGE sql AS 'SELECT false';
REVOKE ALL ON FUNCTION lab.claim_task(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION lab.claim_task(uuid) TO $($roles.worker);
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$($roles.worker)', ARRAY['worker']);
        RAISE EXCEPTION 'unexpected function overload was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%unexpected function privileges%' THEN RAISE; END IF;
    END;
END;
`$`$;
DROP FUNCTION lab.claim_task(uuid);
GRANT $owner TO $($roles.worker);
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_privileges('$($roles.worker)', ARRAY['worker']);
        RAISE EXCEPTION 'owner membership was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%schema ownership%' THEN RAISE; END IF;
    END;
END;
`$`$;
REVOKE $owner FROM $($roles.worker);
SELECT * FROM lab.intake('role-test', 1, jsonb_build_object('schema_version','1.0',
    'task_id','00000000-0000-4000-8000-000000000198','created_at','2026-01-01T00:00:00Z',
    'requested_by','requester-a','task_type','validation','objective','validate',
    'execution_mode','autonomous','timeout_seconds',60,'permissions','[]'::jsonb), 3);
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('00000000-0000-4000-8000-000000000198', 'light');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerC;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000198', session_user::text, 30)) THEN
        RAISE EXCEPTION 'worker claimed a different profile';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000198', session_user::text, 30))
       OR has_function_privilege(session_user, 'lab.approve_task(uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'worker claim or approval boundary failed';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerB;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_task('00000000-0000-4000-8000-000000000196', '$workerA', 30);
        RAISE EXCEPTION 'forged worker claim was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'invalid claim arguments' THEN RAISE; END IF;
    END;
    IF lab.renew_lease('00000000-0000-4000-8000-000000000198', '$workerA', 1, 30)
       OR lab.renew_lease('00000000-0000-4000-8000-000000000198', session_user::text, 1, 30)
       OR lab.complete_task('00000000-0000-4000-8000-000000000198', '$workerA', 1,
           jsonb_build_object('schema_version','1.0','task_id','00000000-0000-4000-8000-000000000198',
               'worker_id',session_user::text,'completed_at','2026-01-01T00:00:00Z','status','succeeded')) THEN
        RAISE EXCEPTION 'different worker impersonated a lease';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF NOT lab.complete_task('00000000-0000-4000-8000-000000000198', session_user::text, 1,
        jsonb_build_object('schema_version','1.0','task_id','00000000-0000-4000-8000-000000000198',
            'worker_id',session_user::text,'completed_at','2026-01-01T00:00:00Z','status','succeeded')) THEN
        RAISE EXCEPTION 'lease owner could not complete';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $operator;
SELECT lab.authorize_result_reader('00000000-0000-4000-8000-000000000198', '$principalA');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF (SELECT count(*) FROM lab.get_task_result('00000000-0000-4000-8000-000000000198', 1)) <> 1 THEN
        RAISE EXCEPTION 'authorized reader cannot retrieve result';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerB;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.get_task_result('00000000-0000-4000-8000-000000000198', 1)) THEN
        RAISE EXCEPTION 'unauthorized reader accessed result';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT * FROM lab.intake('role-test', 2, jsonb_build_object('schema_version','1.0',
    'task_id','00000000-0000-4000-8000-000000000197','created_at','2026-01-01T00:00:00Z',
    'requested_by','requester-b','task_type','validation','objective','validate',
    'execution_mode','autonomous','timeout_seconds',60,'permissions','[]'::jsonb), 3);
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('00000000-0000-4000-8000-000000000197', 'light');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerB;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000197', session_user::text, 30))
       OR NOT lab.complete_task('00000000-0000-4000-8000-000000000197', session_user::text, 1,
           jsonb_build_object('schema_version','1.0','task_id','00000000-0000-4000-8000-000000000197',
               'worker_id',session_user::text,'completed_at','2026-01-01T00:00:00Z','status','succeeded')) THEN
        RAISE EXCEPTION 'second requester result was not created';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.get_task_result('00000000-0000-4000-8000-000000000197', 1)) THEN
        RAISE EXCEPTION 'reader accessed another requesters task result';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $operator;
SELECT lab.revoke_result_reader('00000000-0000-4000-8000-000000000198', '$principalA');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.get_task_result('00000000-0000-4000-8000-000000000198', 1)) THEN
        RAISE EXCEPTION 'revoked reader accessed result';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT * FROM lab.intake('role-test', 3, jsonb_build_object('schema_version','1.0',
    'task_id','00000000-0000-4000-8000-000000000196','created_at','2026-01-01T00:00:00Z',
    'requested_by','requester-c','task_type','validation','objective','validate',
    'execution_mode','autonomous','timeout_seconds',60,'permissions','[]'::jsonb,
    'approval',jsonb_build_object('required_before_execution', true)), 3);
SET SESSION AUTHORIZATION $operator;
SELECT lab.approve_task('00000000-0000-4000-8000-000000000196');
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '00000000-0000-4000-8000-000000000196'
            AND status = 'accepted' AND approved_at IS NOT NULL AND worker_profile IS NULL)
       OR EXISTS (SELECT 1 FROM lab.task_outbox WHERE task_id = '00000000-0000-4000-8000-000000000196') THEN
        RAISE EXCEPTION 'approval without profile created a dispatch';
    END IF;
END;
`$`$;
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('00000000-0000-4000-8000-000000000196', 'light');
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '00000000-0000-4000-8000-000000000196'
            AND status = 'queued' AND requested_worker_profile IS NULL AND worker_profile = 'light')
       OR (SELECT count(*) FROM lab.task_outbox WHERE task_id = '00000000-0000-4000-8000-000000000196') <> 1
       OR (SELECT count(*) FROM lab.task_events WHERE task_id = '00000000-0000-4000-8000-000000000196'
            AND event_type IN ('profile_assigned', 'approved') AND actor_principal = '$principalOperator') <> 2 THEN
        RAISE EXCEPTION 'assignment and approval were not independently audited and queued';
    END IF;
END;
`$`$;

SELECT * FROM lab.intake('role-test', 4, jsonb_build_object('schema_version','1.0',
    'task_id','00000000-0000-4000-8000-000000000195','created_at','2026-01-01T00:00:00Z',
    'requested_by','requester-d','task_type','validation','objective','validate',
    'execution_mode','autonomous','timeout_seconds',60,'permissions','[]'::jsonb,
    'worker_profile','coding'), 3);
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '00000000-0000-4000-8000-000000000195'
            AND status = 'accepted' AND requested_worker_profile = 'coding' AND worker_profile IS NULL)
       OR EXISTS (SELECT 1 FROM lab.task_outbox WHERE task_id = '00000000-0000-4000-8000-000000000195') THEN
        RAISE EXCEPTION 'requested profile was treated as authorized';
    END IF;
END;
`$`$;
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('00000000-0000-4000-8000-000000000195', 'light');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000195', session_user::text, 30)
        WHERE fence = 1 AND assigned_worker_profile = 'light' AND envelope->>'worker_profile' = 'coding') THEN
        RAISE EXCEPTION 'authorized profile was not returned separately from the request';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
UPDATE lab.principals SET enabled = false WHERE principal_id = '$principalA';
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_task('00000000-0000-4000-8000-000000000196', session_user::text, 30);
        RAISE EXCEPTION 'revoked worker claimed';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM lab.renew_lease('00000000-0000-4000-8000-000000000195', session_user::text, 1, 30);
        RAISE EXCEPTION 'revoked worker renewed';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM lab.complete_task('00000000-0000-4000-8000-000000000195', session_user::text, 1,
            jsonb_build_object('schema_version','1.0','task_id','00000000-0000-4000-8000-000000000195',
                'worker_id',session_user::text,'completed_at','2026-01-01T00:00:00Z','status','succeeded'));
        RAISE EXCEPTION 'revoked worker completed';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
UPDATE lab.tasks SET lease_expires_at = clock_timestamp() - interval '1 second'
    WHERE task_id = '00000000-0000-4000-8000-000000000195';
SELECT lab.recover_expired_task('00000000-0000-4000-8000-000000000195');
SELECT lab.requeue_task('00000000-0000-4000-8000-000000000195', 0);
UPDATE lab.tasks SET next_eligible_at = clock_timestamp() - interval '1 second'
    WHERE task_id = '00000000-0000-4000-8000-000000000195';
SET SESSION AUTHORIZATION $workerB;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000195', session_user::text, 30)
        WHERE fence = 2) THEN RAISE EXCEPTION 'reassigned task did not advance fence'; END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT lab.activate_principal('$principalA');
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF lab.complete_task('00000000-0000-4000-8000-000000000195', session_user::text, 1,
        jsonb_build_object('schema_version','1.0','task_id','00000000-0000-4000-8000-000000000195',
            'worker_id',session_user::text,'completed_at','2026-01-01T00:00:00Z','status','succeeded')) THEN
        RAISE EXCEPTION 'old worker completed after reassignment';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;

SET SESSION AUTHORIZATION $operator;
SELECT lab.authorize_result_reader('00000000-0000-4000-8000-000000000198', '$principalA');
RESET SESSION AUTHORIZATION;
UPDATE lab.principals SET enabled = false, bound_login_oid = NULL
    WHERE principal_id IN ('$principalA', '$principalB', '$principalC', '$principalOperator');
REVOKE $($markers[0]) FROM $workerA;
REVOKE $($markers[1]) FROM $workerB;
REVOKE $($markers[2]) FROM $workerC;
REVOKE $($markers[3]) FROM $operator;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.get_task_result('00000000-0000-4000-8000-000000000198', 1);
        RAISE EXCEPTION 'quarantined principal retrieved a result';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
GRANT $($markers[0]) TO $workerA;
GRANT $($markers[1]) TO $workerB;
GRANT $($markers[2]) TO $workerC;
GRANT $($markers[3]) TO $operator;
SELECT lab.activate_principal('$principalA'), lab.activate_principal('$principalB'),
    lab.activate_principal('$principalC'), lab.activate_principal('$principalOperator');
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF (SELECT count(*) FROM lab.get_task_result('00000000-0000-4000-8000-000000000198', 1)) <> 1 THEN
        RAISE EXCEPTION 'revalidated principal lost its durable result grant';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;

DROP ROLE $workerA;
CREATE ROLE $workerA LOGIN;
GRANT $($roles.worker), $($roles.result_reader), $($markers[0]) TO $workerA;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.get_task_result('00000000-0000-4000-8000-000000000198', 1);
        RAISE EXCEPTION 'recreated reader inherited a result grant';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT lab.activate_principal('$principalA');
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF (SELECT count(*) FROM lab.get_task_result('00000000-0000-4000-8000-000000000198', 1)) <> 1 THEN
        RAISE EXCEPTION 'revalidated reader lost its durable result grant';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;

DROP ROLE $workerC;
CREATE ROLE $workerC LOGIN;
GRANT $($roles.worker) TO $workerC;
SET SESSION AUTHORIZATION $workerC;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_task('00000000-0000-4000-8000-000000000196', session_user::text, 30);
        RAISE EXCEPTION 'recreated login retained its identity';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
GRANT $($markers[2]) TO $workerC;
SET SESSION AUTHORIZATION $workerC;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_task('00000000-0000-4000-8000-000000000196', session_user::text, 30);
        RAISE EXCEPTION 'rebound login bypassed reactivation';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT lab.activate_principal('$principalC');
SELECT * FROM lab.intake('role-test', 5, jsonb_build_object('schema_version','1.0',
    'task_id','00000000-0000-4000-8000-000000000194','created_at','2026-01-01T00:00:00Z',
    'requested_by','requester-e','task_type','validation','objective','validate',
    'execution_mode','autonomous','timeout_seconds',60,'permissions','[]'::jsonb), 3);
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('00000000-0000-4000-8000-000000000194', 'coding');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerC;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000194', session_user::text, 30)
        WHERE fence = 1 AND assigned_worker_profile = 'coding') THEN
        RAISE EXCEPTION 'revalidated worker could not claim its profile';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
"@
    Invoke-LocalSql $database (Convert-TestRuntime (Convert-TestIntakes $roleSql)) | Out-Null

    $policySql = @"
BEGIN;
SELECT lab.set_intake_policy('protected-bot', 'validation', true, false,
    jsonb_set($rules, '{repo:branch-write}', 'true'::jsonb));
SELECT * FROM lab.intake('protected-bot', 1, jsonb_build_object('schema_version','1.0',
    'task_id','00000000-0000-4000-8000-000000000191','created_at','2026-01-01T00:00:00Z',
    'requested_by','requester','task_type','validation','objective','validate',
    'execution_mode','autonomous','timeout_seconds',60,
    'permissions','["repo:branch-write"]'::jsonb,
    'approval','{"required_before_execution":false}'::jsonb), 3);
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('00000000-0000-4000-8000-000000000191', 'light');
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '00000000-0000-4000-8000-000000000191'
            AND status = 'accepted' AND policy_version = 1 AND policy_requires_approval
            AND approval_required AND NOT requested_approval)
       OR EXISTS (SELECT 1 FROM lab.task_outbox WHERE task_id = '00000000-0000-4000-8000-000000000191') THEN
        RAISE EXCEPTION 'untrusted envelope bypassed server policy';
    END IF;
    IF has_function_privilege('$workerA', 'lab.set_intake_policy(text,text,boolean,boolean,jsonb)', 'EXECUTE')
       OR has_function_privilege('$operator', 'lab.set_intake_policy(text,text,boolean,boolean,jsonb)', 'EXECUTE')
       OR has_table_privilege('$workerA', 'lab.intake_policies', 'UPDATE') THEN
        RAISE EXCEPTION 'runtime principal can alter trusted policy';
    END IF;
END;
`$`$;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000191', session_user::text, 30)) THEN
        RAISE EXCEPTION 'worker claimed before policy-required approval';
    END IF;
    BEGIN
        PERFORM lab.approve_task('00000000-0000-4000-8000-000000000191');
        RAISE EXCEPTION 'worker approved its own task';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $operator;
SELECT lab.approve_task('00000000-0000-4000-8000-000000000191');
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '00000000-0000-4000-8000-000000000191'
            AND status = 'queued' AND approved_at IS NOT NULL)
       OR (SELECT count(*) FROM lab.task_outbox WHERE task_id = '00000000-0000-4000-8000-000000000191') <> 1 THEN
        RAISE EXCEPTION 'policy-required approval did not queue the task';
    END IF;
END;
`$`$;

SELECT * FROM lab.intake('unconfigured-bot', 1, jsonb_build_object('schema_version','1.0',
    'task_id','00000000-0000-4000-8000-000000000192','created_at','2026-01-01T00:00:00Z',
    'requested_by','requester','task_type','validation','objective','validate',
    'execution_mode','autonomous','timeout_seconds',60,'permissions','[]'::jsonb), 3);
SET SESSION AUTHORIZATION $operator;
DO `$`$
BEGIN
    IF lab.assign_task_profile('00000000-0000-4000-8000-000000000192', 'light')
       OR lab.approve_task('00000000-0000-4000-8000-000000000192')
       OR lab.reevaluate_task_policy('00000000-0000-4000-8000-000000000192') THEN
        RAISE EXCEPTION 'unconfigured policy did not fail closed';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '00000000-0000-4000-8000-000000000192'
            AND status = 'accepted' AND policy_version IS NULL)
       OR EXISTS (SELECT 1 FROM lab.task_outbox WHERE task_id = '00000000-0000-4000-8000-000000000192') THEN
        RAISE EXCEPTION 'unconfigured policy dispatched a task';
    END IF;
END;
`$`$;
SELECT lab.set_intake_policy('unconfigured-bot', 'validation', true, true, $rules);
SET SESSION AUTHORIZATION $operator;
DO `$`$
BEGIN
    IF NOT lab.reevaluate_task_policy('00000000-0000-4000-8000-000000000192')
       OR NOT lab.assign_task_profile('00000000-0000-4000-8000-000000000192', 'light')
       OR NOT lab.approve_task('00000000-0000-4000-8000-000000000192') THEN
        RAISE EXCEPTION 'configured policy did not enable separately approved dispatch';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.task_events WHERE task_id = '00000000-0000-4000-8000-000000000192'
            AND event_type = 'policy_evaluated' AND actor_principal = '$principalOperator' AND policy_version = 1)
       OR NOT EXISTS (SELECT 1 FROM lab.intake_policy_events WHERE bot_ref = 'unconfigured-bot' AND version = 1) THEN
        RAISE EXCEPTION 'policy configuration or re-evaluation was not audited';
    END IF;
END;
`$`$;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.set_intake_policy('incomplete-bot', 'validation', true, false, '{"repo:read":false}'::jsonb);
        RAISE EXCEPTION 'incomplete permission policy was accepted';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
END;
`$`$;
SELECT * FROM lab.intake('protected-bot', 2, jsonb_build_object('schema_version','1.0',
    'task_id','00000000-0000-4000-8000-000000000193','created_at','2026-01-01T00:00:00Z',
    'requested_by','requester','task_type','validation','objective','validate',
    'execution_mode','autonomous','timeout_seconds',60,'permissions','["unknown:permission"]'::jsonb), 3);
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '00000000-0000-4000-8000-000000000193'
            AND status = 'accepted' AND policy_version IS NULL)
       OR EXISTS (SELECT 1 FROM lab.task_outbox WHERE task_id = '00000000-0000-4000-8000-000000000193') THEN
        RAISE EXCEPTION 'unknown permission bypassed policy';
    END IF;
END;
`$`$;
DELETE FROM lab.policy_guard;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_task('00000000-0000-4000-8000-000000000191', session_user::text, 30);
        RAISE EXCEPTION 'missing policy guard permitted a claim';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'policy guard unavailable' THEN RAISE; END IF;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
"@
    Invoke-LocalSql $database (Convert-TestIntakes $policySql) | Out-Null

    $base = "'schema_version','1.0','created_at','2026-01-01T00:00:00Z','requested_by','test-user','task_type','validation','objective','validate','execution_mode','autonomous','timeout_seconds',60,'permissions','[]'::jsonb"
    $intakeLogin = $intakePrincipals[0].Login
    $sourceBoundary = @"
BEGIN;
SET SESSION AUTHORIZATION $intakeLogin;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.intake('role-test', 900, jsonb_build_object($base,
            'task_id','00000000-0000-4000-8000-000000000190'), 3);
        RAISE EXCEPTION 'forged source was accepted';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.intake('test-bot', 900, jsonb_build_object($base,
            'task_id','00000000-0000-4000-8000-000000000190'), 3);
        RAISE EXCEPTION 'worker invoked intake';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
GRANT $($roles.intake) TO $workerA;
SET SESSION AUTHORIZATION $workerA;
SET ROLE $($roles.intake);
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.intake('test-bot', 900, jsonb_build_object($base,
            'task_id','00000000-0000-4000-8000-000000000190'), 3);
        RAISE EXCEPTION 'SET ROLE bypassed intake identity';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET ROLE;
RESET SESSION AUTHORIZATION;
REVOKE $($roles.intake) FROM $workerA;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.telegram_updates WHERE update_id = 900)
       OR EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '00000000-0000-4000-8000-000000000190') THEN
        RAISE EXCEPTION 'unauthorized intake changed persistent state';
    END IF;
    IF has_function_privilege('$intakeLogin', 'lab.open_runtime(jsonb,jsonb,name[])', 'EXECUTE')
       OR has_table_privilege('$intakeLogin', 'lab.principals', 'UPDATE') THEN
        RAISE EXCEPTION 'intake principal can change its binding or runtime gate';
    END IF;
END;
`$`$;
ROLLBACK;
"@
    Invoke-LocalSql $database $sourceBoundary | Out-Null

    $groupNames = "ARRAY['$($roles.intake)', '$($roles.worker)', '$($roles.dispatcher)', '$($roles.recovery)', '$($roles.operator)', '$($roles.result_reader)']::name[]"
    $principalManifest = "(SELECT coalesce(jsonb_agg(jsonb_build_object('principal_id', p.principal_id, 'login_name', p.login_name, 'runtime_profiles', p.runtime_profiles, 'worker_profile', p.worker_profile, 'intake_source', p.intake_source, 'enabled', p.enabled) ORDER BY p.principal_id), '[]'::jsonb) FROM lab.principals p)"
    $policyManifest = "(SELECT coalesce(jsonb_agg(jsonb_build_object('bot_ref', p.bot_ref, 'task_type', p.task_type, 'version', p.version, 'enabled', p.enabled, 'base_requires_approval', p.base_requires_approval, 'permission_rules', p.permission_rules) ORDER BY p.bot_ref, p.task_type), '[]'::jsonb) FROM lab.intake_policies p)"
    $runtimeIdentityTest = @"
BEGIN;
SET SESSION AUTHORIZATION $dispatcher;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.claim_outbox(30)) OR lab.finish_outbox(-1, 1, 'sent') THEN
        RAISE EXCEPTION 'dispatcher observed an unexpected outbox entry';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $recovery;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.expired_tasks(10))
       OR lab.recover_expired_task('00000000-0000-4000-8000-000000000190')
       OR lab.requeue_task('00000000-0000-4000-8000-000000000190', 0) THEN
        RAISE EXCEPTION 'recovery observed an unexpected task';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $operator;
SELECT count(*) FROM lab.get_task_status('00000000-0000-4000-8000-000000000190');
SELECT lab.requeue_task('00000000-0000-4000-8000-000000000190', 0);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $intakeLogin;
SELECT count(*) FROM lab.get_task_status('00000000-0000-4000-8000-000000000190');
RESET SESSION AUTHORIZATION;
ALTER ROLE $extra LOGIN;
GRANT $($roles.dispatcher), $($roles.recovery) TO $extra;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.assert_runtime_logins($groupNames);
        RAISE EXCEPTION 'unregistered dispatcher and recovery login was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime login has no matching registered principal' THEN RAISE; END IF;
    END;
END;
`$`$;
SET SESSION AUTHORIZATION $extra;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_outbox(30);
        RAISE EXCEPTION 'unregistered dispatcher claimed';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM * FROM lab.expired_tasks(10);
        RAISE EXCEPTION 'unregistered recovery inspected tasks';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM lab.requeue_task('00000000-0000-4000-8000-000000000190', 0);
        RAISE EXCEPTION 'unregistered recovery requeued';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
REVOKE $($roles.dispatcher), $($roles.recovery) FROM $extra;
ALTER ROLE $extra NOLOGIN;
UPDATE lab.principals SET enabled = false, bound_login_oid = NULL
    WHERE principal_id IN ('$principalDispatcher', '$principalRecovery');
SET SESSION AUTHORIZATION $dispatcher;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_outbox(30);
        RAISE EXCEPTION 'disabled dispatcher claimed';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM lab.finish_outbox(-1, 1, 'sent');
        RAISE EXCEPTION 'disabled dispatcher acknowledged';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $recovery;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.expired_tasks(10);
        RAISE EXCEPTION 'disabled recovery inspected tasks';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM lab.recover_expired_task('00000000-0000-4000-8000-000000000190');
        RAISE EXCEPTION 'disabled recovery recovered';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM lab.requeue_task('00000000-0000-4000-8000-000000000190', 0);
        RAISE EXCEPTION 'disabled recovery requeued';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT lab.activate_principal('$principalDispatcher'), lab.activate_principal('$principalRecovery');
UPDATE lab.principals SET enabled = false, bound_login_oid = NULL
    WHERE principal_id IN ('$principalOperator', '$($intakePrincipals[0].Id)');
SET SESSION AUTHORIZATION $operator;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.get_task_status('00000000-0000-4000-8000-000000000190');
        RAISE EXCEPTION 'disabled operator inspected status';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM lab.requeue_task('00000000-0000-4000-8000-000000000190', 0);
        RAISE EXCEPTION 'disabled operator requeued';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $intakeLogin;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.get_task_status('00000000-0000-4000-8000-000000000190');
        RAISE EXCEPTION 'disabled intake inspected status';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT lab.activate_principal('$principalOperator'), lab.activate_principal('$($intakePrincipals[0].Id)');
DROP ROLE $dispatcher;
CREATE ROLE $dispatcher LOGIN;
GRANT $($roles.dispatcher), $($markers[4]) TO $dispatcher;
SET SESSION AUTHORIZATION $dispatcher;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_outbox(30);
        RAISE EXCEPTION 'recreated dispatcher retained access';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT lab.activate_principal('$principalDispatcher');
SET SESSION AUTHORIZATION $dispatcher;
SELECT count(*) FROM lab.claim_outbox(30);
RESET SESSION AUTHORIZATION;
DROP ROLE $recovery;
CREATE ROLE $recovery LOGIN;
GRANT $($roles.recovery), $($markers[5]) TO $recovery;
SET SESSION AUTHORIZATION $recovery;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.expired_tasks(10);
        RAISE EXCEPTION 'recreated recovery retained access';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SELECT lab.activate_principal('$principalRecovery');
SET SESSION AUTHORIZATION $recovery;
SELECT count(*) FROM lab.expired_tasks(10);
RESET SESSION AUTHORIZATION;
ROLLBACK;
"@
    Invoke-LocalSql $database $runtimeIdentityTest | Out-Null

    $quarantineTest = @"
BEGIN;
SELECT lab.quarantine_runtime();
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.principals WHERE enabled OR bound_login_oid IS NOT NULL)
       OR NOT EXISTS (SELECT 1 FROM lab.runtime_control WHERE singleton AND NOT is_open) THEN
        RAISE EXCEPTION 'quarantine did not disable all principals';
    END IF;
    BEGIN
        PERFORM lab.open_runtime($principalManifest, '[]'::jsonb, $groupNames);
        RAISE EXCEPTION 'unverified policies reopened runtime';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime verification does not match expected configuration' THEN RAISE; END IF;
    END;
    BEGIN
        PERFORM lab.open_runtime('[]'::jsonb, $policyManifest, $groupNames);
        RAISE EXCEPTION 'unverified principals reopened runtime';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime verification does not match expected configuration' THEN RAISE; END IF;
    END;
END;
`$`$;
ALTER ROLE $workerA REPLICATION;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.activate_principal('$principalA');
        RAISE EXCEPTION 'replication login was activated';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime role has privileged membership or schema ownership' THEN RAISE; END IF;
    END;
    BEGIN
        PERFORM lab.open_runtime($principalManifest, $policyManifest, $groupNames);
        RAISE EXCEPTION 'runtime opened with a replication login';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'runtime role has privileged membership or schema ownership' THEN RAISE; END IF;
    END;
END;
`$`$;
ALTER ROLE $workerA NOREPLICATION;
SELECT lab.activate_principal('$principalA'), lab.activate_principal('$principalOperator');
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_task('00000000-0000-4000-8000-000000000190', session_user::text, 30);
        RAISE EXCEPTION 'worker escaped quarantine';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $operator;
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.cancel_task('00000000-0000-4000-8000-000000000190');
        RAISE EXCEPTION 'operator escaped quarantine';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET ROLE $($roles.dispatcher);
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_outbox(30);
        RAISE EXCEPTION 'dispatcher escaped quarantine';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET ROLE;
SELECT lab.open_runtime($principalManifest, $policyManifest, $groupNames);
SET SESSION AUTHORIZATION $dispatcher;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_outbox(30);
        RAISE EXCEPTION 'unreactivated dispatcher regained access';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $recovery;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.expired_tasks(10);
        RAISE EXCEPTION 'unreactivated recovery regained access';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerB;
DO `$`$
BEGIN
    BEGIN
        PERFORM * FROM lab.claim_task('00000000-0000-4000-8000-000000000190', session_user::text, 30);
        RAISE EXCEPTION 'unreactivated worker regained access';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
SELECT count(*) FROM lab.claim_task('00000000-0000-4000-8000-000000000190', session_user::text, 30);
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.runtime_control_events WHERE event_type = 'quarantined')
       OR (SELECT count(*) FROM lab.runtime_control_events WHERE event_type = 'opened') < 2 THEN
        RAISE EXCEPTION 'runtime quarantine and reopening were not audited';
    END IF;
END;
`$`$;
ROLLBACK;
"@
    Invoke-LocalSql $database $quarantineTest | Out-Null

    $quarantineRunning = @"
BEGIN;
SELECT * FROM lab.intake('race-bot', 800, jsonb_build_object($base,
    'task_id','00000000-0000-4000-8000-000000000189'), 3);
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('00000000-0000-4000-8000-000000000189', 'light');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
SELECT * FROM lab.claim_task('00000000-0000-4000-8000-000000000189', session_user::text, 30);
RESET SESSION AUTHORIZATION;
SELECT lab.quarantine_runtime();
DO `$`$
BEGIN
    BEGIN
        PERFORM lab.open_runtime($principalManifest, $policyManifest, $groupNames);
        RAISE EXCEPTION 'runtime reopened with a running task';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'running tasks must be recovered before reopening' THEN RAISE; END IF;
    END;
    IF lab.recover_quarantined_task('00000000-0000-4000-8000-000000000189') THEN
        RAISE EXCEPTION 'live quarantined lease was recovered';
    END IF;
END;
`$`$;
UPDATE lab.tasks SET lease_expires_at = clock_timestamp() - interval '1 second'
    WHERE task_id = '00000000-0000-4000-8000-000000000189';
DO `$`$
BEGIN
    IF NOT lab.recover_quarantined_task('00000000-0000-4000-8000-000000000189') THEN
        RAISE EXCEPTION 'expired quarantined lease was not recovered';
    END IF;
END;
`$`$;
SELECT lab.open_runtime($principalManifest, $policyManifest, $groupNames);
ROLLBACK;
"@
    Invoke-LocalSql $database (Convert-TestIntakes $quarantineRunning) | Out-Null

    $dispatchPolicy = @"
BEGIN;
SELECT * FROM lab.intake('race-bot', 801, jsonb_build_object($base,
    'task_id','00000000-0000-4000-8000-000000000188'), 3);
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('00000000-0000-4000-8000-000000000188', 'light');
RESET SESSION AUTHORIZATION;
CREATE TEMP TABLE saved_dispatch AS SELECT outbox_id, claim_token FROM lab.claim_outbox(30);
GRANT SELECT ON saved_dispatch TO $operator;
SELECT lab.set_intake_policy('race-bot', 'validation', true, true, $rules);
DO `$`$
DECLARE v_entry record;
BEGIN
    SELECT * INTO STRICT v_entry FROM saved_dispatch;
    IF NOT lab.finish_outbox(v_entry.outbox_id, v_entry.claim_token, 'permanent') THEN
        RAISE EXCEPTION 'in-flight historical delivery result was not recorded';
    END IF;
    IF EXISTS (SELECT 1 FROM lab.claim_outbox(30)) THEN
        RAISE EXCEPTION 'invalidated generation was dispatched';
    END IF;
END;
`$`$;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000188', session_user::text, 30)) THEN
        RAISE EXCEPTION 'old notification bypassed policy invalidation';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $operator;
DO `$`$
DECLARE v_id bigint;
BEGIN
    SELECT outbox_id INTO STRICT v_id FROM saved_dispatch;
    IF lab.redrive_outbox(v_id) THEN RAISE EXCEPTION 'invalidated delivery redrove'; END IF;
    IF NOT lab.reevaluate_task_policy('00000000-0000-4000-8000-000000000188')
       OR NOT lab.assign_task_profile('00000000-0000-4000-8000-000000000188', 'light')
       OR NOT lab.approve_task('00000000-0000-4000-8000-000000000188') THEN
        RAISE EXCEPTION 'new policy could not be authorized';
    END IF;
    IF lab.redrive_outbox(v_id) THEN RAISE EXCEPTION 'historical generation redrove as current'; END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000188', session_user::text, 30))
       OR EXISTS (SELECT 1 FROM lab.claim_task('00000000-0000-4000-8000-000000000188', session_user::text, 30)) THEN
        RAISE EXCEPTION 'duplicate delivery did not produce exactly one claim';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
"@
    Invoke-LocalSql $database (Convert-TestRuntime (Convert-TestIntakes $dispatchPolicy)) | Out-Null

    $dispatchPolicyId = "00000000-0000-4000-8000-000000000110"
    Invoke-LocalSql $database (Convert-TestIntakes "SELECT * FROM lab.intake('race-bot', 7, jsonb_build_object($base,'task_id','$dispatchPolicyId'), 3); SET SESSION AUTHORIZATION $operator; SELECT lab.assign_task_profile('$dispatchPolicyId', 'light');") | Out-Null
    $dispatchPolicyOutbox = Invoke-LocalSql $database "SELECT outbox_id FROM lab.task_outbox WHERE task_id = '$dispatchPolicyId';"
    $inFlightHolder = "lab_policy_dispatch_h_" + [guid]::NewGuid().ToString("N")
    $policyChangeWaiter = "lab_policy_dispatch_w_" + [guid]::NewGuid().ToString("N")
    $jobs = @(Start-LocalSql (Convert-TestRuntime "SET application_name = '$inFlightHolder'; BEGIN; SELECT count(*) FROM lab.claim_outbox(30); SELECT pg_sleep(12); COMMIT;"))
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE application_name = '$inFlightHolder' AND wait_event = 'PgSleep');"
    $jobs += Start-LocalSql "SET application_name = '$policyChangeWaiter'; SELECT lab.set_intake_policy('race-bot', 'validation', true, true, $rules);"
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid = ANY(pg_blocking_pids(w.pid)) WHERE w.application_name = '$policyChangeWaiter' AND h.application_name = '$inFlightHolder');"
    $jobs | Wait-Job | Out-Null
    if (@($jobs | Where-Object { $_.State -ne "Completed" }).Count -ne 0) { throw "In-flight dispatch/policy race failed." }
    $dispatchCount = @($jobs[0] | Receive-Job | Where-Object { $_ -match '^[01]$' })
    if ($dispatchCount.Count -ne 1 -or $dispatchCount[0] -ne "1") {
        throw "Dispatch did not acquire the expected delivery before the policy change."
    }
    $jobs | Remove-Job
    $jobs = @()
    $policyChangeCheck = @"
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.claim_task('$dispatchPolicyId', session_user::text, 30)) THEN
        RAISE EXCEPTION 'in-flight notification bypassed changed policy';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '$dispatchPolicyId' AND status = 'accepted'
            AND policy_version IS NULL AND worker_profile IS NULL AND approved_at IS NULL)
       OR NOT lab.finish_outbox($dispatchPolicyOutbox, 1, 'sent') THEN
        RAISE EXCEPTION 'policy invalidation or in-flight delivery audit failed';
    END IF;
END;
`$`$;
SELECT lab.set_intake_policy('race-bot', 'validation', true, false, $rules);
"@
    Invoke-LocalSql $database (Convert-TestRuntime $policyChangeCheck) | Out-Null

    $dispatchCancelId = "00000000-0000-4000-8000-000000000108"
    Invoke-LocalSql $database (Convert-TestIntakes "SELECT * FROM lab.intake('race-bot', 5, jsonb_build_object($base,'task_id','$dispatchCancelId'), 3); SET SESSION AUTHORIZATION $operator; SELECT lab.assign_task_profile('$dispatchCancelId', 'light');") | Out-Null
    $outboxId = Invoke-LocalSql $database "SELECT outbox_id FROM lab.task_outbox WHERE task_id = '$dispatchCancelId';"
    $dispatchHolder = "lab_dispatch_h_" + [guid]::NewGuid().ToString("N")
    $dispatchCancelWaiter = "lab_dispatch_cancel_w_" + [guid]::NewGuid().ToString("N")
    $jobs = @(Start-LocalSql (Convert-TestRuntime "SET application_name = '$dispatchHolder'; BEGIN; SELECT count(*) FROM lab.claim_outbox(30); SELECT pg_sleep(12); COMMIT;"))
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE application_name = '$dispatchHolder' AND wait_event = 'PgSleep');"
    $jobs += Start-LocalSql "SET application_name = '$dispatchCancelWaiter'; SET SESSION AUTHORIZATION $operator; SELECT lab.cancel_task('$dispatchCancelId');"
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid = ANY(pg_blocking_pids(w.pid)) WHERE w.application_name = '$dispatchCancelWaiter' AND h.application_name = '$dispatchHolder');"
    $jobs | Wait-Job | Out-Null
    if (@($jobs | Where-Object { $_.State -ne "Completed" }).Count -ne 0) { throw "Dispatch/cancellation race failed." }
    $dispatchCount = @($jobs[0] | Receive-Job | Where-Object { $_ -match '^[01]$' })
    $cancelled = @($jobs[1] | Receive-Job | Where-Object { $_ -in @("t", "f") })
    if ($dispatchCount.Count -ne 1 -or $dispatchCount[0] -ne "1" -or $cancelled.Count -ne 1 -or $cancelled[0] -ne "t") {
        throw "Dispatch and cancellation did not serialize as expected."
    }
    $jobs | Remove-Job
    $jobs = @()
    $cancelDispatchCheck = @"
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.claim_task('$dispatchCancelId', session_user::text, 30)) THEN
        RAISE EXCEPTION 'stale delivery claimed a cancelled task';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '$dispatchCancelId' AND status = 'cancelled')
       OR NOT EXISTS (SELECT 1 FROM lab.task_events WHERE task_id = '$dispatchCancelId' AND event_type = 'cancelled'
           AND actor = '$operator' AND actor_principal = '$principalOperator' AND occurred_at IS NOT NULL)
       OR NOT EXISTS (SELECT 1 FROM lab.task_outbox WHERE outbox_id = $outboxId AND status = 'in_flight') THEN
        RAISE EXCEPTION 'cancellation did not preserve dispatch history and actor';
    END IF;
    IF NOT lab.finish_outbox($outboxId, 1, 'sent') THEN
        RAISE EXCEPTION 'actual in-flight send could not be recorded';
    END IF;
END;
`$`$;
"@
    Invoke-LocalSql $database (Convert-TestRuntime $cancelDispatchCheck) | Out-Null

    $reevaluateCancelId = "00000000-0000-4000-8000-000000000109"
    Invoke-LocalSql $database (Convert-TestIntakes "SELECT * FROM lab.intake('race-bot', 6, jsonb_build_object($base,'task_id','$reevaluateCancelId'), 3);") | Out-Null
    $reevaluateHolder = "lab_reeval_h_" + [guid]::NewGuid().ToString("N")
    $reevaluateCancelWaiter = "lab_reeval_cancel_w_" + [guid]::NewGuid().ToString("N")
    $jobs = @(Start-LocalSql "SET application_name = '$reevaluateHolder'; SET SESSION AUTHORIZATION $operator; BEGIN; SELECT lab.reevaluate_task_policy('$reevaluateCancelId'); SELECT pg_sleep(12); COMMIT;")
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE application_name = '$reevaluateHolder' AND wait_event = 'PgSleep');"
    $jobs += Start-LocalSql "SET application_name = '$reevaluateCancelWaiter'; SET SESSION AUTHORIZATION $operator; SELECT lab.cancel_task('$reevaluateCancelId');"
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid = ANY(pg_blocking_pids(w.pid)) WHERE w.application_name = '$reevaluateCancelWaiter' AND h.application_name = '$reevaluateHolder');"
    $jobs | Wait-Job | Out-Null
    if (@($jobs | Where-Object { $_.State -ne "Completed" }).Count -ne 0) { throw "Re-evaluation/cancellation race failed." }
    $reevaluated = @($jobs[0] | Receive-Job | Where-Object { $_ -in @("t", "f") })
    $cancelled = @($jobs[1] | Receive-Job | Where-Object { $_ -in @("t", "f") })
    if ($reevaluated.Count -ne 1 -or $reevaluated[0] -ne "t" -or $cancelled.Count -ne 1 -or $cancelled[0] -ne "t") {
        throw "Re-evaluation and cancellation did not serialize as expected."
    }
    $jobs | Remove-Job
    $jobs = @()
    $cancelReevaluationCheck = @"
SET SESSION AUTHORIZATION $operator;
DO `$`$
BEGIN
    IF lab.reevaluate_task_policy('$reevaluateCancelId') OR lab.assign_task_profile('$reevaluateCancelId', 'light')
        OR lab.approve_task('$reevaluateCancelId') THEN
        RAISE EXCEPTION 'a cancelled task became eligible again';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF EXISTS (SELECT 1 FROM lab.claim_task('$reevaluateCancelId', session_user::text, 30)) THEN
        RAISE EXCEPTION 'cancelled accepted task was claimed';
    END IF;
END;
`$`$;
"@
    Invoke-LocalSql $database $cancelReevaluationCheck | Out-Null

    $id = "00000000-0000-4000-8000-000000000101"
    Invoke-LocalSql $database (Convert-TestIntakes "SELECT * FROM lab.intake('race-bot', 1, jsonb_build_object($base,'task_id','$id'), 3); SET SESSION AUTHORIZATION $operator; SELECT lab.assign_task_profile('$id', 'light'); RESET SESSION AUTHORIZATION;") | Out-Null
    $claimHolder = "lab_claim_h_" + [guid]::NewGuid().ToString("N")
    $claimWaiter = "lab_claim_w_" + [guid]::NewGuid().ToString("N")
    $claim = "SET application_name = '$claimHolder'; SET SESSION AUTHORIZATION $workerA; BEGIN; SELECT count(*) FROM lab.claim_task('$id', session_user::text, 30); SELECT pg_sleep(12); COMMIT;"
    $jobs = @(Start-LocalSql $claim)
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE application_name = '$claimHolder' AND wait_event = 'PgSleep');"
    $jobs += Start-LocalSql "SET application_name = '$claimWaiter'; SET SESSION AUTHORIZATION $workerB; SELECT count(*) FROM lab.claim_task('$id', session_user::text, 30);"
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid = ANY(pg_blocking_pids(w.pid)) WHERE w.application_name = '$claimWaiter' AND h.application_name = '$claimHolder');"
    $jobs | Wait-Job | Out-Null
    if (@($jobs | Where-Object { $_.State -ne "Completed" }).Count -ne 0) { throw "Concurrent claim job failed." }
    $claims = @($jobs | Receive-Job | Where-Object { $_ -match '^[01]$' } | Sort-Object)
    if ($claims.Count -ne 2 -or $claims[0] -ne "0" -or $claims[1] -ne "1") {
        throw "Concurrent task claims did not produce exactly one winner."
    }
    $jobs | Remove-Job
    $jobs = @()

    $cancelId = "00000000-0000-4000-8000-000000000105"
    Invoke-LocalSql $database (Convert-TestIntakes "SELECT * FROM lab.intake('race-bot', 4, jsonb_build_object($base,'task_id','$cancelId'), 3); SET SESSION AUTHORIZATION $operator; SELECT lab.assign_task_profile('$cancelId', 'light'); RESET SESSION AUTHORIZATION; SET SESSION AUTHORIZATION $workerA; SELECT * FROM lab.claim_task('$cancelId', session_user::text, 30);") | Out-Null
    $cancelName = "lab_cancel_test_" + [guid]::NewGuid().ToString("N")
    $cancelWaiter = "lab_cancel_w_" + [guid]::NewGuid().ToString("N")
    $cancelSql = "SET application_name = '$cancelName'; SET SESSION AUTHORIZATION $operator; BEGIN; SELECT lab.cancel_task('$cancelId'); SELECT pg_sleep(12); COMMIT;"
    $jobs = @(Start-LocalSql $cancelSql)
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE application_name = '$cancelName' AND wait_event = 'PgSleep');"
    $result = "jsonb_build_object('schema_version','1.0','task_id','$cancelId','worker_id',session_user::text,'completed_at','2026-01-01T00:00:00Z','status','succeeded')"
    $jobs += Start-LocalSql "SET application_name = '$cancelWaiter'; SET SESSION AUTHORIZATION $workerA; SELECT lab.complete_task('$cancelId', session_user::text, 1, $result);"
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid = ANY(pg_blocking_pids(w.pid)) WHERE w.application_name = '$cancelWaiter' AND h.application_name = '$cancelName');"
    $jobs | Wait-Job | Out-Null
    if (@($jobs | Where-Object { $_.State -ne "Completed" }).Count -ne 0) { throw "Cancellation race job failed." }
    $completed = @($jobs[1] | Receive-Job | Where-Object { $_ -in @("t", "f") })
    if ($completed.Count -ne 1 -or $completed[0] -ne "f") { throw "A cancelled task completed." }
    $jobs | Remove-Job
    $jobs = @()

    $lockedId = "00000000-0000-4000-8000-000000000104"
    Invoke-LocalSql $database (Convert-TestIntakes "SELECT * FROM lab.intake('race-bot', 3, jsonb_build_object($base,'task_id','$lockedId'), 3); SET SESSION AUTHORIZATION $operator; SELECT lab.assign_task_profile('$lockedId', 'light'); RESET SESSION AUTHORIZATION; SET SESSION AUTHORIZATION $workerA; SELECT * FROM lab.claim_task('$lockedId', session_user::text, 8);") | Out-Null
    $lockName = "lab_lock_test_" + [guid]::NewGuid().ToString("N")
    $lockWaiter = "lab_lock_w_" + [guid]::NewGuid().ToString("N")
    $lockSql = "SET application_name = '$lockName'; BEGIN; SELECT task_id FROM lab.tasks WHERE task_id = '$lockedId' FOR UPDATE; SELECT pg_sleep(12); COMMIT;"
    $jobs = @(Start-LocalSql $lockSql)
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE application_name = '$lockName' AND wait_event = 'PgSleep');"
    $renewSql = "SET application_name = '$lockWaiter'; SET SESSION AUTHORIZATION $workerA; SELECT lab.renew_lease('$lockedId', session_user::text, 1, 30);"
    $jobs += Start-LocalSql $renewSql
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid = ANY(pg_blocking_pids(w.pid)) WHERE w.application_name = '$lockWaiter' AND h.application_name = '$lockName');"
    $leaseAlive = Invoke-LocalSql $database "SELECT lease_expires_at > clock_timestamp() FROM lab.tasks WHERE task_id = '$lockedId';"
    if ($leaseAlive -ne "t") { throw "Lease expired before the renewal began waiting." }
    $jobs | Wait-Job | Out-Null
    if (@($jobs | Where-Object { $_.State -ne "Completed" }).Count -ne 0) { throw "Lease-lock test job failed." }
    $renewed = @($jobs[1] | Receive-Job | Where-Object { $_ -in @("t", "f") })
    if ($renewed.Count -ne 1 -or $renewed[0] -ne "f") { throw "A lease was renewed after expiring while blocked." }
    $jobs | Remove-Job
    $jobs = @()

    $id1 = "00000000-0000-4000-8000-000000000102"
    $id2 = "00000000-0000-4000-8000-000000000103"
    $intakeHolder = "lab_intake_h_" + [guid]::NewGuid().ToString("N")
    $intakeWaiter = "lab_intake_w_" + [guid]::NewGuid().ToString("N")
    $first = "SET application_name = '$intakeHolder'; BEGIN; SELECT task_id FROM lab.intake('race-bot', 2, jsonb_build_object($base,'task_id','$id1'), 3); SELECT pg_sleep(12); COMMIT;"
    $second = "SET application_name = '$intakeWaiter'; SELECT task_id FROM lab.intake('race-bot', 2, jsonb_build_object($base,'task_id','$id2'), 3);"
    $jobs = @(Start-LocalSql (Convert-TestIntakes $first))
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE application_name = '$intakeHolder' AND wait_event = 'PgSleep');"
    $jobs += Start-LocalSql (Convert-TestIntakes $second)
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid = ANY(pg_blocking_pids(w.pid)) WHERE w.application_name = '$intakeWaiter' AND h.application_name = '$intakeHolder');"
    $jobs | Wait-Job | Out-Null
    if (@($jobs | Where-Object { $_.State -ne "Completed" }).Count -ne 0) { throw "Concurrent intake job failed." }
    $ids = @($jobs | Receive-Job | Where-Object { $_ -match '^[0-9a-f-]{36}$' })
    if ($ids.Count -ne 2 -or $ids[0] -ne $ids[1]) { throw "Concurrent intake did not return one task ID." }
    $jobs | Remove-Job
    $jobs = @()
    $count = Invoke-LocalSql $database "SELECT count(*) FROM lab.telegram_updates WHERE bot_ref = 'race-bot' AND update_id = 2;"
    if ($count -ne "1") { throw "Concurrent intake created duplicate mappings." }

    $policyId = "00000000-0000-4000-8000-000000000106"
    Invoke-LocalSql $database (Convert-TestIntakes "SELECT lab.set_intake_policy('policy-race', 'validation', true, true, $rules); SELECT * FROM lab.intake('policy-race', 1, jsonb_build_object($base,'task_id','$policyId'), 3); SET SESSION AUTHORIZATION $operator; SELECT lab.assign_task_profile('$policyId', 'light'); SELECT lab.approve_task('$policyId');") | Out-Null
    $policyHolder = "lab_policy_h_" + [guid]::NewGuid().ToString("N")
    $policyWaiter = "lab_policy_w_" + [guid]::NewGuid().ToString("N")
    $policyUpdate = "SET application_name = '$policyHolder'; BEGIN; SELECT lab.set_intake_policy('policy-race', 'validation', true, true, $rules); SELECT pg_sleep(12); COMMIT;"
    $jobs = @(Start-LocalSql $policyUpdate)
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE application_name = '$policyHolder' AND wait_event = 'PgSleep');"
    $jobs += Start-LocalSql "SET application_name = '$policyWaiter'; SET SESSION AUTHORIZATION $workerA; SELECT count(*) FROM lab.claim_task('$policyId', session_user::text, 30);"
    Wait-LocalCondition "SELECT EXISTS (SELECT 1 FROM pg_stat_activity w JOIN pg_stat_activity h ON h.pid = ANY(pg_blocking_pids(w.pid)) WHERE w.application_name = '$policyWaiter' AND h.application_name = '$policyHolder');"
    $jobs | Wait-Job | Out-Null
    if (@($jobs | Where-Object { $_.State -ne "Completed" }).Count -ne 0) { throw "Policy-change race job failed." }
    $policyClaims = @($jobs[1] | Receive-Job | Where-Object { $_ -match '^[01]$' })
    if ($policyClaims.Count -ne 1 -or $policyClaims[0] -ne "0") { throw "A stale policy permitted a concurrent claim." }
    $jobs | Remove-Job
    $jobs = @()
    $invalidated = Invoke-LocalSql $database "SELECT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '$policyId' AND status = 'accepted' AND worker_profile IS NULL AND approved_at IS NULL AND policy_version IS NULL AND dispatch_generation = 1) AND (SELECT count(*) FROM lab.task_outbox WHERE task_id = '$policyId') = 1 AND EXISTS (SELECT 1 FROM lab.task_events WHERE task_id = '$policyId' AND event_type = 'policy_invalidated' AND policy_version = 2) AND EXISTS (SELECT 1 FROM lab.intake_policy_events WHERE bot_ref = 'policy-race' AND version = 2);"
    if ($invalidated -ne "t") { throw "Policy change did not invalidate the queued authorization and preserve history." }
    Invoke-LocalSql $database "UPDATE lab.task_outbox SET status = 'sent' WHERE task_id <> '$policyId' AND status = 'pending';" | Out-Null
    if ((Invoke-LocalSql $database (Convert-TestRuntime "SELECT count(*) FROM lab.claim_outbox(30);")) -ne "0") {
        throw "An invalidated outbox entry was dispatched."
    }
    $reauthorize = @"
SET SESSION AUTHORIZATION $operator;
DO `$`$
BEGIN
    IF NOT lab.reevaluate_task_policy('$policyId') OR NOT lab.assign_task_profile('$policyId', 'light') THEN
        RAISE EXCEPTION 'policy re-evaluation or profile confirmation failed';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '$policyId' AND status = 'accepted'
            AND policy_version = 2 AND worker_profile = 'light' AND approved_at IS NULL)
       OR (SELECT count(*) FROM lab.task_outbox WHERE task_id = '$policyId') <> 1 THEN
        RAISE EXCEPTION 'profile confirmation bypassed renewed approval';
    END IF;
END;
`$`$;
SET SESSION AUTHORIZATION $operator;
SELECT lab.approve_task('$policyId');
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '$policyId' AND status = 'queued'
            AND policy_version = 2 AND dispatch_generation = 2)
       OR (SELECT count(*) FROM lab.task_outbox WHERE task_id = '$policyId') <> 2 THEN
        RAISE EXCEPTION 'reauthorization did not create a new dispatch generation';
    END IF;
END;
`$`$;
"@
    Invoke-LocalSql $database $reauthorize | Out-Null
    $currentDispatch = Invoke-LocalSql $database (Convert-TestRuntime "SELECT outbox_id = (SELECT outbox_id FROM lab.task_outbox WHERE task_id = '$policyId' AND dispatch_generation = 2) FROM lab.claim_outbox(30);")
    if ($currentDispatch -ne "t") { throw "An old outbox generation was treated as current." }
    $runningPolicy = @"
SET SESSION AUTHORIZATION $workerA;
SELECT * FROM lab.claim_task('$policyId', session_user::text, 30);
RESET SESSION AUTHORIZATION;
SELECT lab.set_intake_policy('policy-race', 'validation', true, true, $rules);
SET SESSION AUTHORIZATION $workerA;
DO `$`$
BEGIN
    IF NOT lab.renew_lease('$policyId', session_user::text, 1, 30)
       OR NOT lab.complete_task('$policyId', session_user::text, 1,
           jsonb_build_object('schema_version','1.0','task_id','$policyId','worker_id',session_user::text,
               'completed_at','2026-01-01T00:00:00Z','status','needs_approval')) THEN
        RAISE EXCEPTION 'policy change silently interrupted running work';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $operator;
DO `$`$
BEGIN
    IF lab.approve_task('$policyId') THEN RAISE EXCEPTION 'stale policy resumed execution'; END IF;
    IF NOT lab.reevaluate_task_policy('$policyId') OR NOT lab.assign_task_profile('$policyId', 'light')
       OR NOT lab.approve_task('$policyId') THEN RAISE EXCEPTION 're-evaluated approval could not resume'; END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '$policyId' AND status = 'queued'
        AND policy_version = 3 AND dispatch_generation = 3 AND failure_count = 0) THEN
        RAISE EXCEPTION 'policy resumption changed retry accounting';
    END IF;
END;
`$`$;
"@
    Invoke-LocalSql $database $runningPolicy | Out-Null
    $failureId = "00000000-0000-4000-8000-000000000107"
    $failedPolicy = @"
SELECT * FROM lab.intake('policy-race', 2, jsonb_build_object($base,'task_id','$failureId'), 1);
SET SESSION AUTHORIZATION $operator;
SELECT lab.assign_task_profile('$failureId', 'light');
SELECT lab.approve_task('$failureId');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $workerA;
SELECT * FROM lab.claim_task('$failureId', session_user::text, 30);
RESET SESSION AUTHORIZATION;
SELECT lab.set_intake_policy('policy-race', 'validation', true, true, $rules);
SET SESSION AUTHORIZATION $workerA;
SELECT lab.complete_task('$failureId', session_user::text, 1,
    jsonb_build_object('schema_version','1.0','task_id','$failureId','worker_id',session_user::text,
        'completed_at','2026-01-01T00:00:00Z','status','failed'));
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION $operator;
DO `$`$
BEGIN
    IF NOT lab.reevaluate_task_policy('$failureId') OR NOT lab.assign_task_profile('$failureId', 'light')
       OR NOT lab.approve_task('$failureId') OR lab.requeue_task('$failureId', 0) THEN
        RAISE EXCEPTION 'policy re-evaluation bypassed the failure retry limit';
    END IF;
END;
`$`$;
RESET SESSION AUTHORIZATION;
DO `$`$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lab.tasks WHERE task_id = '$failureId' AND status = 'failed'
        AND policy_version = 4 AND failure_count = 1 AND dispatch_generation = 1) THEN
        RAISE EXCEPTION 'failed task retry accounting changed after policy re-evaluation';
    END IF;
END;
`$`$;
"@
    Invoke-LocalSql $database (Convert-TestIntakes $failedPolicy) | Out-Null

    $rollback = Get-Content -Raw (Join-Path $root "migrations\001_task_persistence.rollback.sql")
    $externalSchema = "lab_test_external_" + [guid]::NewGuid().ToString("N")
    Invoke-LocalSql $database "CREATE SCHEMA $externalSchema; CREATE VIEW $externalSchema.task_view AS SELECT task_id FROM lab.tasks;" | Out-Null
    Assert-RollbackBlocked $rollback
    $externalIntact = Invoke-LocalSql $database "SELECT to_regclass('$externalSchema.task_view') IS NOT NULL;"
    if ($externalIntact -ne "t") { throw "Blocked rollback removed an external object." }
    Invoke-LocalSql $database "DROP VIEW $externalSchema.task_view; DROP SCHEMA $externalSchema; CREATE TABLE lab.unexpected_guard (id integer);" | Out-Null
    Assert-RollbackBlocked $rollback
    Invoke-LocalSql $database "DROP TABLE lab.unexpected_guard; CREATE INDEX unexpected_profile ON lab.tasks (worker_profile);" | Out-Null
    Assert-RollbackBlocked $rollback
    if ((Invoke-LocalSql $database "SELECT to_regclass('lab.unexpected_profile') IS NOT NULL;") -ne "t") {
        throw "Blocked rollback removed an attached index."
    }
    Invoke-LocalSql $database "DROP INDEX lab.unexpected_profile; CREATE TRIGGER unexpected_trigger BEFORE UPDATE ON lab.tasks FOR EACH ROW EXECUTE FUNCTION pg_catalog.suppress_redundant_updates_trigger();" | Out-Null
    Assert-RollbackBlocked $rollback
    if ((Invoke-LocalSql $database "SELECT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'lab.tasks'::regclass AND tgname = 'unexpected_trigger');") -ne "t") {
        throw "Blocked rollback removed an attached trigger."
    }
    Invoke-LocalSql $database "DROP TRIGGER unexpected_trigger ON lab.tasks; ALTER TABLE lab.tasks ADD CONSTRAINT unexpected_check CHECK (attempt_count >= 0);" | Out-Null
    Assert-RollbackBlocked $rollback
    Invoke-LocalSql $database "ALTER TABLE lab.tasks DROP CONSTRAINT unexpected_check;" | Out-Null
    Invoke-LocalSql $database $rollback | Out-Null
    $removed = Invoke-LocalSql $database "SELECT to_regnamespace('lab') IS NULL;"
    if ($removed -ne "t") { throw "Rollback did not remove the Lab schema." }
    Write-Host "Local persistence, concurrency, and rollback tests passed."
}
finally {
    if ($jobs.Count -gt 0) {
        $jobs | Stop-Job -ErrorAction SilentlyContinue
        $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
    }
    if ($created) {
        Invoke-LocalSql "postgres" "DROP DATABASE $database WITH (FORCE);" | Out-Null
        if ((Invoke-LocalSql "postgres" "SELECT count(*) FROM pg_database WHERE datname = '$database';") -ne "0") {
            throw "Temporary test database still exists."
        }
        Write-Host "Removed temporary test database."
    }
    if ($rolesCreated) {
        Invoke-LocalSql "postgres" ("DROP ROLE " + ($createdRoles -join ", ") + ";") | Out-Null
        $roleNames = ($createdRoles | ForEach-Object { "'$_'" }) -join ", "
        if ((Invoke-LocalSql "postgres" "SELECT count(*) FROM pg_roles WHERE rolname IN ($roleNames);") -ne "0") {
            throw "Temporary test roles still exist."
        }
        Write-Host "Removed temporary test roles."
    }
    if ($ownerCreated) {
        Invoke-LocalSql "postgres" "DROP ROLE $owner;" | Out-Null
    }
    if ($ownerParentCreated) {
        Invoke-LocalSql "postgres" "DROP ROLE $ownerParent;" | Out-Null
    }
    if ($ownerCreated -or $ownerParentCreated) {
        if ((Invoke-LocalSql "postgres" "SELECT count(*) FROM pg_roles WHERE rolname IN ('$owner', '$ownerParent');") -ne "0") {
            throw "Temporary migration-owner roles still exist."
        }
        Write-Host "Removed temporary migration-owner roles."
    }
}
