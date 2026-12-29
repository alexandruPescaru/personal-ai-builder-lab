import { spawn } from 'node:child_process';
import { mkdir, readFile, rm } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ALLOWED_NOTIFICATION_KEYS = ['schema_version', 'task_id'];
const REQUIRED_PERMISSIONS = ['model:inference', 'repo:branch-write', 'repo:read'];

export function parseNotification(raw) {
  const value = typeof raw === 'string' ? JSON.parse(raw) : raw;
  if (!value || Array.isArray(value) || typeof value !== 'object'
      || Object.keys(value).sort().join(',') !== ALLOWED_NOTIFICATION_KEYS.join(',')
      || value.schema_version !== '1.0' || typeof value.task_id !== 'string' || !UUID.test(value.task_id)) {
    throw new Error('Invalid task notification');
  }
  return value;
}

function safeEnvelope(envelope, taskId) {
  if (!envelope || envelope.task_id !== taskId || envelope.schema_version !== '1.0'
      || envelope.task_type !== 'coding' || envelope.worker_profile !== 'coding'
      || envelope.execution_mode !== 'autonomous'
      || !Number.isInteger(envelope.timeout_seconds) || envelope.timeout_seconds < 30 || envelope.timeout_seconds > 7200
      || !Array.isArray(envelope.permissions) || envelope.permissions.length !== REQUIRED_PERMISSIONS.length
      || REQUIRED_PERMISSIONS.some((p) => !envelope.permissions.includes(p))) {
    throw new Error('Claimed task is not eligible for the Codex coding worker');
  }
  return envelope;
}

function runProcess(command, args, { cwd, timeoutMs, signal, capture = false }) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { cwd, shell: false, windowsHide: true, env: childEnvironment(), stdio: capture ? ['ignore', 'pipe', 'ignore'] : 'ignore' });
    let stdout = '';
    if (capture) child.stdout.setEncoding('utf8').on('data', (chunk) => { stdout += chunk; });
    const killTree = () => {
      if (process.platform === 'win32' && child.pid) {
        const killer = spawn('taskkill', ['/PID', String(child.pid), '/T', '/F'], { shell: false, windowsHide: true, stdio: 'ignore' });
        killer.on('error', () => child.kill());
      } else child.kill();
    };
    let timedOut = false;
    const timer = setTimeout(() => { timedOut = true; killTree(); }, timeoutMs);
    const abort = killTree;
    signal?.addEventListener('abort', abort, { once: true });
    child.once('error', () => { clearTimeout(timer); signal?.removeEventListener('abort', abort); reject(new Error('Child process failed')); });
    child.once('close', (code) => {
      clearTimeout(timer);
      signal?.removeEventListener('abort', abort);
      if (signal?.aborted) return reject(new Error('Lease lost'));
      if (timedOut) return reject(new Error('Execution timed out'));
      if (code !== 0) return reject(new Error('Child process exited unsuccessfully'));
      resolve(stdout);
    });
  });
}

function childEnvironment(source = process.env) {
  const allowed = ['PATH', 'Path', 'SystemRoot', 'WINDIR', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA', 'TEMP', 'TMP', 'HOMEDRIVE', 'HOMEPATH', 'CODEX_HOME'];
  return Object.fromEntries(allowed.filter((name) => source[name] !== undefined).map((name) => [name, source[name]]));
}

function resultFromOutput(text, envelope, workerId, startedAt) {
  let parsed;
  try { parsed = JSON.parse(text); } catch { throw new Error('Codex did not return valid result JSON'); }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)
      || Object.keys(parsed).sort().join(',') !== 'status,summary'
      || typeof parsed.summary !== 'string' || parsed.summary.length > 12000
      || !['succeeded', 'failed', 'needs_approval'].includes(parsed.status)) {
    throw new Error('Codex result did not match the worker result contract');
  }
  return {
    schema_version: '1.0', task_id: envelope.task_id, worker_id: workerId,
    completed_at: new Date().toISOString(), status: parsed.status, summary: parsed.summary,
    metrics: { duration_seconds: Math.max(0, (Date.now() - startedAt) / 1000) },
  };
}

