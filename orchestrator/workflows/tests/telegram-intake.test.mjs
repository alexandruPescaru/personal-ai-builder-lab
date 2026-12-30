import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import vm from 'node:vm';
import test from 'node:test';

const here = dirname(fileURLToPath(import.meta.url));
const workflowPath = join(here, '..', 'telegram-intake-v0.2.json');
const workflow = JSON.parse(readFileSync(workflowPath, 'utf8'));
const contractPath = join(here, '..', '..', '..', 'contracts', 'task-envelope.schema.json');
const contractSchema = JSON.parse(readFileSync(contractPath, 'utf8'));

function nodeByName(name) {
  const node = workflow.nodes.find((candidate) => candidate.name === name);
  assert.ok(node, `Workflow node not found: ${name}`);
  return node;
}

function runCodeNode(name, input) {
  const source = nodeByName(name).parameters.jsCode;
  const context = {
    $input: { item: { json: input } },
    $json: input,
    Date,
    Error,
    JSON,
    Math,
    Number,
    Object,
    RegExp,
    Set,
  };
  return vm.runInNewContext(`(function () {\n${source}\n})()`, context);
}

function inlineEnvelopeSchema() {
  const source = nodeByName('Build and validate task envelope').parameters.jsCode;
  const schemaStart = source.indexOf('const schema = ');
  const schemaEnd = source.indexOf('function uuidV4()', schemaStart);
  assert.notEqual(schemaStart, -1, 'Inline envelope schema was not found');
  assert.notEqual(schemaEnd, -1, 'Inline envelope schema end was not found');
  const schemaSource = source.slice(schemaStart, schemaEnd);
  return vm.runInNewContext(`(function () {\n${schemaSource}\nreturn schema;\n})()`);
}

function runInlineValidator() {
  const source = nodeByName('Build and validate task envelope').parameters.jsCode;
  const validatorStart = source.indexOf('function typeMatches');
  const validatorEnd = source.indexOf('const errors = [];', validatorStart);
  assert.notEqual(validatorStart, -1, 'Inline schema validator was not found');
  assert.notEqual(validatorEnd, -1, 'Inline schema validator body was not found');
  const validatorSource = source.slice(validatorStart, validatorEnd);
  return vm.runInNewContext(`(function () {\n${validatorSource}\nreturn { validate };\n})()`);
}

const operator = { TELEGRAM_OPERATOR_USER_ID: '101', TELEGRAM_OPERATOR_CHAT_ID: '202' };

function evaluate(expression, update, env) {
  assert.match(expression, /^={{ .* }}$/);
  return vm.runInNewContext(expression.slice(3, -2), { $json: update, $env: env });
}

function authorizationMatches(update, env = operator) {
  const { conditions: config, looseTypeValidation } = nodeByName('Authorize sender').parameters;
  assert.equal(looseTypeValidation, false);
  assert.equal(config.options.typeValidation, 'strict');
  assert.equal(config.combinator, 'and');
  assert.equal(config.conditions.length, 1);
  const [condition] = config.conditions;
  assert.equal(condition.operator.operation, 'equals');
  assert.equal(condition.rightValue, 'true');
  return evaluate(condition.leftValue, update, env) === condition.rightValue;
}

function route(text, env = operator) {
  const { rules, options } = nodeByName('Parse command').parameters;
  assert.equal(options.fallbackOutput, 'extra');
  const index = rules.values.findIndex(({ conditions }) => {
    const [condition] = conditions.conditions;
    assert.equal(condition.operator.operation, 'equals');
    return evaluate(condition.leftValue, { message: { text } }, env) === condition.rightValue;
  });
  return workflow.connections['Parse command'].main.at(index)[0].node;
}

const authorizedUpdate = {
  update_id: 987654321,
  message: {
    chat: { id: 202, type: 'private' },
    from: { id: 101, is_bot: false },
    text: '/new Test objective',
  },
};

test('authorization accepts the configured operator in a private chat', () => {
  assert.equal(authorizationMatches(authorizedUpdate), true);
});

test('authorization rejects a different chat ID', () => {
  const update = structuredClone(authorizedUpdate);
  update.message.chat.id = 123456;
  assert.equal(authorizationMatches(update), false);
});

test('authorization rejects a different sender ID', () => {
  const update = structuredClone(authorizedUpdate);
  update.message.from.id = 123456;
  assert.equal(authorizationMatches(update), false);
});

