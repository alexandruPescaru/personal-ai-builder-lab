import { execFile } from 'node:child_process';
import { failure } from './diagnostics.mjs';
import { randomUUID } from 'node:crypto';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { isDeepStrictEqual } from 'node:util';
import { check, limits, objective, retention, review } from './worker.mjs';
import { hash, inspectFiles, checkBase, checkedPatch } from './artifact-source.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const sha = /^[a-f0-9]{64}$/;
const now = () => Math.floor(Date.now() / 1000);

// No shell string, connection URLs, plaintext arguments or inherited model credentials.
export function windowsVault(fixture = null) {
  check(fixture === null || /^[a-f0-9]{32}$/.test(fixture));
  return (request) => {
    check(process.platform === 'win32');
    const env = {};
    for (const key of [
      'SystemRoot',
      'TEMP',
      'TMP',
      'USERPROFILE',
      'LOCALAPPDATA',
      'APPDATA',
      'ProgramFiles',
      'ProgramData',
    ]) {
      if (process.env[key]) env[key] = process.env[key];
    }
    env.PATH = process.env.PATH;
    const exe = 'pwsh.exe';
    const script = fileURLToPath(new URL('./vault.ps1', import.meta.url));
    return new Promise((resolve, reject) => {
      const fail = () => reject(new Error('Private artifact store unavailable or record invalid'));
      const child = execFile(
        exe,
        ['-NoLogo', '-NoProfile', '-NonInteractive', '-File', script],
        { env, windowsHide: true, timeout: 15000, maxBuffer: 524288 },
        (error, out) => {
          if (error) return fail();
          try {
            resolve(JSON.parse(out));
          } catch {
            fail();
          }
        },
      );
      child.stdin.on('error', fail);
      child.stdin.end(JSON.stringify({ ...request, fixture }));
    });
  };
}

function metadata(files, patch, evidence) {
  check(
    Number.isSafeInteger(evidence.generated) && evidence.generated > 0 && evidence.independent === 14,
  );
  return {
    entries: [files.module, files.tests].map((s, i) => ({
      path: limits.files[i],
      mode: '100644',
      bytes: Buffer.byteLength(s),
      additions: s.split('\n').length - Number(s.endsWith('\n')),
      sha256: hash(s),
    })),
    patchSha256: hash(patch),
    tests: { suite: retention.tests, generated: evidence.generated, independent: evidence.independent },
    scanner: retention.scanner,
    scan: 'passed',
  };
}

function verifyPlan(plan) {
  const expected = review(plan.envelope.task_id, plan, plan.base, plan.expiry);
  check(expected.retention && isDeepStrictEqual(plan, expected));
}

export function artifacts({ repo = root, vault = windowsVault(), clock = now } = {}) {
  async function read(id, sha256) {
    check(uuid.test(id) && sha.test(sha256));
    const { payload, state } = await vault({ op: 'read', id, sha256 });
    const data = JSON.parse(Buffer.from(payload, 'base64').toString('utf8'));
    const { plan, files, created, expires } = data;
    verifyPlan(plan);
    check(data.id === id && data.task === plan.envelope.task_id && data.approval === plan.digest);
    check(data.attempt === 1 && data.fence === '1' && data.version === 1);
    check(
      Number.isSafeInteger(created) &&
        created <= clock() &&
        expires === created + retention.lifetimeSeconds &&
        clock() < expires,
    );
    const patch = checkedPatch(repo, plan.base, files);
    check(
      data.patch === patch &&
        isDeepStrictEqual(data.metadata, metadata(files, patch, data.metadata.tests)),
    );
    check(state === 'pending' || state === 'accept');
    check(clock() < expires);
    return {
      id,
      sha256,
      state,
      task: data.task,
      source: plan.source ?? 'telegram-primary',
      requester: plan.envelope.requested_by,
      objective,
      base: plan.base,
      approval: data.approval,
      attempt: data.attempt,
      fence: data.fence,
      expires: new Date(expires * 1000).toISOString(),
      ...data.metadata,
      patch,
    };
  }
  return {
    async prepare(plan) {
      verifyPlan(plan);
      checkBase(repo, plan.base);
      check((await vault({ op: 'prepare' })).ready === true);
    },
    inspect(plan, files) {
      verifyPlan(plan);
      inspectFiles(files);
      checkBase(repo, plan.base);
    },
    async stage(plan, fence, files, evidence) {
      verifyPlan(plan);
      check(fence === '1');
      const patch = checkedPatch(repo, plan.base, files);
      const id = randomUUID(),
        created = clock();
      const task = plan.envelope.task_id,
        approval = plan.digest;
      const bundle = {
        version: 1,
        id,
        created,
        expires: created + retention.lifetimeSeconds,
        task,
        approval,
        attempt: 1,
        fence,
        plan,
        files,
        patch,
        metadata: metadata(files, patch, evidence),
      };
      const bytes = Buffer.from(JSON.stringify(bundle));
      check(bytes.length <= retention.maxBundleBytes);
      let size_bytes, sha256;
      try {
        ({ size_bytes, sha256 } = await vault({ op: 'stage', id, payload: bytes.toString('base64') }));
        check(sha.test(sha256) && Number.isSafeInteger(size_bytes) && size_bytes > 0);
      } catch {
        throw failure('VAULT_WRITE');
      }
      return {
        id,
        task,
        approval,
        fence,
        reference: {
          name: 'review-v1',
          uri: 'lab-local:' + id,
          content_type: 'application/octet-stream',
          size_bytes,
          sha256,
        },
      };
    },
    async confirm({ id, task, approval, fence, reference }) {
      check(
        (
          await vault({
            op: 'confirm',
            id,
            task,
            approval,
            fence,
            sha256: reference.sha256,
            size_bytes: reference.size_bytes,
          })
        ).confirmed,
      );
    },
    async discard({ id, reference }) {
      check((await vault({ op: 'discard', id, sha256: reference.sha256 })).discarded);
    },
    read,
    async decide(id, sha256, action) {
      check(['accept', 'reject', 'revise'].includes(action));
      const view = await read(id, sha256);
      check(view.state === 'pending');
      return vault({ op: 'decide', id, sha256, action });
    },
    sweep: () => vault({ op: 'sweep' }),
  };
}