export async function executeNotification({ notification: rawNotification, database, config, processRunner = runProcess, now = Date.now, setIntervalFn = setInterval, clearIntervalFn = clearInterval }) {
  const notification = parseNotification(rawNotification);
  const repoRoot = path.resolve(config.repoRoot);
  const worktreeRoot = path.resolve(config.worktreeRoot);
  const relativeWorktree = path.relative(repoRoot, worktreeRoot);
  if (!relativeWorktree || (!relativeWorktree.startsWith('..') && !path.isAbsolute(relativeWorktree))) {
    throw new Error('Worktree root must be outside the source repository');
  }
  const identity = await database.query('SELECT session_user::text AS worker_id');
  const workerId = identity.rows[0]?.worker_id;
  if (!workerId) throw new Error('Database worker identity is unavailable');
  const claimed = await database.query('SELECT envelope, fence, lease_expires_at, assigned_worker_profile FROM lab.claim_task($1::uuid, session_user::text, $2::integer)', [notification.task_id, config.leaseSeconds]);
  const row = claimed.rows[0];
  if (!row) return { claimed: false };
  const envelope = safeEnvelope(row.envelope, notification.task_id);
  if (row.assigned_worker_profile !== 'coding') throw new Error('Task is assigned to another worker profile');
  if (envelope.context?.base_branch && envelope.context.base_branch !== config.baseBranch) throw new Error('Task requested an unapproved base branch');

  const taskSuffix = `${envelope.task_id}-${row.fence}`;
  const worktree = path.join(config.worktreeRoot, `codex-task-${taskSuffix}`);
  await mkdir(config.worktreeRoot, { recursive: true });
  await processRunner(config.git, ['worktree', 'add', '--detach', worktree, config.baseBranch], { cwd: config.repoRoot, timeoutMs: 120000 });
  const branch = `codex-task-${taskSuffix}`;
  await processRunner(config.git, ['-C', worktree, 'switch', '-c', branch], { cwd: config.repoRoot, timeoutMs: 30000 });

  const controller = new AbortController();
  let leaseLost = false;
  let renewing = false;
  const interval = setIntervalFn(async () => {
    if (renewing || leaseLost) return;
    renewing = true;
    try {
      const renewed = await database.query('SELECT lab.renew_lease($1::uuid, session_user::text, $2::bigint, $3::integer) AS renewed', [envelope.task_id, row.fence, config.leaseSeconds]);
      if (renewed.rows[0]?.renewed !== true) { leaseLost = true; controller.abort(); }
    } catch { leaseLost = true; controller.abort(); }
    finally { renewing = false; }
  }, Math.max(1000, Math.floor(config.leaseSeconds * 500)));

  const startedAt = now();
  const outputFile = path.join(worktree, `.lab-codex-result-${envelope.task_id}.json`);
  let result;
  try {
    const prompt = `Implement this approved coding task in the current repository worktree. Follow repository instructions. Do not access credentials or write outside this worktree. Do not push, merge, deploy, contact external services, or create a pull request. Run relevant local checks when appropriate.\n\nTask ID: ${envelope.task_id}\nObjective:\n${envelope.objective}\n\nReturn only JSON with exactly {"status":"succeeded"|"failed"|"needs_approval","summary":"..."}.`;
    await processRunner(config.codex, ['exec', '--cd', worktree, '--sandbox', 'workspace-write', '--approve-for-me', '--no-subagents', '--web-search', 'disabled', '--ephemeral', '--output-schema', fileURLToPath(new URL('./result.schema.json', import.meta.url)), '--output-last-message', outputFile, prompt], {
      cwd: worktree, timeoutMs: envelope.timeout_seconds * 1000, signal: controller.signal,
    });
    if (leaseLost) throw new Error('Lease lost');
    result = resultFromOutput(await readFile(outputFile, 'utf8'), envelope, workerId, startedAt);
  } catch (error) {
    if (leaseLost) return { claimed: true, completed: false, reason: 'lease_lost' };
    const timedOut = error?.message === 'Execution timed out';
    result = { schema_version: '1.0', task_id: envelope.task_id, worker_id: workerId, completed_at: new Date().toISOString(), status: timedOut ? 'timed_out' : 'failed', summary: timedOut ? 'Codex execution reached the approved task timeout.' : 'Codex execution failed.' };
  } finally {
    clearIntervalFn(interval);
    await rm(outputFile, { force: true }).catch(() => {});
  }

  const completed = await database.query('SELECT lab.complete_task($1::uuid, session_user::text, $2::bigint, $3::jsonb) AS completed', [envelope.task_id, row.fence, JSON.stringify(result)]);
  return { claimed: true, completed: completed.rows[0]?.completed === true, result };
}

export function loadConfig(env = process.env) {
  const required = ['LAB_WORKER_DATABASE_URL', 'LAB_REPOSITORY_ROOT', 'LAB_WORKTREE_ROOT'];
  for (const key of required) if (!env[key]) throw new Error(`Missing required setting: ${key}`);
  const leaseSeconds = Number(env.LAB_WORKER_LEASE_SECONDS ?? 60);
  if (!Number.isInteger(leaseSeconds) || leaseSeconds < 10 || leaseSeconds > 7200) throw new Error('LAB_WORKER_LEASE_SECONDS must be between 10 and 7200');
  const baseBranch = env.LAB_WORKER_BASE_BRANCH ?? 'project-orchestrator-dev';
  if (!/^[A-Za-z0-9._/-]+$/.test(baseBranch) || baseBranch.startsWith('-') || baseBranch.includes('..')) throw new Error('LAB_WORKER_BASE_BRANCH is invalid');
  return {
    databaseUrl: env.LAB_WORKER_DATABASE_URL,
    repoRoot: path.resolve(env.LAB_REPOSITORY_ROOT),
    worktreeRoot: path.resolve(env.LAB_WORKTREE_ROOT),
    baseBranch,
    leaseSeconds,
    git: env.LAB_GIT ?? 'git',
    codex: env.LAB_CODEX ?? 'codex',
  };
}
