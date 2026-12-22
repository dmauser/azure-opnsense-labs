#!/usr/bin/env bash
set -euo pipefail

# Parameters
rg="lab-vng-opn"
branchname="branch1"
max_wait_minutes=60   # Maximum minutes to wait for resource group

# OPNsense NVA deployment parameters
scenarioOption="TwoNics"
virtualMachineSize="Standard_B2s"  # Burstable 2 vCPU / 4 GB — handles IPsec + BGP
branchVmSize="Standard_B1ms"       # Burstable 1 vCPU / 2 GB — sufficient for test VM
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

# Capture local public IP for NSG rules
mypip=$(curl -4 -s --max-time 10 ifconfig.io) || true
if ! [[ "$mypip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    echo "Error: Could not determine your public IP. Set mypip in this script to the address you browse from." >&2
    exit 1
fi

# Prompt for credentials if not already set (allows sourcing from 1hub-deploy.sh)
if [ -z "${username:-}" ]; then
    read -r -p "Enter your username (default: azureuser): " username
    username=${username:-azureuser}
fi

if [ -z "${password:-}" ]; then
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
fi

# Record script start time
start_time=$(date +%s)
echo "Script started at $(date)"

# Wait for the resource group to exist (with timeout)
echo "Waiting for resource group '$rg' to exist..."
deadline=$(( $(date +%s) + max_wait_minutes * 60 ))
while true; do
    if [ "$(az group exists --name "$rg")" = "true" ]; then
        echo "Resource group '$rg' found."
        break
    fi
    if (( $(date +%s) > deadline )); then
        echo "Error: Resource group '$rg' did not appear within $max_wait_minutes minutes." >&2
        exit 1
    fi
    echo "  Resource group '$rg' not found yet. Retrying in 15 seconds..."
    sleep 15
done

# Derive location from the existing resource group
location=$(az group show -n "$rg" --query location -o tsv)

# vm-subnet uses the hub template's default NSG: wait until the hub deployment has created it
echo "Waiting for NSG '$location-default-nsg' from the hub deployment..."
until az network nsg show -g "$rg" -n "$location-default-nsg" --query name -o tsv &>/dev/null; do
    if (( $(date +%s) > deadline )); then
        echo "Error: NSG '$location-default-nsg' did not appear within $max_wait_minutes minutes." >&2
        exit 1
    fi
    sleep 15
done

# Print deployment summary
echo ""
echo "=== Deployment Summary ==="
echo "  Resource group : $rg"
echo "  Location       : $location"
echo "  Branch name    : $branchname"
echo "  NVA VM size    : $virtualMachineSize"
echo "  Branch VM size : $branchVmSize"
echo "  Admin user     : $username"
echo "  My public IP   : $mypip"
echo "=========================="
echo ""

# Create VNet and vm-subnet
echo "Creating VNet and subnets..."
az network vnet create --name "$branchname-vnet" --resource-group "$rg" --location "$location" \
    --address-prefix "192.168.100.0/24" --subnet-name "vm-subnet" --subnet-prefix "192.168.100.0/28" -o none

# Assign default NSG to vm-subnet
az network vnet subnet update -g "$rg" -n "vm-subnet" --vnet-name "$branchname-vnet" \
    --network-security-group "$location-default-nsg" -o none

# Create Ubuntu VM on vm-subnet
az vm create -n "$branchname-vm1" -g "$rg" --image "Ubuntu2204" \
    --size "$branchVmSize" -l "$location" --subnet "vm-subnet" --vnet-name "$branchname-vnet" \
    --admin-username "$username" --admin-password "$password" --nsg "" --no-wait --only-show-errors \
    --public-ip-address "" -o none

# Create untrusted and trusted subnets
az network vnet subnet create -g "$rg" --vnet-name "$virtualNetworkName" --name "$existingUntrustedSubnetName" \
    --address-prefixes "$UntrustedSubnetCIDR" -o none
az network vnet subnet create -g "$rg" --vnet-name "$virtualNetworkName" --name "$existingTrustedSubnetName" \
    --address-prefixes "$TrustedSubnetCIDR" -o none

# Deploy OPNsense VM
echo "Deploying OPNsense NVA on $branchname..."
az deployment group create --name "$branchname-nva-$RANDOM" --resource-group "$rg" \
    --template-uri "https://raw.githubusercontent.com/dmauser/opnazure/master/ARM/main.json" \
    --parameters scenarioOption="$scenarioOption" virtualMachineName="$virtualMachineName" \
    virtualMachineSize="$virtualMachineSize" existingvirtualNetwork="existing" \
    VNETAddress="[\"$VNETAddress\"]" virtualNetworkName="$virtualNetworkName" \
    UntrustedSubnetCIDR="$UntrustedSubnetCIDR" TrustedSubnetCIDR="$TrustedSubnetCIDR" \
    existingUntrustedSubnetName="$existingUntrustedSubnetName" existingTrustedSubnetName="$existingTrustedSubnetName" \
    Location="$location" OpnSensePassword="$password" --no-wait -o none

# Wait for Trusted NIC to be created
echo "Waiting for OPNsense trusted NIC to be created..."
az network nic wait --name "$branchname-opnnva-Trusted-NIC" --resource-group "$rg" --created --timeout 1800

# Create NSG for NVA subnets
echo "Creating NSG and rules..."
az network nsg create --resource-group "$rg" --name "$nva_nsg" --location "$location" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n "allow-https" \
    --direction Inbound --priority 300 \
    --source-address-prefixes "$mypip" --source-port-ranges '*' \
    --destination-address-prefixes '*' --destination-port-ranges 443 \
    --access Allow --protocol Tcp \
    --description "Allow inbound HTTPS from the deployer IP only" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n "allow-rfc1918-in" \
    --direction Inbound --priority 310 \
    --source-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 \
    --source-port-ranges '*' \
    --destination-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 \
    --destination-port-ranges '*' \
    --access Allow --protocol '*' \
    --description "allow-rfc1918-in" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n "allow-rfc1918-out" \
    --direction Outbound --priority 320 \
    --source-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 \
    --source-port-ranges '*' \
    --destination-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 \
    --destination-port-ranges '*' \
    --access Allow --protocol '*' \
    --description "allow-rfc1918-out" -o none

# IKE/IPsec rules for VPN
az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n "allow-udp500" \
    --direction Inbound --priority 330 \
    --destination-port-ranges 500 --access Allow --protocol Udp -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n "allow-udp4500" \
    --direction Inbound --priority 340 \
    --destination-port-ranges 4500 --access Allow --protocol Udp -o none

# Associate NSG to trusted subnet
az network vnet subnet update -g "$rg" --name trusted --vnet-name "$branchname-vnet" \
    --network-security-group "$nva_nsg" -o none

# Create UDR pointing default traffic to NVA trusted NIC
echo "Creating UDR for vm-subnet..."
fs1nvaip=$(az network nic show --name "$branchname-opnnva-Trusted-NIC" --resource-group "$rg" \
    --query "ipConfigurations[0].privateIPAddress" -o tsv)

if [[ -z "$fs1nvaip" ]]; then
    echo "Error: Could not retrieve trusted NIC IP address for UDR next-hop." >&2
    exit 1
fi

az network route-table create -g "$rg" --name "$branchname-UDR" -l "$location" -o none
az network route-table route create -g "$rg" --route-table-name "$branchname-UDR" \
    --name "default-via-nva" --address-prefix "0.0.0.0/0" \
    --next-hop-type VirtualAppliance --next-hop-ip-address "$fs1nvaip" -o none
az network vnet subnet update -g "$rg" -n "vm-subnet" --vnet-name "$branchname-vnet" \
    --route-table "$branchname-UDR" -o none

# Move NSG from OPNsense NICs to subnet level
echo "Reassigning NSGs from NICs to subnets..."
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

# The script deployed OPNsense with --no-wait: wait until it has finished installing
echo "Waiting for the OPNsense deployment to finish (about 10 minutes)..."
deadline=$(( $(date +%s) + 30 * 60 ))
while true; do
    status=$(az deployment group show --name "$virtualMachineName-$scenarioOption" --resource-group "$rg" \
        --query properties.provisioningState -o tsv 2>/dev/null || echo "NotFound")
    echo "  OPNsense deployment status: $status"
    if [ "$status" = "Succeeded" ]; then
        break
    elif [ "$status" = "Failed" ] || [ "$status" = "Canceled" ]; then
        echo "Error: OPNsense deployment ended with status '$status'." >&2
        exit 1
    elif (( $(date +%s) > deadline )); then
        echo "Error: OPNsense deployment did not finish within 30 minutes." >&2
        exit 1
    fi
    sleep 30
done

# Enable boot diagnostics for branch VMs
echo "Enabling boot diagnostics for branch VMs..."
vm_ids=$(az vm list -g "$rg" --query "[?contains(name, '$branchname')].id" -o tsv | tr '\n' ' ')
if [[ -n "$vm_ids" ]]; then
    # shellcheck disable=SC2086
    az vm boot-diagnostics enable --ids $vm_ids -o none &>/dev/null &
fi

opnpip=$(az network public-ip show -g "$rg" -n "$virtualMachineName-PublicIP" --query ipAddress -o tsv)
echo ""
echo "OPNsense web UI: https://$opnpip (user root, the password you entered)"
echo "Deployment has finished."

# Print total elapsed time
end=$(date +%s)
runtime=$(( end - start_time ))
echo ""
echo "Script finished at $(date)"
echo "Total execution time: $(( runtime / 3600 )) hours $(( (runtime / 60) % 60 )) minutes and $(( runtime % 60 )) seconds."
