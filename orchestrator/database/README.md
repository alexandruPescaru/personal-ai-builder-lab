# Task persistence foundation

This migration defines local PostgreSQL task persistence. It does not configure
n8n, start a dispatcher or worker, access Azure, or validate the complete JSON
Schemas. The caller must validate envelopes against
[the task](../../contracts/task-envelope.schema.json) and
[result](../../contracts/task-result.schema.json) schemas, authorize Telegram
senders and bot references, enforce the task permission policy, and sanitize
all input and results. Database checks are a subset, not a replacement.
Neither SQL checks nor redaction can guarantee detection of every secret.
Callers and PostgreSQL logging configuration must not record statements,
parameters, raw database errors or envelopes containing sensitive data.

## Data and operations

`lab.tasks` holds the authoritative envelope, requested and authorized worker
profiles, status, attempt and failure counts, approval marker, evaluated policy
version, execution deadline and lease. `lab.principals` maps durable UUIDs to
explicitly validated logins.
`lab.task_events` records bounded state changes without
free-form metadata. `lab.task_results` retains a result per execution attempt.
`lab.task_result_access` grants individual database principals access to individual tasks.
`lab.telegram_updates` deduplicates `(bot_ref, update_id)`; `bot_ref` is a
nonsecret lowercase identifier beginning with a letter and containing at most
64 letters, digits, underscores or hyphens. `lab.task_outbox` records dispatch
independently of task execution state.
`lab.runtime_control` and `lab.runtime_control_events` gate and audit runtime
quarantine.
`lab.intake_policies` and `lab.intake_policy_events` hold the current trusted
source/type policies and their audit history.
`lab.schema_migrations` records the installed version.
`lab.migration_dependencies` records the migration's attached-object baseline
for conservative rollback checks.

Use the functions in the migration, not direct writes:

| Function | Purpose |
|---|---|
| `intake(bot_ref, update_id, envelope, max_failures)` | Require an active intake principal bound to the exact source, then atomically reserve the update and store the task as accepted. A supplied profile is only a request. Returns the existing ID on duplicate. |
| `assign_task_profile(task_id, profile)` | Operator authorizes one immutable `light`, `standard` or `coding` profile. Queue only when the separate approval condition is also satisfied. |
| `reevaluate_task_policy(task_id)` | Operator evaluates the current policy and resets profile and approval decisions. Returns `false` if the task or a complete policy is unavailable. |
| `claim_task(task_id, worker, lease_seconds)` | Atomically claim an eligible queued task for the authenticated principal's profile. Returns the original envelope, incremented fence, lease expiry and authoritative `assigned_worker_profile`. No row means not eligible. |
| `renew_lease(task_id, worker, fence, lease_seconds)` | Renew a current, unexpired lease up to its execution deadline. `false` means stop. |
| `complete_task(task_id, worker, fence, result)` | Atomically record a result and transition from running; `false` means the claim is no longer valid. |
| `cancel_task(task_id)` | Cancel an accepted, queued, running or approval-waiting task. Records the operator, revokes any lease and preserves outbox history. It cannot stop external work already in progress. |
| `expired_tasks(limit)`, `recover_expired_task(task_id)` | An authenticated recovery principal discovers and transitions expired running tasks to failed or timed out. |
| `requeue_task(task_id, minimum_delay_seconds)` | An authenticated recovery or operator principal retries failed or timed-out work within its attempt limit, using backoff and creating a new outbox generation. |
| `approve_task(task_id)` | Audit a separate human approval verified externally. An initial task queues only after its profile is also assigned; an approval-waiting execution resumes immediately. |
| `claim_outbox(lease_seconds)` | An authenticated dispatcher principal recovers expired dispatch claims and atomically claims one ready entry. Returns the internal outbox ID, task ID, version, claim token and authorized profile for routing. |
| `finish_outbox(id, token, outcome)` | An authenticated dispatcher principal records `sent`, `transient` or `permanent` using the current unexpired claim. |
| `failed_outbox(limit)`, `redrive_outbox(id)` | Inspect failed deliveries or explicitly start a new delivery cycle. |
| `get_task_status(task_id)` | Return limited status fields to an authenticated intake or operator principal. The caller must authorize the requester. |
| `authorize_result_reader(task_id, principal_id)`, `revoke_result_reader(task_id, principal_id)` | Grant or revoke per-task result access for a durable principal UUID. The operator must first authorize the request. |
| `get_task_result(task_id, attempt)` | Return one result only if the active authenticated principal has explicit access to that task. |
| `assert_runtime_privileges(role, profiles)` | Verify effective, inherited, assumable and owner-default privileges against fixed runtime profiles. |
| `assert_runtime_logins(groups)` | Validate actual logins, their group memberships and their registered principal bindings. The ordered groups are intake, worker, dispatcher, recovery, operator and result reader. |

