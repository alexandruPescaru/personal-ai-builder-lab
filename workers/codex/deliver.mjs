import { createInterface } from 'node:readline/promises';
import { artifacts } from './artifacts.mjs';
import { deliver } from './delivery.mjs';
import { check } from './worker.mjs';

const [action, uri, digest, base] = process.argv.slice(2);
try {
  check(process.argv.length === 6 && uri.startsWith('lab-local:'));
  check(process.stdin.isTTY && process.stdout.isTTY);
  const store = artifacts();
  const read = () => store.read(uri.slice('lab-local:'.length), digest);
  async function confirm(step, target, patch) {
    console.log(JSON.stringify(target, null, 2));
    process.stdout.write(patch);
    const phrase = [step, target.repository, base, digest, target.commit].filter(Boolean).join(' ');
    const prompt = createInterface({ input: process.stdin, output: process.stdout });
    try {
      return (await prompt.question('Type ' + phrase + ' to authorize this step\n')) === phrase;
    } finally {
      prompt.close();
    }
  }
  console.log(await deliver({ action, base, digest, read, confirm }));
} catch {
  console.error('Delivery stopped. Check receipt, target, Docker and credentials. Inspect GitHub for a partial push or draft before retrying.');
  process.exitCode = 1;
}
