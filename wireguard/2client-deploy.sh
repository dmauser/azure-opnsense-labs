#!/usr/bin/env bash
set -euo pipefail

# Parameters
rg="lab-wg-client"       # Resource group for the WireGuard client VMs
vnet="wg-client-vnet"
subnet="main"
natgw="wg-client-natgw"
vmsize="Standard_B1s"
max_wait_minutes=15      # Maximum minutes to wait for each VM

# Verify Azure CLI is available
if ! command -v az &>/dev/null; then
    echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
    exit 1
fi

# Prompt for location
read -r -p "Enter the location (default: westus3): " location
location=${location:-westus3}

# Prompt for username
read -r -p "Enter your username (default: azureuser): " username
username=${username:-azureuser}

# Number of virtual machines to create
read -r -p "Enter the number of virtual machines to create (default: 1): " vm_count
vm_count=${vm_count:-1}
if ! [[ "$vm_count" =~ ^[1-9][0-9]*$ ]]; then
    echo "Error: the number of VMs must be a positive integer." >&2
    exit 1
fi

# Prompt for password
while true; do
    read -r -s -p "Enter your password: " password
    echo
    read -r -s -p "Confirm your password: " password_confirm
    echo
    if [ "$password" != "$password_confirm" ]; then
        echo "Passwords do not match. Please try again."
    elif [ "${#password}" -lt 12 ]; then
        echo "Use at least 12 characters (Azure VM password rules)."
    else
        break
    fi
done

# Record script start time
start_time=$(date +%s)
echo "Script started at $(date)"
echo "Deploying $vm_count WireGuard client VM(s) to $rg in $location."

# Ensure the resource group exists, create if not
if [ "$(az group exists --name "$rg")" != "true" ]; then
    echo "Resource group $rg does not exist. Creating..."
    az group create --name "$rg" --location "$location" -o none
else
    echo "Resource group $rg exists."
fi

# Create Virtual Network and Subnet
echo "Creating Virtual Network and Subnet..."
az network vnet create --name "$vnet" --resource-group "$rg" --location "$location" \
    --address-prefix "192.168.10.0/24" --subnet-name "$subnet" --subnet-prefix "192.168.10.0/28" -o none

# Explicit outbound: new VNets get private subnets (no default outbound access),
# and the clients need the internet to install WireGuard and reach OPNsense.
echo "Creating NAT gateway $natgw for outbound access..."
az network public-ip create -g "$rg" -n "$natgw-pip" -l "$location" --sku Standard -o none
az network nat gateway create -g "$rg" -n "$natgw" -l "$location" \
    --public-ip-addresses "$natgw-pip" --idle-timeout 4 -o none

# Create default Network Security Group and attach it and the NAT gateway to the subnet
echo "Creating default Network Security Group..."
az network nsg create --resource-group "$rg" --name "$location-default-nsg" --location "$location" -o none
az network vnet subnet update -g "$rg" -n "$subnet" --vnet-name "$vnet" \
    --network-security-group "$location-default-nsg" --nat-gateway "$natgw" -o none

# Create Ubuntu VMs on the main subnet with no public IP, skipping any that exist
for ((i=1; i<=vm_count; i++)); do
    vm_name="wgclient-vm$i"
    if az vm show -g "$rg" -n "$vm_name" --query "name" -o tsv &>/dev/null; then
        echo "VM $vm_name already exists. Skipping..."
        continue
    fi

    echo "Creating Ubuntu VM $vm_name on the $subnet subnet..."
    az vm create -n "$vm_name" -g "$rg" --image "Ubuntu2204" \
        --size "$vmsize" -l "$location" --subnet "$subnet" --vnet-name "$vnet" \
        --admin-username "$username" --admin-password "$password" --nsg "" --no-wait --only-show-errors \
        --public-ip-address "" -o none

    az vm wait --name "$vm_name" --resource-group "$rg" --created --timeout $(( max_wait_minutes * 60 )) -o none
    echo "VM $vm_name created."

    echo "Enabling boot diagnostics (serial console) for $vm_name..."
    az vm boot-diagnostics enable --name "$vm_name" --resource-group "$rg" -o none
done

natpip=$(az network public-ip show -g "$rg" -n "$natgw-pip" --query ipAddress -o tsv)
echo ""
echo "Client outbound IP (NAT gateway): $natpip"

# Print total elapsed time
end=$(date +%s)
runtime=$(( end - start_time ))
echo ""
echo "Script finished at $(date)"
echo "Total script execution time: $(( runtime / 3600 )) hours $(( (runtime / 60) % 60 )) minutes and $(( runtime % 60 )) seconds."
