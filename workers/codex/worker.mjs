import { createHash } from 'node:crypto';
import { isDeepStrictEqual } from 'node:util';

export const objective =
  'Implement a pure JavaScript function that validates HTTPS portfolio project URLs. Include unit tests. Do not modify existing files, access GitHub or deploy anything.';
export const scope = {
  project_id: 'personal-ai-builder-lab',
  repository: 'alexandruPescaru/personal-ai-builder-lab',
  base_branch: 'project-orchestrator-dev',
};
export const limits = {
  seconds: 180,
  lease: 60,
  calls: 1,
  image: 'node:20-alpine',
  files: ['acceptance/validate-project-url.mjs', 'acceptance/validate-project-url.test.mjs'],
};
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
export function check(ok) {
  if (!ok) throw new Error('Local execution refused');
}

export function review(id, snapshot, base, expiry) {
  const { envelope: e, policy } = snapshot;
  check(uuid.test(id) && uuid.test(e.correlation_id) && /^[1-9]\d*$/.test(policy));
  check(/^[0-9a-f]{40}$/.test(base) && Number.isSafeInteger(expiry));
  const envelope = {
    schema_version: '1.0',
    task_id: id,
    correlation_id: e.correlation_id,
    created_at: new Date(e.created_at).toISOString(),
    requested_by: 'telegram:authorized-operator',
    task_type: 'coding',
    objective,
    context: scope,
    worker_profile: 'coding',
    execution_mode: 'autonomous',
    timeout_seconds: 1800,
    permissions: ['repo:read', 'repo:branch-write', 'model:inference'],
    approval: { required_before_execution: true },
  };
  check(isDeepStrictEqual(envelope, e));
  const plan = { version: 1, envelope, policy, base, expiry, limits };
  const digest = createHash('sha256').update(JSON.stringify(plan)).digest('hex');
  return { ...plan, digest };
}

export async function operator(db, id, base, approval) {
  check(uuid.test(id));
  const {
    rows: [row],
  } = await db.query(
    'SELECT lab_local.preview($1) AS snapshot, floor(extract(epoch FROM clock_timestamp()))::int AS now',
    [id],
  );
  const plan = review(id, row.snapshot, base, approval?.expiry ?? row.now + 300);
  if (!approval) return plan;
  check(plan.digest === approval.digest && plan.expiry > row.now && plan.expiry <= row.now + 300);
  const result = await db.query('SELECT lab_local.approve($1,$2,$3,$4) AS ok', [
    id,
    JSON.stringify(row.snapshot),
    plan.digest,
    plan.expiry,
  ]);
  check(result.rows[0]?.ok === true);
  return { approved: true, id, digest: plan.digest };
}

export async function execute({
  db,
  id,
  base,
  digest,
  generate,
  validate,
  signal,
  heartbeatMs = 15000,
  budgetMs = limits.seconds * 1000,
}) {
  check(uuid.test(id) && /^[a-f0-9]{64}$/.test(digest));
  const start = performance.now();
  const controller = new AbortController();
  const stop = AbortSignal.any([
    controller.signal,
    AbortSignal.timeout(budgetMs),
    ...(signal ? [signal] : []),
  ]);
  stop.throwIfAborted();
  await db.query('BEGIN');
  let claim;
  try {
    const result = await db.query('SELECT lab_local.claim($1,$2) AS receipt', [id, digest]);
    claim = result.rows[0].receipt;
    check(claim.profile === 'coding' && claim.worker === 'lab_worker_coding' && claim.fence === '1');
    check(review(id, claim.snapshot, base, claim.expiry).digest === digest);
    stop.throwIfAborted();
    await db.query('COMMIT');
  } catch (error) {
    await db.query('ROLLBACK');
    throw error;
  }

  const keys = [id, claim.fence];
  let pending;
  async function renew() {
    try {
      const result = await db.query('SELECT lab.renew_lease($1,session_user::text,$2,60) AS ok', keys);
      check(result.rows[0]?.ok === true);
    } catch {
      controller.abort();
    }
  }
  const timer = setInterval(() => {
    pending ??= renew().finally(() => {
      pending = undefined;
    });
  }, heartbeatMs);
  let status = 'failed';
  try {
    await renew();
    stop.throwIfAborted();
    const files = await generate(stop);
    stop.throwIfAborted();
    check(Object.keys(files).sort().join(',') === 'module,tests');
    for (const value of Object.values(files)) {
      check(
        typeof value === 'string' &&
          value.trim() &&
          !value.includes('\0') &&
          Buffer.byteLength(value) <= 32768,
      );
    }
    await validate(files, stop);
    status = 'succeeded';
  } catch {
    // Never persist model text, subprocess output or exception details.
  } finally {
    clearInterval(timer);
    await pending;
  }
  controller.signal.throwIfAborted();
  if (stop.aborted) status = signal?.aborted ? 'cancelled' : 'timed_out';
  const result = {
    schema_version: '1.0',
    task_id: id,
    worker_id: claim.worker,
    completed_at: new Date().toISOString(),
    status,
    summary: status === 'succeeded' ? 'Disposable URL checks passed.' : 'Disposable execution stopped.',
    metrics: { duration_seconds: (performance.now() - start) / 1000 },
  };
  const completion = await db.query('SELECT lab.complete_task($1,session_user::text,$2,$3) AS ok', [
    ...keys,
    JSON.stringify(result),
  ]);
  check(completion.rows[0]?.ok === true);
  return { id, status };
}
