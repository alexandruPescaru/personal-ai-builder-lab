# Telegram interface

## Bot setup
1. Create a bot with Telegram's BotFather.
2. Store the token in Key Vault and create an n8n credential through the n8n UI.
3. Record the numeric Telegram user ID and private chat ID for the authorized operator.
4. Add those IDs to the runtime allowlist configuration. Do not infer identity from display name or username.
5. Test only with a private chat.
6. Configure the public HTTPS webhook after the ACA application is deployed.

Never commit the bot token, webhook secret or exported n8n credential data.

## Initial command vocabulary
- `/start`: show available commands and explain that the bot is private.
- `/help`: show command syntax.
- `/new <objective>`: submit a research, product, architecture, validation or coding task.
- `/status <task-id>`: retrieve authoritative task status.
- `/cancel <task-id>`: request cancellation if the task has not passed a non-cancellable stage.
- `/approve <approval-id>`: approve only the specific action described in the approval request.
- `/reject <approval-id>`: reject the specific action.

The parser must reject unknown commands, malformed IDs, oversized messages and unauthorized senders.

## Authorization
Authorization is based on numeric Telegram user ID and chat ID. Default policy:
- Only the configured operator user ID.
- Only a private chat with the configured chat ID.
- No groups or channels.
- No permissions granted by message content.
- No command may approve its own request or alter the allowlist.

Every approval message must include the action, target, relevant diff/What-If summary, expiry and approval ID. An approval token is single-use and bound to one task/action.

## Response behavior
Return a task ID immediately after durable task creation. Report queue dispatch only after the authorized outbox delivery has occurred. Report progress from persisted state, not in-memory workflow execution. Never report success until the worker result is persisted and validated.


## PostgreSQL intake integration

The initial n8n workflow routes `/new <objective>` to `lab.intake()` using the dedicated `lab_telegram_intake` login and the nonsecret source reference `telegram-primary`.

The Telegram `update_id` is reserved as the idempotency key. Re-delivery of the same update returns the original task ID and does not create another task.

The first slice creates only a `research` task envelope with `web:research` and `model:inference` permissions. A new task remains `accepted`; an operator must assign a worker profile and satisfy the trusted policy's separate approval condition before it can be queued. Telegram intake must not assign profiles, approve, cancel, or dispatch tasks.

The inactive versioned n8n workflow supports `/status <task-id>` through the
intake principal's limited `get_task_status` permission. It returns only the
task ID, persisted status, attempt count and update time. `/cancel` remains
unavailable in this workflow because cancellation requires the distinct
operator role; do not bind an operator credential to the Telegram intake path.

The PostgreSQL runtime gate must be opened only through the separately approved runtime activation procedure. Do not test task creation while the gate is closed.
