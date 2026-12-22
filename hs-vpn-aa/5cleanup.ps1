<#
.SYNOPSIS
    Deletes everything the Active/Active VPN Gateway lab created (PowerShell version of 5cleanup.sh),
    and the generated config-OPNsense.xml.
#>
[CmdletBinding()]
param(
    [switch]$Force   # Skip the confirmation prompt
)

$rg = 'lab-vng-opn'

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw 'Azure CLI (az) is not installed or not in PATH.'
}

if ((az group exists --name $rg) -ne 'true') {
    Write-Host "Resource group '$rg' does not exist. Nothing to delete."
} else {
    if (-not $Force) {
        $answer = Read-Host "Delete resource group '$rg' and everything in it? [y/N]"
        if ($answer -notmatch '^[Yy]$') { Write-Host 'Cancelled.'; return }
    }
    Write-Host "Deleting resource group '$rg' (runs in the background, takes about 15 minutes)..."
    az group delete --name $rg --yes --no-wait -o none
    if ($LASTEXITCODE -ne 0) { throw "Could not delete resource group $rg." }
    Write-Host "Track progress with: az group show -n $rg --query properties.provisioningState -o tsv"
}

# The generated config holds the IPsec shared key and the root password hash
$generated = Join-Path $PSScriptRoot 'config-OPNsense.xml'
if (Test-Path $generated) {
    Remove-Item -Path $generated -Force
    Write-Host 'Deleted the generated config-OPNsense.xml.'
}
