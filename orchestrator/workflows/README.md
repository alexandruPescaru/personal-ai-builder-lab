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

`telegram-intake-v0.1.json` handles private Telegram messages from the configured operator.

- `/start` and `/help` provide static bot responses.
- `/new <objective>` validates the Telegram update ID and non-empty objective, then calls `lab.intake()` through the dedicated `lab_telegram_intake` PostgreSQL credential.
- `/status <task-id>` validates a UUID and calls `lab.get_task_status()` through the same limited intake principal. It reports only task ID, status, attempt count and update time; unknown IDs return a not-found response.
- `/cancel` remains unavailable because the database cancellation function requires the separate operator role. Do not bind an operator credential to the Telegram intake workflow.
- `Validate /new command` checks the Telegram update ID and objective length before the `Valid /new objective?` branch. `Build and validate task envelope` then creates and validates the schema-version `1.0` envelope before PostgreSQL access. The envelope uses task type `research`, interactive execution mode, a 900-second timeout, and the `web:research` / `model:inference` permissions.
- The Telegram `update_id` is the intake idempotency key. PostgreSQL returns the existing task ID for duplicate deliveries.
- New tasks are reported as `accepted`. This workflow does not assign a worker profile, approve execution, create an outbox entry, or dispatch a queue message.
- Invalid `/new` syntax receives a usage response.
- Unauthorized senders are routed to `/access_denied` before command parsing. The authorization condition requires the configured chat ID, sender ID, and a private chat.

### Local workflow tests

Run the workflow Code-node and routing tests from the repository root with Node.js 20 or later:

```bash
node --test orchestrator/workflows/tests/telegram-intake.test.mjs
```

The tests load the exported workflow JSON. They cover sender authorization, inactive export state, `/new` validation and contract parity, `/status` UUID validation and database routing, and invalid-envelope rejection. They do not call Telegram, PostgreSQL, n8n, or Azure. A passing local test run is not a substitute for controlled database integration testing.

### Import and activation prerequisites

After importing the workflow, select the existing dedicated PostgreSQL intake credential on the `Create task in PostgreSQL` and `Get task status from PostgreSQL` nodes. Do not select the n8n internal database credential or an operator credential.

The PostgreSQL runtime gate must be open through the separately approved recovery/activation procedure before invoking `lab.intake()`. Keep the runtime gate closed until all security and integration acceptance checks are complete. Do not use `/new` as a gate test.

The exported workflow intentionally contains no PostgreSQL credential ID or secret. Rebind the credential in the local n8n UI after import.
