#!/usr/bin/env bash
set -euo pipefail

# Deletes everything the Active/Active VPN Gateway lab created.
rg="lab-vng-opn"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v az &>/dev/null; then
    echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
    exit 1
fi

if [ "$(az group exists --name "$rg")" != "true" ]; then
    echo "Resource group '$rg' does not exist. Nothing to delete."
else
    read -r -p "Delete resource group '$rg' and everything in it? [y/N] " answer
    if [[ "$answer" =~ ^[Yy]$ ]]; then
        echo "Deleting resource group '$rg' (runs in the background, takes about 15 minutes)..."
        az group delete --name "$rg" --yes --no-wait -o none
        echo "Track progress with: az group show -n $rg --query properties.provisioningState -o tsv"
    else
        echo "Cancelled."
        exit 0
    fi
fi

# The generated config holds the IPsec shared key and the root password hash
if [[ -f "$script_dir/config-OPNsense.xml" ]]; then
    rm -f "$script_dir/config-OPNsense.xml"
    echo "Deleted the generated config-OPNsense.xml."
fi
