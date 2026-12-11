$ErrorActionPreference = 'Stop'

$winget = Get-Command winget -ErrorAction SilentlyContinue
if (-not $winget) {
    throw 'Windows Package Manager (winget) was not found. Install App Installer or install QEMU manually.'
}

Write-Host 'Installing the QEMU system emulator from the Windows Package Manager source...'
& winget install --exact --id SoftwareFreedomConservancy.QEMU --accept-package-agreements --accept-source-agreements
if ($LASTEXITCODE -ne 0) {
    throw "QEMU installation failed with exit code $LASTEXITCODE."
}

$programFilesX86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
$candidates = @(
    (Join-Path $env:ProgramFiles 'qemu\qemu-system-x86_64.exe'),
    (Join-Path $programFilesX86 'qemu\qemu-system-x86_64.exe'),
    'C:\QEMU\qemu-system-x86_64.exe'
)

$qemu = Get-Command qemu-system-x86_64.exe -ErrorAction SilentlyContinue
if ($qemu) {
    Write-Host "QEMU is available at: $($qemu.Source)"
    exit 0
}

foreach ($candidate in $candidates) {
    if (Test-Path $candidate) {
        Write-Host "QEMU is installed at: $candidate"
        exit 0
    }
}

Write-Warning 'Installation completed, but the QEMU executable was not found in the common folders. Search for qemu-system-x86_64.exe and select it in SystemBox settings.'
