<#
.SYNOPSIS
    OPNsense pair behind an internal load balancer: deploys the whole lab end to end.
.DESCRIPTION
    PowerShell version of 1deploy.sh (same resources, same names). Runs in Windows PowerShell 5.1
    and PowerShell 7 (including Azure Cloud Shell). deploy.azcli has the same commands for Bash,
    to run section by section.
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
$rg = 'lab-opn-branch'
$branchname = 'branch1'
$vmsize = 'Standard_DS1_v2'
$maxWaitMinutes = 45        # Maximum minutes to wait for the OPNsense deployments

# OPNsense NVA deployment parameters
$scenarioOption = 'TwoNics'
$virtualMachineSize = 'Standard_DS1_v2'
$virtualNetworkName = "$branchname-vnet"
$VNETAddress = '192.168.100.0/24'
$vmsubnetprefix = '192.168.100.0/28'
$UntrustedSubnetCIDR = '192.168.100.16/28'
$TrustedSubnetCIDR = '192.168.100.32/28'
$existingUntrustedSubnetName = 'untrusted'
$existingTrustedSubnetName = 'trusted'
$nva1 = "$branchname-nvalb1"
$nva2 = "$branchname-nvalb2"
$lbname = "$branchname-nvalb"
$lbfrontendip = '192.168.100.40'   # Static, so the UDR and the README can name it
$vmname = 'branch-vm1'
$vmip = '192.168.100.4'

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

# Capture local public IP: the OPNsense web UIs are reachable only from this address
$curl = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' } else { 'curl' }
$mypip = (& $curl -4 -s --max-time 10 ifconfig.io | Out-String).Trim()
if ($mypip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
    throw 'Could not determine your public IP. Set $mypip in this script to the address you browse from.'
}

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

$startTime = Get-Date
Write-Host "Script started at $startTime"
Write-Host "Deploying the OPNsense ILB lab to $rg in $Location. Web UIs allowed from $mypip only."

# Resource group, VNet and subnets
Invoke-AzCli group create --name $rg --location $Location -o none
Write-Host "Creating VNet $virtualNetworkName..."
Invoke-AzCli network vnet create -g $rg --name $virtualNetworkName --location $Location --address-prefixes $VNETAddress `
    --subnet-name main --subnet-prefix $vmsubnetprefix -o none
Invoke-AzCli network vnet subnet create -g $rg --vnet-name $virtualNetworkName --name $existingUntrustedSubnetName `
    --address-prefixes $UntrustedSubnetCIDR -o none
Invoke-AzCli network vnet subnet create -g $rg --vnet-name $virtualNetworkName --name $existingTrustedSubnetName `
    --address-prefixes $TrustedSubnetCIDR -o none

# Deploy the two OPNsense NVAs. VNETAddress is an array, so it goes in a parameters file
# (JSON quoting on the command line differs between PowerShell versions).
$vnetParamFile = Join-Path ([IO.Path]::GetTempPath()) "$branchname-vnetaddress.json"
@{ '$schema' = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
   contentVersion = '1.0.0.0'
   parameters = @{ VNETAddress = @{ value = @($VNETAddress) } } } |
    ConvertTo-Json -Depth 5 | Set-Content -Path $vnetParamFile -Encoding ascii

function Start-NvaDeployment([string]$Name, [string]$AcceptTerms) {
    Write-Host "Deploying OPNsense $Name..."
    Invoke-AzCli deployment group create --name $Name --resource-group $rg `
        --template-uri 'https://raw.githubusercontent.com/dmauser/opnazure/master/ARM/main.json' `
        --parameters "@$vnetParamFile" `
        --parameters scenarioOption=$scenarioOption virtualMachineName=$Name virtualMachineSize=$virtualMachineSize `
        existingvirtualNetwork=existing virtualNetworkName=$virtualNetworkName `
        UntrustedSubnetCIDR=$UntrustedSubnetCIDR TrustedSubnetCIDR=$TrustedSubnetCIDR `
        existingUntrustedSubnetName=$existingUntrustedSubnetName existingTrustedSubnetName=$existingTrustedSubnetName `
        Location=$Location OpnSensePassword=$plainPassword AcceptFreeBSDTerms=$AcceptTerms --no-wait -o none
}