`queue_task`, `queue_accepted_task`, policy configuration and evaluation,
principal validation and activation, and runtime quarantine and reopening
functions are private and must not be granted to runtime roles. Policy
configuration and recovery from quarantine are administrator operations.
Boolean operations return `false` when their preconditions are not met; malformed
inputs raise errors. Retry transaction serialization/deadlock errors at the
caller. Intake deduplication assumes PostgreSQL's default `READ COMMITTED`
isolation; retry serialization failures at stricter isolation levels.

The permitted transitions are `accepted -> queued | cancelled`, `queued -> accepted`
(policy invalidation), `queued -> running | cancelled`,
`running -> succeeded | failed | timed_out | cancelled | needs_approval`,
`needs_approval -> queued | cancelled`, and `failed | timed_out -> queued`.
Every initial task stays `accepted`, without an outbox entry, until an operator
assigns its profile and a trusted policy has been evaluated. When execution approval is required, a separate approval
must also be recorded; either decision can come first. Both decisions are
audited. The original envelope is not rewritten, so a worker must use
`assigned_worker_profile` returned by `claim_task`, not the envelope's requested
profile. Claims independently enforce profile and approval. Approval resumptions
do not consume the failure budget.
The default maximum is three failed or timed-out executions; after the limit is
reached, failure retries are refused. Recovery distinguishes an expired lease
from an expired hard deadline. Cancellation does not allow recovery or retry.
Claims, renewal and completion revalidate the active principal and bind the
worker ID and lease to `session_user`, principal UUID and fence. Revocation
blocks new claims, renewal and completion; recovery handles the expired lease.
A monotonically increasing fence prevents a stale lease from renewing or
completing after reassignment; it cannot reverse external side effects.

### Trusted intake policy

The envelope's optional approval flag can request extra approval but cannot
waive it. A trusted administrator configures policy per nonsecret `bot_ref` and
task type using `lab.set_intake_policy(bot_ref, task_type, enabled,
base_requires_approval, permission_rules)`. The JSON object must explicitly
contain a boolean approval rule for each permission in the task schema, with no
other keys. Approval is required when the base rule, any requested permission's
rule, or the envelope's stricter request is true. Do not treat the sample
permissions in tests as an approved operational policy.

Missing, disabled, incomplete or inapplicable policy cannot authorize execution:
the task remains accepted without a new outbox entry. After policy is configured,
an operator calls `reevaluate_task_policy`, confirms the profile and, when
required, separately approves execution. The caller must still validate the full
JSON Schema and authenticate the Telegram sender. Each intake principal has
exactly one administrator-assigned `intake_source`. `intake` checks the
authenticated `session_user` principal and exact source before deduplication.
An intake principal cannot substitute another source or bypass the mapping with
`SET ROLE`. An untrusted Telegram sender must not have database credentials:
the adapter must authenticate webhook delivery and authorize the sender/chat
before invoking intake. The version-controlled workflow now includes the
`lab.intake()` call; local import, credential binding, full-schema validation,
and live invocation remain unverified.

