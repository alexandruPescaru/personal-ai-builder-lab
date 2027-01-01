import test from 'node:test';
import assert from 'node:assert/strict';
import { deliverMessage } from "../cloud/message.mjs";
import { generateEdits, digest } from '../managed.mjs';
import { processTask } from '../cloud/task.mjs';

function fixture() {
  const values = new Map();
  const request = issue => {
    const raw = JSON.stringify({ issue, base: 'a'.repeat(40), project:'apescaru.com',
      task:'Make links green',source:'a {color: red;}' });
    const id = digest(raw);
    values.set('in/' + id + '.json',raw);
    return id;
  };
  const store = {
    read: name => values.get('in/' + name),
    create(name,value) {
      if (values.has(name)) return false;
      values.set(name,value);
      return true;
    },
  };
  return { request, store, values };
}
test('cloud budget is shared, duplicate delivery never reissues a generation', async () => {
  const {request,store,values} = fixture();
  let calls = 0;
  const generate = () => {
    calls++;
    return { edits:[{before:'red',after:'green'}] };
  };
  const date = new Date('2026-01-01');
  const run = i => processTask(request(i),store,generate,() => date);
  assert.deepEqual(await Promise.all([run(1),run(1)]),['PROPOSED','DUPLICATE']);
  assert.equal(JSON.parse(values.get(request(1)+'.json')).sha256,digest('a {color: green;}'));
  await run(2);
  await run(3);
  assert.equal(await run(4),'DAILY_LIMIT');
  assert.equal(calls,3);
});
test('tampering stops before model access and exceptions never enter artifacts', async () => {
  const {request,store,values} = fixture();
  const id = request(1);
  store.read = () => 'tampered';
  await assert.rejects(processTask(id,store,assert.fail),/HASH/);
  const f = fixture();
  assert.equal(await processTask(f.request(1),f.store,() => { throw Error('private data'); }),'REJECTED');
  assert(!f.values.get(id+'.json').includes('private data'));
});

test('UTC rollover during read or reservation cannot spend an old slot', async () => {
  for (const boundary of ['read','slot']) {
    const { request, store, values } = fixture();
    const id = request(10);
    let date = new Date('2026-01-01T23:59:59Z');
    const advance = () => { date = new Date('2026-01-02T00:00:00Z'); };
    for (let n = 0; n < 3; n++) values.set('budget/2026-01-02/' + n,'taken');
    const { read, create } = store;
    store.read = name => {
      if (boundary === 'read') advance();
      return read(name);
    };
    store.create = (name,data) => {
      if (boundary === 'slot' && name.startsWith('budget/')) advance();
      return create(name,data);
    };
    let calls = 0;
    assert.equal(await processTask(id,store,() => calls++,() => date),'DAILY_LIMIT');
    assert.equal(calls,0);
    assert.equal(values.get('claims/' + id),'claimed');
  }
});

test('missing key reaches the result as CLI_AUTH without a subprocess', async t => {
  const key = process.env.CODEX_API_KEY;
  delete process.env.CODEX_API_KEY;
  t.after(() => { if (key !== undefined) process.env.CODEX_API_KEY = key; });
  const {request,store} = fixture();
  assert.equal(await processTask(request(1),store,(task,css) => generateEdits(task,css,true)), 'CLI_AUTH');
});

test('log a safe ID before storage and persist exhaustion before acknowledgement', async () => {
  const {request,store,values} = fixture();
  const id = request(3);
  const logs = [];
  let acks = 0;
  store.read = () => {
    assert.deepEqual(logs[0],{id,status:'RECEIVED'});
    throw Error('private data');
  };
  const run = count => deliverMessage({messageText:id,dequeueCount:count},store,assert.fail,
    () => {
      assert.deepEqual(JSON.parse(values.get('failures/' + id + '.json')),{id,status:'EXHAUSTED'});
      acks++;
    }, event => logs.push(event));
  await assert.rejects(run(1),/STORAGE_ERROR/);
  assert.equal(acks,0);
  assert.deepEqual(logs.at(-1),{id,status:'STORAGE_ERROR'});
  const create = store.create;
  store.create = () => { throw Error('private data'); };
  await assert.rejects(run(3),/STORAGE_ERROR/);
  assert.equal(acks,0);
  store.create = create;
  await run(4);
  assert.equal(acks,1);
  assert.deepEqual(logs.at(-1),{id,status:'EXHAUSTED'});
  assert(!JSON.stringify(logs).includes('private data'));
});

test('malformed messages never enter logs or failure bodies', async () => {
  const {store, values} = fixture();
  const logs = [];
  await deliverMessage({messageId:'queue-id',messageText:'private data',dequeueCount:1},
    store,assert.fail,() => {},event => logs.push(event));
  assert.equal(logs.at(-1).status,'INVALID_MESSAGE');
  assert(!JSON.stringify([logs,[...values]]).includes('private data'));
});
