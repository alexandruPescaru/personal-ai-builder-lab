# On-demand portfolio engineering

The first adapter handles public CSS work for apescaru.com. GitHub Issues
records requirements. The owner submits an approved task on dev through
Request portfolio change in the private project. GitHub Actions orchestrates
the request using OIDC. Azure Queue Storage triggers a Linux Container Apps
Job. Only the public stylesheet and task are sent to Codex. The worker has no
GitHub write credentials. The project rechecks the proposal, runs isolated
CI on hosted runners, preserves evidence and opens a draft. No laptop or
continuously running bot is required after activation. Existing Telegram,
local approvals and SQL workers stay separate. This does not migrate their data.

## Activation checklist for human review

1. Merge through the normal lab integration path. GitHub manual dispatch
   requires the workflow on the default branch. Promote it through a separately
   reviewed project-orchestrator-dev to main PR before selecting the reviewed
   project-orchestrator-dev SHA in Cloud worker. Merge the portfolio workflow
   into dev after its own review. Do not copy private site files into this lab.
2. Review the scope of each identity. Use GitHub OIDC environment subjects
   restricted to approved refs. Set AZURE_CLIENT_ID in each lab environment
   and AZURE_TENANT_ID and AZURE_SUBSCRIPTION_ID. Use worker-image for ACR
   push only, infrastructure-plan for what-if and infrastructure-deploy for
   approved incremental deployment. Require human reviewers on infrastructure-
   deploy. Keep WORKER_IDENTITY (dedicated user-assigned identity name) and
   WORKER_SECRET_URI (Key Vault secret URI, never the value) identical for
   plan and apply. Use a project API key with a provider spending policy.
   Grant this identity read access to that secret only. The existing pull
   identity retrieves the pinned image. No identity or RBAC changes are
   performed by the template. Verify network access to ACR, Storage, Key
   Vault and the API from the selected VNet before enabling the trigger.
3. Run build-and-plan to review the intended changes. An approved rollout
   uses approve-worker with a fresh image and plan. Review the actual digest
   and plan before approving the deployment environment. Only new private
   containers codex-input and codex-output, queue codex-requests and job
   job-codex-portfolio are defined. Leave legacy agent-tasks alone.
4. After separate RBAC approval, scope the worker to input blob reads,
   conditional output writes, queue count/read/process/delete and the secret.
   Use the narrowest available roles, including queue metadata read for scaling.
   Scope the portfolio lab-request OIDC principal to input create/read, queue
   send and output read. Keep permissions separate. Configure LAB_CLIENT_ID,
   LAB_TENANT_ID, LAB_SUBSCRIPTION_ID and LAB_STORAGE_ACCOUNT in the private
   project. Restrict lab-request to dev. Follow PIPELINES.md for GitHub PR
   settings, Cloudflare Access verification and release environment controls.
5. With the workstation off, submit a small public CSS improvement from an
   issue. Inspect request ID, job status, CI, changed files, artifact hashes
   and screenshots before human review. Manually merge only after approval.
   Rehearse staging and rollback on a non-live target before production.
   The production workflow must exist on release through a reviewed release PR.

## Evidence, limits and recovery

Use the private Actions run summary and draft to trace the issue, input SHA,
request ID and validation. Inspect the Azure job executions and Log Analytics
by request ID. Input and output blobs use that ID plus .json. The output
contains a proposal and digest or a categorical failure. No model transcripts
or credential values are logged. GitHub deployment records and Pages IDs link
releases. Keep identifiers and manifests private. Review storage retention
and set a lifecycle policy before steady use. Retain claims longer than input
and output to prevent duplicate spending. Keep the budget records for at
least the full UTC day. Never delete an in-flight claim.

The worker makes at most three generation attempts per UTC day across jobs
and one per immutable request. This is a call cap, not a monetary cap. CLI
timeout is 150 seconds, job timeout 300 seconds, queue visibility 360 seconds.
The queue scales from zero. Storage, registry, API, logs and private Actions
usage can still incur charges. Do not store sensitive tasks. A timeout after
claim can leave no result. Investigate execution logs and the claim before
authorizing a new issue. Reusing an identical request can read an existing
result without another call. Inspect any existing branch before retrying a
failed PR creation. To stop new jobs disable the request workflow and review
queued work. Remove or disable infrastructure only under separate change
approval. A failed post-deploy check can require an approved rollback.

Offline contract test from the lab root with both reviewed branches checked out

```text
node workers/codex/cloud-contract.mjs ../projects/apescaru.com
```
