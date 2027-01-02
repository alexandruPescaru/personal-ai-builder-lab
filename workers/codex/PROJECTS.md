# Managed portfolio worker

Run from the lab root on a trusted Windows host with Node 26, Git Credential
Manager, Edge and a signed-in Codex CLI. Install the lab dependencies first.
Keep audit dependencies outside the project checkout.

```powershell
npm ci --prefix workers/codex
npm install --prefix workers/codex/node_modules/portfolio-audit --ignore-scripts --no-save --no-audit --no-fund playwright@1.62.1 axe-core@4.10.3
node workers/codex/project.mjs status
```

## Operating boundary

The local operator submits public tasks. Never supply customer data, private
content or credentials. Tasks, accepted proposals and diffs are plaintext
in %LOCALAPPDATA%/AIBuilderLabProjects/apescaru.com under the current account.
Keep this directory private, outside sync, and remove old jobs after review
under your retention policy. The same Windows account is trusted. The queue
is independent of the quarantined SQL and Telegram worker. No daemon is installed.

The registration in managed.mjs pins the reviewed dev commit. Project tests
execute trusted scripts on the host in a disposable checkout. A checkout is
not an OS sandbox. Review scripts, project instructions, public data, hooks
and CI triggers before changing the pin through a lab PR after a dev update.
Old jobs remain visible and cannot run against a newer pin. Model access
is read-only in a separate empty directory. Only the public stylesheet or
selected homepage labels and task text are sent. Review proposals for safety,
accuracy and private information. Filters are heuristic.

## Task lifecycle

```powershell
node workers/codex/project.mjs submit "Improve contrast of the keyboard focus outline"
node workers/codex/project.mjs work
node workers/codex/project.mjs status <id>
node workers/codex/project.mjs publish <id> <reviewed-sha256>
node workers/codex/project.mjs draft <id>
```

Replace placeholders with the status output. Use run with a quoted task to
submit and validate immediately, or drain to process up to three queued jobs.
Identical tasks on the same base share an ID. Prefix a task with "Labels "
to edit unique homepage aria-label values. Other tasks can change only
review/style.css. The first command named first selects the built-in
forced-colors regression exercise. Each job gets one model call. Review the
diff and exact hash before publishing. Publishing rebuilds and retests the
same proposal and pushes a new task ref only. It never writes dev or release.

Git uses the host credential manager. Draft uses a separately supplied
repo-scoped GH_TOKEN with pull request write access. Without it, send the
printed JSON through the GitHub connector, verify draft status, target,
head and base SHAs, then use record <id> <number> as an operator attestation.
A draft can trigger CI. Human review, merge and deployment remain separate.

## Monitoring and recovery

Use status and events.jsonl to check the last stage, attempt count and test
command. The worker stops on failures. Use work <id> to retest a stored
proposal without another model call. For a first failed test only, repair
<id> authorizes one additional generation with the failing check and prior
proposal. No automatic retry occurs. Use cancel <id> before publication.
After a crash verify all child processes stopped, inspect temporary
lab-portfolio-* and lab-proposal-* directories and use recover for a dead
worker lock. If generation was interrupted without a saved result, cancel
and investigate. Do not silently regenerate. For uncertain pushes inspect
GitHub first. Draft checks the exact remote refs and reconciles existing PRs
when using the API. Never force-update branches. To roll back, stop the
worker and close the draft after review. No infrastructure changes are needed.
