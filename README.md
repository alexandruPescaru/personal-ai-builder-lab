# Personal AI Builder Lab

### From a mobile idea to a deployed product. An agentic engineering platform powered by Azure.

![Status](https://img.shields.io/badge/status-in%20development-orange)
![Platform](https://img.shields.io/badge/platform-Microsoft%20Azure-0078D4?logo=microsoftazure)
![Engineering](https://img.shields.io/badge/engineering-GitHub%20native-181717?logo=github)
![AI](https://img.shields.io/badge/AI-Agentic%20Development-8250df)

Personal AI Builder Lab is a mobile-first engineering environment for turning ideas into researched, specified, implemented, tested and deployed software.

The lab combines agent workflows, reusable skills, isolated coding workers, GitHub-native engineering practices and Azure infrastructure. It is designed as a practical system for product discovery and software delivery, not as a collection of agents without clear ownership.

**GitHub is the source of truth. Azure provides model access, orchestration dependencies and isolated execution. Human approval controls consequential changes.**

---

## Goals and operating principles

- Start and monitor work from a mobile interface.
- Use agents for research, product discovery, architecture, implementation and quality checks.
- Keep tasks, artifacts, decisions, code and delivery history inspectable.
- Run coding and test workloads in isolated, on-demand containers.
- Use GitHub branches and pull requests as the engineering boundary.
- Require explicit approval for merges, deployments and high-impact infrastructure changes.
- Allow agents to propose improvements to their own skills and workflows through pull requests. Do not allow silent self-modification.
- Prefer managed services when they reduce operational burden without creating disproportionate cost or lock-in.

## Current implementation status

The local Telegram → n8n → PostgreSQL `/new` intake path passed one controlled end-to-end test, and the PostgreSQL `/status` node passed one synthetic test. The database was returned to quarantine afterward. A local Codex worker prototype now exists, and workflow v0.2 adds a private-operator `/code` command, but neither has been connected to live task execution. The dispatcher is not connected to runtime services. See the [latest project checkpoint](docs/status/2026-12-29-postgres-n8n-checkpoint.md) for current evidence and gates.

| Area | Current status | What this means |
|---|---|---|
| Azure foundation | Provisioned | Development resources exist across Sweden Central and Switzerland North. See the [infrastructure inventory](infrastructure/docs/current-inventory.md). |
| Bicep and infrastructure CI | Implemented | Bicep baseline is version-controlled; GitHub Actions builds, lints and compiles parameters. |
| Azure OIDC workflows | Implemented; setup pending | Plan/deploy workflows and bootstrap script exist. Azure identities, federation and GitHub environments still need configuration. |
| GitHub governance | Active; ruleset exports synchronized | Rulesets for `main` and `project-orchestrator-dev` are active. Both require the `Branch naming convention` status check and have zero required approving reviews. The live `main` ruleset requires last-push approval; the dev ruleset does not. |
| n8n and Telegram | Local prototype; workflow v0.2 inactive | `/new` and `/status` have controlled evidence. Versioned workflow v0.2 adds `/code`, but has not been imported or activated in local n8n. |
| PostgreSQL task persistence | Implemented; controlled `/new` and `/status` paths tested | The synthetic `/status` task returned `accepted` with zero attempts. After the test, the gate was closed, both runtime principals were disabled and unbound, and the task had no outbox entry. |
| Azure queue dispatch | Dispatcher implemented; runtime pending | The outbox dispatcher is versioned and unit-tested with fake adapters. It has not connected to PostgreSQL or Azure and has sent no queue messages. Queue consumers are not implemented. |
| Agent workers | Local Codex prototype implemented; runtime pending | The Windows host runner uses PostgreSQL claim, lease and fencing functions. A dedicated coding login/policy must be prepared and separately approved before any controlled execution. No queue consumer is connected. |
| Cloudflare tunnel | Named Tunnel pending | The user reports registering a new Cloudflare domain. Its hostname and tunnel/service configuration have not been verified. Keep the stable n8n webhook hostname separate from the local Codex worker. |
| Local PowerShell operator agent | Implemented; local installation pending | A Windows-local MCP stdio server provides fixed Git, Docker, Azure read-only, file-inspection and smoke-test tools. State-changing Git operations and tests require local Windows approval. It is not connected to PostgreSQL task persistence. |
| Evaluation and self-improvement | Planned | Rubrics, evaluation workflows and controlled skill improvement remain future work. |

The distinction between a committed implementation, a locally running prototype and a deployed Azure service is intentional. A repository scaffold or workflow definition does not mean that the corresponding service is operational.

### Current savepoint — 28 December 2026

- The controlled Telegram `/new` end-to-end acceptance test passed through the temporary Cloudflare Quick Tunnel.
- Test task: `b75ac614-946e-41a3-bef8-3ddae330200a`; status `accepted`, approval required, no approval granted, no worker profile, dispatch generation `0`.
- n8n workflow `telegram-intake-v0.1` was active only for the controlled test and is now confirmed **inactive**.
- PostgreSQL runtime quarantine is verified: gate closed, both runtime principals disabled and unbound.
- The outbox status query returned zero rows. No queue dispatch, worker execution or Azure runtime deployment occurred.
- The interim public hostname `physically-gap-pizza-pools.trycloudflare.com` is a temporary Quick Tunnel. Permanent Named Tunnel work remains tracked in [issue #28](https://github.com/alexandruPescaru/personal-ai-builder-lab/issues/28).
- The controlled test evidence is in the [28 December 2026 project checkpoint](docs/status/2026-12-28-project-checkpoint.md); current implementation and next steps are in the [29 December 2026 checkpoint](docs/status/2026-12-29-postgres-n8n-checkpoint.md).

This checkpoint does not authorize another runtime test, queue dispatch, worker execution, Azure deployment or merge to `main`.

### Local Windows execution bridge

A separate local operator tool is available in [workers/local-powershell](workers/local-powershell/README.md). It uses MCP stdio from the ChatGPT desktop app or a local Codex host. It does not expose a network listener. ChatGPT web cannot access local stdio directly; web access requires a supported remote MCP connection or Secure MCP Tunnel. Local installation and Windows smoke tests remain pending. The PostgreSQL runtime gate remains closed; the local bridge does not connect to the database or dispatch tasks.

## Target architecture

```text
iPhone
  |
  v
Telegram
  |
  v
n8n orchestrator
  |
  +------> PostgreSQL task state and transactional outbox
                    |
                    v
             Azure Storage Queue
                    |
                    v
          On-demand Container Apps Jobs
                    |
                    v
          Specialist agents and Codex
                    |
                    v
          GitHub branch -> Pull request
                    |
                    v
          GitHub Actions -> Human approval
                    |
                    v
                Deployment
```

This is the target operating model, not a description of a fully deployed system. The local prototype covers Telegram ingress, PostgreSQL persistence, `/status`, a versioned `/code` envelope, and a one-notification Codex worker. The v0.2 workflow export and worker code are not running as an end-to-end path. PostgreSQL has no prepared coding worker principal or coding intake policy, and no queue consumer is connected. Keep runtime closed outside a separately approved controlled test.

### Main components

| Component | Responsibility | Status |
|---|---|---|
| Telegram | Mobile commands, progress and notifications | Local bot prototype |
| n8n | Workflow orchestration and routing | Running locally; task workflow incomplete |
| PostgreSQL Flexible Server | Authoritative task state and execution history | Azure server provisioned; persistence schema locally tested |
| Azure Storage Queues | Asynchronous task dispatch and result notification | Queues provisioned; dispatcher code implemented, runtime pending |
| Blob Storage | Large task inputs, outputs and evidence | Container provisioned |
| Azure Container Apps Jobs | Isolated, on-demand agent execution | Planned |
| Azure Key Vault | Secrets and runtime configuration | Provisioned; runtime integration pending |
| Azure Container Registry | Container image storage | Provisioned |
| GitHub | Source, skills, decisions, branches, pull requests and engineering history | Connected |
| GitHub Actions | Bicep validation, What-If and controlled deployment workflows | Definitions committed; Azure OIDC setup pending |
| Azure Monitor / Log Analytics | Logs and operational visibility | Provisioned; application observability pending |
| Azure model services | Model inference for agent workflows | Design and provider integration pending |

## Agent and execution model

The initial agent responsibilities are:

| Agent role | Responsibility |
|---|---|
| Orchestrator | Route tasks, track state, request approvals and coordinate outputs |
| Researcher | Gather evidence, assess sources and produce research reports |
| Product manager | Frame problems, define outcomes and produce PRDs |
| Validator | Challenge assumptions, assess feasibility and identify risks |
| Architect | Produce technical designs and architecture decision records |
| Developer | Implement scoped changes in an isolated workspace |
| QA / reviewer | Run tests, inspect diffs and assess quality and security |
| Evaluator | Score outputs against explicit rubrics and retain evaluation evidence |

Agent roles are logical responsibilities. They do not require one permanently running service per agent. Prefer short-lived jobs and reusable skills.

### Coding modes

Two coding modes are part of the target design:

1. **Interactive mode** — human-led development with ChatGPT / Codex tooling.
2. **Autonomous mode** — queued work executed by isolated coding workers using configured model access.

The execution mode, model, cost and permissions must be explicit for each workload. Do not assume a ChatGPT subscription can be used as an unattended server credential.

## Engineering lifecycle

The intended lifecycle is:

1. Submit an idea or task from Telegram or another approved interface.
2. Research the problem and capture evidence.
3. Produce a product brief or PRD.
4. Validate assumptions and technical feasibility.
5. Produce architecture and implementation tasks.
6. Create a GitHub issue and feature branch.
7. Execute coding and test work in an isolated worker.
8. Open a pull request with implementation notes and test evidence.
9. Run automated validation and security checks.
10. Request human review and approval.
11. Deploy through a controlled workflow.
12. Capture release evidence and evaluate the result.

### Governance rules

- Do not use direct commits to `main` for normal development.
- Use feature branches and pull requests.
- Use `project-<project-slug>-dev` as the integration branch for a substantial project workstream.
- Target the matching project development branch for project task PRs. Target `main` for repository-wide foundation work or deliberate project integration.
- Require human approval for merge and deployment.
- Do not let agents approve their own changes.
- Use least-privilege GitHub App access and short-lived credentials where supported.
- Use GitHub Actions OIDC for Azure authentication; do not store long-lived Azure client secrets in GitHub.
- Use managed identities for Azure-to-Azure access.
- Keep secrets out of Git, logs, prompts and generated artifacts.
- Require explicit approval for destructive Azure operations, RBAC changes and network boundary changes.
- Agent self-improvement must produce a reviewable pull request.

The repository contains branch naming validation and committed ruleset definitions. The `main` and `project-orchestrator-dev` rulesets are active in GitHub. Their JSON exports are synchronized with the live configuration: zero required approving reviews on both branches, `require_last_push_approval` enabled on `main` and disabled on `project-orchestrator-dev`, and `Branch naming convention` required on both. A future ruleset import must preserve these settings.

## Azure foundation

The current foundation spans two Azure regions:

- **Sweden Central** hosts the primary development resources and the VNet-integrated Container Apps environment.
- **Switzerland North** hosts PostgreSQL Flexible Server because the selected Burstable SKU could not be allocated in Sweden Central.
- The two VNets are peered. PostgreSQL public network access is disabled and private DNS links are configured for both VNets.

Provisioned resources include Container Apps managed environments, Log Analytics, Container Registry, Key Vault, Storage, managed identities, VNets, peerings and PostgreSQL. Exact verified details and open checks are maintained in the [infrastructure inventory](infrastructure/docs/current-inventory.md).

### Infrastructure as code and CI/CD

Bicep is the chosen Azure-native infrastructure language.

The first Bicep baseline manages only the diagnostic setting for the VNet-integrated Container Apps environment. It references existing resources and does not create, delete or reconfigure the other Azure resources.

The repository now includes:
- Bicep build, lint and parameter compilation in GitHub Actions.
- An owner-dispatched What-If workflow on a reviewed `main` commit using `ProviderNoRbac` and a read-only plan identity.
- A manually triggered deployment workflow restricted to `main`, with a separate deployment identity and GitHub environment approval.
- A PowerShell bootstrap script that previews the Azure OIDC identity, role and federation configuration before applying it.

These workflows are **not operational yet**. The plan and deployment identities, custom role assignments, federated credentials, GitHub environment variables and deployment approval rules still need to be configured and verified. Do not treat a workflow definition as proof of a successful Azure OIDC run.

## Orchestration and task persistence

The first orchestration increment uses n8n and Telegram. The local Docker Compose stack runs n8n with PostgreSQL, and a private Telegram bot can receive commands and return basic responses. A controlled `/new` test through the imported n8n workflow passed on 28 December 2026; it created an accepted task that required approval, had no worker profile and was not dispatched. The PostgreSQL `/status` node also passed one controlled synthetic test. Versioned workflow v0.2 adds `/code <objective>`, which requests only the coding profile and the `repo:read`, `repo:branch-write` and `model:inference` permissions, with execution approval required. Workflow tests verify its embedded task schema against the canonical contract. The v0.2 export has not been imported into local n8n; keep the saved workflow inactive. `/cancel` remains unavailable because cancellation requires the separate operator role; no operator credential is bound to the intake path.

The PostgreSQL task-persistence foundation is committed to `project-orchestrator-dev` and has passed its local test suite. It provides:
- Authoritative task envelopes and state transitions in PostgreSQL.
- Telegram update deduplication and a transactional outbox.
- Database-owned intake policies and separate operator decisions for worker profile and approval.
- Authenticated runtime principals, restore quarantine, leases and monotonically increasing fencing tokens.
- Cancellation, retry and outbox delivery controls.
- Per-task result access and conservative rollback checks.

The queue contract is deliberately small: messages contain only `task_id` and `schema_version`. PostgreSQL remains authoritative; queue delivery is at least once and duplicates are expected.

### Next PostgreSQL and n8n integration sequence

1. **Review the coding database preparation script.** `orchestrator/database/ops/prepare-coding-worker.sql` prepares a disabled coding principal and approval-required policy. It does not activate the principal or open the gate. Apply it only as a trusted database administrator after reviewing the SQL and verifying the existing gate is closed.
2. **Reconcile workflow v0.2.** Import `orchestrator/workflows/telegram-intake-v0.2.json` only with the intended `lab_telegram_intake` credential bound. Keep it inactive until separately approved. Its [opt-in coding route](orchestrator/telegram/README.md) defaults to disabled. When enabled, it requests an accepted task; it does not assign, approve, dispatch or execute it.
3. **Plan a controlled coding acceptance.** Separately approve activation of the coding worker and operator principals, opening the gate, assigning and approving one synthetic coding task, and running the local worker once. Verify the gate and principals are quarantined afterward. Do not send queue messages or activate Telegram as part of this test.
4. **Keep the permanent tunnel scoped to n8n ingress.** Use the registered domain for the stable Telegram webhook hostname and Cloudflare Access for editor protection. Do not publish the Codex worker or its PostgreSQL endpoint through the tunnel. Verify the exact hostname and Windows service configuration before changing n8n's webhook URL.
5. **Keep cancellation separate.** `/cancel` remains unavailable until a human approves a least-privilege authorization design; do not attach the operator credential to the intake workflow.

The controlled `/new` test validates the intake database integration for that case. The `/status` node, Azure PostgreSQL connectivity, queue dispatch and worker execution remain separate acceptance stages. The runtime gate must remain closed outside an explicitly approved controlled test.

**Not implemented or verified yet:** end-to-end execution of the imported n8n `/status` node, `/cancel` through a separately approved operator authorization path, live outbox dispatch, queue consumers, lease recovery runtime and Container Apps Job workers. The controlled `/new` database test used update ID `987654329` and created task `814c0022-7bae-4b5f-b55c-7bdd87e82a0c`. The task remained `accepted`, required approval, had no worker profile and produced zero outbox entries. The runtime was immediately quarantined; `lab.runtime_control.is_open` is `false`, and both runtime principals are disabled with their bound OIDs cleared. No queue dispatch or worker execution occurred.

See:
- [n8n deployment and operations](orchestrator/deployment/README.md)
- [Telegram interface](orchestrator/telegram/README.md)
- [Task persistence foundation](orchestrator/database/README.md)
- [Orchestration and worker contracts](docs/orchestration-and-worker-contracts.md)

## Product management skills

A reuse and evaluation plan exists for [Product-Manager-Skills](https://github.com/deanpeters/Product-Manager-Skills). It maps the upstream catalog to the Determine, Discover, Define, Develop, Deliver and Drive lifecycle groups and proposes a provenance registry, selective skill loading and evaluation criteria.

No upstream skill files have been copied into this repository. The upstream project states a CC BY-NC-SA 4.0 license; attribution, share-alike and commercial reuse constraints must be reviewed before importing or adapting files. See [Product management skills integration](docs/product-management-skills-integration.md).

## Security and cost

### Security

- Use managed identities for runtime access to Azure resources.
- Use GitHub OIDC for CI/CD authentication to Azure.
- Keep GitHub access scoped to the required repository.
- Keep coding workers isolated and short-lived.
- Keep human approval in front of consequential operations.
- Rotate any credential that may have been exposed. A Key Vault secret existing is not proof that the corresponding service credential has been rotated.
- Verify PostgreSQL database-side credential rotation before connecting remote runtimes. The previously exposed administrator credential remains a deployment gate until the actual database password change is confirmed.
- Keep Telegram tokens and n8n credential exports out of Git.

See [security model](docs/security.md).

### Cost

The planning target is **€95–110/month**, against an available Azure credit of approximately **€130/month**. This is a budget target, not a verified cost forecast.

Cost principles:

- Use consumption-based services where practical.
- Run coding and test workers on demand.
- Scale idle compute to zero where supported.
- Avoid provisioned AI capacity until measured demand justifies it.
- Track model tokens, job duration, storage, database and monitoring costs.
- Review actual Azure Cost Management data before adding services.

## Repository structure

```text
personal-ai-builder-lab/
├── agents/                 # Agent roles and contracts
├── contracts/              # Versioned task and result JSON Schemas
├── orchestrator/
│   ├── database/            # PostgreSQL task persistence and tests
│   ├── deployment/          # n8n local stack and deployment guidance
│   ├── telegram/            # Telegram setup and command contract
│   └── workflows/           # Exported n8n workflow definitions
├── skills/                 # Reusable, version-controlled agent skills
├── workers/                # Isolated execution worker images and runtime
├── infrastructure/
│   ├── bicep/              # Azure infrastructure as code
│   ├── docs/               # Inventory and infrastructure notes
│   └── scripts/            # Safe operational helper scripts
├── templates/              # Reusable project scaffolds
├── docs/                   # Architecture, security, deployment and ADRs
└── .github/
    ├── rulesets/            # Importable repository ruleset definitions
    └── workflows/           # CI and controlled deployment workflows
```

Directories are introduced incrementally. A scaffold does not imply that the corresponding runtime component is deployed.

## Roadmap

The roadmap tracks verified project progress. Completed items mean the implementation or documentation exists in the repository or the stated local/Azure validation has passed. They do not imply that every integration is deployed.

### 1. Azure and engineering foundation

- [x] Provision the initial Azure development foundation across Sweden Central and Switzerland North.
- [x] Configure managed identities and baseline RBAC for the provisioned services.
- [x] Configure Container Apps diagnostic settings and Log Analytics destinations.
- [x] Version the Bicep diagnostic-settings baseline in GitHub.
- [x] Add GitHub Actions Bicep build, lint and parameter validation.
- [x] Add Azure OIDC bootstrap script, plan/deploy workflow definitions and least-privilege role separation.
- [x] Document branch conventions, agent contribution rules and the importable `main` ruleset.
- [ ] Configure Azure plan/deploy identities, federated credentials and GitHub environments.
- [ ] Run and verify Azure What-If through GitHub Actions.
- [x] Activate and verify the GitHub `main` and `project-orchestrator-dev` rulesets and required branch-naming check.
- [ ] Confirm PostgreSQL administrator credential rotation and review actual Azure costs.

### 2. Orchestration and durable task lifecycle

- [x] Establish the local n8n + PostgreSQL Docker Compose development stack.
- [x] Configure a private Telegram bot and local webhook-based command prototype.
- [x] Add Telegram command routing and sender/chat authorization checks in the local workflow.
- [x] Define versioned task and result JSON Schema contracts.
- [x] Implement PostgreSQL task persistence, intake policies, approval/profile gates, leases, fencing, cancellation, retry and transactional outbox.
- [x] Add local PostgreSQL migration, concurrency, security and rollback tests.
- [x] Commit the versioned Telegram `/new` intake workflow to GitHub.
- [x] Add full task-envelope validation to n8n `/new` and verify embedded schema parity with the canonical contract.
- [ ] Execute one controlled `/new` PostgreSQL-node test through local n8n; verify accepted state, approval requirement, no profile and no outbox entry, then quarantine and verify closure.
- [ ] Verify PostgreSQL credential rotation, create the dedicated remote application database/role and confirm private connectivity.
- [x] Verify the local n8n PostgreSQL connection using a dedicated least-privilege intake principal.
- [x] Connect `/status` to PostgreSQL through the limited intake principal (workflow tests pass; live node execution remains pending).
- [ ] Complete controlled end-to-end n8n `/new` and `/status` database verification.
- [ ] Implement the outbox dispatcher and Azure Storage Queue delivery.
- [ ] Implement queue consumers, lease recovery and result notifications.
- [ ] Connect `/cancel` to a separately approved, least-privilege operator authorization path.

### 3. Agent execution and product workflows

- [ ] Build the first non-coding validation worker with no GitHub write permissions.
- [ ] Run bounded worker jobs in Azure Container Apps Jobs.
- [ ] Add artifact storage and result retrieval through Blob Storage.
- [ ] Add research, product discovery, validation and architecture workflows.
- [ ] Add isolated coding, QA and pull-request workflows with scoped GitHub App permissions.
- [ ] Integrate selected product-management skills with provenance and license tracking.
- [ ] Add evaluation rubrics, evidence capture and cost/quality metrics.
- [ ] Deliver the first end-to-end demonstration project from a Telegram request to a reviewed pull request.

### 4. Controlled autonomy and continuous improvement

- [ ] Add explicit approval flows for sensitive permissions, merges and deployments.
- [ ] Add repeatable evaluation datasets and regression benchmarks.
- [ ] Let agents propose skill and workflow improvements through reviewed pull requests.
- [ ] Add observability for task throughput, reliability, model cost and human intervention.
- [ ] Progress from guided execution to bounded autonomous execution without removing human control over consequential actions.

## Success measures

| Measure | What it indicates |
|---|---|
| Cost per completed feature | Engineering economics |
| Time from idea to working prototype | Delivery speed |
| PR acceptance and rework rate | Implementation quality |
| Test pass rate | Reliability |
| Human intervention rate | Degree of autonomy |
| Deployment success rate | Delivery reliability |
| Evidence coverage | Research quality |
| Azure cost per project | Infrastructure efficiency |

## Project intent

The objective is not to maximize the number of agents. It is to maximize the amount of useful software that can be shipped responsibly, with traceable decisions, repeatable engineering practices and controlled autonomy.

---

*An evolving engineering lab for agentic software development, cloud infrastructure and human-agent collaboration.*


## Project status checkpoint

The verified project state, completed work, operational boundaries and next steps are recorded in the [29 December 2026 project status checkpoint](docs/status/2026-12-29-postgres-n8n-checkpoint.md). This report does not authorize queue dispatch, worker execution, runtime deployment or public webhook activation.