Policy changes must use `set_intake_policy`, not direct table writes. The
function records each version and locks against concurrent claims. It moves
affected accepted or queued tasks to accepted, clears their policy, profile and
approval decisions, and records the invalidation. Existing outbox rows remain as
delivery history. Re-evaluation and fresh operator decisions are required before
requeueing; only that requeue increments the dispatch generation. Dispatch
claims select only the current generation, so earlier pending rows cannot be
redriven or dispatched as current.

An already running task is not interrupted by a policy change. If it later
needs approval or a retry, an operator must re-evaluate the current policy and
confirm its profile before resumption; failure retries still use the existing
budget and delay. Stopping running work requires a separate authorized
cancellation procedure.

The outbox generation is **internal only**. The future dispatcher must send
exactly `task_id` and `schema_version`, never the envelope or generation.
The profile returned by `claim_outbox` is internal routing data and must not
be serialized into the notification. A future dispatcher and consumer must
route to a compatible profile and must not acknowledge a notification merely
because a different profile could not claim it; otherwise queued work can be
stranded. That routing and acknowledgement behavior is not yet implemented.
Sending and marking sent are not atomic: delivery can repeat. Any old delivery
may trigger a later eligible claim; PostgreSQL status, eligibility, leases and
fencing decide whether work starts. A recovery process must scan expired
database leases even if queue duplicates were acknowledged.
Outbox claims lock the task as well as the delivery row; cancellation and
dispatch claiming serialize. After a claim commits, cancellation or a policy
change cannot retract a send already in progress. `finish_outbox` records the
actual delivery outcome even if that generation has since become historical;
it does not authorize task execution. A stale message cannot claim an accepted
or cancelled task, but can wake a subsequently reauthorized queued task because
the two-field message deliberately carries no generation.

Each delivery claim counts as an attempt, including an expired claim. The
default is five attempts per cycle. Transient errors and expired claims use
equal jitter between half and all of `min(900, 30 * 2^(attempt-1))` seconds;
exhausted or permanent failures stay visible without changing task status.
Redrive resets the cycle count, retains lifetime attempts and can duplicate an
earlier successful but unacknowledged send. Task retries use the same jitter
formula and the requested delay as a lower bound. Outbox expiry processing
occurs when the future dispatcher calls `claim_outbox`; this repository does
not yet run that dispatcher.

## Migration and rollback

The migration is [001_task_persistence.sql](migrations/001_task_persistence.sql).
Apply it once, in order, to an explicitly chosen database with a dedicated
non-superuser object owner that is not a runtime identity. It creates `lab` and
fails if the schema already exists; investigate rather than overwriting it.
Before migration, a database administrator must revoke the owner's default
`PUBLIC` function execution, for example with
`ALTER DEFAULT PRIVILEGES FOR ROLE lab_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;`
using the actual owner role. The migration rejects an unsafe default or a
superuser, role-creating, database-creating, replication or RLS-bypassing owner,
including assumable roles with those attributes.
Run with `psql -X -v ON_ERROR_STOP=1` and stop on errors. No role, credential or
Azure resource is provisioned. The migration and grants must be reviewed before
any nonlocal use.

[grants.sql](grants.sql) expects separately provisioned `lab_intake`,
`lab_worker`, `lab_dispatcher`, `lab_recovery` and `lab_operator` group roles.
It also expects `lab_result_reader`. It grants function execution, not direct
table access. It checks each group for unexpected direct, inherited and
assumable permissions, ownership and owner-default grants, including for actual
login identities, and aborts its transaction if any check fails. A trusted
administrator must run `assert_runtime_logins` again in the same controlled
transaction after changes to group membership or privileges. New migrations
must revoke unwanted function execution and repeat the checks. Intake, worker,
dispatcher, recovery, operator and result-reader calls also validate their
principal and privileges.
These checks cannot prevent a trusted administrator from directly granting
table access or changing role membership outside that procedure. Ensure runtime identities
do not own objects, inherit broader rights or have superuser, database creation,
replication, schema creation or role-management privileges. The object owner and all roles able to create in
the trusted schema must be trusted. Only an authorized approval service or human
operator should receive `lab_operator`; the database cannot itself establish
that a human approved an action. Give mutually untrusted workers distinct
PostgreSQL login identities. Workers sharing a login are one trusted principal;
`SET ROLE` does not change `session_user`. Result access is per principal and task:
the operator must verify authorization before granting it. Do not use a shared
login to represent mutually untrusted requesters without a trusted gateway that
independently enforces requester authorization.

