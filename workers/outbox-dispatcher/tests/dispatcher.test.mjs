import assert from 'node:assert/strict';
import test from 'node:test';
import { dispatchOne } from '../dispatcher.mjs';

const validClaim = {
  outbox_id: '13',
  task_id: 'b75ac614-946e-41a3-bef8-3ddae330200a',
  schema_version: '1.0',
  claim_token: '4',
  assigned_worker_profile: 'light',
};

function fakeDatabase(claim = validClaim) {
  const calls = [];
  return {
    calls,
    async query(sql, parameters) {
      calls.push({ sql, parameters });
      if (calls.length === 1) return { rows: claim ? [claim] : [] };
      return { rows: [{ finished: true }] };
    },
  };
}

test('dispatch sends exactly task_id and schema_version and records sent', async () => {
  const database = fakeDatabase();
  const sent = [];
  const queue = { async sendMessage(message) { sent.push(JSON.parse(message)); } };

  const result = await dispatchOne({ database, queue });

  assert.deepEqual(sent, [{ task_id: validClaim.task_id, schema_version: '1.0' }]);
  assert.deepEqual(database.calls[0].parameters, [60]);
  assert.deepEqual(database.calls[1].parameters, ['13', '4', 'sent']);
  assert.equal(result.outcome, 'sent');
  assert.equal(result.finished, true);
});

test('dispatcher does not send when no outbox row is ready', async () => {
  const database = fakeDatabase(null);
  let sendCount = 0;
  const result = await dispatchOne({ database, queue: { async sendMessage() { sendCount += 1; } } });

  assert.deepEqual(result, { claimed: false });
  assert.equal(sendCount, 0);
  assert.equal(database.calls.length, 1);
});

test('permanent queue errors are recorded as permanent', async () => {
  const database = fakeDatabase();
  const queue = { async sendMessage() { throw { statusCode: 400 }; } };

  const result = await dispatchOne({ database, queue });

  assert.equal(result.outcome, 'permanent');
  assert.deepEqual(database.calls[1].parameters, ['13', '4', 'permanent']);
});

test('transient queue errors are recorded as transient', async () => {
  const database = fakeDatabase();
  const queue = { async sendMessage() { throw { statusCode: 503 }; } };

  const result = await dispatchOne({ database, queue });

  assert.equal(result.outcome, 'transient');
  assert.deepEqual(database.calls[1].parameters, ['13', '4', 'transient']);
});

test('invalid claimed messages are not sent and are marked permanent', async () => {
  const database = fakeDatabase({ ...validClaim, schema_version: '' });
  let sendCount = 0;
  const result = await dispatchOne({ database, queue: { async sendMessage() { sendCount += 1; } } });

  assert.equal(sendCount, 0);
  assert.equal(result.outcome, 'permanent');
});
