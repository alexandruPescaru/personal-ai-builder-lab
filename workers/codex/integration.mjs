import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn, execFileSync as exec } from 'node:child_process';
import { createInterface } from 'node:readline';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { operator, execute, objective, scope, submit } from './worker.mjs';
import { validate, cleanEnv, dockerHost } from './sandbox.mjs';
import { artifacts } from './artifacts.mjs';
import { disposable, exerciseDelivery } from './fixtures.mjs';

// Ignore remote Docker contexts and all operator/worker connection settings.
process.env = { ...cleanEnv(), DOCKER_HOST: dockerHost };

const source = fileURLToPath(new URL('../../', import.meta.url));
const box = 'lab-b-' + randomUUID();
const rejectSource = process.argv.includes('--failure');
const local = rejectSource || process.argv.includes('--local');
const retain = local || process.argv.includes('--artifacts');
let fixture;
exec(
  'docker',
  [
    'run',
    '-d',
    '--rm',
    '--pull=never',
    '--network',
    'none',
    '--name',
    box,
    '--tmpfs',
    '/var/lib/postgresql/data',
    '-e',
    'POSTGRES_HOST_AUTH_METHOD=trust',
    'postgres:16-alpine',
    'timeout',
    '180',
    'docker-entrypoint.sh',
    'postgres',
  ],
  { timeout: 15000 },
);
try {
  for (let i = 0; i < 40; i++) {
    try {
      exec('docker', ['exec', box, 'pg_isready', '-h', '127.0.0.1'], { stdio: 'ignore', timeout: 3000 });
      break;
    } catch {
      await new Promise((resolve) => setTimeout(resolve, 250));
    }
  }
  const { principals, policies } = {
    principals: [
      {
        principal_id: '10000000-0000-4000-8000-000000000001',
        login_name: 'lab_worker_coding',
        runtime_profiles: ['worker'],
        worker_profile: 'coding',
        intake_source: null,
        enabled: false,
      },
      {
        principal_id: '10000000-0000-4000-8000-000000000002',
        login_name: 'lab_telegram_intake',
        runtime_profiles: ['intake'],
        worker_profile: null,
        intake_source: 'telegram-primary',
        enabled: true,
      },
      {
        principal_id: '10000000-0000-4000-8000-000000000003',
        login_name: 'lab_operator_login',
        runtime_profiles: ['operator'],
        worker_profile: null,
        intake_source: null,
        enabled: false,
      },
    ],
    policies: [
      {
        bot_ref: 'telegram-primary',
        task_type: 'coding',
        version: 1,
        enabled: true,
        base_requires_approval: true,
        permission_rules: {
          'repo:read': true,
          'web:research': false,
          'artifact:read': false,
          'artifact:write': false,
          'model:inference': true,
          'repo:branch-write': true,
          'repo:pull-request': false,
        },
      },
      {
        bot_ref: 'telegram-primary',
        task_type: 'research',
        version: 1,
        enabled: true,
        base_requires_approval: true,
        permission_rules: {
          'repo:read': true,
          'web:research': true,
          'artifact:read': true,
          'artifact:write': true,
          'model:inference': true,
          'repo:branch-write': true,
          'repo:pull-request': true,
        },
      },
    ],
  };
  const read = (p) => fs.readFileSync(path.join(source, p), 'utf8');
  const run = (exe, args, opts = {}) =>
    exec(exe, args, {
      encoding: 'utf8',
      timeout: 12000,
      windowsHide: true,
      stdio: ['pipe', 'pipe', 'pipe'],
      ...opts,
    }).trim();
  const sql = (input, user = 'postgres') =>
    run(
      'docker',
      ['exec', '-i', box, 'psql', '-U', user, '-d', 'postgres', '-XAtq', '-v', 'ON_ERROR_STOP=1'],
      { input },
    );
  assert.equal(run('docker', ['inspect', box, '--format', '{{.HostConfig.NetworkMode}}']), 'none');
  const q = (s) => "'" + String(s).replaceAll("'", "''") + "'";
  const json = (x) => q(JSON.stringify(x)) + '::jsonb';
  const groups = [
    'lab_intake',
    'lab_worker',
    'lab_dispatcher',
    'lab_recovery',
    'lab_operator',
    'lab_result_reader',
  ];
  const role = (p) => 'lab_' + p.runtime_profiles[0];
  sql(
    'CREATE ROLE lab_owner; GRANT CREATE ON DATABASE postgres TO lab_owner; ALTER DEFAULT PRIVILEGES FOR ROLE lab_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;' +
      groups.map((g) => 'CREATE ROLE ' + g + ';').join(''),
  );
  sql('SET ROLE lab_owner;\n' + read('orchestrator/database/migrations/001_task_persistence.sql'));
  sql('SET ROLE lab_owner;\n' + read('orchestrator/database/grants.sql'));
  sql('SET ROLE lab_owner;\n' + read('workers/codex/local-bridge.sql'));
  for (const p of principals) {
    const marker = 'lab_principal_' + p.principal_id.replaceAll('-', '');
    sql(
      'CREATE ROLE ' +
        marker +
        ';CREATE ROLE ' +
        p.login_name +
        ' LOGIN CONNECTION LIMIT 1 IN ROLE ' +
        role(p) +
        ',' +
        marker +
        '; INSERT INTO lab.principals(principal_id,login_name,runtime_profiles,worker_profile,intake_source,enabled) SELECT principal_id,login_name,runtime_profiles,worker_profile,intake_source,false FROM jsonb_populate_record(NULL::lab.principals,' +
        json(p) +
        ');',
    );
  }
  if (local)
    policies.unshift({
      ...policies[0],
      bot_ref: 'operator-local',
      permission_rules: { ...policies[0].permission_rules, 'artifact:write': true },
    });
  for (const p of policies.filter((p) => p.bot_ref === 'telegram-primary'))
    sql(
      'SELECT lab.set_intake_policy(' +
        q(p.bot_ref) +
        ',' +
        q(p.task_type) +
        ',true,true,' +
        json(p.permission_rules) +
        ');',
    );
  const configure = (enabled) =>
    sql('SET ROLE lab_owner; SELECT lab_local.configure_intake(' + enabled + ')');
  if (local) {
    sql('SET ROLE lab_owner;\n' + read('workers/codex/local-bridge.sql'));
    assert.equal(configure(true), '1');
  }
  function activate(profile) {
    const records = principals.map((p) => ({ ...p, enabled: p.runtime_profiles[0] === profile }));
    const p = records.find((p) => p.enabled);
    sql(
      'BEGIN;SELECT lab.quarantine_runtime();SELECT lab.activate_principal(' +
        q(p.principal_id) +
        ');SELECT lab.open_runtime(' +
        json(records) +
        ',' +
        json(policies) +
        ',ARRAY[' +
        groups.map(q).join(',') +
        ']::name[]);COMMIT;',
    );
    assert.equal(
      sql('SELECT login_name FROM lab.principals WHERE enabled OR bound_login_oid IS NOT NULL'),
      p.login_name,
    );
  }

  const id = randomUUID(),
    env = {
      schema_version: '1.0',
      task_id: id,
      correlation_id: randomUUID(),
      created_at: new Date().toISOString(),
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
  if (retain) env.permissions.push('artifact:write');
  const worker = 'lab_worker_coding',
    op = 'lab_operator_login';
  activate('intake');
  const intake = "SELECT * FROM lab.intake('telegram-primary',1," + json(env) + ',1)';
  if (local) {
    const request = (key) => 'SELECT lab_local.submit(' + q(key) + ')';
    assert.throws(() => sql(request(id), 'lab_telegram_intake'), /permission denied/);
    const spoof = { ...env, task_id: randomUUID(), requested_by: 'local:authorized-operator' };
    sql("SELECT * FROM lab.intake('telegram-primary',1," + json(spoof) + ',1)', 'lab_telegram_intake');
    activate('operator');
    const preview = (key) => 'SELECT lab_local.preview(' + q(key) + ')';
    assert.throws(() => sql(request(spoof.task_id), op), /another source/);
    assert.throws(() => sql(preview(spoof.task_id), op), /invalid task provenance/);
    sql('SELECT lab.cancel_task(' + q(spoof.task_id) + ')', op);
    const abandoned = randomUUID();
    assert.equal(sql(request(abandoned), op), 't');
    assert.throws(() => sql(request(id), op), /not isolated/);
    assert.throws(() => sql('SELECT lab_local.configure_intake(false)', op), /permission denied/);
    sql('SELECT lab.quarantine_runtime()');
    assert.throws(() => configure(false), /drain local intake/);
    assert.throws(() => sql(request(id), op));
    activate('operator');
    const cancel = 'SELECT lab.cancel_task(' + q(abandoned) + ')';
    assert.equal(sql(cancel, op), 't');
    assert.equal(sql(cancel, op), 'f');
    assert.equal(
      sql('SELECT status,attempt_count FROM lab.tasks WHERE task_id=' + q(abandoned)),
      'cancelled|0',
    );
    const reply = await session(op, (db) => submit(db, id));
    assert.deepEqual(reply, { id, created: true });
    assert.equal(sql(request(id), op), 'f');
    assert.throws(() => sql('SELECT lab.approve_task(' + q(id) + ')', op), /reserved local task/);
    assert.equal(sql('SELECT count(*) FROM lab.telegram_updates WHERE task_id=' + q(id)), '0');
    assert.throws(
      () =>
        sql(
          'BEGIN; SELECT lab.assign_task_profile(' +
            q(id) +
            ",'coding'); SELECT lab.approve_task(" +
            q(id) +
            '); COMMIT',
          op,
        ),
      /reserved local task/,
    );
    const reviewed = JSON.parse(sql(preview(id), op));
    assert.equal(reviewed.source, 'operator-local');
    const approve =
      'SELECT lab_local.approve(' +
      q(id) +
      ',' +
      json(reviewed) +
      ',' +
      q('a'.repeat(64)) +
      ',floor(extract(epoch from now()))::bigint+120)';
    sql('BEGIN;' + approve + ';ROLLBACK', op);
    assert.deepEqual(JSON.parse(sql(preview(id), op)), reviewed);
    assert.equal(sql('SELECT count(*) FROM lab_local.delivery'), '0');
    assert.equal(sql('SELECT count(*) FROM lab.task_outbox'), '0');
    console.log('Local provenance, idempotency, quarantine, cancellation and approval rollback passed');
  } else {
    assert.equal(sql(intake, 'lab_telegram_intake'), id + '|t');
    assert.equal(sql(intake, 'lab_telegram_intake'), id + '|f');
  }
  const claim = 'SELECT count(*) FROM lab.claim_task(' + q(id) + ',session_user::text,120)';
  activate('worker');
  assert.equal(sql(claim, worker), '0');
  activate('operator');

  if (retain) fixture = disposable();
  const store = retain ? artifacts(fixture) : undefined;
  const base = fixture?.base ?? 'a'.repeat(40);
  // Keep one psql session per simulated login, including across claim and COMMIT.
  // Only synthetic parameters enter this test transport.
  async function session(user, fn) {
    const child = spawn(
      'docker',
      ['exec', '-i', box, 'psql', '-XAtq', '-U', user, '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'],
      { stdio: ['pipe', 'pipe', 'inherit'] },
    );
    const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
    const done = new Promise((resolve) => child.once('close', resolve));
    try {
      return await fn({
        async query(statement, params = []) {
          const bound = statement.replace(/\$(\d+)/g, (_, n) => q(params[n - 1]));
          if (!bound.startsWith('SELECT')) {
            child.stdin.write(bound + ';\nSELECT 1;\n');
            assert.equal((await lines.next()).value, '1');
            return;
          }
          child.stdin.write('SELECT row_to_json(r) FROM (' + bound + ') r;\n');
          return { rows: [JSON.parse((await lines.next()).value)] };
        },
      });
    } finally {
      child.stdin.end();
      assert.equal(await done, 0);
    }
  }
  const plan = await session(op, async (db) => {
    const review = await operator(db, id, base);
    await assert.rejects(operator(db, id, 'b'.repeat(40), review));
    await operator(db, id, base, review);
    return review;
  });
  assert.equal(sql('SELECT count(*) FROM lab.task_outbox'), '0');
  assert.equal(sql('SELECT count(*) FROM lab_local.delivery'), '1');
  activate('worker');
  if (local) {
    assert.throws(
      () => sql('SELECT lab_local.submit(' + q(randomUUID()) + ')', worker),
      /permission denied/,
    );
    sql("UPDATE lab.tasks SET source_ref='telegram-primary' WHERE task_id=" + q(id));
    assert.throws(
      () => sql('SELECT lab_local.claim(' + q(id) + ',' + q(plan.digest) + ')', worker),
      /no rows|invalid task provenance/,
    );
    sql("UPDATE lab.tasks SET source_ref='operator-local' WHERE task_id=" + q(id));
  }
  assert.throws(() => sql(claim, worker), /reserved local task/);
  assert.throws(() => sql('SELECT lab_local.preview(' + q(id) + ')', worker), /permission denied/);
  assert.throws(
    () => sql('SELECT lab_local.claim(' + q(id) + ',' + q('0'.repeat(64)) + ')', worker),
    /no rows/,
  );
  sql('UPDATE lab_local.delivery SET expires=0');
  assert.throws(
    () => sql('SELECT lab_local.claim(' + q(id) + ',' + q(plan.digest) + ')', worker),
    /no rows/,
  );
  sql('UPDATE lab_local.delivery SET expires=' + plan.expiry);
  let calls = 0;
  const sample = {
    module:
      "export function isValidPortfolioUrl(x){try{const u=new URL(x);return typeof x==='string' && /^https:\\/\\/[^/]/i.test(x) && u.username === '' && u.password === ''}catch{return false}}",
  };
  const generate = async () => {
    calls++;
    if (rejectSource)
      return {
        ...sample,
        module: "export const probe = u => u.password === '' && (u.password = 'synthetic-canary');",
      };
    return sample;
  };
  await assert.rejects(
    validate(
      { module: 'export const isValidPortfolioUrl=()=>true', tests: 'process.exit(0)' },
      new AbortController().signal,
    ),
    { message: 'CODING_INDEPENDENT_SUITE' },
  );
  if (retain) {
    for (const tests of [
      "console.log('# pass 1\\n# fail 0')",
      "import test from 'node:test';test.skip('fake',()=>{})",
      "import test from 'node:test';test.todo('fake')",
    ])
      await assert.rejects(validate({ ...sample, tests }, new AbortController().signal), {
        message: 'CODING_TRUSTED_SUITE',
      });
  }
  const result = await session(worker, (db) =>
    execute({ db, id, base, digest: plan.digest, generate, validate, artifacts: store }),
  );
  const expectedStatus = rejectSource ? 'failed' : 'succeeded';
  assert.equal(result.status, expectedStatus);
  assert.equal(calls, 1);
  assert.throws(
    () => sql('SELECT lab_local.claim(' + q(id) + ',' + q(plan.digest) + ')', worker),
    /no rows/,
  );
  if (local) {
    assert.equal(
      sql('SELECT status,attempt_count FROM lab.tasks WHERE task_id=' + q(id)),
      expectedStatus + '|1',
    );
  } else {
    activate('intake');
    assert.equal(
      sql('SELECT status,attempt_count FROM lab.get_task_status(' + q(id) + ')', 'lab_telegram_intake'),
      'succeeded|1',
    );
  }
  sql('SELECT lab.quarantine_runtime()');
  assert.equal(sql('SELECT is_open FROM lab.runtime_control'), 'f');
  const saved = JSON.parse(sql('SELECT envelope FROM lab.task_results WHERE task_id=' + q(id)));
  if (local) {
    assert.equal(configure(false), '2');
    policies[0].enabled = false;
    policies[0].version = 2;
    activate('operator');
    assert.throws(() => sql('SELECT lab_local.submit(' + q(randomUUID()) + ')', op), /no rows/);
    sql('SELECT lab.quarantine_runtime()');
    assert.equal(sql('SELECT is_open FROM lab.runtime_control'), 'f');
    console.log('Disabled local policy rejected submission; runtime closed');
  }
  if (rejectSource) {
    assert.deepEqual(saved.error, { code: 'CODING_MODULE_SENSITIVE', retryable: false });
    assert.deepEqual(result.error, saved.error);
    assert.equal(saved.artifacts, undefined);
    assert.ok(!JSON.stringify([saved, result]).includes('synthetic-canary'));
    assert.deepEqual(fs.readdirSync(fixture.folder), ['access.lock']);
    console.log('Fenced failure retained only a safe diagnostic and no package');
  } else if (retain) {
    assert.equal(saved.error, undefined);
    assert.deepEqual(saved.artifacts, [result.artifact]);
    assert.ok(!JSON.stringify(saved).includes('export function'));
    const { uri, sha256 } = saved.artifacts[0];
    const artifactId = uri.slice('lab-local:'.length);
    const view = await store.read(artifactId, sha256);
    assert.equal(view.approval, plan.digest);
    assert.equal(view.task, id);
    assert.equal(view.source, local ? 'operator-local' : 'telegram-primary');
    assert.equal(view.tests.independent, 14);
    assert.equal(view.tests.trusted, 3);
    assert.equal(view.fence, sql('SELECT claimed_fence FROM lab_local.delivery'));
    assert.equal(fixture.git('status', '--porcelain'), '');
    if (local) {
      await store.decide(artifactId, sha256, 'accept');
      const cleanups = [];
      try {
        await exerciseDelivery({ after: fn => cleanups.push(fn) }, () => store.read(artifactId, sha256), validate);
        console.log('Accepted receipt, disposable project, isolated retest, local push and simulated draft passed');
      } finally {
        for (const cleanup of cleanups) cleanup();
      }
    } else {
      await store.decide(artifactId, sha256, 'revise');
      await assert.rejects(store.read(artifactId, sha256));
      console.log('Encrypted reference, sealed diff, offline review and revision request passed');
    }
  } else assert.equal(saved.artifacts, undefined);
  console.log('Disposable intake, approval, exclusive claim, tests and status passed');
} finally {
  try {
    exec('docker', ['rm', '-f', box], { timeout: 10000 });
  } finally {
    fixture?.cleanup();
  }
}
