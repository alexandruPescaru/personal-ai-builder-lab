# B.5 | Local artifact review

## Eligibility

B.4 continues to discard generated files. For the two-file URL exercise only, a
fresh envelope with `artifact:write` appended to the exact existing permission
list selects policy v2. The operator reviews a new digest covering the envelope,
policy, base commit, paths, limits, storage, tests and deadline. This PR exercises
that path with synthetic input only. Telegram still issues the original envelope.

Windows, PowerShell 7, Git and the current user's DPAPI profile are required.
Before generation the worker checks the pinned base, private directory, capacity
and encryption round trip. It accepts two ASCII source strings up to 32 KiB each.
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

## B.6 proposal

Keep lab infrastructure and orchestration on the lab's existing review path.
Give each independent idea or experiment a sibling directory
`projects/<slug>/` outside the lab checkout and its own Git repository.
Use task branches from protected `dev`, then a human-reviewed release PR from
`dev` to protected `release`. Publish only from approved release commits.
Require separate authorization for each target, base, write and deployment.
Keep project code out of lab main. B.5 creates no project repositories, branch
rules or promotion mechanism.
