import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { hash } from './artifact-source.mjs';
import { check, limits, trustedTests } from './worker.mjs';
import { validate } from './sandbox.mjs';

export const repository = 'alexandruPescaru/apescaru.com';
const url = 'https://github.com/' + repository + '.git';
const title = 'Add a tested HTTPS validator for portfolio project URLs';

export function projectGit(dir, args, input) {
  const env = {
    PATH: process.env.PATH,
    SystemRoot: process.env.SystemRoot,
    GIT_CONFIG_NOSYSTEM: '1',
    GIT_CONFIG_GLOBAL: process.platform === 'win32' ? 'NUL' : '/dev/null',
    GIT_TERMINAL_PROMPT: '0',
  };
  if (args.includes(url)) {
    check(process.env.GH_TOKEN);
    const auth = Buffer.from('x-access-token:' + process.env.GH_TOKEN).toString('base64');
    env.GIT_CONFIG_COUNT = '2';
    env.GIT_CONFIG_KEY_0 = 'http.https://github.com/.extraHeader';
    env.GIT_CONFIG_VALUE_0 = 'Authorization: Basic ' + auth;
    env.GIT_CONFIG_KEY_1 = 'http.followRedirects';
    env.GIT_CONFIG_VALUE_1 = 'false';
  }
  return execFileSync('git', args, {
    cwd: dir, env, input, timeout: 60000, windowsHide: true, stdio: ['pipe', 'pipe', 'ignore'],
  });
}

async function openDraft(body) {
  const response = await fetch('https://api.github.com/repos/' + repository + '/pulls', {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(30000),
    headers: { Authorization: 'Bearer ' + process.env.GH_TOKEN, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  check(response.status === 201);
  return response.json();
}

// read() reopens the encrypted receipt and reconstructs the exact two-file patch.
export async function deliver({ action, base, digest, read, confirm }, {
  git = projectGit, test = validate, create = openDraft,
} = {}) {
  check(['apply', 'draft'].includes(action) && /^[a-f0-9]{40}$/.test(base));
  check(/^[a-f0-9]{64}$/.test(digest));
  const accepted = async () => {
    const view = await read();
    check(view.state === 'accept' && view.sha256 === digest && Date.parse(view.expires) > Date.now());
    check(hash(view.patch) === view.patchSha256);
    return view;
  };
  const view = await accepted();
  const head = 'developer-portfolio-url-' + digest.slice(0, 16);
  const target = { repository, base, branch: 'dev', head, digest, patch: view.patchSha256 };
  check(await confirm('apply', target, view.patch));
  const dir = mkdtempSync(path.join(tmpdir(), 'lab-project-'));
  const run = (...args) => git(dir, args).toString().trim();
  try {
    run('init', '--template=', '-q');
    run('fetch', '--no-tags', '--depth=1', url, 'refs/heads/dev');
    check(run('rev-parse', 'FETCH_HEAD^{commit}') === base);
    const roots = run('ls-tree', '-z', '--name-only', base).split('\0');
    check(!roots.some(p => p.normalize('NFKC').replace(/[ .]+$/, '').toLowerCase() === 'acceptance'));
    // Sparse checkout. Never materialize or execute existing project files or hooks.
    run('update-ref', 'refs/heads/' + head, base);
    run('symbolic-ref', 'HEAD', 'refs/heads/' + head);
    run('read-tree', base);
    git(dir, ['apply', '--cached', '--whitespace=error-all', '-'], view.patch);
    check(run('diff', '--cached', '--name-only', '-z', base) === limits.files.join('\0') + '\0');
    run('checkout-index', '--', ...limits.files);
    const sources = limits.files.map((file, i) => {
      const bytes = readFileSync(path.join(dir, file));
      check(hash(bytes) === view.entries[i].sha256 && git(dir, ['show', ':' + file]).equals(bytes));
      return bytes.toString();
    });
    check(sources[1] === trustedTests);
    const evidence = await test({ module: sources[0], tests: sources[1] }, AbortSignal.timeout(45000));
    check(evidence.independent === 14 && evidence.trusted === 3);
    const tree = run('write-tree');
    const commit = run('-c', 'user.name=AI Builder Lab', '-c', 'user.email=lab@example.invalid',
      'commit-tree', tree, '-p', base, '-m', title);
    const result = { ...target, commit, evidence };
    if (action === 'apply') return result;
    check(await confirm('draft', result, view.patch));
    check(run('ls-remote', url, 'refs/heads/dev') === base + '\trefs/heads/dev');
    const ref = 'refs/heads/' + head;
    check(run('ls-remote', url, ref) === '');
    // Empty lease requires a new ref, even if an existing branch could fast-forward.
    check((await accepted()).patchSha256 === target.patch);
    run('push', '--force-with-lease=' + ref + ':', url, commit + ':' + ref);
    check(run('ls-remote', url, ref) === commit + '\t' + ref);
    check(run('ls-remote', url, 'refs/heads/dev') === base + '\trefs/heads/dev');
    check((await accepted()).patchSha256 === target.patch);
    const pr = await create({
      title, head, base: 'dev', draft: true, maintainer_can_modify: false,
      body: [
        'Portfolio tooling for validating HTTPS project links. Adds only ' + limits.files.join(' and '),
        'Reviewed project base ' + base + ' and patch SHA-256 ' + target.patch,
        'Validated with node workers/codex/deliver.mjs draft <artifact-uri> <digest> ' + base +
          ' in the lab. Passed 14 independent and 3 predefined cases in isolated Docker.',
        'No site integration, build, browser or deployment tests. No infrastructure or deployment changes.',
        'Review URL parsing and credential rejection before integration. Local Docker and usual CI costs only.',
        'Human review and manual merge required. Release and deployment require separate approval.',
      ].join('\n\n'),
    });
    check(pr.draft && pr.head.sha === commit && pr.base.sha === base && Number.isSafeInteger(pr.number));
    return { ...result, url: 'https://github.com/' + repository + '/pull/' + pr.number };
  } finally {
    rmSync(dir, { recursive: true, force: true, maxRetries: 3 });
  }
}
