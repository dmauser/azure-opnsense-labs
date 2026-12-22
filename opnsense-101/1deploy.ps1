<#
.SYNOPSIS
    OPNsense 101: deploys one OPNsense firewall and one private Ubuntu VM.
.DESCRIPTION
    PowerShell version of 1deploy.sh (same resources, same names). Runs in Windows PowerShell 5.1
    and PowerShell 7 (including Azure Cloud Shell). The VM has no internet access until you
    configure Azure routing and OPNsense in the exercises.
    Parameters are optional: anything you leave out is prompted for.
.EXAMPLE
    ./1deploy.ps1
#>
[CmdletBinding()]
param(
    [string]$Location,
    [string]$Username,
    [securestring]$Password
)

$ErrorActionPreference = 'Stop'

# Parameters
$rg = 'lab-opn101'          # Resource group for the whole lab
$prefix = 'opn101'
$maxWaitMinutes = 45        # Maximum minutes to wait for the OPNsense deployment

# OPNsense NVA deployment parameters
$scenarioOption = 'TwoNics'
$virtualMachineSize = 'Standard_DS1_v2'
$virtualMachineName = "$prefix-opnnva"
$virtualNetworkName = "$prefix-vnet"
$VNETAddress = '192.168.100.0/24'
$WorkloadSubnetCIDR = '192.168.100.0/28'
$UntrustedSubnetCIDR = '192.168.100.64/28'
$TrustedSubnetCIDR = '192.168.100.80/28'
$workloadSubnetName = 'workload'
$existingUntrustedSubnetName = 'untrusted'
$existingTrustedSubnetName = 'trusted'
$nvaNsg = "$prefix-nva-nsg"
$workloadNsg = "$prefix-workload-nsg"

# Test VM parameters
$vmName = "$prefix-vm1"
$vmSize = 'Standard_B1s'
$vmIP = '192.168.100.4'

# Runs az and stops the script if it fails (native commands don't honor $ErrorActionPreference)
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

# Verify Azure CLI is available
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw 'Azure CLI (az) is not installed or not in PATH.'
}

# Capture local public IP: the OPNsense web UI is reachable only from this address.
# curl.exe on Windows (curl is an alias there in Windows PowerShell), curl elsewhere.
$curl = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' } else { 'curl' }
$mypip = (& $curl -4 -s --max-time 10 ifconfig.io | Out-String).Trim()
if ($mypip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
    throw 'Could not determine your public IP. Set $mypip in this script to the address you browse from.'
}

# Prompt for location, username and password
if (-not $Location) { $Location = Read-Host 'Enter the location (default: westus3)' }
if (-not $Location) { $Location = 'westus3' }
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

# Record script start time
$startTime = Get-Date
Write-Host "Script started at $startTime"
Write-Host "Deploying OPNsense 101 to $rg in $Location. Web UI allowed from $mypip only."

# Ensure the resource group exists, create if not
if ((Invoke-AzCli group exists --name $rg) -ne 'true') {
    Write-Host "Resource group $rg does not exist. Creating..."
    Invoke-AzCli group create --name $rg --location $Location -o none
} else {
    Write-Host "Resource group $rg exists."
}

# Create the VNet and its three subnets. All are private subnets (no default outbound access),
# so the only way out to the internet is through OPNsense.
Write-Host "Creating VNet $virtualNetworkName..."
Invoke-AzCli network vnet create --name $virtualNetworkName --resource-group $rg --location $Location `
    --address-prefix $VNETAddress -o none
$subnets = [ordered]@{
    $workloadSubnetName          = $WorkloadSubnetCIDR
    $existingUntrustedSubnetName = $UntrustedSubnetCIDR
    $existingTrustedSubnetName   = $TrustedSubnetCIDR
}
foreach ($name in $subnets.Keys) {
    Invoke-AzCli network vnet subnet create -g $rg --vnet-name $virtualNetworkName --name $name `
        --address-prefixes $subnets[$name] --default-outbound-access false -o none
}

