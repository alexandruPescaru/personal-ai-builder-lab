import test from 'node:test';
import assert from 'node:assert/strict';
import { digest } from '../managed.mjs';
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
  const run = i => processTask(request(i),store,generate,date);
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
