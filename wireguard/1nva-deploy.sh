#!/usr/bin/env bash
set -euo pipefail

# Parameters
rg="lab-wg-nva"          # Resource group for the OPNsense NVA
branchname="az-wg"
max_wait_minutes=45      # Maximum minutes to wait for the OPNsense deployment

# OPNsense NVA deployment parameters
scenarioOption="TwoNics"
virtualMachineSize="Standard_DS1_v2"
virtualMachineName="$branchname-opnnva"
virtualNetworkName="$branchname-vnet"
VNETAddress="192.168.100.0/24"
UntrustedSubnetCIDR="192.168.100.64/28"
TrustedSubnetCIDR="192.168.100.80/28"
existingUntrustedSubnetName="untrusted"
existingTrustedSubnetName="trusted"
nva_nsg="$branchname-nva-nsg"

# Verify Azure CLI is available
if ! command -v az &>/dev/null; then
    echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
    exit 1
fi

# Capture local public IP: the OPNsense web UI is reachable only from this address
mypip=$(curl -4 -s --max-time 10 ifconfig.io) || true
if ! [[ "$mypip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    echo "Error: Could not determine your public IP. Set mypip in this script to the address you browse from." >&2
    exit 1
fi

# Prompt for location
read -r -p "Enter the location (default: westus3): " location
location=${location:-westus3}

# Prompt for username and password
read -r -p "Enter your username (default: azureuser): " username
username=${username:-azureuser}

while true; do
    read -r -s -p "Enter your password (VM admin and OPNsense root): " password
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
echo "Deploying the WireGuard lab firewall to $rg in $location. Web UI allowed from $mypip only."

# Ensure the resource group exists, create if not
if [ "$(az group exists --name "$rg")" != "true" ]; then
    echo "Resource group $rg does not exist. Creating..."
    az group create --name "$rg" --location "$location" -o none
else
    echo "Resource group $rg exists."
fi

# Create NVA VNet and the test VM subnet
echo "Creating VNet $virtualNetworkName..."
az network vnet create --name "$virtualNetworkName" --resource-group "$rg" --location "$location" \
    --address-prefix "$VNETAddress" --subnet-name "vm-subnet" --subnet-prefix "192.168.100.0/28" -o none

# Create default Network Security Group and assign it to the VM subnet
echo "Creating default Network Security Group..."
az network nsg create --resource-group "$rg" --name "$location-default-nsg" --location "$location" -o none
az network vnet subnet update -g "$rg" -n "vm-subnet" --vnet-name "$virtualNetworkName" \
    --network-security-group "$location-default-nsg" -o none

# Create Ubuntu VM on vm-subnet (no public IP; it reaches the internet through OPNsense)
echo "Creating test VM $branchname-vm1..."
az vm create -n "$branchname-vm1" -g "$rg" --image "Ubuntu2204" \
    --size "Standard_DS1_v2" -l "$location" --subnet "vm-subnet" --vnet-name "$virtualNetworkName" \
    --admin-username "$username" --admin-password "$password" --nsg "" --no-wait --only-show-errors \
    --public-ip-address "" -o none

# Create untrusted and trusted subnets
az network vnet subnet create -g "$rg" --vnet-name "$virtualNetworkName" --name "$existingUntrustedSubnetName" \
    --address-prefixes "$UntrustedSubnetCIDR" -o none
az network vnet subnet create -g "$rg" --vnet-name "$virtualNetworkName" --name "$existingTrustedSubnetName" \
    --address-prefixes "$TrustedSubnetCIDR" -o none

# Deploy OPNsense VM
echo "Deploying OPNsense NVA $virtualMachineName..."
az deployment group create --name "$branchname-nva-$RANDOM" --resource-group "$rg" \
    --template-uri "https://raw.githubusercontent.com/dmauser/opnazure/master/ARM/main.json" \
    --parameters scenarioOption="$scenarioOption" virtualMachineName="$virtualMachineName" \
    virtualMachineSize="$virtualMachineSize" existingvirtualNetwork="existing" \
    VNETAddress="[\"$VNETAddress\"]" virtualNetworkName="$virtualNetworkName" \
    UntrustedSubnetCIDR="$UntrustedSubnetCIDR" TrustedSubnetCIDR="$TrustedSubnetCIDR" \
    existingUntrustedSubnetName="$existingUntrustedSubnetName" existingTrustedSubnetName="$existingTrustedSubnetName" \
    Location="$location" OpnSensePassword="$password" --no-wait -o none

# Wait for the trusted NIC to exist (az waits up to one hour by default)
echo "Waiting for the OPNsense trusted NIC to exist..."
az network nic wait --name "$virtualMachineName-Trusted-NIC" --resource-group "$rg" --created --timeout 1800

# Create the NVA NSG
echo "Creating NSG $nva_nsg for the OPNsense subnets..."
az network nsg create --resource-group "$rg" --name "$nva_nsg" --location "$location" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n 'allow-https' \
    --direction Inbound --priority 300 \
    --source-address-prefixes "$mypip" --source-port-ranges '*' \
    --destination-address-prefixes '*' --destination-port-ranges 443 \
    --access Allow --protocol Tcp \
    --description "Allow inbound HTTPS from the deployer IP only" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n 'allow-WGInbound' \
    --direction Inbound --priority 301 \
    --source-address-prefixes '*' --source-port-ranges '*' \
    --destination-address-prefixes '*' --destination-port-ranges 51820 \
    --access Allow --protocol Udp \
    --description "WireGuard inbound" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n 'allow-rfc1918-in' \
    --direction Inbound --priority 310 \
    --source-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --source-port-ranges '*' \
    --destination-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --destination-port-ranges '*' \
    --access Allow --protocol '*' \
    --description "allow-rfc1918-in" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n 'allow-rfc1918-out' \
    --direction Outbound --priority 320 \
    --source-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --source-port-ranges '*' \
    --destination-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --destination-port-ranges '*' \
    --access Allow --protocol '*' \
    --description "allow-rfc1918-out" -o none

# Send the test VM's traffic through OPNsense
fs1nvaip=$(az network nic show --name "$virtualMachineName-Trusted-NIC" --resource-group "$rg" \
    --query "ipConfigurations[0].privateIPAddress" -o tsv)
echo "Routing vm-subnet through OPNsense ($fs1nvaip)..."
az network route-table create -g "$rg" --name "$branchname-UDR" -l "$location" -o none
az network route-table route create -g "$rg" --route-table-name "$branchname-UDR" --name "default-to-nva" \
    --address-prefix "0.0.0.0/0" --next-hop-type VirtualAppliance --next-hop-ip-address "$fs1nvaip" -o none
az network vnet subnet update -g "$rg" -n "vm-subnet" --vnet-name "$virtualNetworkName" \
    --route-table "$branchname-UDR" -o none

# Move NSG enforcement from the OPNsense NICs to the subnets
az network nic update -g "$rg" -n "$virtualMachineName-Trusted-NIC" --network-security-group null -o none
az network nic update -g "$rg" -n "$virtualMachineName-Untrusted-NIC" --network-security-group null -o none
az network vnet subnet update --name "$existingTrustedSubnetName" --resource-group "$rg" \
    --vnet-name "$virtualNetworkName" --network-security-group "$nva_nsg" -o none
az network vnet subnet update --name "$existingUntrustedSubnetName" --resource-group "$rg" \
    --vnet-name "$virtualNetworkName" --network-security-group "$nva_nsg" -o none

# No net-tools extension here: the test VM reaches the internet only through OPNsense,
# which drops its traffic until you configure it, so the download would fail.
# Ubuntu already has ping, tracepath and curl for the validation steps.
echo "Waiting for $branchname-vm1 to finish provisioning..."
az vm wait -g "$rg" -n "$branchname-vm1" --created --timeout 900 -o none

# Enable boot diagnostics (serial console) on the lab VMs
echo "Enabling boot diagnostics..."
vm_ids=$(az vm list -g "$rg" --query "[?contains(name, '$branchname')].id" -o tsv)
if [ -n "$vm_ids" ]; then
    # shellcheck disable=SC2086 # one argument per VM id
    az vm boot-diagnostics enable --ids $vm_ids -o none || echo "Warning: could not enable boot diagnostics." >&2
fi

# Monitor the OPNsense deployment (with timeout)
echo "Monitoring OPNsense deployment status..."
deadline=$(( $(date +%s) + max_wait_minutes * 60 ))
while true; do
    status=$(az deployment group show --name "$virtualMachineName-$scenarioOption" --resource-group "$rg" \
        --query properties.provisioningState -o tsv 2>/dev/null || echo "NotFound")
    echo "  Deployment status: $status"
    if [ "$status" = "Succeeded" ]; then
        echo "Deployment succeeded."
        break
    elif [ "$status" = "Failed" ] || [ "$status" = "Canceled" ]; then
        echo "Error: Deployment ended with status '$status'." >&2
        exit 1
    elif (( $(date +%s) > deadline )); then
        echo "Error: Deployment did not complete within $max_wait_minutes minutes." >&2
        exit 1
    fi
    sleep 15
done

opnpip=$(az network public-ip show -g "$rg" -n "$virtualMachineName-PublicIP" --query ipAddress -o tsv)
echo ""
echo "OPNsense web UI: https://$opnpip (user root, the password you entered)"

# Print total elapsed time
end=$(date +%s)
runtime=$(( end - start_time ))
echo ""
echo "Script finished at $(date)"
echo "Total script execution time: $(( runtime / 3600 )) hours $(( (runtime / 60) % 60 )) minutes and $(( runtime % 60 )) seconds."