test('authorization rejects group chats', () => {
  const update = structuredClone(authorizedUpdate);
  update.message.chat.type = 'group';
  assert.equal(authorizationMatches(update), false);
});

test('only approved messages reach parsing, with no side effects on denial', () => {
  const targets = name => workflow.connections[name].main.map(output => output.map(edge => edge.node));
  assert.deepEqual(targets('Telegram Trigger'), [['Authorize sender']]);
  assert.deepEqual(targets('Authorize sender'), [['Parse command'], []]);
});

test('missing, malformed or swapped operator configuration fails closed', () => {
  for (const env of [{}, { TELEGRAM_OPERATOR_USER_ID: '101' }, { TELEGRAM_OPERATOR_CHAT_ID: '202' },
    { ...operator, TELEGRAM_OPERATOR_USER_ID: '0101' },
    { TELEGRAM_OPERATOR_CHAT_ID: '101', TELEGRAM_OPERATOR_USER_ID: '202' }]) {
    assert.equal(authorizationMatches(authorizedUpdate, env), false);
  }
});

test('malformed, bot, channel and non-text updates are denied', () => {
  const { message } = authorizedUpdate;
  for (const patch of [{}, { message: null }, { update_id: -1 }, { update_id: 1.5 },
    { update_id: Number.MAX_SAFE_INTEGER + 1 }, { message: { ...message, text: null } },
    { message: { ...message, text: ' ' } }, { message: { ...message, from: null } },
    { message: { ...message, from: { id: '101', is_bot: false } } },
    { message: { ...message, from: { id: 101, is_bot: true } } },
    { message: { ...message, chat: { id: 202, type: 'channel' } } }]) {
    const update = Object.keys(patch).length ? { ...authorizedUpdate, ...patch } : {};
    assert.equal(authorizationMatches(update), false);
  }
});

test('coding requires explicit opt-in and privileged commands never reach SQL', () => {
  const fallback = 'Send Telegram response /fallback';
  const enabled = { ...operator, TELEGRAM_ENABLE_CODE: 'true' };
  for (const value of [undefined, 'false', '1', 'TRUE']) {
    assert.equal(route('/code build', { ...operator, TELEGRAM_ENABLE_CODE: value }), fallback);
  }
  assert.equal(route('/code build', enabled), 'Validate /new command');
  assert.equal(route('/new research'), 'Validate /new command');
  assert.equal(route('/start'), 'Send Telegram response /start');
  assert.equal(route('/status id'), 'Validate /status command');
  assert.equal(route('/cancel id'), 'Send Telegram response /cancel');
  for (const command of ['/approve id', '/reject id', '/code@OtherBot build', '/newer x']) {
    assert.equal(route(command, enabled), fallback);
  }
});

test('template has no deployment bindings or token-bearing HTTP nodes', () => {
  for (const key of ['id', 'versionId', 'meta', 'pinData']) assert.ok(!(key in workflow));
  assert.doesNotMatch(JSON.stringify(workflow), /api\.telegram\.org|TELEGRAM_BOT_TOKEN/);
  const trigger = nodeByName('Telegram Trigger');
  assert.equal(trigger.typeVersion, 1.5);
  assert.deepEqual(trigger.parameters.updates, ['message']);
  for (const node of workflow.nodes) {
    for (const key of ['id', 'credentials', 'webhookId']) assert.ok(!(key in node));
    assert.notEqual(node.type, 'n8n-nodes-base.httpRequest');
    if (!node.name.startsWith('Send Telegram response')) continue;
    assert.equal(node.type, 'n8n-nodes-base.telegram');
    assert.equal(node.parameters.operation, 'sendMessage');
    assert.equal(node.parameters.chatId, "={{ $('Telegram Trigger').item.json.message.chat.id }}");
    assert.ok(!workflow.connections[node.name]?.main.flat().length);
    if (node.parameters.text.startsWith('=')) evaluate(node.parameters.text, { created: true }, {});
  }
});

