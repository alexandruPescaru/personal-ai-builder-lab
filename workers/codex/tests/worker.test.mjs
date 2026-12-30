import assert from 'node:assert/strict';
import test from 'node:test';
import { setTimeout as wait } from 'node:timers/promises';
import { execute, review, objective, scope } from '../worker.mjs';
import { cleanEnv } from '../sandbox.mjs';

const id = '814c0022-7bae-4b5f-b55c-7bdd87e82a0c';
const base = '1'.repeat(40);
const expiry = 1900000000;
const envelope = {
  schema_version: '1.0',
  task_id: id,
  correlation_id: 'f9f9826e-1d3f-4be2-8839-91a00dd437cb',
  created_at: '2026-01-01T00:00:00.000Z',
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
const snapshot = { envelope, policy: '1' };
const { digest } = review(id, snapshot, base, expiry);
test('review binds exact Telegram scope, policy, permissions, base and deadline', () => {
  for (const change of [
    { objective: 'run a command' },
    { worker_profile: 'light' },
    { requested_by: 'other' },
    { context: { ...scope, base_branch: 'main' } },
    { approval: { required_before_execution: false } },
    { permissions: [...envelope.permissions, 'repo:branch-write'] },
    { permissions: ['repo:read'] },
    { permissions: [...envelope.permissions, 'repo:pull-request'] },
    { extra: true },
  ])
    assert.throws(() => review(id, { ...snapshot, envelope: { ...envelope, ...change } }, base, expiry));
  assert.notEqual(review(id, snapshot, '2'.repeat(40), expiry).digest, digest);
  assert.notEqual(review(id, snapshot, base, expiry + 1).digest, digest);
  assert.notEqual(review(id, { ...snapshot, policy: '2' }, base, expiry).digest, digest);
});

function fixture({ receipt = {}, renew = () => true, complete = true } = {}) {
  const calls = [];
  const db = {
    async query(sql, args) {
      calls.push({ sql, args });
      if (sql.includes('local.claim'))
        return {
          rows: [
            {
              receipt: {
                worker: 'lab_worker_coding',
                profile: 'coding',
                snapshot,
                expiry,
                fence: '1',
                ...receipt,
              },
            },
          ],
        };
      if (sql.includes('renew_lease')) return { rows: [{ ok: renew() }] };
      if (sql.includes('complete_task')) return { rows: [{ ok: complete }] };
    },
  };
  return {
    calls,
    db,
    id,
    base,
    digest,
    generate: async () => ({ module: 'source', tests: 'tests' }),
    validate: async () => {},
  };
}
test('wrong claim rolls back before generation', async () => {
  for (const receipt of [
    { profile: 'light' },
    { worker: 'other' },
    { fence: '2' },
    { expiry: expiry + 1 },
  ]) {
    const f = fixture({ receipt });
    await assert.rejects(execute(f));
    assert.equal(f.calls.at(-1).sql, 'ROLLBACK');
  }
});
test('failed renewal interrupts generation and suppresses completion', async () => {
  let renewals = 0;
  const f = fixture({ renew: () => ++renewals === 1 });
  await assert.rejects(
    execute({ ...f, heartbeatMs: 5, generate: (signal) => wait(500, null, { signal }) }),
  );
  assert.equal(renewals, 2);
  assert.ok(!f.calls.some((c) => c.sql.includes('complete_task')));
});
test('deadline and stale completion fail closed', async () => {
  const f = fixture();
  const result = await execute({
    ...f,
    budgetMs: 10,
    generate: (signal) => wait(500, null, { signal }),
  });
  assert.equal(result.status, 'timed_out');
  assert.deepEqual(f.calls.at(-1).args.slice(0, 2), [id, '1']);
  await assert.rejects(execute(fixture({ complete: false })));
});
test('invalid artifacts never reach validation or persisted output', async () => {
  for (const files of [
    { module: 'secret', tests: 'x', path: '../x' },
    { module: 'secret', tests: '' },
    { module: 'secret', tests: 'a'.repeat(32769) },
    null,
  ]) {
    const f = fixture();
    let ran = false;
    const result = await execute({
      ...f,
      generate: async () => files,
      validate: async () => {
        ran = true;
      },
    });
    assert.equal(result.status, 'failed');
    assert.equal(ran, false);
    assert.ok(!JSON.stringify(f.calls).includes('secret'));
  }
});
test('child environment excludes credentials', () => {
  process.env.LAB_OPERATOR_DATABASE_URL = 'fixture';
  process.env.GITHUB_TOKEN = 'fixture';
  assert.equal(cleanEnv().LAB_OPERATOR_DATABASE_URL, undefined);
  assert.equal(cleanEnv().GITHUB_TOKEN, undefined);
});
