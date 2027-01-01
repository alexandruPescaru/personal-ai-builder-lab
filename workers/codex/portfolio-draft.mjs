import { portfolio as p, firstTask, targetFor, requireOk } from './managed.mjs';

export function draftBody(job) {
  return {
    title: job.title, head: job.branch, base: p.branch, draft: true, maintainer_can_modify: false,
    body: [
      '## Portfolio · dev',
      job.task,
      'Changes only ' + targetFor(job.task) + '. Lab job ' + job.id + ' against ' + p.base + '.',
      '## Validation',
      'Passed in a disposable checkout with Node and headless Edge.',
      '- `node scripts/verify.mjs`',
      '- `node review/check.cjs`',
      '- `node review/check.cjs staging`',
      '- `node review/check.cjs production`',
      ...(job.task === firstTask ? ['- `node <lab>/workers/codex/guide-check.cjs`'] : []),
      'No live edge or physical assistive technology tests. Review rendering and accessibility manually.',
      'No infrastructure, deployment or new runtime dependency. Model attempts ' + job.attempts + ' plus local testing.',
      'Human review and manual merge required. Release and deployment are separate decisions.',
    ].join('\n\n'),
  };
}

// A lost POST response is reconciled through the branch before another attempt.
export async function draft(job, request = fetch) {
  requireOk(process.env.GH_TOKEN && job.state === 'pushed', 'DRAFT_AUTH');
  const endpoint = 'https://api.github.com/repos/' + p.repo + '/pulls';
  async function api(suffix, body) {
    const response = await request(endpoint + suffix, {
      method: body ? 'POST' : 'GET', redirect: 'error', signal: AbortSignal.timeout(30000),
      headers: { Authorization: 'Bearer ' + process.env.GH_TOKEN, 'Content-Type': 'application/json' },
      body: body && JSON.stringify(body),
    });
    requireOk(response.ok, 'DRAFT_API');
    return response.json();
  }
  const existing = await api('?state=all&base=dev&head=' + encodeURIComponent(p.repo.split('/')[0] + ':' + job.branch));
  requireOk(Array.isArray(existing) && existing.length <= 1, 'PR_CONFLICT');
  const pr = existing[0] ?? await api('',draftBody(job));
  requireOk(pr.draft && pr.state === 'open' && pr.head.sha === job.commit &&
    pr.base.sha === p.base && pr.base.ref === p.branch && Number.isSafeInteger(pr.number), 'PR_CONFLICT');
  return 'https://github.com/' + p.repo + '/pull/' + pr.number;
}
