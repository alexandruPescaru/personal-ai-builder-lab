import { digest, applyEdits, requireOk, targetFor } from '../managed.mjs';

// The queue contains only a digest. A private, immutable request binds the
// reviewed issue, base and stylesheet to one attempt across delivery retries.
export async function processTask(id, store, generate, clock = () => new Date()) {
  requireOk(/^[a-f0-9]{64}$/.test(id), 'ID');
  const raw = await store.read(id + '.json');
  requireOk(digest(raw) === id && raw.length <= 64000, 'HASH');
  const { project, base, task, issue, source } = JSON.parse(raw);
  requireOk(project === 'apescaru.com' && /^[a-f0-9]{40}$/.test(base) &&
    Number.isSafeInteger(issue) && issue > 0 && typeof source === 'string' &&
    typeof task === 'string' && /^[a-zA-Z0-9 .,!?()-]{12,400}$/.test(task) &&
    !/password|token|secret|api.key|[0-9]{7}/i.test(task) &&
    targetFor(task) === 'review/style.css', 'POLICY');
  if (!await store.create('claims/' + id, 'claimed')) return 'DUPLICATE';
  const today = () => clock().toISOString().slice(0,10);
  let result = { id, base, issue, status: 'DAILY_LIMIT' };
  let day = today();
  for (let slot = 0; slot < 3;) {
    const reserved = await store.create('budget/' + day + '/' + slot, id);
    const current = today();
    if (day !== current) {
      // Abandon any previous-day reservation. It cannot authorize today's call.
      day = current;
      slot = 0;
      continue;
    }
    slot++;
    if (!reserved) continue;
    try {
      const proposal = await generate(task, source);
      const css = applyEdits(source,proposal);
      result = { id, base, issue, status: 'PROPOSED', proposal, sha256: digest(css) };
    } catch (e) {
      const status = /^(CLI_AUTH|CLI_CONFIG|CLI_QUOTA|CLI_FAILED|CSS_POLICY|CSS_RESOURCE|EDIT_SIZE|EDIT_COUNT|EDIT_SHAPE|AMBIGUOUS_EDIT)$/.test(e.message)
        ? e.message : 'REJECTED';
      result = { id, base, issue, status };
    }
    break;
  }
  requireOk(await store.create(id + '.json',JSON.stringify(result)), 'RESULT_EXISTS');
  return result.status;
}
