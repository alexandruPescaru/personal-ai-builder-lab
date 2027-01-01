// Opt-in offline contract check with a local copy of the managed project's CI adapter.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { processTask } from './cloud/task.mjs';

const cli = path.resolve(process.argv[2],'.github/ci/proposal.mjs');
const cwd = fs.mkdtempSync(path.join(os.tmpdir(),'lab-contract-'));
try {
  const run = action => execFileSync(process.execPath,[cli,action],{
    cwd,encoding:'utf8',env:{PATH:process.env.PATH,SystemRoot:process.env.SystemRoot,
      BASE:'c'.repeat(40),TASK:'Improve focus contrast',ISSUE:'10'},
  });
  fs.mkdirSync(path.join(cwd,'review'));
  const file = path.join(cwd,'review/style.css');
  fs.writeFileSync(file,'a {color: red;}');
  const id = run('prepare').trim();
  const values = new Map();
  const store = {
    read: () => fs.readFileSync(path.join(cwd,'request.json'),'utf8'),
    create(name,value) {
      if (values.has(name)) return false;
      values.set(name,value);
      return true;
    },
  };
  assert.equal(await processTask(id,store,() => ({edits:[{before:'red',after:'green'}]})),'PROPOSED');
  fs.writeFileSync(path.join(cwd,'result.json'),values.get(id+'.json'));
  run('apply');
  assert.equal(fs.readFileSync(file,'utf8'),'a {color: green;}');
  console.log('Portfolio request and cloud result contract passed');
} finally { fs.rmSync(cwd,{recursive:true,force:true}); }
