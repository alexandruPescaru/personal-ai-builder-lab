# Local PowerShell execution helper

This is a local Windows operator helper for the AI Builder Lab. It is intentionally not a remote shell, HTTP listener, MCP server or n8n worker. It provides a small, auditable set of fixed actions that can be invoked from PowerShell without pasting arbitrary shell text.

## Safety model

- Safe mode is the default.
- Read-only actions run without an approval switch.
- Actions that update Git metadata or the working tree require the explicit -Approve switch.
- The script does not accept a command string, executable path or arbitrary argument list.
- It does not use Invoke-Expression, cmd.exe, caller-supplied script blocks or shell interpolation.
- Each process has a timeout. Git fetch/pull have a 120-second limit; inspection commands have a 30-second limit.
- git-pull-ff refuses to run when the working tree is dirty and uses --ff-only.
- Audit records contain action names, outcome, exit code, duration and local identity. Command output is not written to the audit file.

This is a convenience boundary, not a Windows security boundary. Run it as a standard user, not as Administrator. Review the script before first use. Do not add destructive commands or general-purpose command execution to the allowlist.

## Requirements

- Windows 10/11.
- PowerShell 7.2 or newer (pwsh).
- Git for Windows.
- Docker CLI only if using docker-ps.
- A local clone of alexandruPescaru/personal-ai-builder-lab.

## Run

From the repository root:

~~~powershell
pwsh -NoProfile -File .\workers\local-powershell\Invoke-LabLocalAction.ps1 -Action git-status
~~~

If PowerShell blocks script execution, do not change the machine-wide execution policy. Use a one-process invocation:

~~~powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\workers\local-powershell\Invoke-LabLocalAction.ps1 -Action git-status
~~~

ExecutionPolicy Bypass applies only to that PowerShell process. It does not require an administrator shell.

## Registered actions

| Action | Permission | Behavior |
|---|---|---|
| git-status | Automatic | Current branch and working-tree status |
| git-log | Automatic | Last five commits |
| git-branch | Automatic | Current branch name |
| git-diff-check | Automatic | Whitespace/error check of unstaged diff |
| docker-ps | Automatic | Running Docker containers |
| git-fetch | Approval required | Fetches from origin; does not prune |
| git-pull-ff | Approval required | Fast-forward-only pull; refuses a dirty working tree |

Examples:

~~~powershell
# Read-only: runs immediately
pwsh -NoProfile -File .\workers\local-powershell\Invoke-LabLocalAction.ps1 -Action git-status
pwsh -NoProfile -File .\workers\local-powershell\Invoke-LabLocalAction.ps1 -Action docker-ps

# State-changing: explicit approval is required
pwsh -NoProfile -File .\workers\local-powershell\Invoke-LabLocalAction.ps1 -Action git-fetch -Approve
pwsh -NoProfile -File .\workers\local-powershell\Invoke-LabLocalAction.ps1 -Action git-pull-ff -Approve
~~~

## Audit log

Events are appended to:

~~~text
%LOCALAPPDATA%\AIBuilderLab\local-agent\audit.jsonl
~~~

The audit log intentionally excludes stdout/stderr because command output can contain private repository details or secrets.

## Current limitations

This first slice does not let ChatGPT directly call the local machine. ChatGPT cannot reach a process bound to your PC from an ordinary chat session. The helper is an explicit local execution interface: ChatGPT can prepare a named action, and the operator invokes that action locally.

A later integration can add a local MCP client or a task-polling worker. That integration must use authenticated task envelopes, a strict action registry, per-action approval policy, timeouts, redacted results and an audit trail. It must not expose a general-purpose shell endpoint or open a public inbound port.

## Extension policy

Before adding an action:

1. Define a fixed action name and fixed executable/argument mapping.
2. Classify it as read-only or state-changing.
3. Require explicit approval for every state-changing action.
4. Set a hard timeout and bounded output.
5. Add tests for invalid actions, approval bypass attempts and non-zero exit codes.
6. Ensure output and audit records do not disclose secrets.
