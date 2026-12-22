<#
.SYNOPSIS
    Deletes everything the WireGuard lab created (PowerShell version of 3cleanup.sh).
#>
[CmdletBinding()]
param(
    [switch]$Force   # Skip the confirmation prompt
)

$resourceGroups = 'lab-wg-nva', 'lab-wg-client'

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw 'Azure CLI (az) is not installed or not in PATH.'
}

$existing = @($resourceGroups | Where-Object { (az group exists --name $_) -eq 'true' })
if ($existing.Count -eq 0) {
    Write-Host 'No lab resource groups found. Nothing to delete.'
    return
}

if (-not $Force) {
    $answer = Read-Host "Delete resource group(s) $($existing -join ' ') and everything in them? [y/N]"
    if ($answer -notmatch '^[Yy]$') { Write-Host 'Cancelled.'; return }
}

foreach ($rg in $existing) {
    Write-Host "Deleting resource group '$rg' (runs in the background)..."
    az group delete --name $rg --yes --no-wait -o none
    if ($LASTEXITCODE -ne 0) { throw "Could not delete resource group $rg." }
}
Write-Host "Track progress with: az group list --query `"[?starts_with(name,'lab-wg')].{name:name, state:properties.provisioningState}`" -o table"