# NSG for the workload subnet (Azure's default rules: VNet traffic in, nothing from the internet)
Write-Host "Creating NSG $workloadNsg for the workload subnet..."
Invoke-AzCli network nsg create --resource-group $rg --name $workloadNsg --location $Location -o none
Invoke-AzCli network vnet subnet update -g $rg -n $workloadSubnetName --vnet-name $virtualNetworkName `
    --network-security-group $workloadNsg -o none

# Create the Ubuntu test VM (no public IP). The NIC is created first, with no NSG and no public IP:
# passing empty values ("") to az works differently in PowerShell 5.1 and 7.
Write-Host "Creating test VM $vmName ($vmIP)..."
Invoke-AzCli network nic create -g $rg -n "${vmName}VMNic" -l $Location --vnet-name $virtualNetworkName `
    --subnet $workloadSubnetName --private-ip-address $vmIP -o none
Invoke-AzCli vm create -n $vmName -g $rg --image Ubuntu2204 `
    --size $vmSize -l $Location --nics "${vmName}VMNic" `
    --admin-username $Username --admin-password $plainPassword --no-wait --only-show-errors -o none

# Deploy OPNsense VM. VNETAddress is an array, so it goes in a small parameters file:
# JSON quoting on the command line differs between PowerShell versions.
Write-Host "Deploying OPNsense NVA $virtualMachineName..."
$vnetParamFile = Join-Path ([IO.Path]::GetTempPath()) "$prefix-vnetaddress.json"
@{ '$schema' = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
   contentVersion = '1.0.0.0'
   parameters = @{ VNETAddress = @{ value = @($VNETAddress) } } } |
    ConvertTo-Json -Depth 5 | Set-Content -Path $vnetParamFile -Encoding ascii
try {
    Invoke-AzCli deployment group create --name "$prefix-nva-$(Get-Random -Maximum 32767)" --resource-group $rg `
        --template-uri 'https://raw.githubusercontent.com/dmauser/opnazure/master/ARM/main.json' `
        --parameters "@$vnetParamFile" `
        --parameters scenarioOption=$scenarioOption virtualMachineName=$virtualMachineName `
        virtualMachineSize=$virtualMachineSize existingvirtualNetwork=existing `
        virtualNetworkName=$virtualNetworkName `
        UntrustedSubnetCIDR=$UntrustedSubnetCIDR TrustedSubnetCIDR=$TrustedSubnetCIDR `
        existingUntrustedSubnetName=$existingUntrustedSubnetName existingTrustedSubnetName=$existingTrustedSubnetName `
        Location=$Location OpnSensePassword=$plainPassword --no-wait -o none
} finally {
    Remove-Item -Path $vnetParamFile -ErrorAction SilentlyContinue
}

# Wait for the trusted NIC to exist
Write-Host 'Waiting for the OPNsense trusted NIC to exist...'
Invoke-AzCli network nic wait --name "$virtualMachineName-Trusted-NIC" --resource-group $rg --created --timeout 1800

# Create the NVA NSG: web UI only from your IP, forwarded workload traffic, private traffic
Write-Host "Creating NSG $nvaNsg for the OPNsense subnets..."
Invoke-AzCli network nsg create --resource-group $rg --name $nvaNsg --location $Location -o none

Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-https `
    --direction Inbound --priority 300 `
    --source-address-prefixes $mypip --source-port-ranges '*' `
    --destination-address-prefixes '*' --destination-port-ranges 443 `
    --access Allow --protocol Tcp `
    --description 'Allow inbound HTTPS (OPNsense web UI) from the deployer IP only' -o none

# OPNsense forwards traffic, so this NSG sees packets that aren't for OPNsense itself:
# the workload subnet's traffic to the internet arrives on the LAN NIC, and forwarded traffic
# from the internet leaves the LAN NIC toward the workload subnet. Allow both.
Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-from-workload-in `
    --direction Inbound --priority 305 `
    --source-address-prefixes $WorkloadSubnetCIDR --source-port-ranges '*' `
    --destination-address-prefixes '*' --destination-port-ranges '*' `
    --access Allow --protocol '*' `
    --description 'Workload subnet traffic that OPNsense forwards (to any destination)' -o none

Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-to-workload-out `
    --direction Outbound --priority 305 `
    --source-address-prefixes '*' --source-port-ranges '*' `
    --destination-address-prefixes $WorkloadSubnetCIDR --destination-port-ranges '*' `
    --access Allow --protocol '*' `
    --description 'Traffic that OPNsense forwards to the workload subnet (from any source)' -o none

Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-rfc1918-in `
    --direction Inbound --priority 310 `
    --source-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --source-port-ranges '*' `
    --destination-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --destination-port-ranges '*' `
    --access Allow --protocol '*' `
    --description allow-rfc1918-in -o none

