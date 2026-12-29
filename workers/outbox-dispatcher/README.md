# PostgreSQL outbox dispatcher

This worker polls PostgreSQL through `lab.claim_outbox()` and sends a
notification to the existing `agent-tasks` Azure Storage Queue. It then records
the delivery outcome through `lab.finish_outbox()`. PostgreSQL remains the
authority for task state and queue messages remain notifications.

The serialized queue body contains exactly these two keys:

```json
{"task_id":"<uuid>","schema_version":"1.0"}
```

The claim token, outbox ID, dispatch generation and assigned worker profile
remain inside the dispatcher. Duplicate queue delivery is possible if a send
succeeds but `finish_outbox()` does not; consumers must rely on PostgreSQL
claims and fencing.

## Runtime configuration

- `DATABASE_URL`: connection string for the separately provisioned
  `lab_dispatcher` database login. Supply it through the deployment platform's
  secret reference. Never put it in Git or print it in logs.
- `QUEUE_ACCOUNT_URL`: nonsecret queue service endpoint, for example
  `https://<storage-account>.queue.core.windows.net`.
- `QUEUE_NAME`: queue name; defaults to `agent-tasks`.
- `OUTBOX_LEASE_SECONDS`: database claim lease; defaults to 60 and must be
  between 1 and 7200 seconds.
- `POLL_INTERVAL_MS`: idle/error polling delay; defaults to 2000 and must be
  between 100 and 60000 milliseconds.

Queue authentication uses `DefaultAzureCredential`; a deployed job should use
its managed identity and only the required Storage Queue data-plane role.
Database and queue access, network connectivity, identity assignments and
secret references are prerequisites for a future runtime acceptance. This
repository change does not provision them.

## Local checks

```bash
npm test
```

The tests use fake database and queue adapters. They do not connect to
PostgreSQL or Azure and do not send queue messages. Keep runtime dispatch off
until a separate controlled acceptance is approved.
