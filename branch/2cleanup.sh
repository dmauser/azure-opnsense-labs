#!/usr/bin/env bash
set -euo pipefail

# Deletes everything the OPNsense ILB branch lab created.
rg="lab-opn-branch"

if ! command -v az &>/dev/null; then
    echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
    exit 1
fi

if [ "$(az group exists --name "$rg")" != "true" ]; then
    echo "Resource group '$rg' does not exist. Nothing to delete."
    exit 0
fi

read -r -p "Delete resource group '$rg' and everything in it? [y/N] " answer
if [[ "$answer" =~ ^[Yy]$ ]]; then
    echo "Deleting resource group '$rg' in the background..."
    az group delete --name "$rg" --yes --no-wait -o none
    echo "Track progress with: az group show -n $rg --query properties.provisioningState -o tsv"
else
    echo "Cancelled."
fi