try {
    # NVA1 accepts the FreeBSD image terms (a subscription-level deployment);
    # NVA2 starts once that's done and skips the step.
    Start-NvaDeployment $nva1 'true'
    Write-Host "Waiting for $nva1 to accept the FreeBSD image terms..."
    $terms = $null
    for ($i = 0; $i -lt 30; $i++) {
        $terms = Invoke-AzQuiet deployment operation group list -g $rg -n $nva1 `
            --query "[?contains(properties.targetResource.resourceName || '', 'freebsd-terms-accept')].properties.provisioningState | [0]" -o tsv
        if ($terms -eq 'Succeeded') { break }
        Start-Sleep -Seconds 10
    }
    Write-Host "  terms: $(if ($terms) { $terms } else { 'not seen yet' })"
    Start-NvaDeployment $nva2 'false'
} finally {
    Remove-Item -Path $vnetParamFile -ErrorAction SilentlyContinue
}

# Create the test VM while the firewalls deploy (no public IP: you reach it with Run Command).
# The NIC is created first, with no NSG and no public IP: empty "" arguments differ between PowerShell 5.1 and 7.
Write-Host "Creating test VM $vmname ($vmip)..."
Invoke-AzCli network nic create -g $rg -n "${vmname}VMNic" -l $Location --vnet-name $virtualNetworkName `
    --subnet main --private-ip-address $vmip -o none
Invoke-AzCli vm create -n $vmname -g $rg --image Ubuntu2204 --size $vmsize -l $Location --nics "${vmname}VMNic" `
    --admin-username $Username --admin-password $plainPassword --no-wait --only-show-errors -o none

# Wait for both OPNsense deployments: the next sections change their NICs
Write-Host 'Waiting for the OPNsense deployments (10-15 minutes)...'
$deadline = (Get-Date).AddMinutes($maxWaitMinutes)
foreach ($nva in $nva1, $nva2) {
    while ($true) {
        $status = Invoke-AzQuiet deployment group show --name "$nva-$scenarioOption" -g $rg --query properties.provisioningState -o tsv
        if ($LASTEXITCODE -ne 0 -or -not $status) { $status = 'NotFound' }
        Write-Host "  ${nva}: $status"
        if ($status -eq 'Succeeded') { break }
        if ($status -in 'Failed', 'Canceled') { throw "$nva deployment ended with status '$status'." }
        if ((Get-Date) -gt $deadline) { throw "$nva did not finish within $maxWaitMinutes minutes." }
        Start-Sleep -Seconds 20
    }
}

# NSG: web UI only from your IP, plus traffic from the VNet (what the firewalls forward)
$nsg = "$Location-default-nsg"
Write-Host "Creating NSG $nsg..."
Invoke-AzCli network nsg create -g $rg --name $nsg --location $Location -o none
Invoke-AzCli network nsg rule create -g $rg --nsg-name $nsg -n default-allow-https --direction Inbound --priority 310 `
    --source-address-prefixes $mypip --source-port-ranges '*' --destination-address-prefixes '*' --destination-port-ranges 443 `
    --access Allow --protocol Tcp --description 'Allow inbound HTTPS from the deployer IP only' -o none
Invoke-AzCli network nsg rule create -g $rg --nsg-name $nsg -n default-allow-vnetoutany --direction Inbound --priority 320 `
    --source-address-prefixes VirtualNetwork --source-port-ranges '*' --destination-address-prefixes '*' --destination-port-ranges '*' `
    --access Allow --protocol '*' --description 'Allow inbound VNet to any for NVA routing out' -o none

# Enforce the NSG on the subnets instead of the OPNsense NICs
foreach ($subnet in 'main', $existingTrustedSubnetName, $existingUntrustedSubnetName) {
    Invoke-AzCli network vnet subnet update --name $subnet -g $rg --vnet-name $virtualNetworkName --network-security-group $nsg -o none
}
foreach ($nva in $nva1, $nva2) {
    Invoke-AzCli network nic update -g $rg -n "$nva-Trusted-NIC" --network-security-group null -o none
    Invoke-AzCli network nic update -g $rg -n "$nva-Untrusted-NIC" --network-security-group null -o none
}

# Internal load balancer in front of both NVAs: HA ports rule and a TCP 443 probe
Write-Host "Creating the internal load balancer $lbname ($lbfrontendip)..."
Invoke-AzCli network lb create -g $rg --name $lbname --sku Standard --frontend-ip-name frontendip1 `
    --backend-pool-name nvabackend --vnet-name $virtualNetworkName --subnet $existingTrustedSubnetName `
    --private-ip-address $lbfrontendip -o none
Invoke-AzCli network lb probe create -g $rg --lb-name $lbname --name httpsprobe --protocol tcp --port 443 -o none
Invoke-AzCli network lb rule create -g $rg --lb-name $lbname --name haportrule --protocol all `
    --frontend-ip-name frontendip1 --backend-pool-name nvabackend --probe-name httpsprobe `
    --frontend-port 0 --backend-port 0 -o none
foreach ($nva in $nva1, $nva2) {
    Invoke-AzCli network nic ip-config address-pool add --address-pool nvabackend --ip-config-name ipconfig1 `
        --nic-name "$nva-Trusted-NIC" -g $rg --lb-name $lbname -o none
}

# UDR: send the main subnet's traffic to the load balancer frontend
Write-Host 'Routing main through the load balancer...'
Invoke-AzCli network route-table create --name "rt-$branchname-to-nva" -g $rg --location $Location `
    --disable-bgp-route-propagation true -o none
Invoke-AzCli network route-table route create -g $rg --name default --route-table-name "rt-$branchname-to-nva" `
    --address-prefix 0.0.0.0/0 --next-hop-type VirtualAppliance --next-hop-ip-address $lbfrontendip -o none
Invoke-AzCli network vnet subnet update --vnet-name $virtualNetworkName -g $rg --name main `
    --route-table "rt-$branchname-to-nva" -o none

# Boot diagnostics (serial console) and a 04:00 UTC auto-shutdown on every VM
Write-Host "Waiting for $vmname..."
Invoke-AzCli vm wait -g $rg -n $vmname --created --timeout 900 -o none
Invoke-AzQuiet vm boot-diagnostics enable -g $rg -n $vmname -o none
if ($LASTEXITCODE -ne 0) { Write-Warning 'Could not enable boot diagnostics.' }
foreach ($vm in $nva1, $nva2, $vmname) {
    Invoke-AzCli vm auto-shutdown -g $rg --name $vm --time 0400 -o none
}

Write-Host ''
foreach ($nva in $nva1, $nva2) {
    $ip = Invoke-AzCli network public-ip show -g $rg -n "$nva-PublicIP" --query ipAddress -o tsv
    Write-Host "$nva web UI: https://$ip (user root)"
}

$runtime = (Get-Date) - $startTime
Write-Host ''
Write-Host "Script finished at $(Get-Date)"
Write-Host ("Total script execution time: {0} hours {1} minutes and {2} seconds." -f $runtime.Hours, $runtime.Minutes, $runtime.Seconds)
