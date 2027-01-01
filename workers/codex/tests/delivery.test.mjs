import test from 'node:test';
import assert from 'node:assert/strict';

import { disposable, exerciseDelivery } from '../fixtures.mjs';
import { trustedTests } from '../worker.mjs';
import { checkedPatch, hash, inspectFiles } from '../artifact-source.mjs';

test('scanner reports fixed rule categories', () => {
  for (const [module, code] of [
    ['export {', 'SYNTAX'], ['// é', 'CHARSET'], ['process.exit()', 'NAME'],
    ['import "node:fs"', 'IMPORT'], ['x[key]', 'COMPUTED'], ['this.x', 'CONSTRUCT'],
  ]) assert.throws(() => inspectFiles({ module, tests: trustedTests }), { message: 'CODING_MODULE_' + code });
});

test('disposable application, confirmation, create-only push and draft', async t => {
  const lab = disposable();
  t.after(() => lab.cleanup());
  const files = { module: 'export const isValidPortfolioUrl = () => false;', tests: trustedTests };
  const patch = checkedPatch(lab.repo, lab.base, files);
  await exerciseDelivery(t, async () => ({
    patch, patchSha256: hash(patch), state: 'accept', sha256: hash('fixture'),
    expires: new Date(Date.now() + 600000).toISOString(),
    entries: Object.values(files).map(source => ({ sha256: hash(source) })),
  }), async () => ({ independent: 14, trusted: 3 }));
});
