<#
.SYNOPSIS
    Deletes everything the OPNsense 101 lab created (PowerShell version of 2cleanup.sh).
#>
[CmdletBinding()]
param(
    [switch]$Force   # Skip the confirmation prompt
)

$rg = 'lab-opn101'

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw 'Azure CLI (az) is not installed or not in PATH.'
}

if ((az group exists --name $rg) -ne 'true') {
    Write-Host "Resource group $rg not found. Nothing to delete."
    return
}

if (-not $Force) {
    $answer = Read-Host "Delete resource group $rg and everything in it? [y/N]"
    if ($answer -notmatch '^[Yy]$') { Write-Host 'Cancelled.'; return }
}

Write-Host "Deleting resource group '$rg' (runs in the background)..."
az group delete --name $rg --yes --no-wait -o none
if ($LASTEXITCODE -ne 0) { throw "Could not delete resource group $rg." }
Write-Host "Track progress with: az group show -n $rg --query properties.provisioningState -o tsv"
