<#
HakiOS lancelot: the FIRST step on Windows. Installs what the bash tools need to run at all, then hands over to
tools/setup/setup.sh in Git Bash.

  Git for Windows  (gives Git Bash)       winget, after you say yes
  Python 3         (analyze.py, redact)   winget, after you say yes
  platform-tools   (adb.exe, fastboot)    downloaded from Google into deps\platform-tools
  Google USB Driver                        downloaded from Google into deps\usb_driver (installed by you, Device Manager)

Run it in PowerShell, in the repository folder:

  powershell -ExecutionPolicy Bypass -File tools\setup\setup.ps1          check, then offer what is missing
  powershell -ExecutionPolicy Bypass -File tools\setup\setup.ps1 -Check   check only (exit 1 if something is missing)
  powershell -ExecutionPolicy Bypass -File tools\setup\setup.ps1 -Yes     install/download without asking

Works with Windows PowerShell 5.1 (built into Windows 10/11) and PowerShell 7. Guide: docs\SETUP.md.
#>
param([switch]$Yes, [switch]$Check)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # Invoke-WebRequest is many times slower with its progress bar
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$Root = (Resolve-Path (Join-Path (Join-Path $PSScriptRoot '..') '..')).Path
$Deps = if ($env:HAKIOS_DEPS) { $env:HAKIOS_DEPS } else { Join-Path $Root 'deps' }
$UrlPT = if ($env:HAKIOS_URL_PLATFORM_TOOLS) { $env:HAKIOS_URL_PLATFORM_TOOLS + 'windows.zip' } else {
    'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' }
$UrlUSB = if ($env:HAKIOS_URL_USB_DRIVER) { $env:HAKIOS_URL_USB_DRIVER } else {
    'https://dl.google.com/android/repository/usb_driver_r13-windows.zip' }

$script:Missing = 0
function Row([string]$State, [string]$What, [string]$Detail) {
    if ($State -eq 'MISSING') { $script:Missing++ }
    Write-Host ('{0,-8} {1,-22} {2}' -f $State, $What, $Detail)
}
function Ask([string]$Question) {
    if ($Check) { return $false }
    if ($Yes) { return $true }
    $a = Read-Host "$Question [Y/n]"
    return ($a -eq '' -or $a -match '^(y|ya)$')
}
function Refresh-Path {
    # a program winget just installed is on the PATH of new windows only: read it again for this one
    $m = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $u = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (@($m, $u) | Where-Object { $_ }) -join ';'
}
function Open-Page([string]$Url) {
    try { Start-Process $Url } catch { Write-Host "  buka: $Url" }
}
function Winget-Install([string]$Id, [string]$Name) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return $false }
    if (-not (Ask "Pasang $Name dengan winget?")) { return $false }
    & winget install --id $Id -e --source winget --accept-package-agreements --accept-source-agreements
    Refresh-Path
    return $true
}
function Download([string]$Url, [string]$OutFile) {
    New-Item -ItemType Directory -Force -Path (Split-Path $OutFile) | Out-Null
    Write-Host "[*] muat turun $Url"
    $part = "$OutFile.part"
    if (Test-Path $part) { Remove-Item -Force $part }
    Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $part
    if (-not (Test-Path $part) -or (Get-Item $part).Length -eq 0) { throw "muat turun kosong: $Url" }
    Move-Item -Force $part $OutFile
}
# A zip's one top folder (platform-tools, usb_driver) put in deps\, replacing the old one only once it is complete.
function Install-Zip([string]$Url, [string]$Name, [string]$Folder) {
    $zip = Join-Path (Join-Path $Deps 'downloads') $Name
    $new = Join-Path $Deps "$Folder.new"
    $dest = Join-Path $Deps $Folder
    Download $Url $zip
    if (Test-Path $new) { Remove-Item -Recurse -Force $new }
    Expand-Archive -Path $zip -DestinationPath $new -Force
    if (-not (Test-Path (Join-Path $new $Folder))) { throw "$Name tidak mengandungi folder $Folder" }
    if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
    Move-Item (Join-Path $new $Folder) $dest
    Remove-Item -Recurse -Force $new
}

function Find-GitBash {
    $c = @()
    if ($env:ProgramFiles) { $c += Join-Path $env:ProgramFiles 'Git\bin\bash.exe' }
    if (${env:ProgramFiles(x86)}) { $c += Join-Path ${env:ProgramFiles(x86)} 'Git\bin\bash.exe' }
    if ($env:LOCALAPPDATA) { $c += Join-Path $env:LOCALAPPDATA 'Programs\Git\bin\bash.exe' }
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git) { $c += Join-Path (Split-Path (Split-Path $git.Source)) 'bin\bash.exe' }
    foreach ($p in $c) { if (Test-Path $p) { return $p } }
    return $null
}
function Find-Python {
    # The Microsoft Store's python.exe (in WindowsApps) is a stub that opens the Store: each candidate is run.
    foreach ($cand in @(@('py', '-3'), @('python'), @('python3'))) {
        $cmd = Get-Command $cand[0] -ErrorAction SilentlyContinue
        if (-not $cmd) { continue }
        if ($cmd.Source -like '*\WindowsApps\*') { continue }
        $rest = @($cand | Select-Object -Skip 1)
        try {
            # no double quotes in this argument: Windows PowerShell 5.1 drops them on the way to a program
            $out = & $cmd.Source @rest -c 'import sys; v = sys.version_info; print(v[0], v[1]); sys.exit(0 if v >= (3, 8) else 1)' 2>$null
            if ($LASTEXITCODE -eq 0) { return "$($cand -join ' ') ($(([string]$out).Trim() -replace ' ', '.'))" }
        } catch { }
    }
    return $null
}

