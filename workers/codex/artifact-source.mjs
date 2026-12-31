import { parse } from 'acorn';
import { failure } from './diagnostics.mjs';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { check, limits, retention } from './worker.mjs';

export const hash = (data) => createHash('sha256').update(data).digest('hex');
const deniedNames = new Set([
  'eval',
  'Function',
  'process',
  'global',
  'globalThis',
  'require',
  'module',
  'exports',
  'fetch',
  'WebSocket',
  'console',
  'constructor',
  'prototype',
  '__proto__',
  'Reflect',
  'Proxy',
  'Buffer',
  'WebAssembly',
  'setInterval',
  'setTimeout',
  'queueMicrotask',
]);
const sensitive =
  /(?:-----BEGIN [\w ]*PRIVATE KEY|(?:password|passwd|secret|token|api[_-]?key)\s*['"]?\s*[:=]|(?:gh[pousr]_|github_pat_|sk-|AKIA)[\w-]{12,}|[\w.+-]+@[\w.-]+\.[a-z]{2,}|(?:postgres(?:ql)?|file):\/\/|[a-z]:\\users\\|\/(?:home|Users)\/|(?:\d[ -]?){12,}|[A-Za-z0-9+/_-]{48,})/i;
function screen(text) {
  // Narrow, English-only exercise. Escaped identifiers/literals are screened again below.
  check(!sensitive.test(text) && !/[^\x20-\x7e\n]/.test(text));
}
function inspectSource(source, tests) {
  check(
    typeof source === 'string' && source.trim() && Buffer.byteLength(source) <= retention.maxFileBytes,
  );
  check(!/[^\x20-\x7e\n]/.test(source));
  const tree = parse(source, { sourceType: 'module', ecmaVersion: 2023 });
  // Keep the original bytes for validation, hashing and review. Only the
  // whole-source credential scan needs to distinguish equality from assignment.
  const scan = source.split('');
  const required = new Set(
    tests ? ['node:test', 'node:assert/strict', './validate-project-url.mjs'] : [],
  );
  let register;
  const todo = [tree];
  while (todo.length) {
    const part = todo.pop();
    if (!part || typeof part !== 'object') continue;
    if (
      part.type === 'BinaryExpression' &&
      (part.operator === '===' || part.operator === '==') &&
      part.left.type === 'MemberExpression' &&
      !part.left.computed &&
      part.left.property.name === 'password' &&
      part.right.type === 'Literal' &&
      part.right.value === ''
    ) {
      const gap = source.slice(part.left.end, part.right.start);
      // Never mask comments or strings that merely resemble a comparison.
      if (gap.trim() === part.operator) scan[part.left.end + gap.indexOf('=')] = '!';
    }
    check(
      ![
        'ImportExpression',
        'MetaProperty',
        'ExportAllDeclaration',
        'ThisExpression',
        'TaggedTemplateExpression',
      ].includes(part.type),
    );
    if (part.type === 'ImportDeclaration') {
      check(required.delete(part.source.value));
      if (part.source.value === 'node:test') {
        const spec = part.specifiers.find(
          (x) => x.type === 'ImportDefaultSpecifier' || x.imported?.name === 'test',
        );
        check(spec);
        register = spec.local.name;
      }
    }
    if (part.type === 'ExportNamedDeclaration') check(!part.source);
    if (part.type === 'Identifier') {
      screen(part.name);
      check(!deniedNames.has(part.name));
    }
    if (part.type === 'Literal' && typeof part.value === 'string') screen(part.value);
    if (part.type === 'TemplateElement') screen(part.value.cooked);
    if (part.type === 'MemberExpression' && part.computed)
      check(Number.isSafeInteger(part.property.value));
    todo.push(...Object.values(part));
  }
  screen(scan.join(''));
  check(!required.size);
  if (tests) {
    check(
      tree.body.some(
        (n) =>
          n.type === 'ExpressionStatement' &&
          n.expression.type === 'CallExpression' &&
          n.expression.callee.name === register,
      ),
    );
  }
}

export function inspectFiles(files) {
  check(Object.keys(files).sort().join(',') === 'module,tests');
  try {
    inspectSource(files.module, false);
  } catch {
    throw failure('MODULE_SCAN');
  }
  try {
    inspectSource(files.tests, true);
  } catch {
    throw failure('TEST_SCAN');
  }
}

function git(cwd, args, input) {
  const env = {
    GIT_CONFIG_NOSYSTEM: '1',
    GIT_CONFIG_GLOBAL: process.platform === 'win32' ? 'NUL' : '/dev/null',
    GIT_TERMINAL_PROMPT: '0',
    GIT_NO_LAZY_FETCH: '1',
    GIT_NO_REPLACE_OBJECTS: '1',
  };
  for (const key of ['PATH', 'SystemRoot', 'TEMP', 'TMP'])
    if (process.env[key]) env[key] = process.env[key];
  return execFileSync('git', args, {
    cwd,
    input,
    env,
    windowsHide: true,
    timeout: 5000,
    stdio: ['pipe', 'pipe', 'ignore'],
  });
}
export function checkBase(repo, base) {
  check(/^[0-9a-f]{40}$/.test(base));
  check(
    git(repo, ['rev-parse', '--verify', 'refs/remotes/origin/project-orchestrator-dev^{commit}'])
      .toString()
      .trim() === base,
  );
  // Reserve the entire acceptance subtree. Even an existing directory is out of scope.
  const paths = git(repo, ['ls-tree', '-z', '--name-only', base]).toString().split('\0');
  check(
    !paths.some(
      (p) =>
        p
          .normalize('NFKC')
          .replace(/[ .]+$/, '')
          .toLowerCase() === 'acceptance',
    ),
  );
}

function addition(file, source) {
  const lines = source.split('\n');
  if (source.endsWith('\n')) lines.pop();
  return [
    'diff --git a/' + file + ' b/' + file,
    'new file mode 100644',
    '--- /dev/null',
    '+++ b/' + file,
    '@@ -0,0 +1,' + lines.length + ' @@',
    ...lines.map((s) => '+' + s),
    ...(source.endsWith('\n') ? [] : ['\\ No newline at end of file']),
    '',
  ].join('\n');
}

export function checkedPatch(repo, base, files) {
  inspectFiles(files);
  checkBase(repo, base);
  const sources = [files.module, files.tests];
  const patch = limits.files.map((file, i) => addition(file, sources[i])).join('');
  // Empty index is sufficient because the pinned tree has no acceptance subtree.
  // Never write to the checkout, its object store or its index.
  const dir = mkdtempSync(path.join(tmpdir(), 'lab-index-'));
  try {
    git(dir, ['init', '--bare', '--template=', '.']);
    git(dir, ['apply', '--cached', '--check', '--whitespace=error-all', '-'], patch);
    git(dir, ['apply', '--cached', '--whitespace=error-all', '-'], patch);
    for (const [i, file] of limits.files.entries()) {
      check(git(dir, ['cat-file', 'blob', ':' + file]).equals(Buffer.from(sources[i])));
    }
    return patch;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