Invoke-AzCli network nsg rule create -g $rg --nsg-name $nvaNsg -n allow-rfc1918-out `
    --direction Outbound --priority 320 `
    --source-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --source-port-ranges '*' `
    --destination-address-prefixes 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 --destination-port-ranges '*' `
    --access Allow --protocol '*' `
    --description allow-rfc1918-out -o none

# Create the route table you associate with the workload subnet in Step 2.
# It is NOT associated yet: that's your first task.
$fs1nvaip = Invoke-AzCli network nic show --name "$virtualMachineName-Trusted-NIC" --resource-group $rg `
    --query 'ipConfigurations[0].privateIPAddress' -o tsv
Write-Host "Creating route table $prefix-workload-rt (default route to OPNsense LAN $fs1nvaip, not associated)..."
Invoke-AzCli network route-table create -g $rg --name "$prefix-workload-rt" -l $Location -o none
Invoke-AzCli network route-table route create -g $rg --route-table-name "$prefix-workload-rt" --name default-to-opnsense `
    --address-prefix 0.0.0.0/0 --next-hop-type VirtualAppliance --next-hop-ip-address $fs1nvaip -o none

# Move NSG enforcement from the OPNsense NICs to the subnets
Invoke-AzCli network nic update -g $rg -n "$virtualMachineName-Trusted-NIC" --network-security-group null -o none
Invoke-AzCli network nic update -g $rg -n "$virtualMachineName-Untrusted-NIC" --network-security-group null -o none
Invoke-AzCli network vnet subnet update --name $existingTrustedSubnetName --resource-group $rg `
    --vnet-name $virtualNetworkName --network-security-group $nvaNsg -o none
Invoke-AzCli network vnet subnet update --name $existingUntrustedSubnetName --resource-group $rg `
    --vnet-name $virtualNetworkName --network-security-group $nvaNsg -o none

# The test VM can't download anything yet, so it gets no extensions.
# Ubuntu already has ping, tracepath and curl for the checkpoints.
Write-Host "Waiting for $vmName to finish provisioning..."
Invoke-AzCli vm wait -g $rg -n $vmName --created --timeout 900 -o none

# Monitor the OPNsense deployment (with timeout)
Write-Host 'Monitoring OPNsense deployment status...'
$deadline = (Get-Date).AddMinutes($maxWaitMinutes)
while ($true) {
    $status = Invoke-AzQuiet deployment group show --name "$virtualMachineName-$scenarioOption" --resource-group $rg `
        --query properties.provisioningState -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $status) { $status = 'NotFound' }
    Write-Host "  Deployment status: $status"
    if ($status -eq 'Succeeded') { Write-Host 'Deployment succeeded.'; break }
    if ($status -in 'Failed', 'Canceled') { throw "Deployment ended with status '$status'." }
    if ((Get-Date) -gt $deadline) { throw "Deployment did not complete within $maxWaitMinutes minutes." }
    Start-Sleep -Seconds 15
}

# Enable boot diagnostics (serial console) on the test VM. The OPNsense template already enables it.
Write-Host "Enabling boot diagnostics on $vmName..."
Invoke-AzQuiet vm boot-diagnostics enable -g $rg -n $vmName -o none
if ($LASTEXITCODE -ne 0) { Write-Warning "Could not enable boot diagnostics on $vmName." }

$opnpip = Invoke-AzCli network public-ip show -g $rg -n "$virtualMachineName-PublicIP" --query ipAddress -o tsv
Write-Host ''
Write-Host "OPNsense web UI: https://$opnpip (user root, the password you entered)"
Write-Host "Test VM:         $vmName ($vmIP), no public IP"

# Print total elapsed time
$runtime = (Get-Date) - $startTime
Write-Host ''
Write-Host "Script finished at $(Get-Date)"
Write-Host ("Total script execution time: {0} hours {1} minutes and {2} seconds." -f $runtime.Hours, $runtime.Minutes, $runtime.Seconds)
