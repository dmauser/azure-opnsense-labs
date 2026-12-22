<#
.SYNOPSIS
    Active/Active VPN lab, Step 2: deploys the OPNsense branch (VNet, OPNsense, test VM, NSG, UDR).
.DESCRIPTION
    PowerShell version of 2branch-deploy.sh (same resources, same names). Runs in Windows PowerShell 5.1
    and PowerShell 7. It waits for the resource group from Step 1, so you can start it in a second shell
    while the VPN gateway deploys.
    Parameters are optional: anything you leave out is prompted for.
.EXAMPLE
    ./2branch-deploy.ps1
#>
[CmdletBinding()]
param(
    [string]$Username,
    [securestring]$Password
)

$ErrorActionPreference = 'Stop'

# Parameters
$rg = 'lab-vng-opn'
$branchname = 'branch1'
$maxWaitMinutes = 60          # Maximum minutes to wait for the resource group and the hub NSG

# OPNsense NVA deployment parameters
$scenarioOption = 'TwoNics'
$virtualMachineSize = 'Standard_B2s'    # Burstable 2 vCPU / 4 GB: handles IPsec + BGP
$branchVmSize = 'Standard_B1ms'         # Burstable 1 vCPU / 2 GB: enough for the test VM
$virtualMachineName = "$branchname-opnnva"
$virtualNetworkName = "$branchname-vnet"
$VNETAddress = '192.168.100.0/24'
$VmSubnetCIDR = '192.168.100.0/28'
$UntrustedSubnetCIDR = '192.168.100.64/28'
$TrustedSubnetCIDR = '192.168.100.80/28'
$existingUntrustedSubnetName = 'untrusted'
$existingTrustedSubnetName = 'trusted'
$nvaNsg = "$branchname-nva-nsg"
$vmName = "$branchname-vm1"
$vmIP = '192.168.100.4'

function Invoke-AzCli {
    $output = & az @args
    if ($LASTEXITCODE -ne 0) { throw "az $($args[0..2] -join ' ') failed (exit code $LASTEXITCODE)." }
    $output
}

# Probe az without failing: Windows PowerShell 5.1 turns native stderr into a
# terminating error under $ErrorActionPreference = 'Stop', even with 2>$null.
function Invoke-AzQuiet {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & az @args 2>$null } finally { $ErrorActionPreference = $prev }
}

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw 'Azure CLI (az) is not installed or not in PATH.'
}

# Capture local public IP: the OPNsense web UI is reachable only from this address
$curl = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' } else { 'curl' }
$mypip = (& $curl -4 -s --max-time 10 ifconfig.io | Out-String).Trim()
if ($mypip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
    throw 'Could not determine your public IP. Set $mypip in this script to the address you browse from.'
}

if (-not $Username) { $Username = Read-Host 'Enter your username (default: azureuser)' }
if (-not $Username) { $Username = 'azureuser' }

