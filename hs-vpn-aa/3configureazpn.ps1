<#
.SYNOPSIS
    Active/Active VPN lab, Step 3: creates the local network gateway and the BGP-enabled connection to OPNsense.
.DESCRIPTION
    PowerShell version of 3configureazpn.sh. Runs in Windows PowerShell 5.1 and PowerShell 7.
    The IPsec shared key is random (32 characters) unless you set $env:VPN_PSK first.
    4generate-configxml reads it back from the connection, so you never need to copy it.
.EXAMPLE
    ./3configureazpn.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

# Parameters
$rg = 'lab-vng-opn'
$branchname = 'branch1'
$branchasn = '65100'
$maxWaitMinutes = 30        # Maximum minutes to wait for each polling loop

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

# IPsec shared key: $env:VPN_PSK, or 32 random letters and digits
$sharedkey = $env:VPN_PSK
if (-not $sharedkey) {
    $chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $sb = New-Object Text.StringBuilder
    $byte = New-Object byte[] 1
    while ($sb.Length -lt 32) {
        $rng.GetBytes($byte)
        if ($byte[0] -lt 248) { [void]$sb.Append($chars[$byte[0] % 62]) }   # no modulo bias
    }
    $sharedkey = $sb.ToString()
}
if ($sharedkey.Length -lt 16) { throw 'The shared key must be at least 16 characters.' }

$location = Invoke-AzCli group show -n $rg --query location -o tsv

$startTime = Get-Date
Write-Host "Script started at $startTime"

Write-Host 'Monitoring hub deployment status...'
$deadline = (Get-Date).AddMinutes($maxWaitMinutes)
while ($true) {
    $status = Invoke-AzQuiet deployment group show --name "Hub1-$location" --resource-group $rg --query properties.provisioningState -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $status) { $status = 'NotFound' }
    Write-Host "  Deployment status: $status"
    if ($status -eq 'Succeeded') { Write-Host 'Hub deployment succeeded.'; break }
    if ($status -in 'Failed', 'Canceled') { throw "Hub deployment ended with status '$status'." }
    if ((Get-Date) -gt $deadline) { throw "Hub deployment did not complete within $maxWaitMinutes minutes." }
    Start-Sleep -Seconds 15
}

Write-Host "Creating local network gateway for $branchname..."
$nvapip = Invoke-AzCli network public-ip show -g $rg --name "$branchname-opnnva-PublicIP" --query ipAddress -o tsv
if (-not $nvapip) { throw "Could not retrieve public IP for '$branchname-opnnva-PublicIP'." }
Invoke-AzCli network local-gateway create --name "$branchname-lgw" --resource-group $rg `
    --gateway-ip-address $nvapip --bgp-peering-address 169.254.0.1 --asn $branchasn -o none

$vngvpn = @(Invoke-AzCli network vnet-gateway list -g $rg --query "[?contains(name, 'vpn')].name" -o tsv) | Select-Object -First 1
if (-not $vngvpn) { throw "No VPN virtual network gateway found in resource group '$rg'." }

Write-Host "Creating VPN connection: azure-to-$branchname-conn..."
Invoke-AzCli network vpn-connection create --name "azure-to-$branchname-conn" --resource-group $rg `
    --vnet-gateway1 $vngvpn --shared-key $sharedkey --local-gateway2 "$branchname-lgw" --enable-bgp -o none

Write-Host 'Waiting for VPN connection to complete provisioning...'
$deadline = (Get-Date).AddMinutes($maxWaitMinutes)
while ($true) {
    $connStatus = Invoke-AzCli network vpn-connection show --name "azure-to-$branchname-conn" --resource-group $rg --query provisioningState -o tsv
    Write-Host "  VPN connection status: $connStatus"
    if ($connStatus -eq 'Succeeded') { Write-Host 'VPN connection provisioned successfully.'; break }
    if ($connStatus -in 'Failed', 'Canceled') { throw "VPN connection provisioning ended with status '$connStatus'." }
    if ((Get-Date) -gt $deadline) { throw "VPN connection did not provision within $maxWaitMinutes minutes." }
    Start-Sleep -Seconds 10
}

Write-Host 'Configuration complete.'
$runtime = (Get-Date) - $startTime
Write-Host ''
Write-Host "Script finished at $(Get-Date)"
Write-Host ("Total execution time: {0} hours {1} minutes and {2} seconds." -f $runtime.Hours, $runtime.Minutes, $runtime.Seconds)
