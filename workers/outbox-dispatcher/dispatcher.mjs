const CLAIM_SQL = 'SELECT * FROM lab.claim_outbox($1::integer)';
const FINISH_SQL = 'SELECT lab.finish_outbox($1::bigint, $2::bigint, $3::text) AS finished';
const TASK_ID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function permanentQueueFailure(error) {
  const status = error?.statusCode ?? error?.response?.status;
  return Number.isInteger(status) && status >= 400 && status < 500 && status !== 408 && status !== 429;
}

function validClaim(claim) {
  return /^[1-9][0-9]*$/.test(String(claim.outbox_id))
    && /^[1-9][0-9]*$/.test(String(claim.claim_token))
    && typeof claim.task_id === 'string'
    && TASK_ID_PATTERN.test(claim.task_id)
    && typeof claim.schema_version === 'string'
    && claim.schema_version.length > 0;
}

export async function dispatchOne({ database, queue, leaseSeconds = 60 }) {
  if (!Number.isInteger(leaseSeconds) || leaseSeconds < 1 || leaseSeconds > 7200) {
    throw new RangeError('leaseSeconds must be between 1 and 7200');
  }

  const claimed = await database.query(CLAIM_SQL, [leaseSeconds]);
  const claim = claimed.rows[0];
  if (!claim) return { claimed: false };

  let outcome;
  if (!validClaim(claim)) {
    outcome = 'permanent';
  } else {
    const message = JSON.stringify({
      task_id: claim.task_id,
      schema_version: claim.schema_version,
    });
    try {
      await queue.sendMessage(message);
      outcome = 'sent';
    } catch (error) {
      outcome = permanentQueueFailure(error) ? 'permanent' : 'transient';
    }
  }

  const finished = await database.query(FINISH_SQL, [claim.outbox_id, claim.claim_token, outcome]);
  return {
    claimed: true,
    outcome,
    finished: finished.rows[0]?.finished === true,
  };
}
