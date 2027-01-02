import { draft, draftBody } from './portfolio-draft.mjs';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { cleanEnv } from './sandbox.mjs';
import { portfolio as p, firstTask, applyLabels, targetFor, applyEdits, digest, generateEdits, requireOk } from './managed.mjs';

const root = path.join(process.env.LOCALAPPDATA, 'AIBuilderLabProjects', p.name);
const remote = 'https://github.com/' + p.repo + '.git';
const [action, key, approval] = process.argv.slice(2);
const audit = fileURLToPath(new URL('./node_modules/portfolio-audit/node_modules/', import.meta.url));
const env = { ...cleanEnv(), GIT_TERMINAL_PROMPT: '0', GIT_CONFIG_NOSYSTEM: '1',
  GIT_CONFIG_GLOBAL: 'NUL', GCM_INTERACTIVE: 'never', NODE_PATH: audit };
function git(cwd, ...args) {
  return execFileSync('git', ['-c','credential.helper=manager','-c','core.autocrlf=false', ...args],
    { cwd, env, windowsHide: true, encoding: 'utf8', timeout: 90000, stdio: ['ignore','pipe','ignore'] });
}
function step(job, state, details = {}) {
  Object.assign(job, details, { state, updated: new Date().toISOString() });
  const file = path.join(root, job.id + '.json');
  fs.writeFileSync(file + '.tmp', JSON.stringify(job));
  fs.renameSync(file + '.tmp', file);
  fs.appendFileSync(path.join(root,'events.jsonl'),JSON.stringify({
    id: job.id, state, time: job.updated, attempts: job.attempts,
    check: state === 'testing' ? job.command : undefined, reason: details.reason,
  }) + '\n');
  console.log(job.id, state);
}
const idFor = task => digest(JSON.stringify([p,task])).slice(0,20);
function load(id) {
  requireOk(/^[a-f0-9]{20}$/.test(id), 'ID');
  const job = JSON.parse(fs.readFileSync(path.join(root, id + '.json')));
  requireOk(job.id === id && idFor(job.task) === id, 'PROJECT_CHANGED');
  return job;
}
function submit(task) {
  requireOk(typeof task === 'string' && !/password|token|secret|api.key|[0-9]{7}/i.test(task) && /^[a-zA-Z0-9 .,!?()-]{12,400}$/.test(task), 'TASK');
  const id = idFor(task);
  if (fs.existsSync(path.join(root,id + '.json'))) return load(id);
  const job = { id, task, base: p.base, attempts: 0 };
  step(job, 'queued');
  return job;
}
function validate(dir, job) {
  const commands = [['scripts/verify.mjs'], ['review/check.cjs'], ['review/check.cjs','staging'],
    ['review/check.cjs','production']];
  if (job.task === firstTask) commands.push([fileURLToPath(new URL('./guide-check.cjs', import.meta.url))]);
  for (const args of commands) {
    step(job, 'testing', { command: [path.basename(args[0]), ...args.slice(1)].join(' ') });
    execFileSync(process.execPath, args, { cwd: dir, env, timeout: 180000, windowsHide: true,
      stdio: ['ignore','pipe','pipe'] });
  }
}
function work(job, publish) {
  requireOk(!job.commit && (publish ? job.state === 'validated' && approval === job.hash :
    ['queued','failed','testing','proposed','checkout','repair'].includes(job.state)), 'STATE');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lab-portfolio-'));
  try {
    step(job, 'checkout',{ reason: null, failedAt: null, command: null });
    git(dir,'init','--template=','-q');
    git(dir,'fetch','--no-tags','--depth=1', remote, 'refs/heads/' + p.branch);
    requireOk(git(dir,'rev-parse','FETCH_HEAD').trim() === p.base, 'BASE_CHANGED');
    const branch = 'developer-portfolio-' + job.id;
    git(dir,'checkout','-q','-b',branch,p.base);
    const target = targetFor(job.task);
    const apply = target === p.file ? applyEdits : applyLabels;
    const file = path.join(dir,target);
    const source = fs.readFileSync(file,'utf8');
    if (!job.proposal) {
      const retry = job.attempts === 1 && job.repair;
      requireOk((job.attempts === 0 || retry) && !publish, 'MODEL_BUDGET');
      step(job,'generating',{ attempts: job.attempts + 1 });
      const prompt = retry ? job.task + '\nPrevious rejected edit and check: ' + JSON.stringify(job.repair) : job.task;
      const proposal = generateEdits(prompt,source);
      apply(source,proposal);
      step(job,'proposed',{ proposal });
    }
    fs.writeFileSync(file,apply(source,job.proposal));
    git(dir,'diff','--check');
    const patch = git(dir,'diff','--',target);
    const hash = digest(JSON.stringify([job.id,p.base,patch]));
    if (publish) requireOk(job.hash === hash, 'PATCH_CHANGED');
    validate(dir,job);
    requireOk(git(dir,'diff') === patch, 'UNEXPECTED_DIFF');
    if (!publish) {
      step(job,'validated',{ hash, patch });
      console.log(patch, hash);
      return;
    }
    git(dir,'add','--',target);
    const title = job.task === firstTask ? 'Distinguish the current page guide marker in forced colors' : target === p.file ? 'Update portfolio styles' : 'Improve homepage accessible names';
    git(dir,'-c','user.name=AI Builder Lab','-c','user.email=lab@example.invalid','commit','-qm',title);
    const commit = git(dir,'rev-parse','HEAD').trim();
    requireOk(git(dir,'ls-remote',remote,'refs/heads/dev').startsWith(p.base + '\t'), 'BASE_CHANGED');
    step(job,'pushing',{ branch, commit, title });
    git(dir,'push','--force-with-lease=refs/heads/' + branch + ':',remote,commit + ':refs/heads/' + branch);
    step(job,'pushed');
    console.log(branch,commit);
  } catch (e) {
    const reason = /^[A-Z_]+$/.test(e.message) ? e.message : 'COMMAND_FAILED';
    step(job,job.commit ? 'reconcile' : 'failed',{ reason, failedAt: job.state });
    throw Error(reason);
  } finally { fs.rmSync(dir,{ recursive:true, force:true, maxRetries:3 }); }
}

