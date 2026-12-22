<#
.SYNOPSIS
    Active/Active VPN lab, Step 4b: generates config-OPNsense.xml from config-vpn-template.xml.
.DESCRIPTION
    PowerShell version of 4generate-configxml.sh. Runs in Windows PowerShell 5.1 and PowerShell 7.
    Fills in the VPN gateway and OPNsense public IPs, reads the IPsec shared key back from the Azure
    connection, and stores the OPNsense root password only as a SHA-512 crypt hash ($6$), computed here
    so nothing needs to be installed. The output holds secrets: it is git-ignored, never commit it.
.EXAMPLE
    ./4generate-configxml.ps1
#>
[CmdletBinding()]
param(
    [securestring]$Password
)

$ErrorActionPreference = 'Stop'

# Parameters
$rg = 'lab-vng-opn'
$branchname = 'branch1'
$maxWaitMinutes = 90        # Maximum minutes to wait for the hub/VPN gateway deployment
$template = Join-Path $PSScriptRoot 'config-vpn-template.xml'
$output = Join-Path $PSScriptRoot 'config-OPNsense.xml'   # Contains secrets: git-ignored, never commit it

function Invoke-AzCli {
    $out = & az @args
    if ($LASTEXITCODE -ne 0) { throw "az $($args[0..2] -join ' ') failed (exit code $LASTEXITCODE)." }
    $out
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
if (-not (Test-Path $template)) { throw "Template file not found: $template" }

# SHA-512 crypt (the "$6$" format of glibc and FreeBSD crypt(3)), 5000 rounds
function Get-Sha512Crypt([string]$Plain, [string]$Salt) {
    $sha = [System.Security.Cryptography.SHA512]::Create()
    $enc = [Text.Encoding]::UTF8
    $p = $enc.GetBytes($Plain); $s = $enc.GetBytes($Salt)
    function Hash([byte[]]$b) { , $sha.ComputeHash($b) }
    function Repeat([byte[]]$src, [int]$len) { $r = New-Object byte[] $len; for ($i = 0; $i -lt $len; $i++) { $r[$i] = $src[$i % $src.Length] }; , $r }

    $b = Hash ([byte[]]($p + $s + $p))
    $a = New-Object System.Collections.Generic.List[byte]
    $a.AddRange($p); $a.AddRange($s)
    $a.AddRange([byte[]](Repeat $b $p.Length))
    for ($n = $p.Length; $n -gt 0; $n = $n -shr 1) { if ($n -band 1) { $a.AddRange($b) } else { $a.AddRange($p) } }
    $c = Hash $a.ToArray()

    $dp = New-Object System.Collections.Generic.List[byte]
    for ($i = 0; $i -lt $p.Length; $i++) { $dp.AddRange($p) }
    $pSeq = Repeat (Hash $dp.ToArray()) $p.Length
    $ds = New-Object System.Collections.Generic.List[byte]
    for ($i = 0; $i -lt (16 + $c[0]); $i++) { $ds.AddRange($s) }
    $sSeq = Repeat (Hash $ds.ToArray()) $s.Length

    for ($i = 0; $i -lt 5000; $i++) {
        $ctx = New-Object System.Collections.Generic.List[byte]
        if ($i % 2) { $ctx.AddRange($pSeq) } else { $ctx.AddRange($c) }
        if ($i % 3) { $ctx.AddRange($sSeq) }
        if ($i % 7) { $ctx.AddRange($pSeq) }
        if ($i % 2) { $ctx.AddRange($c) } else { $ctx.AddRange($pSeq) }
        $c = Hash $ctx.ToArray()
    }

    $alphabet = './0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
    $sb = New-Object Text.StringBuilder
    function Add64([int]$b2, [int]$b1, [int]$b0, [int]$count) {
        $w = ($b2 -shl 16) -bor ($b1 -shl 8) -bor $b0
        for ($k = 0; $k -lt $count; $k++) { [void]$sb.Append($alphabet[$w -band 0x3f]); $w = $w -shr 6 }
    }
    $order = @(0,21,42, 22,43,1, 44,2,23, 3,24,45, 25,46,4, 47,5,26, 6,27,48, 28,49,7, 50,8,29, 9,30,51,
               31,52,10, 53,11,32, 12,33,54, 34,55,13, 56,14,35, 15,36,57, 37,58,16, 59,17,38, 18,39,60,
               40,61,19, 62,20,41)
    for ($i = 0; $i -lt $order.Count; $i += 3) { Add64 $c[$order[$i]] $c[$order[$i + 1]] $c[$order[$i + 2]] 4 }
    Add64 0 0 $c[63] 2
    '$6$' + $Salt + '$' + $sb.ToString()
}

function ConvertTo-PlainText([securestring]$Secure) {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function New-RandomString([int]$Length) {
    $chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789./'
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $bytes = New-Object byte[] $Length
    $rng.GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % 64] })
}

