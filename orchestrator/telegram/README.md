# Telegram interface

## Inactive v0.2 template

The [workflow](../workflows/telegram-intake-v0.2.json) accepts bare commands in a private chat. Use /help without a bot suffix. Messages from bots, non-text updates, malformed identities and unauthorized senders stop before parsing or replying.

| Runtime setting | Required value |
| --- | --- |
| TELEGRAM_OPERATOR_USER_ID | Operator's positive numeric Telegram user ID as a canonical decimal string |
| TELEGRAM_OPERATOR_CHAT_ID | Authorized private chat ID in the same format |
| TELEGRAM_ENABLE_CODE | Leave unset or false. Only the exact string `true` enables coding requests after separate approval. |

Supply these variables to the n8n process through the approved deployment configuration. A local Compose .env file alone does not forward new variables. The current Compose service does not yet pass them through. Verify expression access to these specific settings before activation. Missing or inaccessible settings must block intake. Never put real identities, credential exports or bot tokens in Git.

## Inactive staging and webhook review

1. After staging approval, back up v0.1 privately and leave it inactive. Import v0.2 as a new inactive workflow. Verify fresh workflow, trigger node and webhook IDs before publishing anything. Stop if missing or reused. The installed trigger derives its authentication value from identifiers. Treat them as sensitive and never commit a raw re-export. Removing them from the template does not invalidate historical exports.
2. Bind one managed Telegram API credential to the trigger and all eight Telegram reply nodes. Bind only the dedicated intake credential to both PostgreSQL nodes. No reply constructs a bot-token URL. The legacy Compose token remains a separate deployment concern until v0.1 rollback dependencies are retired.
3. Keep the runtime gate closed and all principals disabled. Do not execute the trigger, use test mode, register a webhook or activate either workflow during staging. Check the generated production path privately. Do not post it in issues or logs.
4. Keep the editor behind owner-only Access and MFA. Leave hooks limited to exact GET /healthz until ingress approval. For delivery, allow only HTTPS POST to the exact production path with no query, matching tunnel and edge rules, cache bypass and rate limits. Block test, wildcard, API and editor paths. Review current Telegram sender networks before adding source restrictions. Require native secret-header validation and assess independent edge authentication before publication.
5. Before separately approved activation, inspect getWebhookInfo privately for an existing registration and pending updates. The installed trigger can drop pending updates on registration. Resolve any backlog with the owner first. Never run two triggers against the same bot.
6. In an approved test window verify missing and wrong secrets fail before execution, unrelated paths and methods remain blocked, and denied identities have no side effects. Keep database activation separate. Only after database approval test replay deduplication and confirm no automatic dispatch. Coding and worker execution each require separate approval.

For rollback, block public POST first, deactivate the new workflow and verify webhook deregistration. Restore health-only ingress, verify both workflows inactive, gate closed, principals disabled and no new outbox rows. Keep v0.1 inactive. If the gate was opened, use the authorized quarantine procedure.

## Commands in v0.2

- /start and /help return static guidance.
- /new requests interactive research.
- /code requests a coding task only when explicitly enabled. It cannot grant approval or start a worker.
- /status accepts a task UUID.
- /cancel reports unavailable. /approve and /reject have no privileged route.

## Authorization
Authorization is based on numeric Telegram user ID and chat ID. Default policy:
- Only the configured operator user ID.
- Only a private chat with the configured chat ID.
- No groups or channels.
- No permissions granted by message content.
- No command may approve its own request or alter the allowlist.


## Response behavior
Return a task ID immediately after durable task creation. Report queue dispatch only after the authorized outbox delivery has occurred. Report progress from persisted state, not in-memory workflow execution. Never report success until the worker result is persisted and validated.


## PostgreSQL intake integration

The initial n8n workflow routes `/new <objective>` to `lab.intake()` using the dedicated `lab_telegram_intake` login and the nonsecret source reference `telegram-primary`.

The Telegram `update_id` is reserved as the idempotency key. Re-delivery of the same update returns the original task ID and does not create another task.

The `/new` route creates a `research` task envelope with `web:research` and `model:inference` permissions. A new task remains `accepted`; an operator must assign a worker profile and satisfy the trusted policy's separate approval condition before it can be queued. Telegram intake must not assign profiles, approve, cancel, or dispatch tasks.

The inactive versioned n8n workflow supports `/status <task-id>` through the
intake principal's limited `get_task_status` permission. It returns only the
task ID, persisted status, attempt count and update time. `/cancel` remains
unavailable in this workflow because cancellation requires the distinct
operator role; do not bind an operator credential to the Telegram intake path.

The PostgreSQL runtime gate must be opened only through the separately approved runtime activation procedure. Do not test task creation while the gate is closed.
