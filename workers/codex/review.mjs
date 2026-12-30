import { createInterface } from 'node:readline/promises';
import { artifacts } from './artifacts.mjs';
import { check } from './worker.mjs';

const [action, uri, digest] = process.argv.slice(2);
const store = artifacts();
try {
  if (action === 'sweep' && process.argv.length === 3) {
    console.log(await store.sweep());
  } else {
    check(process.argv.length === 5 && ['show', 'accept', 'revise', 'reject'].includes(action));
    check(process.stdin.isTTY && process.stdout.isTTY && uri.startsWith('lab-local:'));
    const id = uri.slice('lab-local:'.length);
    const { patch, ...manifest } = await store.read(id, digest);
    console.log(JSON.stringify(manifest, null, 2));
    process.stdout.write(patch);
    if (action !== 'show') {
      check(manifest.state === 'pending');
      const prompt = createInterface({ input: process.stdin, output: process.stdout });
      try {
        const phrase = action + ' ' + digest;
        check((await prompt.question('Type ' + phrase + ' to record this decision only\n')) === phrase);
      } finally {
        prompt.close();
      }
      console.log(await store.decide(id, digest, action));
    }
  }
} catch {
  console.error('Review refused. Verify the receipt, expiry, base and vault permissions.');
  process.exitCode = 1;
}
