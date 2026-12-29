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

function authorizationMatches(update) {
  const config = nodeByName('Authorize sender').parameters.conditions;
  const conditions = config.conditions;

  assert.equal(config.combinator, 'and');
  assert.equal(config.options.caseSensitive, true);

  return conditions.every((condition) => {
    assert.equal(condition.operator.type, 'string');
    assert.equal(condition.operator.operation, 'equals');

    let actual;

    if (condition.leftValue.includes('message.chat.id')) {
      actual = String(update.message.chat.id);
    } else if (condition.leftValue.includes('message.from.id')) {
      actual = String(update.message.from.id);
    } else if (condition.leftValue.includes('message.chat.type')) {
      actual = update.message.chat.type;
    } else {
      throw new Error(
        `Unexpected authorization expression: ${condition.leftValue}`
      );
    }

    return actual === condition.rightValue;
  });
}

const authorizedUpdate = {
  update_id: 987654321,
  message: {
    chat: { id: 8924641093, type: 'private' },
    from: { id: 8924641093 },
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

test('authorization false output is wired to access denied, not command parsing', () => {
  const routes = workflow.connections['Authorize sender'].main;
  assert.equal(routes[0][0].node, 'Parse command');
  assert.equal(routes[1][0].node, 'Send Telegram response /access_denied');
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
  update.message.text = '/code@LabBot Add a bounded feature';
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
