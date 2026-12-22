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

## Target architecture

    iPhone / Telegram
           |
           v
      n8n orchestrator <------> Azure model services
           |
           v
    Task and state coordination <------> GitHub
       |              |
       v              v
    Storage Queues   PostgreSQL
       |
       v
    On-demand Azure Container Apps Jobs
       |
       v
    Specialist agents and Codex CLI
       |
       v
    Feature branch -> Pull request -> GitHub Actions
                                      |
                                      v
                               Human approval
                                      |
                                      v
                                Deployment

The diagram describes the target operating model. Not every component is deployed yet. See the current infrastructure inventory in infrastructure/docs/current-inventory.md for verified Azure state.

### Main components

| Component | Responsibility | Status |
|---|---|---|
| Telegram | Mobile commands, progress and notifications | Planned |
| n8n | Workflow orchestration and routing | Planned |
| Specialist agents | Research, product, architecture, engineering and quality tasks | Planned |
| Azure model services | Model inference for agent workflows | Design / deployment pending |
| Azure Storage Queues | Asynchronous task dispatch | Provisioned |
| Azure Container Apps Jobs | Isolated, on-demand agent execution | Planned |
| PostgreSQL Flexible Server | Workflow state and execution history | Provisioned |
| Azure Key Vault | Secrets and runtime configuration | Provisioned |
| Azure Container Registry | Private container image storage | Provisioned |
| GitHub | Source, issues, branches, pull requests and engineering history | Connected |
| GitHub Actions | Validation and controlled deployment | Planned |
| Azure Monitor / Log Analytics | Logs and operational visibility | Provisioned |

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

- Do not use direct commits to main for normal development.
- Use feature branches and pull requests.
- Require human approval for merge and deployment.
- Do not let agents approve their own changes.
- Use least-privilege GitHub App access and short-lived credentials where supported.
- Use GitHub Actions OIDC for Azure authentication; do not store long-lived Azure client secrets in GitHub.
- Use managed identities for Azure-to-Azure access.
- Keep secrets out of Git, logs, prompts and generated artifacts.
- Require explicit approval for destructive Azure operations, RBAC changes and network boundary changes.
- Agent self-improvement must produce a reviewable pull request.

## Azure foundation

The current foundation spans two Azure regions:

- **Sweden Central** hosts the primary development resources and the VNet-integrated Container Apps environment.
- **Switzerland North** hosts PostgreSQL Flexible Server because the selected Burstable SKU could not be allocated in Sweden Central.
- The two VNets are peered. PostgreSQL public network access is disabled and private DNS links are configured for both VNets.

Provisioned resources include Container Apps managed environments, Log Analytics, Container Registry, Key Vault, Storage, managed identities, VNets, peerings and PostgreSQL. Exact verified details and open checks are maintained in the infrastructure inventory.

### Infrastructure as code

Bicep is the chosen Azure-native infrastructure language.

The first Bicep baseline deliberately manages only the diagnostic setting for the VNet-integrated Container Apps environment. It references existing resources. It does not create, delete or reconfigure the other Azure resources.

The deployment was successfully applied in December 2026. The baseline is being brought into this repository so that subsequent infrastructure changes can be reviewed and version-controlled.

## Security and cost

### Security

- Use managed identities for runtime access to Azure resources.
- Use GitHub OIDC for CI/CD authentication to Azure.
- Keep GitHub access scoped to the required repository.
- Keep coding workers isolated and short-lived.
- Keep human approval in front of consequential operations.
- Rotate any credential that may have been exposed. A Key Vault secret existing is not proof that the corresponding service credential has been rotated.

See docs/security.md.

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

    personal-ai-builder-lab/
    ├── agents/                 # Agent roles and contracts
    ├── orchestrator/           # Workflow orchestration definitions
    ├── skills/                 # Reusable, version-controlled agent skills
    ├── workers/                # Isolated execution worker images and runtime
    ├── infrastructure/
    │   ├── bicep/              # Azure infrastructure as code
    │   ├── docs/               # Inventory and infrastructure notes
    │   └── scripts/            # Safe operational helper scripts
    ├── templates/              # Reusable project scaffolds
    ├── docs/
    │   └── decisions/          # Architecture decision records
    └── .github/
        └── workflows/          # CI and controlled deployment workflows

Directories are introduced incrementally. A scaffold does not imply that the corresponding runtime component is deployed.

## Roadmap

### Foundation
- [x] Provision initial Azure resources.
- [x] Configure managed identities and baseline RBAC.
- [x] Configure diagnostic settings for both Container Apps environments.
- [x] Apply the first Bicep baseline for the VNet-integrated environment's diagnostics.
- [ ] Commit and validate the Bicep baseline in GitHub.
- [ ] Verify PostgreSQL administrator credential rotation.
- [ ] Review actual Azure consumption and cost allocation.

### Engineering delivery
- [ ] Add Bicep validation to GitHub Actions.
- [ ] Configure GitHub OIDC and scoped Azure federation.
- [ ] Add pull-request What-If workflow.
- [ ] Add protected infrastructure deployment workflow.
- [ ] Establish agent task and artifact contracts.
- [ ] Implement isolated Container Apps Job execution.

### Product workflow
- [ ] Deploy n8n and connect workflow state.
- [ ] Add Telegram interface.
- [ ] Implement research and product discovery workflows.
- [ ] Implement coding, QA and review workflows.
- [ ] Add evaluation rubrics and evidence capture.
- [ ] Deliver the first end-to-end demonstration project.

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