function ConvertTo-PlainText([securestring]$Secure) {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

if ($Password) {
    $plainPassword = ConvertTo-PlainText $Password
    if ($plainPassword.Length -lt 12) { throw 'Use at least 12 characters (Azure VM password rules).' }
} else {
    while ($true) {
        $plainPassword = ConvertTo-PlainText (Read-Host 'Enter your password (VM admin and OPNsense root)' -AsSecureString)
        $confirm = ConvertTo-PlainText (Read-Host 'Confirm your password' -AsSecureString)
        if ($plainPassword -ne $confirm) { Write-Host 'Passwords do not match. Please try again.' }
        elseif ($plainPassword.Length -lt 12) { Write-Host 'Use at least 12 characters (Azure VM password rules).' }
        else { break }
    }
}
if ($plainPassword.Contains('"')) {
    throw 'Avoid double quotes (") in the password: Windows PowerShell 5.1 strips them when it calls az.'
}

$startTime = Get-Date
Write-Host "Script started at $startTime"

# Wait for the resource group from Step 1, then for the hub template's default NSG (vm-subnet uses it)
Write-Host "Waiting for resource group '$rg' to exist..."
$deadline = (Get-Date).AddMinutes($maxWaitMinutes)
while ((Invoke-AzCli group exists --name $rg) -ne 'true') {
    if ((Get-Date) -gt $deadline) { throw "Resource group '$rg' did not appear within $maxWaitMinutes minutes." }
    Write-Host "  Resource group '$rg' not found yet. Retrying in 15 seconds..."
    Start-Sleep -Seconds 15
}
$location = Invoke-AzCli group show -n $rg --query location -o tsv
Write-Host "Waiting for NSG '$location-default-nsg' from the hub deployment..."
while ($true) {
    Invoke-AzQuiet network nsg show -g $rg -n "$location-default-nsg" --query name -o tsv | Out-Null
    if ($LASTEXITCODE -eq 0) { break }
    if ((Get-Date) -gt $deadline) { throw "NSG '$location-default-nsg' did not appear within $maxWaitMinutes minutes." }
    Start-Sleep -Seconds 15
}

Write-Host ''
Write-Host '=== Deployment Summary ==='
Write-Host "  Resource group : $rg"
Write-Host "  Location       : $location"
Write-Host "  Branch name    : $branchname"
Write-Host "  NVA VM size    : $virtualMachineSize"
Write-Host "  Branch VM size : $branchVmSize"
Write-Host "  Admin user     : $Username"
Write-Host "  My public IP   : $mypip"
Write-Host '=========================='
Write-Host ''

Write-Host 'Creating VNet and subnets...'
Invoke-AzCli network vnet create --name $virtualNetworkName --resource-group $rg --location $location `
    --address-prefix $VNETAddress --subnet-name vm-subnet --subnet-prefix $VmSubnetCIDR -o none
Invoke-AzCli network vnet subnet update -g $rg -n vm-subnet --vnet-name $virtualNetworkName `
    --network-security-group "$location-default-nsg" -o none

# Test VM with no public IP. The NIC is created first (no NSG, no public IP):
# empty "" arguments differ between PowerShell 5.1 and 7.
Write-Host "Creating test VM $vmName ($vmIP)..."
Invoke-AzCli network nic create -g $rg -n "${vmName}VMNic" -l $location --vnet-name $virtualNetworkName `
    --subnet vm-subnet --private-ip-address $vmIP -o none
Invoke-AzCli vm create -n $vmName -g $rg --image Ubuntu2204 --size $branchVmSize -l $location --nics "${vmName}VMNic" `
    --admin-username $Username --admin-password $plainPassword --no-wait --only-show-errors -o none

Invoke-AzCli network vnet subnet create -g $rg --vnet-name $virtualNetworkName --name $existingUntrustedSubnetName `
    --address-prefixes $UntrustedSubnetCIDR -o none
Invoke-AzCli network vnet subnet create -g $rg --vnet-name $virtualNetworkName --name $existingTrustedSubnetName `
    --address-prefixes $TrustedSubnetCIDR -o none

# Deploy OPNsense. VNETAddress is an array, so it goes in a parameters file.
Write-Host "Deploying OPNsense NVA on $branchname..."
$vnetParamFile = Join-Path ([IO.Path]::GetTempPath()) "$branchname-vnetaddress.json"
@{ '$schema' = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
   contentVersion = '1.0.0.0'
   parameters = @{ VNETAddress = @{ value = @($VNETAddress) } } } |
    ConvertTo-Json -Depth 5 | Set-Content -Path $vnetParamFile -Encoding ascii
try {
    Invoke-AzCli deployment group create --name "$branchname-nva-$(Get-Random -Maximum 32767)" --resource-group $rg `
        --template-uri 'https://raw.githubusercontent.com/dmauser/opnazure/master/ARM/main.json' `
        --parameters "@$vnetParamFile" `
        --parameters scenarioOption=$scenarioOption virtualMachineName=$virtualMachineName `
        virtualMachineSize=$virtualMachineSize existingvirtualNetwork=existing virtualNetworkName=$virtualNetworkName `
        UntrustedSubnetCIDR=$UntrustedSubnetCIDR TrustedSubnetCIDR=$TrustedSubnetCIDR `
        existingUntrustedSubnetName=$existingUntrustedSubnetName existingTrustedSubnetName=$existingTrustedSubnetName `
        Location=$location OpnSensePassword=$plainPassword --no-wait -o none
} finally {
    Remove-Item -Path $vnetParamFile -ErrorAction SilentlyContinue
}

Write-Host 'Waiting for OPNsense trusted NIC to be created...'
Invoke-AzCli network nic wait --name "$virtualMachineName-Trusted-NIC" --resource-group $rg --created --timeout 1800

# NSG for the OPNsense subnets: web UI only from your IP, private traffic, IKE/IPsec
Write-Host 'Creating NSG and rules...'
Invoke-AzCli network nsg create --resource-group $rg --name $nvaNsg --location $location -o none
Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-https --direction Inbound --priority 300 `
    --source-address-prefixes $mypip --source-port-ranges '*' --destination-address-prefixes '*' --destination-port-ranges 443 `
    --access Allow --protocol Tcp --description 'Allow inbound HTTPS from the deployer IP only' -o none
Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-rfc1918-in --direction Inbound --priority 310 `
    --source-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --source-port-ranges '*' `
    --destination-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --destination-port-ranges '*' `
    --access Allow --protocol '*' --description allow-rfc1918-in -o none
Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-rfc1918-out --direction Outbound --priority 320 `
    --source-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --source-port-ranges '*' `
    --destination-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --destination-port-ranges '*' `
    --access Allow --protocol '*' --description allow-rfc1918-out -o none
Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-udp500 --direction Inbound --priority 330 `
    --destination-port-ranges 500 --access Allow --protocol Udp -o none
Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-udp4500 --direction Inbound --priority 340 `
    --destination-port-ranges 4500 --access Allow --protocol Udp -o none

# UDR: default route from vm-subnet to the OPNsense LAN NIC
Write-Host 'Creating UDR for vm-subnet...'
$fs1nvaip = Invoke-AzCli network nic show --name "$virtualMachineName-Trusted-NIC" --resource-group $rg `
    --query 'ipConfigurations[0].privateIPAddress' -o tsv
if (-not $fs1nvaip) { throw 'Could not retrieve trusted NIC IP address for UDR next-hop.' }
Invoke-AzCli network route-table create -g $rg --name "$branchname-UDR" -l $location -o none
Invoke-AzCli network route-table route create -g $rg --route-table-name "$branchname-UDR" --name default-via-nva `
    --address-prefix 0.0.0.0/0 --next-hop-type VirtualAppliance --next-hop-ip-address $fs1nvaip -o none
Invoke-AzCli network vnet subnet update -g $rg -n vm-subnet --vnet-name $virtualNetworkName --route-table "$branchname-UDR" -o none

# Move NSG enforcement from the OPNsense NICs to the subnets
Write-Host 'Reassigning NSGs from NICs to subnets...'
Invoke-AzCli network nic update -g $rg -n "$virtualMachineName-Trusted-NIC" --network-security-group null -o none
Invoke-AzCli network nic update -g $rg -n "$virtualMachineName-Untrusted-NIC" --network-security-group null -o none
Invoke-AzCli network vnet subnet update --name $existingTrustedSubnetName --resource-group $rg `
    --vnet-name $virtualNetworkName --network-security-group $nvaNsg -o none
Invoke-AzCli network vnet subnet update --name $existingUntrustedSubnetName --resource-group $rg `
    --vnet-name $virtualNetworkName --network-security-group $nvaNsg -o none

# The test VM reaches nothing until the tunnels are up, so it gets no extensions.
Write-Host "Waiting for $vmName to finish provisioning..."
Invoke-AzCli vm wait -g $rg -n $vmName --created --timeout 900 -o none

# The script deployed OPNsense with --no-wait: wait until it has finished installing
Write-Host 'Waiting for the OPNsense deployment to finish (about 10 minutes)...'
$opnDeadline = (Get-Date).AddMinutes(30)
while ($true) {
    $status = Invoke-AzQuiet deployment group show --name "$virtualMachineName-$scenarioOption" --resource-group $rg `
        --query properties.provisioningState -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $status) { $status = 'NotFound' }
    Write-Host "  OPNsense deployment status: $status"
    if ($status -eq 'Succeeded') { break }
    if ($status -in 'Failed', 'Canceled') { throw "OPNsense deployment ended with status '$status'." }
    if ((Get-Date) -gt $opnDeadline) { throw 'OPNsense deployment did not finish within 30 minutes.' }
    Start-Sleep -Seconds 30
}
Write-Host "Enabling boot diagnostics on $vmName..."
Invoke-AzQuiet vm boot-diagnostics enable -g $rg -n $vmName -o none
if ($LASTEXITCODE -ne 0) { Write-Warning "Could not enable boot diagnostics on $vmName." }

$opnpip = Invoke-AzCli network public-ip show -g $rg -n "$virtualMachineName-PublicIP" --query ipAddress -o tsv
Write-Host ''
Write-Host "OPNsense web UI: https://$opnpip (user root, the password you entered)"
Write-Host 'Deployment has finished.'

$runtime = (Get-Date) - $startTime
Write-Host ''
Write-Host "Script finished at $(Get-Date)"
Write-Host ("Total execution time: {0} hours {1} minutes and {2} seconds." -f $runtime.Hours, $runtime.Minutes, $runtime.Seconds)