### Principal provisioning, revocation and restore

Only a trusted administrator may create roles, modify memberships, write
`lab.principals` or execute `lab.activate_principal`. Give every worker,
operator, intake integration, dispatcher, recovery process and result reader a unique principal UUID and a dedicated `NOLOGIN`
marker role named `lab_principal_` followed by the lowercase UUID without
hyphens. The marker must have exactly one direct login member, no membership
in another role, no administrative option and no explicit privileges or object
dependencies. A principal has exactly one login and, for workers, one authorized
profile. An intake principal must have precisely one `intake_source`; multiple
sources require separate principals and logins. Use distinct logins for workers
and operators. The database checks
these requirements, including indirect marker memberships, on activation and
on each protected call.

For the local Codex prototype, `ops/prepare-coding-worker.sql` is an
administrator-run preparation script. It creates a unique disabled worker
login/principal, grants only the existing `lab_worker` group, sets an
approval-required `telegram-primary` / `coding` policy with explicit rules for
all seven permission names, and verifies runtime login classification. It
does not set a password, activate the principal or open the runtime gate.
After the script commits successfully, set the login password separately at a
psql prompt with `\password lab_worker_coding`; psql hides both entries. A
password mismatch is handled before psql sends an `ALTER ROLE`, so retry only
that password command. Do not rerun the preparation script if its role,
principal or policy postconditions already exist.

If an earlier version of the script stopped at the password prompt while
inside its transaction, run `ROLLBACK;` before inspecting state. Then verify
the gate and these nonsecret objects before deciding whether preparation can
be retried:

```sql
SELECT is_open FROM lab.runtime_control WHERE singleton;
SELECT rolname, rolcanlogin FROM pg_roles
WHERE rolname IN ('lab_worker_coding', 'lab_principal_744ba08ad17b443f9be2e454b2ac7a62');
SELECT principal_id, login_name, runtime_profiles, worker_profile, enabled,
       bound_login_oid IS NOT NULL AS login_bound
FROM lab.principals WHERE login_name = 'lab_worker_coding';
SELECT bot_ref, task_type, version, enabled, base_requires_approval
FROM lab.intake_policies WHERE bot_ref = 'telegram-primary' AND task_type = 'coding';
```

Review the preparation script and verify all postconditions before a separate
controlled-test plan.

In one administrator-controlled transaction, create the marker, grant the
appropriate runtime groups and marker to the login, insert the principal with
`enabled = false` and an `intake_source` when applicable, call
`lab.activate_principal(principal_id)`, and run
`lab.assert_runtime_logins` with the six actual group names before committing.
Activation validates the binding and records the current login OID only as a
local recreation guard; result grants and lease identities use the durable UUID,
not that OID. Do not copy or reuse marker roles between principals.

To revoke access, first set `enabled = false, bound_login_oid = NULL` for the
principal in a transaction, then revoke its marker membership. Protected calls
hold a shared lock on the principal row, so this update waits for in-flight
protected transactions. Apply the same ordering for role or profile changes.
The administrator must coordinate and validate all role and ACL changes; do
not grant direct table privileges to runtime identities.

Before dropping or recreating a login, the administrator must revoke its
principal as described above. Dropping the login removes its marker membership;
a changed login OID is an additional guard against accidental reuse, not a
durable identity or a substitute for revocation. Verify the replacement login,
rebind its marker and explicitly call `activate_principal` again. The UUID and
its task result grants remain intact unless separately revoked.

