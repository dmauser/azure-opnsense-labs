<#
.SYNOPSIS
    WireGuard lab, Step 2: deploys Ubuntu WireGuard client VMs in their own VNet.
.DESCRIPTION
    PowerShell version of 2client-deploy.sh (same resources, same names). Runs in Windows PowerShell 5.1
    and PowerShell 7 (including Azure Cloud Shell). Run it again with a higher count to add clients.
    Parameters are optional: anything you leave out is prompted for.
.EXAMPLE
    ./2client-deploy.ps1 -VmCount 2
#>
[CmdletBinding()]
param(
    [string]$Location,
    [string]$Username,
    [int]$VmCount,
    [securestring]$Password
)

$ErrorActionPreference = 'Stop'

# Parameters
$rg = 'lab-wg-client'       # Resource group for the WireGuard client VMs
$vnet = 'wg-client-vnet'
$subnet = 'main'
$natgw = 'wg-client-natgw'
$vmsize = 'Standard_B1s'
$maxWaitMinutes = 15        # Maximum minutes to wait for each VM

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

# Prompt for location, username, number of VMs and password
if (-not $Location) { $Location = Read-Host 'Enter the location (default: westus3)' }
if (-not $Location) { $Location = 'westus3' }
if (-not $Username) { $Username = Read-Host 'Enter your username (default: azureuser)' }
if (-not $Username) { $Username = 'azureuser' }
if (-not $VmCount) {
    $answer = Read-Host 'Enter the number of virtual machines to create (default: 1)'
    if (-not $answer) { $answer = '1' }
    if ($answer -notmatch '^[1-9][0-9]*$') { throw 'The number of VMs must be a positive integer.' }
    $VmCount = [int]$answer
}
if ($VmCount -lt 1) { throw 'The number of VMs must be a positive integer.' }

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
Write-Host "Deploying $VmCount WireGuard client VM(s) to $rg in $Location."

if ((Invoke-AzCli group exists --name $rg) -ne 'true') {
    Write-Host "Resource group $rg does not exist. Creating..."
    Invoke-AzCli group create --name $rg --location $Location -o none
} else {
    Write-Host "Resource group $rg exists."
}

Write-Host 'Creating Virtual Network and Subnet...'
Invoke-AzCli network vnet create --name $vnet --resource-group $rg --location $Location `
    --address-prefix 192.168.10.0/24 --subnet-name $subnet --subnet-prefix 192.168.10.0/28 -o none

# Explicit outbound: new VNets get private subnets (no default outbound access),
# and the clients need the internet to install WireGuard and reach OPNsense.
Write-Host "Creating NAT gateway $natgw for outbound access..."
Invoke-AzCli network public-ip create -g $rg -n "$natgw-pip" -l $Location --sku Standard -o none
Invoke-AzCli network nat gateway create -g $rg -n $natgw -l $Location `
    --public-ip-addresses "$natgw-pip" --idle-timeout 4 -o none

Write-Host 'Creating default Network Security Group...'
Invoke-AzCli network nsg create --resource-group $rg --name "$Location-default-nsg" --location $Location -o none
Invoke-AzCli network vnet subnet update -g $rg -n $subnet --vnet-name $vnet `
    --network-security-group "$Location-default-nsg" --nat-gateway $natgw -o none

# Create Ubuntu VMs with no public IP, skipping any that exist. Each NIC is created first
# (no NSG, no public IP), because empty "" arguments differ between PowerShell 5.1 and 7.
for ($i = 1; $i -le $VmCount; $i++) {
    $vmName = "wgclient-vm$i"
    Invoke-AzQuiet vm show -g $rg -n $vmName --query name -o tsv | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Host "VM $vmName already exists. Skipping..."; continue }

    Write-Host "Creating Ubuntu VM $vmName on the $subnet subnet..."
    Invoke-AzCli network nic create -g $rg -n "${vmName}VMNic" -l $Location --vnet-name $vnet --subnet $subnet -o none
    Invoke-AzCli vm create -n $vmName -g $rg --image Ubuntu2204 `
        --size $vmsize -l $Location --nics "${vmName}VMNic" `
        --admin-username $Username --admin-password $plainPassword --no-wait --only-show-errors -o none
    Invoke-AzCli vm wait --name $vmName --resource-group $rg --created --timeout ($maxWaitMinutes * 60) -o none
    Write-Host "VM $vmName created."

    Write-Host "Enabling boot diagnostics (serial console) for $vmName..."
    Invoke-AzCli vm boot-diagnostics enable --name $vmName --resource-group $rg -o none
}

$natpip = Invoke-AzCli network public-ip show -g $rg -n "$natgw-pip" --query ipAddress -o tsv
Write-Host ''
Write-Host "Client outbound IP (NAT gateway): $natpip"

$runtime = (Get-Date) - $startTime
Write-Host ''
Write-Host "Script finished at $(Get-Date)"
Write-Host ("Total script execution time: {0} hours {1} minutes and {2} seconds." -f $runtime.Hours, $runtime.Minutes, $runtime.Seconds)
