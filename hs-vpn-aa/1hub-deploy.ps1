<#
.SYNOPSIS
    Active/Active VPN lab, Step 1: deploys the Azure hub, two spokes, Bastion and the active/active VPN gateway.
.DESCRIPTION
    PowerShell version of 1hub-deploy.sh (same template, same names). Runs in Windows PowerShell 5.1
    and PowerShell 7 (including Azure Cloud Shell). The gateway takes 30-45 minutes.
    Parameters are optional: anything you leave out is prompted for.
.EXAMPLE
    ./1hub-deploy.ps1
#>
[CmdletBinding()]
param(
    [string]$Location,
    [string]$Username,
    [securestring]$Password
)

$ErrorActionPreference = 'Stop'

# Parameters
$rg = 'lab-vng-opn'
$vmsize = 'Standard_B2s'      # Burstable 2 vCPU / 4 GB: affordable for lab VMs
$maxWaitMinutes = 60          # Maximum minutes to wait for deployment to complete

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
        $plainPassword = ConvertTo-PlainText (Read-Host 'Enter your password' -AsSecureString)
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
Write-Host ''
Write-Host '=== Deployment Summary ==='
Write-Host "  Resource group : $rg"
Write-Host "  Location       : $Location"
Write-Host "  VM size        : $vmsize"
Write-Host "  Admin user     : $Username"
Write-Host '=========================='
Write-Host ''

Write-Host 'Deploying Hub and Spoke...'
Invoke-AzCli group create --name $rg --location $Location -o none
Invoke-AzCli deployment group create --name "Hub1-$Location" --resource-group $rg `
    --template-uri 'https://raw.githubusercontent.com/dmauser/azure-hub-spoke-base-lab/main/azuredeployv6.json' `
    --parameters 'https://raw.githubusercontent.com/dmauser/azure-hub-spoke-base-lab/refs/heads/main/parameters.json' `
    --parameters virtualMachineSize=$vmsize virtualMachinePublicIP=false deployBastion=true deployOnpremisesVPNGateway=false `
    --parameters VmAdminUsername=$Username VmAdminPassword=$plainPassword `
    --no-wait -o none

Write-Host 'Monitoring deployment status...'
$deadline = (Get-Date).AddMinutes($maxWaitMinutes)
while ($true) {
    $status = Invoke-AzQuiet deployment group show --name "Hub1-$Location" --resource-group $rg --query properties.provisioningState -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $status) { $status = 'NotFound' }
    Write-Host "  Deployment status: $status"
    if ($status -eq 'Succeeded') { Write-Host 'Deployment succeeded.'; break }
    if ($status -in 'Failed', 'Canceled') { throw "Deployment ended with status '$status'." }
    if ((Get-Date) -gt $deadline) { throw "Deployment did not complete within $maxWaitMinutes minutes." }
    Start-Sleep -Seconds 15
}
Write-Host 'Deployment has finished.'

$runtime = (Get-Date) - $startTime
Write-Host ''
Write-Host "Script finished at $(Get-Date)"
Write-Host ("Total execution time: {0} hours {1} minutes and {2} seconds." -f $runtime.Hours, $runtime.Minutes, $runtime.Seconds)
