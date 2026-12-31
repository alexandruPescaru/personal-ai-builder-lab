import assert from 'node:assert/strict';
import test from 'node:test';
import fs from 'node:fs';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import { artifacts } from '../artifacts.mjs';
import { hash, inspectFiles, checkedPatch } from '../artifact-source.mjs';
import { review, scope, objective, retention } from '../worker.mjs';
import { disposable } from '../fixtures.mjs';

const files = {
  module: 'export const isValidPortfolioUrl = value => value === "https://example.org";\n',
  tests:
    "import test from 'node:test';\nimport assert from 'node:assert/strict';\nimport {isValidPortfolioUrl as f} from './validate-project-url.mjs';\ntest('valid',()=>assert.equal(f('https://example.org'),true));",
};
const evidence = { generated: 1, independent: 14 };
function setup(t) {
  const fixture = disposable();
  t.after(() => fixture.cleanup());
  const task_id = randomUUID();
  const envelope = {
    schema_version: '1.0',
    task_id,
    correlation_id: randomUUID(),
    created_at: new Date().toISOString(),
    requested_by: 'telegram:authorized-operator',
    task_type: 'coding',
    objective,
    context: scope,
    worker_profile: 'coding',
    execution_mode: 'autonomous',
    timeout_seconds: 1800,
    permissions: ['repo:read', 'repo:branch-write', 'model:inference', 'artifact:write'],
    approval: { required_before_execution: true },
  };
  const plan = review(
    task_id,
    { envelope, policy: '1' },
    fixture.base,
    Math.floor(Date.now() / 1000) + 300,
  );
  return { ...fixture, plan, store: artifacts(fixture) };
}
const win = { skip: process.platform !== 'win32' };

test('vault failures are distinguished from package construction without leaking details', async (t) => {
  const f = setup(t);
  const store = artifacts({
    ...f,
    vault: async () => {
      throw Error('CANARY');
    },
  });
  await assert.rejects(store.stage(f.plan, '1', files, evidence), { message: 'CODING_VAULT_WRITE' });
});

test('empty password comparisons pass in both modules and tests without altering the diff', (t) => {
  const { repo, base } = setup(t);
  const module = "export const valid = u => u.username === '' && u.password === '';\n";
  const tests =
    files.tests + '\ntest("empty", () => assert.ok(new URL("https://example.org").password===""));';
  const patch = checkedPatch(repo, base, { module, tests });
  assert.ok(patch.includes('+' + module));
  assert.ok(
    patch.includes('+test("empty", () => assert.ok(new URL("https://example.org").password===""));'),
  );
  for (const expression of ["u.password == ''", 'url.password\n  === ""', "u.password !== ''"]) {
    inspectFiles({ ...files, module: 'export const valid = u => ' + expression + ';' });
  }
});

test('an empty comparison never exempts a credential elsewhere or in inert text', () => {
  const safe = "const empty = u.password === '';\n";
  for (const snippet of [
    'u.password = "synthetic";',
    'u.password = "";',
    'const password = "synthetic";',
    'const config = {"password": "synthetic"};',
    'u.password === "synthetic";',
    'u.password === "" + "synthetic";',
    'u.token === "";',
    'const config = {api_key: "synthetic"};',
    '// password = synthetic',
    '// u.password === ""',
    'const text = "u.password === \'\'";',
    'const text = "pass\\u0077ord=synthetic";',
    'const text = "https://user:synthetic@example.org";',
  ]) {
    assert.throws(() => inspectFiles({ ...files, module: safe + snippet }), {
      message: 'CODING_MODULE_SCAN',
    });
    assert.throws(() => inspectFiles({ ...files, tests: files.tests + '\n' + safe + snippet }), {
      message: 'CODING_TEST_SCAN',
    });
  }
});

