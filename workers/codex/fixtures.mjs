import assert from 'node:assert/strict';
import { deliver, projectGit, repository } from './delivery.mjs';
import { trustedTests } from './worker.mjs';
// Test-only, private random directories. No user Git configuration or remotes.
import fs from 'node:fs';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import path from 'node:path';
import { tmpdir } from 'node:os';
import { windowsVault } from './artifacts.mjs';
import { cleanEnv } from './sandbox.mjs';

export function disposable() {
  const repo = fs.mkdtempSync(path.join(tmpdir(), 'lab-fixture-'));
  const fixture = randomUUID().replaceAll('-', '');
  const folder =
    process.platform === 'win32'
      ? path.join(process.env.LOCALAPPDATA, 'AIBuilderLabTest-' + fixture)
      : null;
  const git = (...args) =>
    execFileSync('git', args, {
      cwd: repo,
      encoding: 'utf8',
      env: {
        ...cleanEnv(),
        GIT_CONFIG_NOSYSTEM: '1',
        GIT_CONFIG_GLOBAL: process.platform === 'win32' ? 'NUL' : '/dev/null',
      },
    }).trim();
  const commit = () => {
    git(
      '-c',
      'user.name=Fixture',
      '-c',
      'user.email=test@example.invalid',
      'commit',
      '--allow-empty',
      '-qm',
      'base',
    );
    const base = git('rev-parse', 'HEAD');
    git('update-ref', 'refs/remotes/origin/project-orchestrator-dev', base);
    return base;
  };
  git('init', '--template=', '-q');
  const base = commit();
  return {
    repo,
    base,
    folder,
    vault: windowsVault(fixture),
    git,
    commit,
    cleanup() {
      fs.rmSync(repo, { recursive: true, force: true });
      if (folder && fs.existsSync(folder)) {
        if (fs.lstatSync(folder).isSymbolicLink()) throw Error('Unexpected fixture link');
        for (const item of fs.readdirSync(folder)) fs.unlinkSync(path.join(folder, item));
        fs.rmdirSync(folder);
      }
    },
  };
}

export async function exerciseDelivery(t, accepted, validate) {
  const remote = disposable();
  t.after(() => remote.cleanup());
  remote.git('branch', 'dev');
  const view = await accepted();
  const options = {
    action: 'draft', base: remote.base, digest: view.sha256, read: accepted,
    confirm: async () => true,
  };
  let checkout;
  let drafts = 0;
  const adapters = {
    git(dir, args, input) {
      checkout = dir;
      return projectGit(dir, args.map(arg =>
        arg === 'https://github.com/' + repository + '.git' ? remote.repo : arg), input);
    },
    test: validate,
    async create(body) {
      drafts++;
      assert.equal(body.base, 'dev');
      assert.equal(body.draft, true);
      const sha = remote.git('rev-parse', body.head);
      assert.equal(remote.git('rev-parse', sha + '^'), remote.base);
      assert.equal(remote.git('show', sha + ':acceptance/validate-project-url.test.mjs'), trustedTests);
      return { number: 1, draft: true, head: { sha }, base: { sha: remote.base } };
    },
  };
  for (const override of [
    { read: async () => ({ ...view, state: 'pending' }) },
    { read: async () => ({ ...view, expires: new Date(0).toISOString() }) },
    { base: 'a'.repeat(40) },
    { confirm: async step => step !== 'draft' },
  ]) await assert.rejects(deliver({ ...options, ...override }, adapters));
  await assert.rejects(deliver(options, { ...adapters, test: async () => ({ independent: 13, trusted: 3 }) }));
  assert.equal(drafts, 0);
  assert.equal(remote.git('branch', '--list', 'developer-*'), '');
  const preview = await deliver({ ...options, action: 'apply' }, adapters);
  assert.equal(remote.git('branch', '--list', 'developer-*'), '');
  assert.equal(fs.existsSync(checkout), false);
  const result = await deliver(options, adapters);
  assert.equal(result.patch, preview.patch);
  await assert.rejects(deliver(options, adapters));
  assert.equal(drafts, 1);
  assert.equal(remote.git('rev-parse', 'dev'), remote.base);
  assert.equal(fs.existsSync(checkout), false);
}
