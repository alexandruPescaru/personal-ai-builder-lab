#!/usr/bin/env bash
set -euo pipefail

group=rg-aibuilder-dev-swe
[[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]]
[[ "$IDENTITY" =~ ^[a-zA-Z0-9_-]+$ ]]
[[ "$URI" =~ ^https://kv-aibuilder-swe-234460\.vault\.azure\.net/secrets/[a-zA-Z0-9-]+/[0-9a-fA-F]{32}$ ]]
subscription=$(az account show --query id -o tsv)
[[ -n "$subscription" ]]
template="$RUNNER_TEMP/codex-job.json"
az bicep build --file infrastructure/bicep/codex-job.bicep --outfile "$template"
binding=$(
  { printf '%s\0' "$GITHUB_SHA" "$subscription" "$group" "$DIGEST" "$IDENTITY" "$URI"; cat "$template"; } |
    sha256sum | cut -d' ' -f1
)
args=(--subscription "$subscription" -g "$group" -f "$template" --mode Incremental
      -p imageDigest="$DIGEST" workerIdentityName="$IDENTITY" keyVaultSecretUri="$URI")
case "$1" in
  plan)
    az deployment group what-if "${args[@]}" --validation-level ProviderNoRbac --result-format FullResourcePayloads
    echo "binding=$binding" >> "$GITHUB_OUTPUT"
    echo "Worker plan binding $binding" >> "$GITHUB_STEP_SUMMARY"
    ;;
  deploy)
    if [[ "$binding" != "${APPROVED:-}" ]]; then
      echo "Deployment inputs differ from the approved plan. Run a fresh plan." >&2
      exit 1
    fi
    az deployment group create "${args[@]}" --query properties.provisioningState -o tsv
    ;;
  *) exit 1 ;;
esac