Write-Host "== HakiOS lancelot: persediaan Windows =="
Write-Host "repo: $Root"
Write-Host "deps: $Deps"
Write-Host ""

# ---- Git for Windows (Git Bash) ----
$bash = Find-GitBash
if (-not $bash) {
    if (Winget-Install 'Git.Git' 'Git for Windows (Git Bash)') { $bash = Find-GitBash }
}
if ($bash) { Row 'OK' 'Git Bash' $bash }
else {
    Row 'MISSING' 'Git Bash' 'pasang Git for Windows (pilihan lalai): git-scm.com/download/win'
    if (-not $Check) { Open-Page 'https://git-scm.com/download/win' }
}

# ---- Python ----
$py = Find-Python
if (-not $py) {
    if (Winget-Install 'Python.Python.3.12' 'Python 3.12') { $py = Find-Python }
}
if ($py) { Row 'OK' 'Python' $py }
else {
    Row 'MISSING' 'Python' "python.org: tanda 'Add python.exe to PATH' semasa memasang; JANGAN versi Microsoft Store"
    if (-not $Check) { Open-Page 'https://www.python.org/downloads/windows/' }
}

# ---- platform-tools ----
$adb = Join-Path (Join-Path $Deps 'platform-tools') 'adb.exe'
if (-not (Test-Path $adb) -and (Ask 'Muat turun Android platform-tools (adb, fastboot) dari Google ke deps\platform-tools?')) {
    try { Install-Zip $UrlPT 'platform-tools-latest-windows.zip' 'platform-tools' }
    catch { Write-Host "[!] platform-tools: $($_.Exception.Message)" }
}
if (Test-Path $adb) {
    $v = ''
    try { $v = (& $adb version 2>$null | Select-Object -First 1) } catch { }
    if ($v) { Row 'OK' 'platform-tools' "$adb ($v)" }
    else { Row 'WARN' 'platform-tools' "$adb ada tetapi tidak berjalan (antivirus? muat turun semula: padam deps\platform-tools)" }
} else {
    Row 'MISSING' 'platform-tools' 'adb.exe/fastboot.exe tiada di deps\platform-tools'
}

# ---- Google USB Driver ----
$inf = Join-Path (Join-Path $Deps 'usb_driver') 'android_winusb.inf'
if (-not (Test-Path $inf) -and (Ask 'Muat turun Google USB Driver ke deps\usb_driver?')) {
    try { Install-Zip $UrlUSB 'usb_driver-windows.zip' 'usb_driver' }
    catch { Write-Host "[!] pemacu USB: $($_.Exception.Message)" }
}
if (Test-Path $inf) { Row 'OK' 'Google USB Driver' "$(Split-Path $inf) (pasang melalui Device Manager: docs\SETUP.md)" }
else { Row 'WARN' 'Google USB Driver' 'tiada: adb/fastboot mungkin tidak nampak phone' }

# ---- line endings ----
$common = Join-Path $Root 'tools\lib\common.sh'
if ((Test-Path $common) -and ([IO.File]::ReadAllText($common).Contains("`r"))) {
    Row 'MISSING' 'hujung baris' 'fail repo bertukar ke CRLF: muat turun ZIP/clone semula (docs\SETUP.md, Masalah)'
} else { Row 'OK' 'hujung baris' 'LF' }

Write-Host ""
if ($script:Missing -gt 0) {
    Write-Host "$($script:Missing) perkara WAJIB masih tiada. Selepas memasangnya, jalankan skrip ini sekali lagi."
    exit 1
}
Write-Host "Bahagian Windows siap. Seterusnya: tools/setup/setup.sh dalam Git Bash (semakan penuh, Magisk)."
if ($bash -and (Ask 'Jalankan tools/setup/setup.sh sekarang?')) {
    # a login shell goes to the home folder unless CHERE_INVOKING is set; no quotes in the command (PowerShell 5.1)
    $env:CHERE_INVOKING = '1'
    Push-Location $Root
    $cmd = if ($Yes) { 'tools/setup/setup.sh --yes' } else { 'tools/setup/setup.sh' }
    & $bash -lc $cmd
    $code = $LASTEXITCODE
    Pop-Location
    exit $code
}
Write-Host "Buka Git Bash dalam folder repo (klik kanan > 'Open Git Bash here'), kemudian:  tools/setup/setup.sh"
exit 0
