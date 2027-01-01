#!/usr/bin/env bash
# Offline Azure CLI stub. No credentials or Azure connectivity.
set -euo pipefail
export RUNNER_TEMP
RUNNER_TEMP=$(mktemp -d)
trap 'rm -f "$RUNNER_TEMP"/{output,summary,codex-job.json,created}; rmdir "$RUNNER_TEMP"' EXIT
export GITHUB_OUTPUT="$RUNNER_TEMP/output" GITHUB_STEP_SUMMARY="$RUNNER_TEMP/summary"
export GITHUB_SHA=fixture IDENTITY=worker SUBSCRIPTION=one
export DIGEST="sha256:$(printf 'a%.0s' {1..64})"
export URI="https://kv-aibuilder-swe-234460.vault.azure.net/secrets/test/$(printf '1%.0s' {1..32})"
az() {
  case "$1 $2" in
    "account show") echo "$SUBSCRIPTION" ;;
    "bicep build") echo "${TEMPLATE:-original}" > "$RUNNER_TEMP/codex-job.json" ;;
    "deployment group")
      case "$3" in
        what-if) [[ "$*" == *"--validation-level ProviderNoRbac --result-format FullResourcePayloads"* ]] ;;
        create) echo created >> "$RUNNER_TEMP/created" ;;
        *) return 1 ;;
      esac ;;
    *) return 1 ;;
  esac
}
export -f az
script=infrastructure/scripts/worker-rollout.sh
bash "$script" plan
export APPROVED
APPROVED=$(cut -d= -f2 "$GITHUB_OUTPUT")
[[ "$APPROVED" =~ ^[a-f0-9]{64}$ ]]
for change in SUBSCRIPTION=other IDENTITY=other TEMPLATE=other "URI=${URI/test/other}" "DIGEST=${DIGEST%?}b" APPROVED=; do
  if env "$change" bash "$script" deploy 2>/dev/null; then exit 1; fi
done
[[ ! -e "$RUNNER_TEMP/created" ]]
bash "$script" deploy
[[ $(cat "$RUNNER_TEMP/created") == created ]]
echo 'Matching plan accepted. Six drift and missing approval cases blocked.'
