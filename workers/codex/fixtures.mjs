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
