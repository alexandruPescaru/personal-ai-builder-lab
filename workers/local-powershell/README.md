# Local PowerShell execution agent

A Windows-local execution agent for the AI Builder Lab. It exposes a fixed, least-privilege action registry through an MCP stdio server. It is not a general-purpose shell and does not listen on a network port.

## Requirements

- Windows 10/11.
- PowerShell 7.2 or newer (pwsh).
- Node.js 20 or newer.
- Git for Windows.
- Docker CLI for Docker actions.
- Azure CLI for Azure read-only actions.
- ChatGPT desktop app or a local Codex host for direct stdio MCP access.

No npm packages are required. The MCP server uses Node.js built-ins.

## Synchronize and install

The known local clone is C:\Users\alexa\personal-ai-builder-lab, on project-orchestrator-dev. The untracked .local-backups/ directory must remain untouched.

After this change is merged into project-orchestrator-dev, run these commands from the existing repository clone if the installer is not yet present locally:

~~~powershell
git status --short --branch
git fetch origin
git merge --ff-only origin/project-orchestrator-dev
~~~

Do not use git reset --hard, git clean, branch switching or force-pull. If the working tree has tracked changes or untracked files outside .local-backups/, stop and inspect them first.

Then run the installer:

~~~powershell
pwsh -NoProfile -File .\workers\local-powershell\Install-LabLocalAgent.ps1 -ConfigureChatGPTDesktop -RunTests
~~~

If the execution policy blocks the script, use a process-scoped bypass. Do not change the machine-wide policy:

~~~powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\workers\local-powershell\Install-LabLocalAgent.ps1 -ConfigureChatGPTDesktop -RunTests
~~~

The installer checks PowerShell and Node versions, confirms the expected branch, allows only .local-backups/ as an existing untracked path, fetches origin and fast-forwards the branch. It does not reset or clean the working tree. It can add the MCP entry to %USERPROFILE%\.codex\config.toml; an existing config file is backed up first. An existing ai_builder_lab_local entry is not overwritten.

## ChatGPT connection

### ChatGPT desktop app / Codex host

The installer adds a local stdio MCP server entry to ~/.codex/config.toml. The ChatGPT desktop app, Codex CLI and IDE extension share this local MCP configuration.

After installation:

1. Restart the ChatGPT desktop app (or the Codex host).
2. Open Settings → MCP servers and confirm ai_builder_lab_local is enabled.
3. In a conversation, use /mcp to inspect the available tools.
4. Start with lab_git_status, lab_docker_ps and lab_azure_account.

The MCP process is launched locally by the desktop host. No inbound port, public endpoint, Cloudflare tunnel or remote shell is created.

### ChatGPT web

ChatGPT web does not read local Codex configuration and cannot connect directly to a local stdio process. A web connection requires a remote MCP endpoint or Secure MCP Tunnel. Do not expose this agent through a public HTTP listener. Use the desktop stdio connection for this implementation; evaluate Secure MCP Tunnel separately if web access is required and the account/workspace supports it.

## Action registry

| MCP tool | Access | Behavior |
|---|---|---|
| lab_git_status | Automatic | Branch and working-tree status |
| lab_git_log | Automatic | Last five commits |
| lab_git_branch | Automatic | Current branch |
| lab_git_diff_check | Automatic | git diff --check |
| lab_git_fetch | Local approval | Fetches origin; Windows confirmation dialog |
| lab_git_pull_ff | Local approval | Clean-tree, fast-forward-only pull; Windows confirmation dialog |
| lab_docker_ps | Automatic | Running container names, images, state and ports |
| lab_docker_container_status | Automatic | Container name, running state and health only |
| lab_azure_account | Automatic | Current Azure CLI account metadata |
| lab_azure_resource_group | Automatic | Basic metadata for a named resource group |
| lab_file_list | Automatic | Safe repository-relative directory listing |
| lab_file_read | Automatic | UTF-8 file read, maximum 64 KiB |
| lab_run_local_agent_tests | Local approval | Runs the Node, PowerShell syntax and local smoke-test suite |

Azure actions are read-only. Docker inspect does not return environment variables or mounts. File inspection denies .git, .local-backups, .env, secret/credential directories, key files, symlinks, paths outside the repository and binary/oversized files.

Git fetch, Git pull and test execution show a Windows confirmation dialog. If a GUI approval dialog cannot be displayed, the action fails closed. MCP arguments cannot bypass this local approval check.

## History and results

The helper stores local execution history under:

~~~text
%LOCALAPPDATA%\AIBuilderLab\local-agent\
~~~

- history.jsonl: one metadata event per invocation.
- results\<request-id>.json: sanitized output, error text, status, exit code and duration.

The history is local to this Windows profile. Output is bounded and common credential patterns are redacted before persistence. Do not treat this local log as tamper-proof compliance evidence.

## Task persistence boundary

The local MCP server does not connect to PostgreSQL, Azure Storage Queues or n8n. It does not read or write the Lab task database.

The current PostgreSQL runtime gate is closed and runtime principals are disabled. Keep it that way. Optional task persistence must be integrated through the approved n8n/PostgreSQL intake and activation procedure after the runtime security controls are deliberately re-enabled. Do not add a database password to the local MCP config or local execution log.

## Troubleshooting

- pwsh not found: install PowerShell 7.2+ and reopen the terminal.
- node not found: install Node.js 20+ and reopen the terminal.
- Git/Docker/Azure action says executable missing: install the relevant CLI and ensure it is on PATH.
- MCP server not visible: restart the ChatGPT desktop app, inspect %USERPROFILE%\.codex\config.toml, and verify the configured Node and repository paths.
- Approval dialog does not appear: the action is denied. Run the server in an interactive Windows desktop session.
- Smoke tests fail: retain the local history/results files and report the exact failing test. Do not bypass the guardrails.

## Security model

- Local stdio transport only.
- No TCP listener and no public webhook.
- Fixed action-to-executable argument mapping.
- No arbitrary command, executable or shell argument input.
- Standard-user execution; do not run as Administrator.
- Explicit local confirmation for state-changing Git operations and test execution.
- Per-process timeouts and bounded output.
- Local history and sanitized result records.
- No direct Azure mutations, database writes, queue dispatch, GitHub pushes, merges or deployments.
