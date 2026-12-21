#!/usr/bin/env bash
set -euo pipefail

# Deletes everything the WireGuard lab created.
resource_groups=("lab-wg-nva" "lab-wg-client")

if ! command -v az &>/dev/null; then
    echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
    exit 1
fi

existing=()
for rg in "${resource_groups[@]}"; do
    if [ "$(az group exists --name "$rg")" = "true" ]; then
        existing+=("$rg")
    fi
done

if [ "${#existing[@]}" -eq 0 ]; then
    echo "No lab resource groups found. Nothing to delete."
    exit 0
fi

read -r -p "Delete resource group(s) ${existing[*]} and everything in them? [y/N] " answer
if [[ ! "$answer" =~ ^[Yy]$ ]]; then
    echo "Cancelled."
    exit 0
fi

for rg in "${existing[@]}"; do
    echo "Deleting resource group '$rg' (runs in the background)..."
    az group delete --name "$rg" --yes --no-wait -o none
done
echo "Track progress with: az group list --query \"[?starts_with(name,'lab-wg')].{name:name, state:properties.provisioningState}\" -o table"
