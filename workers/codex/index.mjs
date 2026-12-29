import { createInterface } from 'node:readline';
import pg from 'pg';
import { executeNotification, loadConfig } from './worker.mjs';

const config = loadConfig();
const input = createInterface({ input: process.stdin, crlfDelay: Infinity });
const lines = [];
for await (const line of input) {
  lines.push(line);
  if (lines.join('\n').length > 65536) throw new Error('Notification exceeds 64 KiB');
}
if (lines.length !== 1) throw new Error('Provide exactly one JSON notification line on stdin');

const database = new pg.Pool({ connectionString: config.databaseUrl, max: 1, connectionTimeoutMillis: 10000 });
try {
  const result = await executeNotification({ notification: lines[0], database, config });
  process.stdout.write(`${JSON.stringify({ claimed: result.claimed, completed: result.completed ?? false })}\n`);
  if (result.claimed && result.completed !== true) process.exitCode = 2;
} catch {
  process.stderr.write('Codex worker stopped safely; inspect PostgreSQL task status and worker logs.\n');
  process.exitCode = 1;
} finally {
  await database.end();
}
