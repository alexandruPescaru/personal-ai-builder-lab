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

The project has moved beyond the initial Azure and repository scaffold. The local orchestration prototype, versioned Telegram `/new` intake workflow and PostgreSQL task-persistence foundation are in place. A controlled database-level intake test has passed. The full n8n-to-PostgreSQL workflow execution and downstream dispatch path are not yet accepted as operational.

| Area | Current status | What this means |
|---|---|---|
| Azure foundation | Provisioned | Development resources exist across Sweden Central and Switzerland North. See the [infrastructure inventory](infrastructure/docs/current-inventory.md). |
| Bicep and infrastructure CI | Implemented | Bicep baseline is version-controlled; GitHub Actions builds, lints and compiles parameters. |
| Azure OIDC workflows | Implemented; setup pending | Plan/deploy workflows and bootstrap script exist. Azure identities, federation and GitHub environments still need configuration. |
| GitHub governance | Documented; enforcement pending | Branching policy and ruleset definition exist. The ruleset must still be activated in GitHub settings. |
| n8n and Telegram | Local prototype; `/new` workflow committed but inactive | Local n8n, Telegram bot, command routing and sender/chat checks work. The versioned `/new` workflow calls the restricted PostgreSQL intake function. It has been imported locally but remains inactive and unpublished; its PostgreSQL node has not yet been executed by n8n. |
| PostgreSQL task persistence | Implemented, security-reviewed and controlled intake-tested | Migration, task lifecycle, policy controls, leases, fencing, transactional outbox and tests are committed. A single restricted-principal intake test created an `accepted` task with approval required and no outbox entry. Runtime quarantine was then verified; the gate is currently closed and runtime principals are disabled. |
| Azure queue dispatch | Provisioned; runtime pending | Queues exist, but the dispatcher and worker consumers are not implemented. |
| Agent workers | Planned | No coding or QA worker runtime is deployed. |
| Evaluation and self-improvement | Planned | Rubrics, evaluation workflows and controlled skill improvement remain future work. |

The distinction between a committed implementation, a locally running prototype and a deployed Azure service is intentional. A repository scaffold or workflow definition does not mean that the corresponding service is operational.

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

This is the target operating model, not a description of a fully deployed system. The local prototype covers Telegram ingress and command handling. The committed `/new` workflow is designed to persist accepted tasks through a dedicated least-privilege PostgreSQL principal, but the workflow remains inactive and its PostgreSQL node has not yet been exercised through n8n. A separate controlled database-level intake test passed. Queue dispatch and worker execution remain unimplemented.

### Main components

| Component | Responsibility | Status |
|---|---|---|
| Telegram | Mobile commands, progress and notifications | Local bot prototype |
| n8n | Workflow orchestration and routing | Running locally; task workflow incomplete |
| PostgreSQL Flexible Server | Authoritative task state and execution history | Azure server provisioned; persistence schema locally tested |
| Azure Storage Queues | Asynchronous task dispatch and result notification | Queues provisioned; dispatcher pending |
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

The repository contains branch naming validation and an importable ruleset definition. GitHub currently requires a manual settings step to activate server-side branch protection; the presence of the JSON file does not enforce it.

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
- A pull-request What-If workflow using the `ProviderNoRbac` validation level and a read-only plan identity.
- A manually triggered deployment workflow restricted to `main`, with a separate deployment identity and GitHub environment approval.
- A PowerShell bootstrap script that previews the Azure OIDC identity, role and federation configuration before applying it.

These workflows are **not operational yet**. The plan and deployment identities, custom role assignments, federated credentials, GitHub environment variables and deployment approval rules still need to be configured and verified. Do not treat a workflow definition as proof of a successful Azure OIDC run.

## Orchestration and task persistence

The first orchestration increment uses n8n and Telegram. The local Docker Compose stack runs n8n with PostgreSQL, and a private Telegram bot can receive commands and return basic responses. The local workflow supports command routing and sender/chat checks. The committed `/new` workflow validates its input and calls `lab.intake()` using a dedicated least-privilege intake principal. It was imported into local n8n and remains inactive and unpublished. Its PostgreSQL node has not yet been executed through n8n. The `/status` and `/cancel` paths are not yet connected to persisted task operations.

The PostgreSQL task-persistence foundation is committed to `project-orchestrator-dev` and has passed its local test suite. It provides:
- Authoritative task envelopes and state transitions in PostgreSQL.
- Telegram update deduplication and a transactional outbox.
- Database-owned intake policies and separate operator decisions for worker profile and approval.
- Authenticated runtime principals, restore quarantine, leases and monotonically increasing fencing tokens.
- Cancellation, retry and outbox delivery controls.
- Per-task result access and conservative rollback checks.

The queue contract is deliberately small: messages contain only `task_id` and `schema_version`. PostgreSQL remains authoritative; queue delivery is at least once and duplicates are expected.

**Not implemented yet:** end-to-end execution of the imported n8n `/new` workflow, persisted `/status` and `/cancel` operations, the Azure Storage Queue dispatcher, queue consumers, lease recovery runtime and Container Apps Job workers. The controlled database-level intake test used update ID `987654329` and created task `814c0022-7bae-4b5f-b55c-7bdd87e82a0c`. The task remained `accepted`, required approval, had no worker profile and produced zero outbox entries. The runtime was immediately quarantined; `lab.runtime_control.is_open` is `false`, and both runtime principals are disabled with their bound OIDs cleared. No queue dispatch or worker execution occurred. The database test does not prove that the n8n workflow executes successfully.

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
- [ ] Activate and verify the GitHub `main` ruleset and required checks.
- [ ] Confirm PostgreSQL administrator credential rotation and review actual Azure costs.

### 2. Orchestration and durable task lifecycle

- [x] Establish the local n8n + PostgreSQL Docker Compose development stack.
- [x] Configure a private Telegram bot and local webhook-based command prototype.
- [x] Add Telegram command routing and sender/chat authorization checks in the local workflow.
- [x] Define versioned task and result JSON Schema contracts.
- [x] Implement PostgreSQL task persistence, intake policies, approval/profile gates, leases, fencing, cancellation, retry and transactional outbox.
- [x] Add local PostgreSQL migration, concurrency, security and rollback tests.
- [x] Commit the versioned Telegram `/new` intake workflow to GitHub.
- [ ] Execute the imported `/new` workflow through n8n and verify the persisted result.
- [ ] Verify PostgreSQL credential rotation, create the dedicated remote application database/role and confirm private connectivity.
- [x] Verify the local n8n PostgreSQL connection using a dedicated least-privilege intake principal.
- [ ] Complete end-to-end n8n `/new` intake verification and connect `/status` to PostgreSQL.
- [ ] Implement the outbox dispatcher and Azure Storage Queue delivery.
- [ ] Implement queue consumers, lease recovery and result notifications.
- [ ] Connect `/new`, `/status` and `/cancel` to durable task operations.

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
