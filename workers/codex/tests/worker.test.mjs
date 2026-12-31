import assert from 'node:assert/strict';
import test from 'node:test';
import { setTimeout as wait } from 'node:timers/promises';
import { execute, review, objective, scope } from '../worker.mjs';
import { cleanEnv, readResponse } from '../sandbox.mjs';
import { diagnostic, failure } from '../diagnostics.mjs';
import { inspectFiles } from '../artifact-source.mjs';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';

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
test('operator-local review binds the authenticated requester, source and retention grant', () => {
  const local = {
    ...snapshot,
    source: 'operator-local',
    envelope: {
      ...envelope,
      requested_by: 'local:authorized-operator',
      permissions: [...envelope.permissions, 'artifact:write'],
    },
  };
  const plan = review(id, local, base, expiry);
  assert.equal(plan.version, 3);
  assert.equal(plan.source, local.source);
  assert.ok(plan.retention);
  assert.notEqual(plan.digest, digest);
  for (const invalid of [
    { ...local, source: undefined },
    { ...local, source: 'untrusted' },
    { ...local, envelope: { ...local.envelope, requested_by: envelope.requested_by } },
    { ...local, envelope: { ...local.envelope, permissions: envelope.permissions } },
    {
      ...local,
      envelope: { ...local.envelope, permissions: [...local.envelope.permissions, 'artifact:write'] },
    },
  ])
    assert.throws(() => review(id, invalid, base, expiry));
});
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
    await assert.rejects(execute(f), { message: 'CODING_CLAIM' });
    assert.equal(f.calls.at(-1).sql, 'ROLLBACK');
  }
});
test('failed renewal interrupts generation and suppresses completion', async () => {
  let renewals = 0;
  const f = fixture({ renew: () => ++renewals === 1 });
  await assert.rejects(
    execute({ ...f, heartbeatMs: 5, generate: (signal) => wait(500, null, { signal }) }),
    { message: 'CODING_LEASE' },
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
  assert.equal(result.error.code, 'CODING_DEADLINE');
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
    assert.equal(result.error.code, 'CODING_OUTPUT_SHAPE');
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

function retainingFixture(options = {}) {
  const requests = [];
  const snapshot = {
    policy: '1',
    envelope: { ...envelope, permissions: [...envelope.permissions, 'artifact:write'] },
  };
  const plan = review(id, snapshot, base, expiry);
  const f = fixture({ ...options, receipt: { snapshot } });
  const reference = {
    name: 'review-v1',
    uri: 'lab-local:' + id,
    content_type: 'application/octet-stream',
    size_bytes: 123,
    sha256: 'b'.repeat(64),
  };
  const artifacts = {
    prepare() {},
    inspect() {
      requests.push('inspect');
    },
    async stage() {
      requests.push('stage');
      return { reference };
    },
    async confirm() {
      requests.push('confirm');
    },
    async discard() {
      requests.push('discard');
    },
  };
  return { ...f, artifacts, requests, reference, digest: plan.digest, plan };
}
test('legacy approval produces no artifacts, opt-in changes digest and requires a store', async () => {
  const f = retainingFixture();
  assert.equal(f.plan.version, 2);
  assert.notEqual(f.digest, digest);
  const legacy = await execute({ ...fixture(), artifacts: f.artifacts });
  assert.equal(legacy.artifact, undefined);
  assert.deepEqual(f.requests, []);
  await assert.rejects(execute({ ...f, artifacts: undefined }));
  assert.equal(f.calls.at(-1).sql, 'ROLLBACK');
  await assert.rejects(execute({ ...f, digest }));
  assert.deepEqual(f.requests, []);
});
test('fenced commit anchors only an opaque reference before confirmation', async () => {
  const f = retainingFixture();
  const query = f.db.query.bind(f.db);
  f.db.query = async (sql, args) => {
    if (sql.includes('complete_task')) {
      f.requests.push('commit');
      const result = JSON.parse(args[2]);
      assert.deepEqual(result.artifacts, [f.reference]);
      assert.ok(!args[2].includes('source'));
    }
    return query(sql, args);
  };
  assert.deepEqual((await execute(f)).artifact, f.reference);
  assert.deepEqual(f.requests, ['inspect', 'stage', 'commit', 'confirm']);
});
test('stale fence or cancellation discards package, ambiguous commit stays invisible', async () => {
  const stale = retainingFixture({ complete: false });
  await assert.rejects(execute(stale), { message: 'CODING_COMPLETION_DENIED' });
  assert.deepEqual(stale.requests, ['inspect', 'stage', 'discard']);
  const cancelled = retainingFixture();
  const ctrl = new AbortController();
  const stage = cancelled.artifacts.stage;
  cancelled.artifacts.stage = async () => {
    ctrl.abort();
    return stage();
  };
  assert.equal((await execute({ ...cancelled, signal: ctrl.signal })).status, 'cancelled');
  assert.deepEqual(cancelled.requests, ['inspect', 'stage', 'discard']);
  assert.equal(JSON.parse(cancelled.calls.at(-1).args[2]).artifacts, undefined);
  assert.equal(JSON.parse(cancelled.calls.at(-1).args[2]).error.code, 'CODING_CANCELLED');
  const uncertain = retainingFixture();
  const query = uncertain.db.query.bind(uncertain.db);
  uncertain.db.query = async (sql, args) => {
    if (sql.includes('complete_task')) throw Error('response lost');
    return query(sql, args);
  };
  await assert.rejects(execute(uncertain), { message: 'CODING_COMPLETION_UNKNOWN' });
  assert.deepEqual(uncertain.requests, ['inspect', 'stage']);
});
test('scan, validation and storage faults never attach content or a success receipt', async () => {
  for (const fault of ['inspect', 'validate', 'stage']) {
    const f = retainingFixture();
    const fail = async () => {
      throw Error('fixture secret');
    };
    if (fault === 'validate') f.validate = fail;
    else f.artifacts[fault] = fail;
    assert.equal((await execute(f)).status, 'failed');
    assert.ok(!f.requests.includes('confirm'));
    assert.ok(!JSON.stringify(f.calls).includes('fixture secret'));
    assert.equal(JSON.parse(f.calls.at(-1).args[2]).artifacts, undefined);
  }
});

test('untrusted diagnostics cannot inject codes, details or retry instructions', async () => {
  const poison = new Proxy(
    {},
    {
      get() {
        throw Error('must not inspect');
      },
    },
  );
  assert.deepEqual(diagnostic(poison, 'CANARY'), { code: 'CODING_UNKNOWN', retryable: false });
  assert.equal(diagnostic(failure('CANARY'), 'CLAIM').code, 'CODING_UNKNOWN');
  for (const [name, code] of Object.entries({
    prepare: 'PREPARE',
    generate: 'GENERATE',
    inspect: 'INSPECT',
    validate: 'VALIDATE',
    stage: 'PACKAGE',
  })) {
    const f = retainingFixture();
    const fault = async () => {
      throw {
        code: 'CODING_RECEIPT',
        message: 'CANARY',
        retryable: true,
        stderr: 'CANARY',
        cause: poison,
      };
    };
    if (name === 'generate' || name === 'validate') f[name] = fault;
    else f.artifacts[name] = fault;
    const result = await execute(f);
    const saved = JSON.parse(f.calls.at(-1).args[2]);
    assert.deepEqual(result.error, { code: 'CODING_' + code, retryable: false });
    assert.deepEqual(saved.error, result.error);
    assert.ok(!JSON.stringify([result, saved]).includes('CANARY'));
    assert.equal(saved.artifacts, undefined);
    assert.equal(f.calls.filter((c) => c.sql.includes('complete_task')).length, 1);
  }
});

test('missing, oversized and malformed responses are distinct from source rejection', async (t) => {
  const dir = await mkdtemp(path.join(tmpdir(), 'lab-diagnostic-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const output = path.join(dir, 'response.json');
  for (const [input, code] of [
    [null, 'OUTPUT_READ'],
    ['x'.repeat(98305), 'OUTPUT_READ'],
    ['CANARY', 'OUTPUT_JSON'],
    [JSON.stringify({ module: 'export const ok=true;', tests: '// CANARY' }), 'TEST_SCAN'],
  ]) {
    if (input !== null) await writeFile(output, input);
    const f = retainingFixture();
    f.generate = () => readResponse(output);
    f.artifacts.inspect = (_, files) => inspectFiles(files);
    assert.deepEqual((await execute(f)).error, { code: 'CODING_' + code, retryable: false });
    assert.ok(!JSON.stringify(f.calls).includes('CANARY'));
  }
});

test('uncertain completion and missing receipt do not cause a second completion or discard', async () => {
  for (const code of ['COMPLETION_UNKNOWN', 'RECEIPT']) {
    const f = retainingFixture();
    const query = f.db.query;
    f.db.query = async (sql, args) => {
      const result = await query(sql, args);
      return code === 'COMPLETION_UNKNOWN' && sql.includes('complete_task') ? { rows: [] } : result;
    };
    f.artifacts.confirm = async () => {
      throw Error('CANARY');
    };
    await assert.rejects(execute(f), { message: 'CODING_' + code });
    assert.equal(f.calls.filter((c) => c.sql.includes('complete_task')).length, 1);
    assert.ok(!f.requests.includes('discard'));
    const record = JSON.parse(f.calls.at(-1).args[2]);
    assert.equal(record.status, 'succeeded');
    assert.equal(record.error, undefined);
  }
});
