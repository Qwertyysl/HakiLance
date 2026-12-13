# Install WSL with Ubuntu for the HakiOS build (tools/install/build.sh calls this). Windows PowerShell 5.1.
#
#   powershell -ExecutionPolicy Bypass -File tools\install\wsl-setup.ps1 [-Distro Ubuntu-24.04] [-Check]
#
# Exit 0: the distribution answers as root. 3: installed, Windows must restart first. 1: failed.
# Not elevated, it asks once for administrator rights (UAC) and runs itself again elevated. The distribution is
# registered with root as its user (no user name or password to type): the build runs as root inside it.
param([string]$Distro = 'Ubuntu-24.04', [switch]$Check)
$ErrorActionPreference = 'Continue'

function Test-Distro {
    & wsl.exe -d $Distro -u root -- true 2>$null | Out-Null
    return ($LASTEXITCODE -eq 0)
}

if (Test-Distro) { Write-Host "OK WSL $Distro"; exit 0 }
if ($Check) { Write-Host "WSL $Distro belum ada"; exit 1 }

$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Meminta kebenaran pentadbir untuk memasang WSL..."
    $args1 = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Distro ' + $Distro
    try {
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $args1 -Verb RunAs -Wait -PassThru
    } catch {
        Write-Host "Kebenaran pentadbir ditolak: WSL tidak dipasang."
        exit 1
    }
    if (Test-Distro) { exit 0 }
    exit $p.ExitCode
}

Write-Host "Memasang WSL dan $Distro (muat turun ~500 MB)..."
& wsl.exe --install -d $Distro --no-launch
$code = $LASTEXITCODE
Write-Host "wsl --install: kod $code"

# Register the distribution without the first-run questions: root as the default user.
$exe = ($Distro -replace '[-.]', '').ToLower() + '.exe'   # Ubuntu-24.04 -> ubuntu2404.exe
$launcher = Get-Command $exe -ErrorAction SilentlyContinue
if ($launcher) {
    & $launcher.Source install --root
    Write-Host "$exe install --root: kod $LASTEXITCODE"
}
if (Test-Distro) { Write-Host "OK WSL $Distro"; exit 0 }

Write-Host ""
Write-Host "WSL dipasang tetapi $Distro belum boleh dijalankan. Biasanya Windows perlu RESTART dahulu"
Write-Host "(ciri Virtual Machine Platform baru dihidupkan). Selepas restart: menu 14 sekali lagi."
exit 3