test('only the two parameterized intake functions are reachable as SQL nodes', () => {
  const sql = workflow.nodes.filter(node => node.type === 'n8n-nodes-base.postgres');
  assert.equal(sql.length, 2);
  for (const { parameters } of sql) {
    assert.match(parameters.query, /\$1::jsonb/);
    assert.doesNotMatch(parameters.query, /{{|\b(?:insert|update|delete|call|grant|execute)\b/i);
    assert.match(parameters.options.queryReplacement, /^={{ JSON\.stringify/);
  }
  const calls = sql.flatMap(node => node.parameters.query.match(/lab\.\w+/g) ?? []);
  assert.deepEqual(calls.sort(), ['lab.get_task_status', 'lab.intake']);
  const intake = nodeByName('Create task in PostgreSQL').parameters;
  assert.match(intake.query, /'telegram-primary'/);
  assert.match(intake.query, /'update_id'\)::bigint/);
  assert.deepEqual(JSON.parse(evaluate(intake.options.queryReplacement, {
    update_id: 7, envelope: { objective: "quote ' and comma ," }, extra: 'ignored',
  }, {})), { update_id: 7, envelope: { objective: "quote ' and comma ," } });
});

test('duplicate acknowledgement returns the existing ID without claiming new work', () => {
  const text = nodeByName('Send Telegram response /new').parameters.text;
  const reply = evaluate(text, { created: false, task_id: 'existing-id' }, {});
  assert.match(reply, /already processed/);
  assert.match(reply, /existing-id/);
  assert.doesNotMatch(reply, /Task accepted/);
});

test('unsupported task types fail before envelope creation', () => {
  assert.throws(() => runCodeNode('Build and validate task envelope', {
    update_id: 7, objective: 'Example', task_type: 'qa',
  }), /Unsupported task type/);
});

test('workflow export remains inactive', () => {
  assert.equal(workflow.active, false);
});

test('valid /status command extracts a task UUID', () => {
  const result = runCodeNode('Validate /status command', {
    message: { text: '/status B75AC614-946E-41A3-BEF8-3DDAE330200A' },
  });
  assert.deepEqual(JSON.parse(JSON.stringify(result.json)), {
    valid: true,
    task_id: 'b75ac614-946e-41a3-bef8-3ddae330200a',
  });
});

test('invalid /status syntax is rejected before PostgreSQL access', () => {
  for (const text of ['/status', '/status nope', '/status 00000000-0000-0000-0000-000000000000 extra']) {
    const result = runCodeNode('Validate /status command', { message: { text } });
    assert.equal(result.json.valid, false, `Expected invalid status input to be rejected: ${text}`);
  }

  const routes = workflow.connections['Valid /status task ID?'].main;
  assert.equal(routes[0][0].node, 'Get task status from PostgreSQL');
  assert.equal(routes[1][0].node, 'Send Telegram response /status invalid');
});

test('status lookup uses PostgreSQL authoritative status through the intake function', () => {
  const query = nodeByName('Get task status from PostgreSQL').parameters.query;
  assert.match(query, /lab\.get_task_status\(requested\.task_id\)/);
  assert.match(query, /LEFT JOIN LATERAL/);
  assert.equal(
    workflow.connections['Format task status response'].main[0][0].node,
    'Send Telegram response /status',
  );
});

test('valid /new command produces a valid normalized input', () => {
  const result = runCodeNode('Validate /new command', authorizedUpdate);
  assert.deepEqual(JSON.parse(JSON.stringify(result.json)), {
    valid: true,
    update_id: 987654321,
    objective: 'Test objective',
    task_type: 'research',
  });
});

test('valid /code command routes through validated coding envelope creation', () => {
  const update = structuredClone(authorizedUpdate);
  update.message.text = '/code Add a bounded feature';
  const parsed = runCodeNode('Validate /new command', update);
  assert.deepEqual(JSON.parse(JSON.stringify(parsed.json)), {
    valid: true,
    update_id: 987654321,
    objective: 'Add a bounded feature',
    task_type: 'coding',
  });

  const built = runCodeNode('Build and validate task envelope', parsed.json).json.envelope;
  assert.equal(built.task_type, 'coding');
  assert.equal(built.execution_mode, 'autonomous');
  assert.equal(built.worker_profile, 'coding');
  assert.equal(built.timeout_seconds, 1800);
  assert.equal(built.approval.required_before_execution, true);
  assert.deepEqual(JSON.parse(JSON.stringify(built.permissions)), [
    'repo:read', 'repo:branch-write', 'model:inference',
  ]);
  assert.deepEqual(JSON.parse(JSON.stringify(built.context)), {
    project_id: 'personal-ai-builder-lab',
    repository: 'alexandruPescaru/personal-ai-builder-lab',
    base_branch: 'project-orchestrator-dev',
  });
});

test('/code is authorized through the same private operator-only route as /new', () => {
  const outputs = workflow.nodes.find((node) => node.name === 'Parse command').parameters.rules.values;
  const codeOutput = outputs.findIndex((rule) => rule.conditions.conditions[0].rightValue === '/code');
  assert.notEqual(codeOutput, -1);
  const route = workflow.connections['Parse command'].main[codeOutput][0];
  assert.equal(route.node, 'Validate /new command');
});

test('empty /new objective is rejected and routed to the invalid response', () => {
  const result = runCodeNode('Validate /new command', {
    ...authorizedUpdate,
    message: { ...authorizedUpdate.message, text: '/new   ' },
  });
  assert.equal(result.json.valid, false);
  const routes = workflow.connections['Valid /new objective?'].main;
  assert.equal(routes[1][0].node, 'Send Telegram response /new invalid');
});

test('empty /code objective is rejected before envelope creation', () => {
  const update = structuredClone(authorizedUpdate);
  update.message.text = '/code';
  const result = runCodeNode('Validate /new command', update);
  assert.equal(result.json.valid, false);
  assert.equal(result.json.task_type, 'coding');
  assert.equal(workflow.connections['Valid /new objective?'].main[1][0].node, 'Send Telegram response /new invalid');
});

test('invalid Telegram update ID is rejected before envelope creation', () => {
  const result = runCodeNode('Validate /new command', {
    ...authorizedUpdate,
    update_id: -1,
  });
  assert.equal(result.json.valid, false);
  assert.throws(
    () => runCodeNode('Build and validate task envelope', {
      update_id: -1,
      objective: 'Test objective',
    }),
    /Invalid Telegram update_id/,
  );
});

test('objective over 12000 characters is rejected before envelope creation', () => {
  const objective = 'x'.repeat(12001);
  const result = runCodeNode('Validate /new command', {
    ...authorizedUpdate,
    message: { ...authorizedUpdate.message, text: `/new ${objective}` },
  });
  assert.equal(result.json.valid, false);
  assert.throws(
    () => runCodeNode('Build and validate task envelope', {
      update_id: 987654321,
      objective,
    }),
    /Objective must contain between 1 and 12000 characters/,
  );
});

test('envelope builder returns a schema-version 1.0 envelope requiring approval', () => {
  const result = runCodeNode('Build and validate task envelope', {
    update_id: 987654321,
    objective: 'Test objective',
  });
  const { update_id: updateId, envelope } = result.json;
  assert.equal(updateId, 987654321);
  assert.equal(envelope.schema_version, '1.0');
  assert.match(envelope.task_id, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i);
  assert.match(envelope.correlation_id, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i);
  assert.equal(Number.isNaN(Date.parse(envelope.created_at)), false);
  assert.equal(envelope.approval.required_before_execution, true);
  assert.deepEqual(JSON.parse(JSON.stringify(envelope.permissions)), ['web:research', 'model:inference']);
});

test('embedded workflow schema matches the canonical task-envelope contract', () => {
  assert.deepEqual(
    JSON.parse(JSON.stringify(inlineEnvelopeSchema())),
    contractSchema,
  );
});

test('inline validator rejects schema violations before PostgreSQL intake', () => {
  const { validate } = runInlineValidator();
  const invalidCases = [
    [{ ...runCodeNode('Build and validate task envelope', { update_id: 1, objective: 'Check' }).json.envelope, extra: true }, 'additional property'],
    [{ ...runCodeNode('Build and validate task envelope', { update_id: 1, objective: 'Check' }).json.envelope, task_type: 'unknown' }, 'allowed enum'],
    [{ ...runCodeNode('Build and validate task envelope', { update_id: 1, objective: 'Check' }).json.envelope, timeout_seconds: 29 }, 'minimum'],
    [{ ...runCodeNode('Build and validate task envelope', { update_id: 1, objective: 'Check' }).json.envelope, permissions: ['model:inference', 'model:inference'] }, 'duplicate array items'],
  ];

  for (const [envelope, expectedError] of invalidCases) {
    const errors = [];
    validate(envelope, inlineEnvelopeSchema(), '$', errors);
    assert.ok(errors.some((error) => error.includes(expectedError)), `Expected validation error containing: ${expectedError}`);
  }
});

test('envelope builder is upstream of PostgreSQL and throws before that node on invalid input', () => {
  const routes = workflow.connections['Build and validate task envelope'].main;
  assert.equal(routes[0][0].node, 'Create task in PostgreSQL');
  assert.throws(
    () => runCodeNode('Build and validate task envelope', {
      update_id: 987654321,
      objective: '',
    }),
    /Objective must contain between 1 and 12000 characters/,
  );
});
