# Workflows

Store exported, version-controlled n8n workflows here.

Each workflow should document:
- Trigger and input schema.
- Task state transitions.
- Dependencies and external services.
- Retry and timeout behavior.
- Required permissions.
- Human approval points.
- Output artifacts and evidence.

Do not commit credential values or environment-specific secrets.

## Telegram intake workflow

`telegram-intake-v0.2.json` handles private Telegram messages from the configured operator. The export remains inactive; importing it does not activate the workflow.

- `/start` and `/help` provide static bot responses.
- `/new <objective>` validates the Telegram update ID and non-empty objective, then calls `lab.intake()` through the dedicated `lab_telegram_intake` PostgreSQL credential as an interactive research task.
- `/code <objective>` creates a coding envelope for `alexandruPescaru/personal-ai-builder-lab` on `project-orchestrator-dev`. It requests the coding worker profile, autonomous execution, a 30-minute task limit, and only `repo:read`, `repo:branch-write` and `model:inference`. Execution approval is required. The database policy and operator assignment remain authoritative; intake alone does not queue or execute the task.
- `/status <task-id>` validates a UUID and calls `lab.get_task_status()` through the same limited intake principal. It reports only task ID, status, attempt count and update time; unknown IDs return a not-found response.
- `/cancel` remains unavailable because the database cancellation function requires the separate operator role. Do not bind an operator credential to the Telegram intake workflow.
- Both task commands check the Telegram update ID and objective length before the `Valid /new objective?` branch. `Build and validate task envelope` validates each schema-version `1.0` envelope before PostgreSQL access. `/new` retains the research task type, interactive mode and research permissions. `/code` constructs the restricted coding envelope described above.
- The Telegram `update_id` is the intake idempotency key. PostgreSQL returns the existing task ID for duplicate deliveries.
- New tasks are reported as `accepted`. This workflow does not assign a worker profile, approve execution, create an outbox entry, or dispatch a queue message.
- Invalid `/new` syntax receives a usage response.
- Only private text messages with an exact numeric sender and chat match reach the parser. Invalid updates stop silently. Use bare commands without a bot suffix. The coding route defaults to the unknown-command response until separately enabled.
- See the [Telegram staging checklist](../telegram/README.md) for runtime settings, credential binding and webhook controls.

### Local workflow tests

Run the workflow Code-node and routing tests from the repository root with Node.js 20 or later:

```bash
node --test orchestrator/workflows/tests/telegram-intake.test.mjs
```

The tests load the template and evaluate its JavaScript expressions with synthetic identities. They check the coding opt-in, permission limits, credential isolation and reply routing. They cover sender authorization, inactive export state, `/new` validation and contract parity, `/status` UUID validation and database routing, and invalid-envelope rejection. They do not call Telegram, PostgreSQL, n8n, or Azure. A passing local test run is not a substitute for controlled database integration testing.

### Import and activation prerequisites

During separately approved inactive staging, bind the same Telegram API credential to the trigger and all eight send nodes. Select the existing dedicated PostgreSQL intake credential on the `Create task in PostgreSQL` and `Get task status from PostgreSQL` nodes. Do not select the n8n internal database credential or an operator credential.

The PostgreSQL runtime gate must be open through the separately approved recovery/activation procedure before invoking `lab.intake()`. Keep the runtime gate closed until all security and integration acceptance checks are complete. Do not use `/new` or `/code` as a gate test. The coding profile requires a separately provisioned worker principal and an enabled coding intake policy before `/code` can create a policy-current task. The administrator-only preparation script is [prepare-coding-worker.sql](../database/ops/prepare-coding-worker.sql); it leaves the new principal disabled and the runtime gate closed. Review its preconditions and postconditions before any use.

The permanent Cloudflare hostname is an ingress endpoint for n8n. It must not expose the local Codex worker. Protect the n8n editor with Cloudflare Access while preserving Telegram webhook delivery to the intended workflow endpoint.

The exported workflow intentionally contains no PostgreSQL credential ID or secret. Rebind the credential in the local n8n UI after import.