fs.mkdirSync(root,{ recursive: true });
const ids = () => fs.readdirSync(root).filter(f => /^[a-f0-9]{20}\.json$/.test(f)).map(f => f.slice(0,-5));
const lock = path.join(root,'worker.lock');
function verifyPush(job) {
  requireOk(job.commit && job.branch === 'developer-portfolio-' + job.id, 'BRANCH');
  const refs = git(root,'ls-remote',remote,'refs/heads/dev','refs/heads/' + job.branch).trim().split('\n');
  requireOk(refs.includes(p.base + '\trefs/heads/dev') &&
    refs.includes(job.commit + '\trefs/heads/' + job.branch), 'REMOTE_CHANGED');
}

function pending() {
  return ids().map(id => JSON.parse(fs.readFileSync(path.join(root,id + '.json'))))
    .filter(j => j.base === p.base && j.state === 'queued')
    .sort((a,b) => a.updated.localeCompare(b.updated)).map(j => load(j.id));
}

async function main() {
  if (action === 'recover') {
    const pid = Number(fs.readFileSync(lock,'utf8'));
    requireOk(Number.isSafeInteger(pid) && pid > 0, 'LOCK');
    try { process.kill(pid,0); throw Error('WORKER_RUNNING'); }
    catch (e) { if (e.code !== 'ESRCH') throw e; }
    fs.unlinkSync(lock);
    return;
  }
  if (action === 'status') {
    for (const id of ids()) {
      const job = JSON.parse(fs.readFileSync(path.join(root,id + '.json')));
      console.log(id,job.state,job.updated,job.reason ?? '',job.command ?? '',job.commit ?? '',job.url ?? '');
      if (id === key) console.log(job.task,job.patch ?? '',job.hash ?? '');
    }
    return;
  }
  fs.writeFileSync(lock,String(process.pid),{ flag:'wx' });
  try {
    if (action === 'drain') {
      const queued = pending();
      for (const job of queued.slice(0,3)) work(job,false);
      return;
    }
    if (action === 'draft' || action === 'record') {
      const job = load(key);
      requireOk(['pushed','reconcile','pushing'].includes(job.state), 'STATE');
      verifyPush(job);
      if (job.state !== 'pushed') step(job,'pushed');
      if (action === 'record') {
        requireOk(/^[1-9][0-9]{0,8}$/.test(approval), 'PR_NUMBER');
        step(job,'recorded',{url:'https://github.com/' + p.repo + '/pull/' + approval});
      } else if (process.env.GH_TOKEN) {
        const url = await draft(job);
        step(job,'draft',{url});
        console.log(url);
      } else console.log(JSON.stringify(draftBody(job)));
      return;
    }
    if (action === 'repair') {
      const job = load(key);
      requireOk(job.state === 'failed' && job.failedAt === 'testing' && job.proposal &&
        job.attempts === 1 && !job.commit && !job.hash, 'REPAIR_DENIED');
      step(job,'repair',{repair:{proposal:job.proposal,check:job.command},proposal:null});
      return work(job,false);
    }
    if (action === 'cancel') {
      const job = load(key);
      requireOk(!job.commit, 'ALREADY_PUSHED');
      return step(job,'cancelled');
    }
    if (action === 'run') return work(submit(key),false);
    if (action === 'submit') return console.log(submit(key).id);
    if (action === 'first') return work(submit(firstTask),false);
    if (action === 'work') {
      const job = key ? load(key) : pending()[0];
      if (job) work(job,false);
      return;
    }
    if (action === 'publish') return work(load(key),true);
    throw Error('ACTION');
  } finally { fs.unlinkSync(lock); }
}
try { await main(); } catch (e) {
  console.error(e.code === 'EEXIST' ? 'WORKER_LOCKED' : /^[A-Z_]+$/.test(e.message) ? e.message : 'PROJECT_STOPPED');
  process.exitCode = 1;
}
