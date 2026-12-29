import assert from 'node:assert/strict';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { executeNotification, loadConfig, parseNotification } from '../worker.mjs';

const taskId = '814c0022-7bae-4b5f-b55c-7bdd87e82a0c';
const envelope = {
  schema_version: '1.0', task_id: taskId, task_type: 'coding', worker_profile: 'coding',
  execution_mode: 'autonomous', timeout_seconds: 300, objective: 'Implement a small change.',
  permissions: ['repo:read', 'repo:branch-write', 'model:inference'],
};

function fakeDatabase(overrides = {}) {
  const calls = [];
  return {
    calls,
    async query(sql, parameters = []) {
      calls.push({ sql, parameters });
      if (sql.startsWith('SELECT session_user')) return { rows: [{ worker_id: 'lab_worker_coding' }] };
      if (sql.includes('lab.claim_task')) return { rows: [{ envelope: overrides.envelope ?? envelope, fence: '9', lease_expires_at: new Date().toISOString(), assigned_worker_profile: overrides.profile ?? 'coding' }] };
      if (sql.includes('lab.complete_task')) return { rows: [{ completed: true }] };
      throw new Error('unexpected database query');
    },
  };
}

test('notification must have exactly the delivery fields', () => {
  assert.deepEqual(parseNotification({ task_id: taskId, schema_version: '1.0' }), { task_id: taskId, schema_version: '1.0' });
  assert.throws(() => parseNotification({ task_id: taskId, schema_version: '1.0', dispatch_generation: 2 }), /Invalid task notification/);
  assert.throws(() => parseNotification({ task_id: taskId, schema_version: '2.0' }), /Invalid task notification/);
});

test('worker claims from PostgreSQL, uses a scoped worktree and completes with the database fence', async (t) => {
  const root = await mkdtemp(path.join(os.tmpdir(), 'lab-codex-worker-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const repoRoot = path.join(root, 'repo');
  const worktreeRoot = path.join(root, 'worktrees');
  await mkdir(repoRoot);
  const database = fakeDatabase();
  const processes = [];
  const processRunner = async (command, args) => {
    processes.push({ command, args });
    if (args[0] === 'worktree') await mkdir(args[3], { recursive: true });
    if (args[0] === 'exec') {
      const outputPath = args[args.indexOf('--output-last-message') + 1];
      await writeFile(outputPath, JSON.stringify({ status: 'succeeded', summary: 'Implemented and checked.' }));
    }
  };
  const config = { repoRoot, worktreeRoot, baseBranch: 'project-orchestrator-dev', leaseSeconds: 60, git: 'git', codex: 'codex' };
  const result = await executeNotification({ notification: { task_id: taskId, schema_version: '1.0' }, database, config, processRunner, setIntervalFn: () => 1, clearIntervalFn: () => {} });

  assert.equal(result.completed, true);
  assert.deepEqual(database.calls[1].parameters, [taskId, 60]);
  const completion = database.calls.find((call) => call.sql.includes('lab.complete_task'));
  assert.deepEqual(completion.parameters.slice(0, 2), [taskId, '9']);
  assert.equal(JSON.parse(completion.parameters[2]).worker_id, 'lab_worker_coding');
  const codex = processes.find((item) => item.command === 'codex');
  assert.ok(codex.args.includes('workspace-write'));
  assert.ok(codex.args.includes('--approve-for-me'));
  assert.ok(codex.args.includes('--no-subagents'));
  assert.ok(codex.args.includes('disabled'));
  assert.ok(!codex.args.includes('--dangerously-bypass-approvals-and-sandbox'));
});

test('worker refuses a non-coding task without starting Codex', async () => {
  const database = fakeDatabase({ envelope: { ...envelope, task_type: 'research' } });
  let processCount = 0;
  await assert.rejects(executeNotification({
    notification: { task_id: taskId, schema_version: '1.0' }, database,
    config: { repoRoot: 'C:/repo', worktreeRoot: 'C:/worktrees', baseBranch: 'project-orchestrator-dev', leaseSeconds: 60, git: 'git', codex: 'codex' },
    processRunner: async () => { processCount += 1; },
  }), /not eligible/);
  assert.equal(processCount, 0);
  assert.equal(database.calls.some((call) => call.sql.includes('lab.complete_task')), false);
});

test('worker refuses extra envelope permissions without starting Codex', async () => {
  const database = fakeDatabase({ envelope: { ...envelope, permissions: [...envelope.permissions, 'repo:pull-request'] } });
  let processCount = 0;
  await assert.rejects(executeNotification({
    notification: { task_id: taskId, schema_version: '1.0' }, database,
    config: { repoRoot: 'C:/repo', worktreeRoot: 'C:/worktrees', baseBranch: 'project-orchestrator-dev', leaseSeconds: 60, git: 'git', codex: 'codex' },
    processRunner: async () => { processCount += 1; },
  }), /not eligible/);
  assert.equal(processCount, 0);
});

test('loadConfig requires database and explicit local paths without exposing values', () => {
  assert.throws(() => loadConfig({}), /Missing required setting: LAB_WORKER_DATABASE_URL/);
  const config = loadConfig({ LAB_WORKER_DATABASE_URL: 'hidden', LAB_REPOSITORY_ROOT: 'repo', LAB_WORKTREE_ROOT: 'worktrees' });
  assert.equal(config.baseBranch, 'project-orchestrator-dev');
  assert.equal(config.leaseSeconds, 60);
});
