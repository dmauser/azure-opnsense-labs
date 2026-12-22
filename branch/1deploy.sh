#!/usr/bin/env bash
set -euo pipefail

# OPNsense pair behind an internal load balancer: deploys the whole lab end to end.
# deploy.azcli has the same commands, to run section by section.

# Parameters
rg="lab-opn-branch"
branchname="branch1"
vmsize="Standard_DS1_v2"
max_wait_minutes=45       # Maximum minutes to wait for the OPNsense deployments

# OPNsense NVA deployment parameters
scenarioOption="TwoNics"
virtualMachineSize="Standard_DS1_v2"
virtualNetworkName="$branchname-vnet"
VNETAddress="192.168.100.0/24"
vmsubnetprefix="192.168.100.0/28"
UntrustedSubnetCIDR="192.168.100.16/28"
TrustedSubnetCIDR="192.168.100.32/28"
existingUntrustedSubnetName="untrusted"
existingTrustedSubnetName="trusted"
nva1="$branchname-nvalb1"
nva2="$branchname-nvalb2"
lbname="$branchname-nvalb"
lbfrontendip="192.168.100.40"   # Static, so the UDR and the README can name it
vmname="branch-vm1"
vmip="192.168.100.4"

# Verify Azure CLI is available
if ! command -v az &>/dev/null; then
    echo "Error: Azure CLI (az) is not installed or not in PATH." >&2
    exit 1
fi

