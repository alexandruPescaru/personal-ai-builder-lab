// Only host-defined stages may cross the worker boundary. Never inspect a
// thrown object's properties, stringify it, or retain it as an error cause.
const stages = new Set([
  'LAUNCH',
  'CLAIM',
  'LEASE',
  'PREPARE',
  'GENERATE',
  'MODEL_PROCESS',
  'MODEL_TIMEOUT',
  'OUTPUT_READ',
  'OUTPUT_JSON',
  'OUTPUT_SHAPE',
  'INSPECT',
  'MODULE_SCAN',
  'TEST_SCAN',
  'VALIDATE',
  'INDEPENDENT_SUITE',
  'GENERATED_SUITE',
  'PACKAGE',
  'VAULT_WRITE',
  'DISCARD',
  'COMPLETION_UNKNOWN',
  'COMPLETION_DENIED',
  'RECEIPT',
  'CANCELLED',
  'DEADLINE',
]);
const issued = new WeakMap();

function codeFor(stage) {
  return 'CODING_' + (stages.has(stage) ? stage : 'UNKNOWN');
}

export function failure(stage) {
  const code = codeFor(stage);
  const error = new Error(code);
  issued.set(error, code);
  return error;
}

export function diagnostic(error, fallback) {
  return { code: issued.get(error) ?? codeFor(fallback), retryable: false };
}
