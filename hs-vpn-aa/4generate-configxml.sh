#!/usr/bin/env bash
set -euo pipefail

# Parameters
rg="lab-vng-opn"
branchname="branch1"
max_wait_minutes=90   # Maximum minutes to wait for the hub/VPN gateway deployment
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
template="$script_dir/config-vpn-template.xml"
output="$script_dir/config-OPNsense.xml"   # Contains secrets: git-ignored, never commit it

# Verify Azure CLI is available
if ! command -v az &>/dev/null; then
    echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
    exit 1
fi

# Hash a password in a crypt() format OPNsense accepts (bcrypt preferred, SHA-512 crypt fallback)
hash_password() {
    local pw="$1"
    if command -v python3 &>/dev/null && python3 -c "import bcrypt" &>/dev/null; then
        PW="$pw" python3 -c 'import bcrypt,os;print(bcrypt.hashpw(os.environ["PW"].encode(),bcrypt.gensalt(10)).decode())'
    elif command -v htpasswd &>/dev/null; then
        htpasswd -nbBC 10 "" "$pw" | tr -d ':\n'
    elif command -v openssl &>/dev/null; then
        printf '%s' "$pw" | openssl passwd -6 -stdin
    else
        echo "Error: need python3 with bcrypt, htpasswd or openssl to hash the root password." >&2
        return 1
    fi
}

# Escape a value for use in the XML text and as a sed replacement string
escape_value() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/[\/&\\]/\\&/g'
}

# OPNsense root password for the imported config. Importing replaces the whole config,
# including the root account, so use the same password you gave the deployment scripts.
if [ -z "${password:-}" ]; then
    while true; do
        read -r -s -p "Enter the OPNsense root password for the imported config: " password
        echo
        read -r -s -p "Confirm the password: " password_confirm
        echo
        if [ "$password" != "$password_confirm" ]; then
            echo "Passwords do not match. Please try again."
        elif [ "${#password}" -lt 8 ]; then
            echo "Use at least 8 characters."
        else
            break
        fi
    done
fi
root_hash=$(hash_password "$password")

# Verify the template file exists
if [[ ! -f "$template" ]]; then
    echo "Error: Template file not found: $template" >&2
    exit 1
fi

# Derive location from the resource group
location=$(az group show -n "$rg" --query location -o tsv)

# Record script start time
start_time=$(date +%s)
echo "Script started at $(date)"

# Wait for the hub deployment (VPN gateway included) to complete
echo "Waiting for hub deployment 'Hub1-$location' to complete..."
deadline=$(( $(date +%s) + max_wait_minutes * 60 ))
while true; do
    status=$(az deployment group show --name "Hub1-$location" --resource-group "$rg" \
        --query properties.provisioningState -o tsv 2>/dev/null || echo "NotFound")
    echo "  Deployment status: $status"
    if [ "$status" = "Succeeded" ]; then
        echo "Hub deployment succeeded."
        break
    elif [ "$status" = "Failed" ] || [ "$status" = "Canceled" ]; then
        echo "Error: Hub deployment ended with status '$status'." >&2
        exit 1
    elif (( $(date +%s) > deadline )); then
        echo "Error: Hub deployment did not complete within $max_wait_minutes minutes." >&2
        exit 1
    fi
    sleep 15
done

# Retrieve Azure VPN Gateway public IPs (active-active: primary then secondary, sorted by name)
echo "Retrieving VPN Gateway public IPs..."
mapfile -t vng_ips < <(az network public-ip list -g "$rg" \
    --query "sort_by([?contains(name, 'vpn')], &name)[].ipAddress" -o tsv | tr -d '\r')

if [[ ${#vng_ips[@]} -lt 2 ]]; then
    echo "Error: Expected 2 VPN gateway public IPs, found ${#vng_ips[@]}." >&2
    exit 1
fi

vngpip1="${vng_ips[0]}"   # a.a.a.a — primary tunnel peer
vngpip2="${vng_ips[1]}"   # b.b.b.b — secondary tunnel peer

# Retrieve OPNsense NVA public IP (untrusted interface)
echo "Retrieving OPNsense public IP..."
opnpip=$(az network public-ip show -g "$rg" --name "$branchname-opnnva-PublicIP" \
    --query ipAddress -o tsv)

if [[ -z "$opnpip" ]]; then
    echo "Error: Could not retrieve OPNsense public IP '$branchname-opnnva-PublicIP'." >&2
    exit 1
fi

# OPNsense WAN private IP: the local address of the two VTIs
wanip=$(az network nic show -g "$rg" --name "$branchname-opnnva-Untrusted-NIC" \
    --query "ipConfigurations[0].privateIPAddress" -o tsv)

if [[ -z "$wanip" ]]; then
    echo "Error: Could not retrieve the WAN IP of '$branchname-opnnva-Untrusted-NIC'." >&2
    exit 1
fi

# Read the IPsec shared key from the Azure connection created by 3configureazpn.sh,
# so both ends always match and the key never lives in the repo
echo "Retrieving IPsec shared key from connection 'azure-to-$branchname-conn'..."
psk=$(az network vpn-connection shared-key show -g "$rg" \
    --connection-name "azure-to-$branchname-conn" --query value -o tsv)

if [[ -z "$psk" ]]; then
    echo "Error: Could not read the shared key. Run 3configureazpn.sh first." >&2
    exit 1
fi

echo ""
echo "=== Substitution Values ==="
echo "  VPN GW Primary IP   (a.a.a.a) : $vngpip1"
echo "  VPN GW Secondary IP (b.b.b.b) : $vngpip2"
echo "  OPNsense Public IP  (c.c.c.c) : $opnpip"
echo "  OPNsense WAN IP     (d.d.d.d) : $wanip"
echo "==========================="
echo ""

# Generate config-OPNsense.xml by substituting placeholders in the template
echo "Generating: $output"
umask 077   # the output holds the shared key and the root password hash
sed \
    -e "s/a\.a\.a\.a/${vngpip1}/g" \
    -e "s/b\.b\.b\.b/${vngpip2}/g" \
    -e "s/c\.c\.c\.c/${opnpip}/g" \
    -e "s/d\.d\.d\.d/${wanip}/g" \
    -e "s/__VPN_PSK__/$(escape_value "$psk")/g" \
    -e "s/__ROOT_PASSWORD_HASH__/$(escape_value "$root_hash")/g" \
    "$template" > "$output"

if grep -qE '__VPN_PSK__|__ROOT_PASSWORD_HASH__|a\.a\.a\.a|b\.b\.b\.b|c\.c\.c\.c|d\.d\.d\.d' "$output"; then
    echo "Error: Placeholders left in $output." >&2
    exit 1
fi

echo "Done. Import the generated file into OPNsense:"
echo "  System > Configuration > Backups, under Restore"
echo "  File: $output"
echo "Sign in again as root with the password you just entered."
echo "The file contains secrets: delete it after the import."

# Print total elapsed time
end=$(date +%s)
runtime=$(( end - start_time ))
echo ""
echo "Script finished at $(date)"
echo "Total execution time: $(( runtime / 3600 )) hours $(( (runtime / 60) % 60 )) minutes and $(( runtime % 60 )) seconds."

