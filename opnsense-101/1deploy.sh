#!/usr/bin/env bash
set -euo pipefail

# OPNsense 101: one OPNsense firewall and one private Ubuntu VM.
# The VM has no internet access until you configure Azure routing and OPNsense in the exercises.

# Parameters
rg="lab-opn101"          # Resource group for the whole lab
prefix="opn101"
max_wait_minutes=45      # Maximum minutes to wait for the OPNsense deployment

# OPNsense NVA deployment parameters
scenarioOption="TwoNics"
virtualMachineSize="Standard_DS1_v2"
virtualMachineName="$prefix-opnnva"
virtualNetworkName="$prefix-vnet"
VNETAddress="192.168.100.0/24"
WorkloadSubnetCIDR="192.168.100.0/28"
UntrustedSubnetCIDR="192.168.100.64/28"
TrustedSubnetCIDR="192.168.100.80/28"
workloadSubnetName="workload"
existingUntrustedSubnetName="untrusted"
existingTrustedSubnetName="trusted"
nva_nsg="$prefix-nva-nsg"
workload_nsg="$prefix-workload-nsg"

# Test VM parameters
vmName="$prefix-vm1"
vmSize="Standard_B1s"
vmIP="192.168.100.4"

# Verify Azure CLI is available
if ! command -v az &>/dev/null; then
    echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
    exit 1
fi

# Capture local public IP: the OPNsense web UI is reachable only from this address
mypip=$(curl -4 -s --max-time 10 ifconfig.io) || true
if [[ -z "$mypip" ]]; then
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
echo "Deploying OPNsense 101 to $rg in $location. Web UI allowed from $mypip only."

# Ensure the resource group exists, create if not
if [ "$(az group exists --name "$rg")" != "true" ]; then
    echo "Resource group $rg does not exist. Creating..."
    az group create --name "$rg" --location "$location" -o none
else
    echo "Resource group $rg exists."
fi

# Create the VNet and its three subnets. All are private subnets (no default outbound access),
# so the only way out to the internet is through OPNsense.
echo "Creating VNet $virtualNetworkName..."
az network vnet create --name "$virtualNetworkName" --resource-group "$rg" --location "$location" \
    --address-prefix "$VNETAddress" -o none
for subnet in "$workloadSubnetName:$WorkloadSubnetCIDR" "$existingUntrustedSubnetName:$UntrustedSubnetCIDR" \
    "$existingTrustedSubnetName:$TrustedSubnetCIDR"; do
    az network vnet subnet create -g "$rg" --vnet-name "$virtualNetworkName" --name "${subnet%%:*}" \
        --address-prefixes "${subnet#*:}" --default-outbound-access false -o none
done

# NSG for the workload subnet (Azure's default rules: VNet traffic in, nothing from the internet)
echo "Creating NSG $workload_nsg for the workload subnet..."
az network nsg create --resource-group "$rg" --name "$workload_nsg" --location "$location" -o none
az network vnet subnet update -g "$rg" -n "$workloadSubnetName" --vnet-name "$virtualNetworkName" \
    --network-security-group "$workload_nsg" -o none

# Create the Ubuntu test VM (no public IP)
echo "Creating test VM $vmName ($vmIP)..."
az vm create -n "$vmName" -g "$rg" --image "Ubuntu2204" \
    --size "$vmSize" -l "$location" --subnet "$workloadSubnetName" --vnet-name "$virtualNetworkName" \
    --private-ip-address "$vmIP" \
    --admin-username "$username" --admin-password "$password" --nsg "" --no-wait --only-show-errors \
    --public-ip-address "" -o none

# Deploy OPNsense VM
echo "Deploying OPNsense NVA $virtualMachineName..."
az deployment group create --name "$prefix-nva-$RANDOM" --resource-group "$rg" \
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

