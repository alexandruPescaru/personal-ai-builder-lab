# B.5 | Local artifact review

## Eligibility

B.4 continues to discard generated files. For the two-file URL exercise only, a
fresh envelope with `artifact:write` appended to the exact existing permission
list selects policy v2. The operator reviews a new digest covering the envelope,
policy, base commit, paths, limits, storage, tests and deadline. This PR exercises
that path with synthetic input only. Telegram still issues the original envelope.

Windows, PowerShell 7, Git and the current user's DPAPI profile are required.
Before generation the worker checks the pinned base, private directory, capacity
and encryption round trip. The model returns one ASCII module up to 32 KiB. The host supplies three fixed tests and separately runs 14 independent cases. The approval digest binds the harness hash. Earlier digests and packages require the matching older worker for review. Finish or expire them before upgrading.
A conservative syntax and sensitive-text filter can miss secrets or reject valid
code. Keep real data out of this exercise. Generated code runs only in the
disposable validator. Review the diff as untrusted text.

The host constructs an add-only patch under `acceptance/`, checks application in
a temporary Git index and compares the resulting bytes. The encrypted package
includes the plan, source, patch, hashes and test evidence. The plaintext limit
is 256 KiB. The local store has a 16 MiB admission limit. Current-user DPAPI and
owner ACLs protect `%LOCALAPPDATA%\AIBuilderLabArtifacts-v1`. Processes running
as the same account are trusted. Keep the directory out of sync and backup jobs.

## Offline review

Use a private terminal without transcripts. Obtain the exact URI and ciphertext
SHA-256 from the successful fenced task result through an authorized operator
channel. Compare task ID, approval digest and base with the approved run. Never
take a reference from model output. With a trusted checkout and current dev ref,
run the following from the lab root, replacing both placeholders.

```text
node workers/codex/review.mjs show lab-local:<uuid> <sha256>
node workers/codex/review.mjs accept lab-local:<uuid> <sha256>
node workers/codex/review.mjs revise lab-local:<uuid> <sha256>
node workers/codex/review.mjs reject lab-local:<uuid> <sha256>
```

Choose at most one decision. Each redisplays the verified diff and requires the
action and full digest. Inspect additions, tests, imports, sensitive data and
behavior. Acceptance records suitability for future review only. It grants no
Git write, merge or deployment. Revision requires a new task. Reject and revise
remove content and receipt. Decision records contain a categorical reason,
task and package IDs, digest and UTC epoch time. They age out after 30 days.

The offline CLI checks the encrypted completion receipt and revalidates the
package, local base ref and reconstructed patch. It never queries PostgreSQL or
fetches Git refs. A remote change can remain unseen until the next trusted sync.
A denied completion discards staging. A lost response or failed receipt write
may leave a successful result without reviewable content. Keep quarantine,
check status separately with authorized read access, record the incident and
let any orphan expire. Never rerun generation to recover a missing receipt.

## Expiry and rollback

Content expires after 24 hours even if accepted. Reads enforce expiry. Preparation,
staging and the following idempotent command remove expired content.

```text
node workers/codex/review.mjs sweep
```

For unattended physical cleanup, schedule that command hourly under the same
Windows account with the lab root as working directory and trusted absolute
Node and script paths. Monitor failures. No schedule is installed here. Idle
files can remain encrypted until the next sweep. Deletion is logical.

To roll back, stop issuing v2 tasks, keep intake and workers disabled, reject
pending artifacts when appropriate and retain the sweep utility until expiry.
Revert through a reviewed lab PR. No schema migration or cloud change is needed.

## Disposable verification

Run `npm --prefix workers/codex test`, then both
`node workers/codex/integration.mjs` and
`node workers/codex/integration.mjs --artifacts` using the local images in the
README. The second integration path uses a throwaway Git base and separate
random Windows test vault. Neither integration command invokes a model.


## B.6 and B.7 | Portfolio delivery

Only alexandruPescaru/apescaru.com on dev is supported. This exercise adds
the validator and predefined test under acceptance/. It cannot change existing
pages or integrate the validator into a build. Extending the objective, paths,
or target requires a reviewed lab change. Keep GH_TOKEN out of worker sessions.

Use a separate private Windows terminal at the trusted lab root after acceptance.
Supply a short-lived GH_TOKEN via a secret manager scoped to the portfolio only.
Preview needs contents read. Draft needs contents and pull requests write.
Check repository CI and publishing triggers before approving any push.
Obtain the exact portfolio dev SHA independently. The artifact's lab base
and this target commit are separate pins. Use the same receipt as offline review.

```text
node workers/codex/deliver.mjs apply lab-local:<uuid> <sha256> <dev-sha>
node workers/codex/deliver.mjs draft lab-local:<uuid> <sha256> <dev-sha>
```

Both commands display the verified diff and require typed authorization for
the target, base and artifact. Each fetches dev into a temporary Git repository,
reserves the entire acceptance subtree, applies the patch to the pinned index,
checks out only the additions, compares bytes and reruns the isolated suites.
No project scripts run. The temporary directory is removed on exit. Preview
stops there. Draft requires another confirmation including the resulting commit,
rechecks acceptance and remote refs, creates a new digest-derived task branch
and requests a draft PR to dev. Push and PR creation are separate operations.
On interruption check the displayed branch, PR and base before any retry.
A stale base or expired receipt can leave a branch without a PR. Have a human
inspect and close stale drafts or remove abandoned branches. Never force an
update. Clear the token and check for leftover lab-project-* directories.
Require human review and manual merge. Promotion to release and any deployment
are separate decisions. No live portfolio write is part of the fixture tests.