New installations start quarantined. After **every** logical or physical
restore, an administrator must:

1. Block runtime connectivity before exposing the restored database. Isolate
   the original runtime and any restored workers. PostgreSQL cannot reliably
   detect all physical restores; a restored open gate may still be open.
2. While connectivity is blocked, call `SELECT lab.quarantine_runtime();` as
   the trusted owner/administrator and commit. This closes the database gate,
   waits for in-flight guarded transactions and disables every principal.
3. Check restored policies against an independently trusted current policy and
   apply any changes using `lab.set_intake_policy`. Check each login, UUID,
   source/profile, marker membership, runtime grants and ownership; explicitly
   rebind marker roles as needed. PostgreSQL roles are cluster-wide, so use an
   isolated restore cluster or coordinate an outage.
4. Wait for any restored running leases to expire. While quarantined, an
   administrator can call `SELECT lab.recover_quarantined_task('<task-uuid>');`
   for each expired lease; it rejects live leases and is not granted to runtime
   roles. Reopening fails while any task is running.
5. Explicitly call `lab.activate_principal('<principal-uuid>')` only for each
   identity verified in step 3. Other principals remain disabled.
6. Call `lab.open_runtime(expected_principals, expected_policies, groups)` with
   independently verified JSON arrays and the six runtime group names in
   intake, worker, dispatcher, recovery, operator and result-reader order.
   The principal array is sorted by UUID and contains objects with
   `principal_id`, `login_name`, `runtime_profiles`, `worker_profile`,
   `intake_source` and `enabled`. The policy array is sorted by `bot_ref`,
   `task_type` and contains `bot_ref`, `task_type`, `version`, `enabled`,
   `base_requires_approval` and `permission_rules`. Include disabled entries
   and JSON nulls. The function compares the complete manifests and validates
   memberships before opening. Do not construct the trusted expected manifests
   solely by copying the restored database.
7. If any verification, activation, lease recovery or opening fails, keep
   connectivity blocked and the gate closed; investigate and repeat the checks.
   Once the transaction commits successfully, verify the audit events and only
   then reopen runtime connectivity.

Quarantine and reopening are audited. Runtime calls cannot open the gate or
modify the bindings. Never trust a restored OID, membership or enabled flag as
proof of identity.
A point-in-time restore can roll back fencing counters; monotonicity across
restore requires an external recovery epoch or other independently enforced
fencing. Database leases alone cannot undo work performed before the restore.

[001_task_persistence.rollback.sql](migrations/001_task_persistence.rollback.sql)
**drops the entire `lab` schema and all task data**. It uses explicit
`DROP ... RESTRICT` operations in one transaction and checks the migration's
attached-object baseline first. Unexpected attached objects, schema objects or
external dependencies abort the rollback without partial removal. The baseline
uses local catalog identifiers: a restore or object rebuild can conservatively
block rollback and requires investigation, not bypassing the check. Stop all clients, verify
the target database and dependencies, take and verify an appropriate backup,
and obtain approval before running it. It does not roll back external queue
messages or remove group roles. Restore from backup if data must be recovered.
The test runner executes this rollback only in its own newly created temporary
database.

## Local validation

With the existing local Compose PostgreSQL container already running, from the
repository root:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\orchestrator\database\tests\run-local.ps1
```

The execution-policy option applies only to that PowerShell process. The
container name can be supplied with `-Container`. Confirm the Docker context is
local before running. The script uses the PostgreSQL user configured **inside**
the container, creates a uniquely named temporary database, tests migration,
constraints, idempotency, identity recreation, simulated restore quarantine,
policy enforcement and concurrent policy changes, source impersonation,
quarantine and reactivation, profile authorization, revocation, fencing,
leases, cancellation races, outbox, privileges and concurrent
operations, runs rollback, and drops its temporary
database and uniquely named test roles. It
requires local `CREATEDB` and `CREATEROLE` privileges; it does not print
credentials. It does not use or alter the n8n database and does not start
containers. No Azure service or actual queue is tested.