# Create the NVA NSG: web UI only from your IP, private traffic in and out
echo "Creating NSG $nva_nsg for the OPNsense subnets..."
az network nsg create --resource-group "$rg" --name "$nva_nsg" --location "$location" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n 'allow-https' \
    --direction Inbound --priority 300 \
    --source-address-prefixes "$mypip" --source-port-ranges '*' \
    --destination-address-prefixes '*' --destination-port-ranges 443 \
    --access Allow --protocol Tcp \
    --description "Allow inbound HTTPS (OPNsense web UI) from the deployer IP only" -o none

# OPNsense forwards traffic, so this NSG sees packets that aren't for OPNsense itself:
# the workload subnet's traffic to the internet arrives on the LAN NIC, and forwarded traffic
# from the internet leaves the LAN NIC toward the workload subnet. Allow both.
az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n 'allow-from-workload-in' \
    --direction Inbound --priority 305 \
    --source-address-prefixes "$WorkloadSubnetCIDR" --source-port-ranges '*' \
    --destination-address-prefixes '*' --destination-port-ranges '*' \
    --access Allow --protocol '*' \
    --description "Workload subnet traffic that OPNsense forwards (to any destination)" -o none

az network nsg rule create -g "$rg" --nsg-name "$nva_nsg" -n 'allow-to-workload-out' \
    --direction Outbound --priority 305 \
    --source-address-prefixes '*' --source-port-ranges '*' \
    --destination-address-prefixes "$WorkloadSubnetCIDR" --destination-port-ranges '*' \
    --access Allow --protocol '*' \
    --description "Traffic that OPNsense forwards to the workload subnet (from any source)" -o none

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

# Create the route table you associate with the workload subnet in Exercise 1.
# It is NOT associated yet: that's your first task.
fs1nvaip=$(az network nic show --name "$virtualMachineName-Trusted-NIC" --resource-group "$rg" \
    --query "ipConfigurations[0].privateIPAddress" -o tsv)
echo "Creating route table $prefix-workload-rt (default route to OPNsense LAN $fs1nvaip, not associated)..."
az network route-table create -g "$rg" --name "$prefix-workload-rt" -l "$location" -o none
az network route-table route create -g "$rg" --route-table-name "$prefix-workload-rt" --name "default-to-opnsense" \
    --address-prefix "0.0.0.0/0" --next-hop-type VirtualAppliance --next-hop-ip-address "$fs1nvaip" -o none

# Move NSG enforcement from the OPNsense NICs to the subnets
az network nic update -g "$rg" -n "$virtualMachineName-Trusted-NIC" --network-security-group null -o none
az network nic update -g "$rg" -n "$virtualMachineName-Untrusted-NIC" --network-security-group null -o none
az network vnet subnet update --name "$existingTrustedSubnetName" --resource-group "$rg" \
    --vnet-name "$virtualNetworkName" --network-security-group "$nva_nsg" -o none
az network vnet subnet update --name "$existingUntrustedSubnetName" --resource-group "$rg" \
    --vnet-name "$virtualNetworkName" --network-security-group "$nva_nsg" -o none

# The test VM can't download anything yet, so it gets no extensions.
# Ubuntu already has ping, tracepath and curl for the checkpoints.
echo "Waiting for $vmName to finish provisioning..."
az vm wait -g "$rg" -n "$vmName" --created --timeout 900 -o none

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

# Enable boot diagnostics (serial console) on the test VM. The OPNsense template already enables it.
echo "Enabling boot diagnostics on $vmName..."
az vm boot-diagnostics enable -g "$rg" -n "$vmName" -o none || echo "Warning: could not enable boot diagnostics on $vmName." >&2

opnpip=$(az network public-ip show -g "$rg" -n "$virtualMachineName-PublicIP" --query ipAddress -o tsv)
echo ""
echo "OPNsense web UI: https://$opnpip (user root, the password you entered)"
echo "Test VM:         $vmName ($vmIP), no public IP"

# Print total elapsed time
end=$(date +%s)
runtime=$(( end - start_time ))
echo ""
echo "Script finished at $(date)"
echo "Total script execution time: $(( runtime / 3600 )) hours $(( (runtime / 60) % 60 )) minutes and $(( runtime % 60 )) seconds."
