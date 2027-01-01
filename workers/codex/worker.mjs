import { createHash } from 'node:crypto';
import { isDeepStrictEqual } from 'node:util';
import { diagnostic, failure } from './diagnostics.mjs';

export const objective =
  'Implement a pure JavaScript function that validates HTTPS portfolio project URLs. Include unit tests. Do not modify existing files, access GitHub or deploy anything.';
export const scope = {
  project_id: 'personal-ai-builder-lab',
  repository: 'alexandruPescaru/personal-ai-builder-lab',
  base_branch: 'project-orchestrator-dev',
};
export const trustedTests = [
  "import test from 'node:test';",
  "import assert from 'node:assert/strict';",
  "import {isValidPortfolioUrl as valid} from './validate-project-url.mjs';",
  "test('HTTPS project', () => assert.equal(valid('https://example.org/project'), true));",
  "test('HTTP rejected', () => assert.equal(valid('http://example.org/project'), false));",
  "test('missing host rejected', () => assert.equal(valid('https://'), false));",
].join('\n');

export const limits = {
  seconds: 180,
  lease: 60,
  calls: 1,
  harnessSha256: createHash('sha256').update(trustedTests).digest('hex'),
  image: 'node:20-alpine',
  files: ['acceptance/validate-project-url.mjs', 'acceptance/validate-project-url.test.mjs'],
};
export const retention = Object.freeze({
  storage: 'windows-dpapi-user-v1',
  lifetimeSeconds: 86400,
  maxFileBytes: 32768,
  maxBundleBytes: 262144,
  quotaBytes: 16777216,
  tests: 'portfolio-url-v2',
  scanner: 'js-local-v2',
  changes: 'add-only',
});
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
export function check(ok) {
  if (!ok) throw new Error('Local execution refused');
}

export function review(id, snapshot, base, expiry) {
  const { envelope: e, policy } = snapshot;
  const local = snapshot.source === 'operator-local';
  check(local || snapshot.source === undefined);
  check(uuid.test(id) && uuid.test(e.correlation_id) && /^[1-9]\d*$/.test(policy));
  check(/^[0-9a-f]{40}$/.test(base) && Number.isSafeInteger(expiry));
  const envelope = {
    schema_version: '1.0',
    task_id: id,
    correlation_id: e.correlation_id,
    created_at: new Date(e.created_at).toISOString(),
    requested_by: local ? 'local:authorized-operator' : 'telegram:authorized-operator',
    task_type: 'coding',
    objective,
    context: scope,
    worker_profile: 'coding',
    execution_mode: 'autonomous',
    timeout_seconds: 1800,
    permissions: ['repo:read', 'repo:branch-write', 'model:inference'],
    approval: { required_before_execution: true },
  };
  const retain = e.permissions?.includes('artifact:write');
  if (local) check(retain);
  if (retain) envelope.permissions.push('artifact:write');
  check(isDeepStrictEqual(envelope, e));
  const plan = { version: retain ? 2 : 1, envelope, policy, base, expiry, limits };
  if (local) {
    plan.version = 3;
    plan.source = snapshot.source;
  }
  if (retain) plan.retention = retention;
  const digest = createHash('sha256').update(JSON.stringify(plan)).digest('hex');
  return { ...plan, digest };
}

export async function submit(db, id) {
  check(uuid.test(id));
  const result = await db.query('SELECT lab_local.submit($1) AS created', [id]);
  check(typeof result.rows[0].created === 'boolean');
  return { id, created: result.rows[0].created };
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
  artifacts,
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
  try {
    await db.query('BEGIN');
  } catch {
    throw failure('CLAIM');
  }
  let claim, plan;
  try {
    const result = await db.query('SELECT lab_local.claim($1,$2) AS receipt', [id, digest]);
    claim = result.rows[0].receipt;
    check(claim.profile === 'coding' && claim.worker === 'lab_worker_coding' && claim.fence === '1');
    plan = review(id, claim.snapshot, base, claim.expiry);
    check(plan.digest === digest);
    if (plan.retention) check(artifacts);
    stop.throwIfAborted();
    await db.query('COMMIT');
  } catch {
    try {
      await db.query('ROLLBACK');
    } catch {
      /* Connection may already be gone. */
    }
    throw failure('CLAIM');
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
  let stage = 'PREPARE';
  let problem;
  let staged;
  try {
    await renew();
    stop.throwIfAborted();
    if (plan.retention) await artifacts.prepare(plan);
    stop.throwIfAborted();
    stage = 'GENERATE';
    const output = await generate(stop, plan.retention);
    stop.throwIfAborted();
    stage = 'OUTPUT_SHAPE';
    check(Object.keys(output).length === 1 && Object.hasOwn(output, 'module'));
    const files = { module: output.module, tests: trustedTests };
    for (const value of Object.values(files)) {
      check(
        typeof value === 'string' &&
          value.trim() &&
          !value.includes('\0') &&
          Buffer.byteLength(value) <= 32768,
      );
    }
    Object.freeze(files);
    stage = 'INSPECT';
    if (plan.retention) await artifacts.inspect(plan, files);
    stop.throwIfAborted();
    stage = 'VALIDATE';
    const evidence = await validate(files, stop);
    stop.throwIfAborted();
    stage = 'PACKAGE';
    if (plan.retention) staged = await artifacts.stage(plan, claim.fence, files, evidence);
    stop.throwIfAborted();
    status = 'succeeded';
  } catch (error) {
    problem = diagnostic(error, stage);
  } finally {
    clearInterval(timer);
    await pending;
  }
  async function discard() {
    try {
      await artifacts.discard(staged);
    } catch {
      throw failure('DISCARD');
    }
  }
  if (staged && stop.aborted) {
    await discard();
    staged = undefined;
  }
  if (controller.signal.aborted) throw failure('LEASE');
  if (stop.aborted) {
    status = signal?.aborted ? 'cancelled' : 'timed_out';
    problem = diagnostic(null, signal?.aborted ? 'CANCELLED' : 'DEADLINE');
  }
  const result = {
    schema_version: '1.0',
    task_id: id,
    worker_id: claim.worker,
    completed_at: new Date().toISOString(),
    status,
    summary: status === 'succeeded' ? 'Disposable URL checks passed.' : 'Disposable execution stopped.',
    metrics: { duration_seconds: (performance.now() - start) / 1000 },
  };
  // An ambiguous commit leaves a sealed, invisible package until expiry.
  if (staged && status === 'succeeded') result.artifacts = [staged.reference];
  if (problem) result.error = problem;
  let accepted;
  try {
    const completion = await db.query('SELECT lab.complete_task($1,session_user::text,$2,$3) AS ok', [
      ...keys,
      JSON.stringify(result),
    ]);
    accepted = completion.rows[0]?.ok;
  } catch {
    throw failure('COMPLETION_UNKNOWN');
  }
  if (accepted === false) {
    if (staged) await discard();
    throw failure('COMPLETION_DENIED');
  }
  if (accepted !== true) throw failure('COMPLETION_UNKNOWN');
  if (problem) return { id, status, error: problem };
  if (!staged) return { id, status };
  try {
    await artifacts.confirm(staged);
  } catch {
    throw failure('RECEIPT');
  }
  return { id, status, artifact: staged.reference };
}