test('rejects suspicious input and indirect imports before testing', () => {
  inspectFiles(files);
  for (const module of [
    '',
    'a'.repeat(32769),
    '//\u202e',
    '//\u0000',
    '//\x1b[2J',
    '// abc@example.org',
    '// password = redacted',
    '// ' + 'gh' + 'p_' + 'a'.repeat(35),
    'import fs from "node:fs";',
    'export * from "node:path";',
    'import("node:net");',
    'export {x} from "./hidden";',
    'pr\\u006fcess.exit(0);',
    'globalThis["fetch"]("x")',
    'console.log("# pass 14");',
    'eval("1")',
    '// C:\\Users\\example',
  ])
    assert.throws(() => inspectFiles({ ...files, module }));
  assert.throws(() => inspectFiles({ ...files, extra: '../../env' }));
  assert.throws(() => inspectFiles({ ...files, tests: files.tests.replace('node:test', 'node:fs') }));
});
test('diff is reproducible and add-only, without touching the source checkout', (t) => {
  const { repo, base, git, commit } = setup(t);
  const patch = checkedPatch(repo, base, files);
  assert.match(patch, /No newline at end of file/);
  assert.equal(patch.split('new file mode 100644').length, 3);
  assert.equal(git('status', '--porcelain'), '');
  fs.writeFileSync(path.join(repo, 'Acceptance'), 'collision');
  git('add', 'Acceptance');
  const changed = commit();
  for (const sha of [base, changed]) assert.throws(() => checkedPatch(repo, sha, files));
});
test('rejects plan drift, bad test evidence and wrong fence', async (t) => {
  const { plan, store } = setup(t);
  assert.throws(() =>
    store.inspect({ ...plan, retention: { ...retention, lifetimeSeconds: 90000 } }, files),
  );
  await assert.rejects(store.stage(plan, '2', files, evidence));
  await assert.rejects(store.stage(plan, '1', files, { ...evidence, independent: 13 }));
});
test('DPAPI lifecycle, result hash, pending receipt, revision checks and decisions', win, async (t) => {
  const { plan, store, folder, commit } = setup(t);
  await store.prepare(plan);
  const filler = path.join(folder, 'quota-fixture');
  fs.writeFileSync(filler, '');
  fs.truncateSync(filler, retention.quotaBytes);
  await assert.rejects(store.prepare(plan));
  fs.unlinkSync(filler);
  const staged = await store.stage(plan, '1', files, evidence);
  const {
    id,
    reference: { sha256 },
  } = staged;
  const pkg = path.join(folder, id + '.package');
  const bytes = fs.readFileSync(pkg);
  assert.equal(hash(bytes), sha256);
  assert.ok(!bytes.includes(Buffer.from(files.module)));
  await assert.rejects(store.read(id, sha256));
  await assert.rejects(store.confirm({ ...staged, fence: '2' }));
  await store.confirm(staged);
  await assert.rejects(store.confirm(staged));
  await assert.rejects(store.read('../' + id, sha256));
  await assert.rejects(store.read(id, '0'.repeat(64)));
  const view = await store.read(id, sha256);
  const receipt = path.join(folder, id + '.receipt');
  const original = fs.readFileSync(receipt);
  fs.writeFileSync(receipt, Buffer.from('invalid'));
  await assert.rejects(store.read(id, sha256));
  fs.writeFileSync(receipt, original);
  assert.equal(view.patchSha256, hash(view.patch));
  assert.equal(view.entries[1].sha256, hash(files.tests));
  fs.writeFileSync(pkg, Buffer.concat([bytes, Buffer.from('x')]));
  await assert.rejects(store.read(id, sha256));
  fs.writeFileSync(pkg, bytes);
  assert.deepEqual(await store.decide(id, sha256, 'accept'), { decision: 'accept' });
  assert.equal((await store.read(id, sha256)).state, 'accept');
  await assert.rejects(store.decide(id, sha256, 'reject'));
  commit();
  await assert.rejects(store.read(id, sha256));
});
test(
  'reject removes content and receipt, retains encrypted decision; repeated cleanup preserves unrelated files',
  win,
  async (t) => {
    const { plan, store, folder } = setup(t);
    const staged = await store.stage(plan, '1', files, evidence);
    await store.confirm(staged);
    const {
      id,
      reference: { sha256 },
    } = staged;
    const unrelated = path.join(folder, 'do-not-delete.txt');
    fs.writeFileSync(unrelated, 'other');
    await store.decide(id, sha256, 'reject');
    await assert.rejects(store.read(id, sha256));
    assert.equal(fs.existsSync(path.join(folder, id + '.package')), false);
    assert.equal(fs.existsSync(path.join(folder, id + '.receipt')), false);
    assert.equal(fs.existsSync(path.join(folder, id + '.decision')), true);
    await store.sweep();
    await store.sweep();
    assert.equal(fs.readFileSync(unrelated, 'utf8'), 'other');
  },
);
test('expired orphans are swept and pending cancellation discards encrypted bytes', win, async (t) => {
  const f = setup(t);
  const pending = await f.store.stage(f.plan, '1', files, evidence);
  await f.store.discard(pending);
  assert.equal(fs.existsSync(path.join(f.folder, pending.id + '.package')), false);
  const short = artifacts({
    ...f,
    clock: () => Math.floor(Date.now() / 1000) - retention.lifetimeSeconds + 4,
  });
  const orphan = await short.stage(f.plan, '1', files, evidence);
  await new Promise((resolve) => setTimeout(resolve, 4200));
  assert.ok((await f.store.sweep()).removed >= 1);
  assert.equal(fs.existsSync(path.join(f.folder, orphan.id + '.package')), false);
});
