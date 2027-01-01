import test from 'node:test';
import assert from 'node:assert/strict';
import { applyEdits, applyLabels, labels, targetFor, portfolio, firstTask } from '../managed.mjs';
import { draft, draftBody } from '../portfolio-draft.mjs';

const edit = (before,after) => ({ edits:[{before,after}] });
test('only bounded unique edits can change the selected stylesheet', () => {
  const source = 'a { color: red; }';
  assert.equal(applyEdits(source,edit('red','blue')), 'a { color: blue; }');
  for (const change of [
    edit('missing','other'), edit('red','red'), edit('red','url(https://example.org)'),
    edit('red','@import x'), edit('red','a'.repeat(3300)), edit('red','/* x'),
    edit('red','\\65'), { ...edit('red','green'), path:'../other' },
  ]) assert.throws(() => applyEdits(source,change));
  assert.throws(() => applyEdits(source.repeat(2),edit('red','blue')));
  assert.throws(() => applyEdits('a { background:uX; }',edit('X','rl(x)')));
});

test('draft reconciles an existing PR and rejects a different head', async t => {
  const saved = process.env.GH_TOKEN;
  process.env.GH_TOKEN = 'fixture';
  t.after(() => { if (saved === undefined) delete process.env.GH_TOKEN; else process.env.GH_TOKEN = saved; });
  const job = { state:'pushed', commit:'a'.repeat(40), branch:'developer-portfolio-demo', task:firstTask };
  const pr = { number:4, draft:true, state:'open', head:{sha:job.commit}, base:{ref:'dev',sha:portfolio.base} };
  let posts = 0;
  const request = async (url,options) => {
    assert.ok(url.startsWith('https://api.github.com/repos/' + portfolio.repo + '/pulls'));
    if (options.method === 'POST') {
      posts++;
      assert.equal(JSON.parse(options.body).draft,true);
      assert.equal(JSON.parse(options.body).base,'dev');
      return { ok:true, json:async () => pr };
    }
    return { ok:true, json:async () => posts ? [pr] : [] };
  };
  assert.equal(draftBody(job).head,job.branch);
  assert.match(await draft(job,request),/pull\/4$/);
  await draft(job,request);
  assert.equal(posts,1);
  await assert.rejects(draft({...job,commit:'other'},request),/PR_CONFLICT/);
  assert.equal(posts,1);
});

test('queue deduplicates tasks, blocks competing execution and keeps cancellation terminal', async t => {
  const { spawnSync } = await import('node:child_process');
  const fs = await import('node:fs');
  const os = await import('node:os');
  const path = await import('node:path');
  const { fileURLToPath } = await import('node:url');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(),'lab-queue-'));
  t.after(() => fs.rmSync(dir,{recursive:true,force:true}));
  const cli = fileURLToPath(new URL('../project.mjs',import.meta.url));
  const run = (...args) => spawnSync(process.execPath,[cli,...args],{
    env:{ ...process.env, LOCALAPPDATA:dir },encoding:'utf8',
  });
  const task = 'Improve the guide contrast';
  const id = run('submit',task).stdout.trim().split(' ')[0];
  assert.match(id,/^[a-f0-9]{20}$/);
  assert.equal(run('submit',task).stdout.trim(),id);
  assert.equal(run('submit','secret input here').status,1);
  const lock = path.join(dir,'AIBuilderLabProjects','apescaru.com','worker.lock');
  fs.writeFileSync(lock,String(process.pid));
  assert.match(run('work',id).stderr,/WORKER_LOCKED/);
  assert.match(run('recover').stderr,/WORKER_RUNNING/);
  fs.unlinkSync(lock);
  assert.equal(run('cancel',id).status,0);
  assert.match(run('status',id).stdout,/cancelled/);
  assert.match(run('work',id).stderr,/STATE/);
  assert.match(run('repair',id).stderr,/REPAIR_DENIED/);
  assert.match(run('publish',id,'invalid').stderr,/STATE/);
  assert.equal(run('drain').status,0);
});

test('label tasks expose only bounded public names and cannot add markup', () => {
  const source = '<nav aria-label="Main"><a aria-label="Help">Main</a></nav>';
  assert.equal(targetFor('Labels improve navigation'),'review/index.html');
  assert.deepEqual(labels(source),['Main','Help']);
  assert.equal(applyLabels(source,edit('Main','Main menu')),source.replace('Main','Main menu'));
  assert.throws(() => applyLabels(source,edit('Main','"><script>')));
  assert.throws(() => applyLabels(source.repeat(2),edit('Main','Menu')));
});
