import { execFile, execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdtemp, readFile, lstat, rm, copyFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { check, limits, objective } from './worker.mjs';
import { failure } from './diagnostics.mjs';

export const dockerHost =
  process.platform === 'win32' ? 'npipe:////./pipe/docker_engine' : 'unix:///var/run/docker.sock';

export function cleanEnv() {
  const keys = ['PATH', 'SystemRoot', 'TEMP', 'TMP', 'HOME', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA'];
  return Object.fromEntries(keys.filter((k) => process.env[k]).map((k) => [k, process.env[k]]));
}

function run(cmd, args, cwd, signal, input = '') {
  signal.throwIfAborted();
  return new Promise((resolve, reject) => {
    const child = execFile(
      cmd,
      args,
      { cwd, env: cleanEnv(), windowsHide: true, maxBuffer: 131072 },
      (err, out) => {
        signal.removeEventListener('abort', kill);
        if (err || signal.aborted) reject(new Error('Subprocess failed'));
        else resolve(out);
      },
    );
    function kill() {
      if (!child.pid || child.exitCode !== null) return;
      if (process.platform === 'win32') {
        try {
          execFileSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], {
            windowsHide: true,
            timeout: 3000,
            stdio: 'ignore',
          });
          return;
        } catch {
          /* fall through */
        }
      }
      child.kill('SIGKILL');
    }
    signal.addEventListener('abort', kill, { once: true });
    child.stdin.on('error', () => {});
    child.stdin.end(input);
  });
}

export async function generate(signal, retention) {
  const cwd = await mkdtemp(path.join(tmpdir(), 'lab-url-'));
  try {
    await copyFile(new URL('./result.schema.json', import.meta.url), path.join(cwd, 'schema.json'));
    const output = path.join(cwd, 'response.json');
    const features = [
      'shell_tool',
      'unified_exec',
      'apps',
      'plugins',
      'computer_use',
      'memories',
      'shell_snapshot',
    ];
    const prompt =
      objective +
      ' Return module and tests as source strings only. Export isValidPortfolioUrl(value) as a boolean predicate. Reject credentials, missing hosts, nonstrings and malformed inputs. Use node:test, node:assert/strict and ./validate-project-url.mjs. No tools, commands or file access.' +
      (retention
        ? ' Use printable ASCII and LF only. No imports in the implementation. Use static imports and direct test() calls in the tests. Use reserved example domains only. Do not include personal data, secrets, email addresses, or credential strings. The independent suite covers userinfo.'
        : '');
    const deadline = AbortSignal.timeout(140000);
    await run(
      'codex.exe',
      [
        'exec',
        '--ignore-user-config',
        '--sandbox',
        'read-only',
        '--no-subagents',
        '--skip-git-repo-check',
        '--web-search',
        'disabled',
        '--ephemeral',
        '--effort',
        'low',
        ...features.flatMap((x) => ['--disable', x]),
        '--output-schema',
        'schema.json',
        '--output-last-message',
        output,
        prompt,
      ],
      cwd,
      AbortSignal.any([signal, deadline]),
    ).catch(() => {
      throw failure(deadline.aborted ? 'MODEL_TIMEOUT' : 'MODEL_PROCESS');
    });
    return await readResponse(output);
  } finally {
    await rm(cwd, { recursive: true, force: true });
  }
}

export async function readResponse(output) {
  let response;
  try {
    const stat = await lstat(output);
    check(stat.isFile() && stat.nlink === 1 && stat.size <= 98304);
    response = await readFile(output, 'utf8');
  } catch {
    throw failure('OUTPUT_READ');
  }
  try {
    return JSON.parse(response);
  } catch {
    throw failure('OUTPUT_JSON');
  }
}

const cases = [
  ['https://example.org', true],
  ['https://example.org/a?b=c#d', true],
  ['http://example.org', false],
  ['javascript:alert(1)', false],
  ['https://user:pass@example.org', false],
  ['https://user@example.org', false],
  ['https://', false],
  ['https:///path', false],
  ['https://bad host', false],
  ['invalid', false],
  ['', false],
  [null, false],
  [42, false],
  [{}, false],
];
const independent = [
  "import test from 'node:test';",
  "import assert from 'node:assert/strict';",
  "import {isValidPortfolioUrl as f} from './validate-project-url.mjs';",
  'for (const [x,y] of ' + JSON.stringify(cases) + ') test(String(x),()=>assert.equal(f(x),y));',
].join('\n');

// Only these two relative paths exist on the disposable tmpfs. No host bind mounts.
// Trusted parent only consumes node:test events. Test stdout is never a verdict.
const harness = [
  "const fs=require('node:fs');",
  "const [moduleText,tests]=JSON.parse(fs.readFileSync(0,'utf8'));",
  "fs.writeFileSync('validate-project-url.mjs',moduleText);",
  "fs.writeFileSync('validate-project-url.test.mjs',tests);",
  'process.execArgv=[];',
  "const events=require('node:test').run({files:['validate-project-url.test.mjs'],timeout:5000});",
  'let passed=0, failed=false;',
  "events.on('test:fail',()=>failed=true);",
  "events.on('test:pass',t=>{if(t.skip||t.todo||t.name.endsWith('validate-project-url.test.mjs'))failed=true;else passed++});",
  "events.on('end',()=>{if(failed||!passed)process.exit(1);process.stdout.write(JSON.stringify({passed}))});",
  'events.resume();',
].join('\n');

export async function validate(files, signal) {
  const counts = [];
  for (const [suite, count] of [
    [independent, cases.length],
    [files.tests, null],
  ]) {
    const name = 'lab-url-' + randomUUID();
    try {
      const report = await run(
        'docker',
        [
          '--host',
          dockerHost,
          'run',
          '--rm',
          '--name',
          name,
          '--pull=never',
          '--network',
          'none',
          '--read-only',
          '--cap-drop=ALL',
          '--security-opt=no-new-privileges',
          '--user',
          '1000:1000',
          '--pids-limit',
          '40',
          '--memory',
          '192m',
          '--cpus',
          '1',
          '--tmpfs',
          '/tmp:rw,noexec,nosuid,size=12m,mode=1777',
          '-w',
          '/tmp',
          '-i',
          limits.image,
          'timeout',
          '9',
          'node',
          '-e',
          harness,
        ],
        tmpdir(),
        AbortSignal.any([signal, AbortSignal.timeout(15000)]),
        JSON.stringify([files.module, suite]),
      );
      const { passed } = JSON.parse(report);
      check(Number.isSafeInteger(passed) && passed > 0 && (!count || passed === count));
      counts.push(passed);
    } catch {
      try {
        execFileSync('docker', ['--host', dockerHost, 'rm', '-f', name], {
          env: cleanEnv(),
          stdio: 'ignore',
          timeout: 5000,
        });
      } catch {}
      throw failure(count ? 'INDEPENDENT_SUITE' : 'GENERATED_SUITE');
    }
  }
  return { independent: counts[0], generated: counts[1] };
}
