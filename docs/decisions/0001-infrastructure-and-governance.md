# ADR 0001: Infrastructure and engineering governance

- Status: Accepted
- Date: 2026-12-22

## Context

The lab needs a low-cost Azure foundation and a traceable delivery process. The system must support agentic execution without granting agents unrestricted access to source control or infrastructure.

## Decisions

1. Use Azure as the execution and model infrastructure platform.
2. Use Bicep for Azure infrastructure as code.
3. Use GitHub as the source of truth for code, skills, workflow definitions, decisions and delivery artifacts.
4. Use n8n as the initial workflow orchestration layer.
5. Use Azure Storage Queues for asynchronous task dispatch.
6. Use PostgreSQL for workflow state and execution history.
7. Run coding and test workloads in isolated, on-demand Azure Container Apps Jobs.
8. Support both interactive and autonomous coding modes.
9. Use GitHub App access scoped to the project repository where possible.
10. Use GitHub Actions OIDC for Azure authentication.
11. Require human approval for merge, deployment, destructive infrastructure operations, RBAC changes and network boundary changes.
12. Allow self-improvement only through reviewable pull requests.

## Regional placement

Sweden Central is the primary development region. PostgreSQL Flexible Server is in Switzerland North because the selected Burstable SKU could not be allocated in Sweden Central. The VNets are peered and PostgreSQL public access is disabled.

## Cost guardrail

The planning target is €95–110 per month against approximately €130 per month in Azure credit. Actual cost must be measured. Prefer managed and consumption-based services and avoid always-on compute where possible.

## Consequences

- Infrastructure and workflow changes are reviewable in Git.
- Agent execution can be isolated and scaled on demand.
- Human approval remains part of high-impact workflows.
- Cross-region database placement introduces latency and network dependency.
- The team must monitor cost and maintain explicit resource ownership.
