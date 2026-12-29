import { setTimeout as sleep } from 'node:timers/promises';
import pg from 'pg';
import { DefaultAzureCredential } from '@azure/identity';
import { QueueClient } from '@azure/storage-queue';
import { dispatchOne } from './dispatcher.mjs';

const required = ['DATABASE_URL', 'QUEUE_ACCOUNT_URL'];
for (const name of required) {
  if (!process.env[name]) throw new Error(`Missing required setting: ${name}`);
}

const queueName = process.env.QUEUE_NAME ?? 'agent-tasks';
const pollMilliseconds = Number(process.env.POLL_INTERVAL_MS ?? 2000);
const leaseSeconds = Number(process.env.OUTBOX_LEASE_SECONDS ?? 60);
if (!Number.isInteger(pollMilliseconds) || pollMilliseconds < 100 || pollMilliseconds > 60000) {
  throw new Error('POLL_INTERVAL_MS must be between 100 and 60000');
}

const database = new pg.Pool({ connectionString: process.env.DATABASE_URL, max: 2 });
const credential = new DefaultAzureCredential();
const queue = new QueueClient(`${process.env.QUEUE_ACCOUNT_URL.replace(/\/$/, '')}/${queueName}`, credential);
let stopping = false;
process.on('SIGINT', () => { stopping = true; });
process.on('SIGTERM', () => { stopping = true; });

try {
  while (!stopping) {
    try {
      const result = await dispatchOne({ database, queue, leaseSeconds });
      if (!result.claimed) await sleep(pollMilliseconds);
    } catch {
      // Avoid logging database or SDK errors, which may contain endpoint or credential details.
      console.error('Dispatcher iteration failed; a claimed delivery may retry after its lease expires.');
      await sleep(pollMilliseconds);
    }
  }
} finally {
  await database.end();
  await credential.close();
}
