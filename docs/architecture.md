# Architecture

## Design goals

1. Mobile-first task initiation and progress reporting.
2. Durable, asynchronous task coordination.
3. Isolated execution for coding and test workloads.
4. GitHub as the source of truth for engineering artifacts.
5. Human approval for consequential operations.
6. Evidence and evaluation for research and agent outputs.

## Logical components

- **Telegram interface:** accepts commands and sends status notifications.
- **n8n orchestrator:** validates requests, routes work, coordinates specialist workflows and tracks approvals.
- **Storage Queues:** provide asynchronous task dispatch and result signaling.
- **PostgreSQL:** stores workflow state, task metadata, leases and execution history.
- **Specialist agents:** perform research, product, validation, architecture, development, QA and evaluation tasks.
- **Container Apps Jobs:** execute bounded coding and test tasks in isolated containers.
- **GitHub:** stores source, skills, prompts, workflow definitions, ADRs, issues and pull requests.
- **Azure model services:** provide inference to workflows and workers.
- **Key Vault and managed identities:** provide secrets and Azure resource access.

## Execution flow

1. The interface submits a request to the orchestrator.
2. The orchestrator validates the task envelope and creates a task record in PostgreSQL.
3. The orchestrator dispatches a task ID to Azure Storage Queue.
4. A worker claims the task with a database lease and runs the required skill.
5. The worker stores outputs and evidence, then updates task status.
6. Code changes are pushed to a feature branch and submitted as a pull request.
7. GitHub Actions runs automated checks.
8. A human reviews and approves merge or deployment.
9. The result and evaluation evidence are returned to the user.

## Execution isolation

Coding and test workloads should use on-demand Container Apps Jobs. Avoid persistent, always-on coding workers. Each task should have a bounded execution identity, resource limits, timeout and artifact boundary.

## Task and result contracts

The queue transport uses versioned JSON Schema contracts in `contracts/`. PostgreSQL is the source of truth for task state; queue messages are notifications and dispatch signals, not authoritative state. Duplicate delivery is expected and handled with task IDs and worker leases.

See `docs/orchestration-and-worker-contracts.md`.

## Regional placement

The current development resources use Sweden Central, except PostgreSQL Flexible Server in Switzerland North. The database was moved because the selected Burstable SKU could not be allocated in Sweden Central. The VNets are peered and PostgreSQL uses private networking.

## Current versus target

The architecture is a target design. Telegram, n8n, agent workflows, Container Apps Jobs, GitHub OIDC and automated deployment are not yet confirmed as deployed. See the infrastructure inventory for the provisioned Azure foundation.
