import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { diagnostic } from './diagnostics.mjs';
import { artifacts } from './artifacts.mjs';
import { check, execute, operator, scope, submit } from './worker.mjs';
import { cleanEnv, generate, validate } from './sandbox.mjs';

const [mode, id, reviewedBase, digest, expiry] = process.argv.slice(2);
const worker = mode === 'Execute';
const shutdown = new AbortController();
for (const event of ['SIGINT', 'SIGTERM']) process.once(event, () => shutdown.abort());
let db;
try {
  check(['Submit', 'Preview', 'Approve', 'Execute'].includes(mode));
  check(process.argv.length === { Submit: 5, Preview: 5, Approve: 7, Execute: 6 }[mode]);
  check(['Submit', 'Preview'].includes(mode) || /^[0-9a-f]{64}$/.test(digest));
  check(/^[0-9a-f]{40}$/.test(reviewedBase));
  const git = (...args) =>
    execFileSync('git', args, {
      cwd: fileURLToPath(new URL('../../', import.meta.url)),
      env: cleanEnv(),
      encoding: 'utf8',
      timeout: 5000,
    }).trim();
  const base = git('rev-parse', '--verify', 'refs/remotes/origin/' + scope.base_branch + '^{commit}');
  check(base === reviewedBase && git('rev-parse', 'HEAD') === base);
  check(!git('status', '--porcelain', '--untracked-files=all', '--', 'workers/codex'));
  check(!process.env[worker ? 'LAB_OPERATOR_DATABASE_URL' : 'LAB_WORKER_DATABASE_URL']);
  const url = new URL(process.env[worker ? 'LAB_WORKER_DATABASE_URL' : 'LAB_OPERATOR_DATABASE_URL']);
  check(['postgresql:', 'postgres:'].includes(url.protocol) && url.hostname === '127.0.0.1');
  check(url.username === (worker ? 'lab_worker_coding' : 'lab_operator_login'));
  check(url.password && !url.search && !url.hash && /^\/[a-zA-Z0-9_]+$/.test(url.pathname));
  db = new pg.Client({
    user: url.username,
    password: decodeURIComponent(url.password),
    host: url.hostname,
    port: Number(url.port || 5432),
    database: url.pathname.slice(1),
    connectionTimeoutMillis: 5000,
    query_timeout: 6000,
    statement_timeout: 5000,
  });
  db.on('error', () => shutdown.abort());
  await db.connect();
  const lock = await db.query('SELECT pg_try_advisory_lock(209802, 1) AS ok');
  check(lock.rows[0].ok);
  shutdown.signal.throwIfAborted();
  const result =
    mode === 'Submit'
      ? await submit(db, id)
      : worker
        ? await execute({
            db,
            id,
            base,
            digest,
            generate,
            validate,
            artifacts: artifacts(),
            signal: shutdown.signal,
          })
        : await operator(
            db,
            id,
            base,
            mode === 'Approve' ? { digest, expiry: Number(expiry) } : undefined,
          );
  console.log(JSON.stringify(result, null, 2));
  if (worker && result.status !== 'succeeded') process.exitCode = 2;
} catch (error) {
  console.error(JSON.stringify({ error: diagnostic(error, 'LAUNCH') }));
  process.exitCode = 1;
} finally {
  try {
    await db?.end();
  } catch {
    console.error('Database disconnect failed. Verify quarantine.');
    process.exitCode = 1;
  }
}
