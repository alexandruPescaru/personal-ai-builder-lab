# Local execution bridge: security and operations

## Decision

Use a local Model Context Protocol (MCP) stdio server hosted by the ChatGPT desktop app or a local Codex host. The server exposes only named operations from the PowerShell action registry.

Do not expose a generic HTTP shell endpoint. Do not mount the Docker socket into an agent container. Do not place database, Telegram, GitHub or Azure credentials in MCP arguments.

The local process is the execution boundary. ChatGPT supplies a named tool request; the local MCP server validates the request; PowerShell applies the action policy; the local operating system performs the operation; the sanitized result is returned to ChatGPT and persisted in local execution history.

## Components

~~~text
ChatGPT desktop / local Codex host
              |
              | MCP stdio (local process)
              v
workers/local-powershell/mcp/server.mjs
              |
              | fixed tool -> fixed PowerShell action
              v
Invoke-LabLocalAction.ps1
       |              |
       |              +--> local history.jsonl + results/<request-id>.json
       |
       +--> Git / Docker / Azure CLI / safe repository file inspection
~~~

There is no network listener. The MCP server is launched by the local client and communicates over stdin/stdout. Standard output is reserved for MCP JSON-RPC messages; diagnostics are not printed to that channel.

## Client compatibility

- ChatGPT desktop app, Codex CLI and IDE extension support local stdio MCP servers and share the local Codex configuration file.
- ChatGPT web does not read local Codex configuration and cannot connect directly to a local stdio process. ChatGPT web requires a remote MCP endpoint or Secure MCP Tunnel. Do not substitute a public unauthenticated tunnel.
- The installer adds the local server entry to the user-level Codex config only when explicitly requested. It backs up an existing config and does not overwrite an existing server entry with the same name.

## Action policy

| Capability | Operations | Policy |
|---|---|---|
| Git inspection | status, log, branch, diff check | Automatic; read-only |
| Git synchronization | fetch, fast-forward-only pull | Local Windows approval dialog; pull also requires a clean working tree |
| Docker inspection | ps, one container status/health | Automatic; no environment variables or mounts returned |
| Azure CLI inspection | account show, resource group show | Automatic; read-only |
| File inspection | list and read repository-relative files | Automatic; 64 KiB read limit; secret paths and symlinks denied |
| Test execution | fixed local-agent smoke test script | Local Windows approval dialog |

There is no tool for arbitrary commands, PowerShell snippets, arbitrary executables, arbitrary arguments, file writes, Docker exec, Azure deployment, Git push, branch deletion, PR merge or credential retrieval.

The action registry is a policy boundary, not a sandbox against malicious code already running as the same Windows user. Run the server as a standard user. Review changes to the allowlist and test scripts through the protected GitHub branch workflow.

## Local approval

State-changing operations cannot be approved by setting an MCP argument. The MCP server always invokes the PowerShell helper with the interactive approval requirement for Git fetch, Git pull and test execution. PowerShell displays a Windows Yes/No dialog. A missing desktop session, missing dialog support or any answer other than Yes denies the action.

This avoids relying only on the model/client confirmation UI. The Windows prompt is the final local control.

## Local synchronization safety

The installer expects the existing clone at C:\Users\alexa\personal-ai-builder-lab and branch project-orchestrator-dev.

Before fetching or fast-forwarding, it checks the Git working tree. It permits the known untracked .local-backups/ directory and stops on all other tracked or untracked changes. It never uses reset --hard, clean, force-pull or branch switching. The fast-forward merge fails if the local branch has diverged.

The .local-backups/ directory is not inspected, moved, modified or deleted by the installer or file-inspection tools.

## Execution history and results

The PowerShell runner stores:
- A JSON Lines event history under %LOCALAPPDATA%\AIBuilderLab\local-agent\history.jsonl.
- One JSON result file per request under %LOCALAPPDATA%\AIBuilderLab\local-agent\results\<request-id>.json.

Each record includes a request ID, UTC timestamp, action name, outcome, exit code and duration. Result files include bounded stdout/stderr after common credential-pattern redaction. The MCP response includes the request ID so a local result can be correlated with a conversation action.

These files are local operational history, not tamper-proof compliance records. Do not use them as a replacement for centralized audit logging in a future production worker runtime.

## Failure behavior

- Missing CLI executable: action fails with a bounded error.
- Non-zero CLI exit code: action result is marked failed.
- Timeout: the child process is terminated and the result is marked as an error.
- Invalid tool name or unsupported argument: request is rejected before PowerShell starts.
- Unsafe file path, symlink or sensitive file type: request is rejected.
- Approval denied or unavailable: action is rejected before the state-changing command runs.
- Result persistence failure: the operation is reported as failed to persist; inspect local storage before retrying an operation.

## Task persistence

Task persistence is intentionally not connected in this increment.

The last verified database state had the PostgreSQL runtime gate closed and runtime principals disabled. The local MCP server must not bypass that quarantine by opening a direct database connection or writing to the outbox.

When the Lab's separate runtime activation procedure is approved and completed, task persistence can be added through the existing n8n intake/orchestration boundary:
1. n8n creates the authoritative task record through the restricted intake function.
2. PostgreSQL policy evaluates the source, task type, permissions, profile and approval conditions.
3. n8n/dispatcher sends only task ID and schema version in the queue notification.
4. A worker claims the task using the authenticated principal and lease/fencing controls.
5. The local MCP agent remains an interactive operator tool unless a separately reviewed local task-poller is designed.

Do not give the local MCP server a PostgreSQL password or a direct privileged database role. Do not open the runtime gate as part of local installation.

## Validation checklist

- [ ] Existing local clone fast-forwards without touching .local-backups/.
- [ ] PowerShell 7.2+ and Node.js 20+ are available.
- [ ] Local smoke tests pass.
- [ ] ChatGPT desktop host loads the MCP server and lists all expected tools.
- [ ] Git fetch shows a Windows approval dialog.
- [ ] Git pull refuses a dirty working tree.
- [ ] Azure tools only read account/resource-group metadata.
- [ ] File inspection rejects traversal, .local-backups and secret paths.
- [ ] A result file and history event are created for each invocation.
- [ ] PostgreSQL runtime gate remains closed.
