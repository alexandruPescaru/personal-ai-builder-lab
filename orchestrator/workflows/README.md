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
- The task envelope is constructed in SQL with schema version `1.0`, task type `research`, interactive execution mode, a 900-second timeout, and the `web:research` / `model:inference` permissions.
- The Telegram `update_id` is the intake idempotency key. PostgreSQL returns the existing task ID for duplicate deliveries.
- New tasks are reported as `accepted`. This workflow does not assign a worker profile, approve execution, create an outbox entry, or dispatch a queue message.
- Invalid `/new` syntax receives a usage response.

### Import and activation prerequisites

After importing the workflow, select the existing dedicated PostgreSQL intake credential on the `Create task in PostgreSQL` node. Do not select the n8n internal database credential or an operator credential.

The PostgreSQL runtime gate must be open through the separately approved recovery/activation procedure before invoking `lab.intake()`. Keep the runtime gate closed until all security and integration acceptance checks are complete. Do not use `/new` as a gate test.

The exported workflow intentionally contains no PostgreSQL credential ID or secret. Rebind the credential in the local n8n UI after import.