# Capture local public IP: the OPNsense web UIs are reachable only from this address
mypip=$(curl -4 -s --max-time 10 ifconfig.io) || true
if ! [[ "$mypip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    echo "Error: Could not determine your public IP. Set mypip in this script to the address you browse from." >&2
    exit 1
fi

# Prompt for location, username and password
read -r -p "Enter the location (default: westus3): " location
location=${location:-westus3}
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

start_time=$(date +%s)
echo "Script started at $(date)"
echo "Deploying the OPNsense ILB lab to $rg in $location. Web UIs allowed from $mypip only."

# Resource group, VNet and subnets
az group create --name "$rg" --location "$location" -o none
echo "Creating VNet $virtualNetworkName..."
az network vnet create -g "$rg" --name "$virtualNetworkName" --location "$location" --address-prefixes "$VNETAddress" \
    --subnet-name main --subnet-prefix "$vmsubnetprefix" -o none
az network vnet subnet create -g "$rg" --vnet-name "$virtualNetworkName" --name "$existingUntrustedSubnetName" \
    --address-prefixes "$UntrustedSubnetCIDR" -o none
az network vnet subnet create -g "$rg" --vnet-name "$virtualNetworkName" --name "$existingTrustedSubnetName" \
    --address-prefixes "$TrustedSubnetCIDR" -o none

# Deploy the two OPNsense NVAs. NVA1 accepts the FreeBSD image terms (a subscription-level
# deployment); NVA2 starts once that's done and skips the step.
deploy_nva() { # $1 = VM name, $2 = AcceptFreeBSDTerms
    echo "Deploying OPNsense $1..."
    az deployment group create --name "$1" --resource-group "$rg" \
        --template-uri "https://raw.githubusercontent.com/dmauser/opnazure/master/ARM/main.json" \
        --parameters scenarioOption="$scenarioOption" virtualMachineName="$1" virtualMachineSize="$virtualMachineSize" \
        existingvirtualNetwork=existing VNETAddress="[\"$VNETAddress\"]" virtualNetworkName="$virtualNetworkName" \
        UntrustedSubnetCIDR="$UntrustedSubnetCIDR" TrustedSubnetCIDR="$TrustedSubnetCIDR" \
        existingUntrustedSubnetName="$existingUntrustedSubnetName" existingTrustedSubnetName="$existingTrustedSubnetName" \
        Location="$location" OpnSensePassword="$password" AcceptFreeBSDTerms="$2" \
        --no-wait -o none
}
deploy_nva "$nva1" true
echo "Waiting for $nva1 to accept the FreeBSD image terms..."
terms=""
for _ in $(seq 1 30); do
    terms=$(az deployment operation group list -g "$rg" -n "$nva1" \
        --query "[?contains(properties.targetResource.resourceName || '', 'freebsd-terms-accept')].properties.provisioningState | [0]" -o tsv 2>/dev/null || true)
    [[ "$terms" == "Succeeded" ]] && break
    sleep 10
done
echo "  terms: ${terms:-not seen yet}"
deploy_nva "$nva2" false

# Create the test VM while the firewalls deploy (no public IP: you reach it with Run Command)
echo "Creating test VM $vmname ($vmip)..."
az vm create -n "$vmname" -g "$rg" --image Ubuntu2204 --size "$vmsize" -l "$location" \
    --subnet main --vnet-name "$virtualNetworkName" --private-ip-address "$vmip" \
    --admin-username "$username" --admin-password "$password" \
    --nsg "" --public-ip-address "" --no-wait --only-show-errors -o none

# Wait for both OPNsense deployments: the next sections change their NICs
echo "Waiting for the OPNsense deployments (10-15 minutes)..."
deadline=$(( $(date +%s) + max_wait_minutes * 60 ))
for nva in "$nva1" "$nva2"; do
    while true; do
        status=$(az deployment group show --name "$nva-$scenarioOption" -g "$rg" --query properties.provisioningState -o tsv 2>/dev/null || echo NotFound)
        echo "  $nva: $status"
        [[ "$status" == "Succeeded" ]] && break
        if [[ "$status" == "Failed" || "$status" == "Canceled" ]]; then
            echo "Error: $nva deployment ended with status '$status'." >&2
            exit 1
        fi
        if (( $(date +%s) > deadline )); then
            echo "Error: $nva did not finish within $max_wait_minutes minutes." >&2
            exit 1
        fi
        sleep 20
    done
done

# NSG: web UI only from your IP, plus traffic from the VNet (what the firewalls forward)
nsg="$location-default-nsg"
echo "Creating NSG $nsg..."
az network nsg create -g "$rg" --name "$nsg" --location "$location" -o none
az network nsg rule create -g "$rg" --nsg-name "$nsg" -n default-allow-https --direction Inbound --priority 310 \
    --source-address-prefixes "$mypip" --source-port-ranges '*' --destination-address-prefixes '*' --destination-port-ranges 443 \
    --access Allow --protocol Tcp --description "Allow inbound HTTPS from the deployer IP only" -o none
az network nsg rule create -g "$rg" --nsg-name "$nsg" -n default-allow-vnetoutany --direction Inbound --priority 320 \
    --source-address-prefixes VirtualNetwork --source-port-ranges '*' --destination-address-prefixes '*' --destination-port-ranges '*' \
    --access Allow --protocol '*' --description "Allow inbound VNet to any for NVA routing out" -o none

# Enforce the NSG on the subnets instead of the OPNsense NICs
for subnet in main "$existingTrustedSubnetName" "$existingUntrustedSubnetName"; do
    az network vnet subnet update --name "$subnet" -g "$rg" --vnet-name "$virtualNetworkName" --network-security-group "$nsg" -o none
done
for nva in "$nva1" "$nva2"; do
    az network nic update -g "$rg" -n "$nva-Trusted-NIC" --network-security-group null -o none
    az network nic update -g "$rg" -n "$nva-Untrusted-NIC" --network-security-group null -o none
done

# Internal load balancer in front of both NVAs: HA ports rule and a TCP 443 probe
echo "Creating the internal load balancer $lbname ($lbfrontendip)..."
az network lb create -g "$rg" --name "$lbname" --sku Standard --frontend-ip-name frontendip1 \
    --backend-pool-name nvabackend --vnet-name "$virtualNetworkName" --subnet "$existingTrustedSubnetName" \
    --private-ip-address "$lbfrontendip" -o none
az network lb probe create -g "$rg" --lb-name "$lbname" --name httpsprobe --protocol tcp --port 443 -o none
az network lb rule create -g "$rg" --lb-name "$lbname" --name haportrule --protocol all \
    --frontend-ip-name frontendip1 --backend-pool-name nvabackend --probe-name httpsprobe \
    --frontend-port 0 --backend-port 0 -o none
for nva in "$nva1" "$nva2"; do
    az network nic ip-config address-pool add --address-pool nvabackend --ip-config-name ipconfig1 \
        --nic-name "$nva-Trusted-NIC" -g "$rg" --lb-name "$lbname" -o none
done

# UDR: send the main subnet's traffic to the load balancer frontend
echo "Routing main through the load balancer..."
az network route-table create --name "rt-$branchname-to-nva" -g "$rg" --location "$location" \
    --disable-bgp-route-propagation true -o none
az network route-table route create -g "$rg" --name default --route-table-name "rt-$branchname-to-nva" \
    --address-prefix 0.0.0.0/0 --next-hop-type VirtualAppliance --next-hop-ip-address "$lbfrontendip" -o none
az network vnet subnet update --vnet-name "$virtualNetworkName" -g "$rg" --name main \
    --route-table "rt-$branchname-to-nva" -o none

# Boot diagnostics (serial console) and a 04:00 UTC auto-shutdown on every VM
echo "Waiting for $vmname..."
az vm wait -g "$rg" -n "$vmname" --created --timeout 900 -o none
az vm boot-diagnostics enable -g "$rg" -n "$vmname" -o none || echo "Warning: could not enable boot diagnostics." >&2
for vm in "$nva1" "$nva2" "$vmname"; do
    az vm auto-shutdown -g "$rg" --name "$vm" --time 0400 -o none
done

echo ""
for nva in "$nva1" "$nva2"; do
    echo "$nva web UI: https://$(az network public-ip show -g "$rg" -n "$nva-PublicIP" --query ipAddress -o tsv) (user root)"
done

runtime=$(( $(date +%s) - start_time ))
echo ""
echo "Script finished at $(date)"
echo "Total script execution time: $(( runtime / 3600 )) hours $(( (runtime / 60) % 60 )) minutes and $(( runtime % 60 )) seconds."