# OPNsense root password for the imported config. Importing replaces the whole config,
# including the root account, so use the same password you gave the deployment scripts.
if ($Password) {
    $plainPassword = ConvertTo-PlainText $Password
} else {
    while ($true) {
        $plainPassword = ConvertTo-PlainText (Read-Host 'Enter the OPNsense root password for the imported config' -AsSecureString)
        $confirm = ConvertTo-PlainText (Read-Host 'Confirm the password' -AsSecureString)
        if ($plainPassword -ne $confirm) { Write-Host 'Passwords do not match. Please try again.' }
        elseif ($plainPassword.Length -lt 8) { Write-Host 'Use at least 8 characters.' }
        else { break }
    }
}
$rootHash = Get-Sha512Crypt $plainPassword (New-RandomString 16)
$plainPassword = $null

$location = Invoke-AzCli group show -n $rg --query location -o tsv

$startTime = Get-Date
Write-Host "Script started at $startTime"

# Wait for the hub deployment (VPN gateway included) to complete
Write-Host "Waiting for hub deployment 'Hub1-$location' to complete..."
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

# Azure VPN gateway public IPs (active/active: primary then secondary, sorted by name)
Write-Host 'Retrieving VPN Gateway public IPs...'
$vngIps = @(Invoke-AzCli network public-ip list -g $rg --query "sort_by([?contains(name, 'vpn')], &name)[].ipAddress" -o tsv)
if ($vngIps.Count -lt 2) { throw "Expected 2 VPN gateway public IPs, found $($vngIps.Count)." }
$vngpip1 = $vngIps[0]   # a.a.a.a: primary tunnel peer
$vngpip2 = $vngIps[1]   # b.b.b.b: secondary tunnel peer

Write-Host 'Retrieving OPNsense public IP...'
$opnpip = Invoke-AzCli network public-ip show -g $rg --name "$branchname-opnnva-PublicIP" --query ipAddress -o tsv
if (-not $opnpip) { throw "Could not retrieve OPNsense public IP '$branchname-opnnva-PublicIP'." }

# OPNsense WAN private IP: the local address of the two VTIs
$wanip = Invoke-AzCli network nic show -g $rg --name "$branchname-opnnva-Untrusted-NIC" --query 'ipConfigurations[0].privateIPAddress' -o tsv
if (-not $wanip) { throw "Could not retrieve the WAN IP of '$branchname-opnnva-Untrusted-NIC'." }

# Read the IPsec shared key from the Azure connection created by 3configureazpn,
# so both ends always match and the key never lives in the repo
Write-Host "Retrieving IPsec shared key from connection 'azure-to-$branchname-conn'..."
$psk = Invoke-AzCli network vpn-connection shared-key show -g $rg --connection-name "azure-to-$branchname-conn" --query value -o tsv
if (-not $psk) { throw 'Could not read the shared key. Run 3configureazpn first.' }

Write-Host ''
Write-Host '=== Substitution Values ==='
Write-Host "  VPN GW Primary IP   (a.a.a.a) : $vngpip1"
Write-Host "  VPN GW Secondary IP (b.b.b.b) : $vngpip2"
Write-Host "  OPNsense Public IP  (c.c.c.c) : $opnpip"
Write-Host "  OPNsense WAN IP     (d.d.d.d) : $wanip"
Write-Host '==========================='
Write-Host ''

function ConvertTo-XmlText([string]$Value) { $Value.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

Write-Host "Generating: $output"
$xml = [IO.File]::ReadAllText($template)
$xml = $xml.Replace('a.a.a.a', $vngpip1).Replace('b.b.b.b', $vngpip2).Replace('c.c.c.c', $opnpip).Replace('d.d.d.d', $wanip)
$xml = $xml.Replace('__VPN_PSK__', (ConvertTo-XmlText $psk)).Replace('__ROOT_PASSWORD_HASH__', (ConvertTo-XmlText $rootHash))
if ($xml -match '__VPN_PSK__|__ROOT_PASSWORD_HASH__|a\.a\.a\.a|b\.b\.b\.b|c\.c\.c\.c|d\.d\.d\.d') { throw "Placeholders left in $output." }
[IO.File]::WriteAllText($output, $xml, (New-Object Text.UTF8Encoding($false)))

Write-Host 'Done. Import the generated file into OPNsense:'
Write-Host '  System > Configuration > Backups, under Restore'
Write-Host "  File: $output"
Write-Host 'Sign in again as root with the password you just entered.'
Write-Host 'The file contains secrets: delete it after the import.'

$runtime = (Get-Date) - $startTime
Write-Host ''
Write-Host "Script finished at $(Get-Date)"
Write-Host ("Total execution time: {0} hours {1} minutes and {2} seconds." -f $runtime.Hours, $runtime.Minutes, $runtime.Seconds)
