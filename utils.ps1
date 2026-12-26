
function update {
    param (
        [switch]$Disk
    )

    # Check that the current terminal is NOT elevated
    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )

    if ($isAdmin) {
        Write-Host "Please run update from a normal PowerShell terminal!" -ForegroundColor Red
        return
    }

    Write-Host "`n=== Starting Windows maintenance ===" -ForegroundColor Cyan

    # Admin operations run in a separate elevated process
    $adminScript = @'
$ErrorActionPreference = "Continue"
$failed = $false

Write-Host "`n=== Cleaning temporary files ===" -ForegroundColor Cyan

$tempPaths = @(
    $env:TEMP,
    "$env:LOCALAPPDATA\Temp",
    "C:\Windows\Temp"
)

foreach ($path in $tempPaths) {
    if (Test-Path $path) {
        try {
            Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction Stop

            Write-Host "Cleaned: $path" -ForegroundColor Green
        }
        catch {
            Write-Host "Partial cleanup: $path - $_" -ForegroundColor Yellow
        }
    }
}

if ($env:UPDATE_DISK -eq "1") {
    Write-Host "`n=== Advanced Disk Cleaning ===" -ForegroundColor Cyan

    try {
        $RegistryKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches"

        Get-ChildItem -Path $RegistryKey | ForEach-Object {
            Set-ItemProperty -Path $_.PSPath -Name "StateFlags0100" -Value 2 -Type DWord
        }

        Start-Process -FilePath "cleanmgr.exe" -ArgumentList "/sagerun:100" -Wait
        Write-Host "Disk cleaning completed." -ForegroundColor Green
    }
    catch {
        Write-Host "Disk cleaning failed: $_" -ForegroundColor Red
        $failed = $true
    }
}

Write-Host "`n=== Checking Windows updates ===" -ForegroundColor Cyan

try {
    if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
        Install-Module -Name PSWindowsUpdate -Force -Scope CurrentUser
    }

    Import-Module PSWindowsUpdate -ErrorAction Stop

    Get-WindowsUpdate
    Install-WindowsUpdate -AcceptAll -IgnoreReboot

    Write-Host "Windows Update completed." -ForegroundColor Green
}
catch {
    Write-Host "Windows Update failed: $_" -ForegroundColor Red
    $failed = $true
}

if ($failed) {
    exit 1
}
'@

    # Pass the Disk switch to the elevated process
    $env:UPDATE_DISK = if ($Disk) { "1" } else { "0" }

    $encoded = [Convert]::ToBase64String(
        [Text.Encoding]::Unicode.GetBytes($adminScript)
    )

    Write-Host "Requesting administrator privileges..." -ForegroundColor Yellow

    try {
        $process = Start-Process `
            -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded" `
            -Verb RunAs `
            -Wait `
            -PassThru

        if ($process.ExitCode -ne 0) {
            Write-Host "Some administrator operations failed." -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host "Administrator operation cancelled or failed: $_" -ForegroundColor Red
        Write-Host "Continuing with application updates..." -ForegroundColor Cyan
    }

    Write-Host "`n=== Checking app updates ===" -ForegroundColor Cyan

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget upgrade --all --accept-package-agreements --accept-source-agreements --silent

        if ($LASTEXITCODE -ne 0) {
            Write-Host "Some application updates failed." -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "winget not found." -ForegroundColor Red
    }

    Write-Host "`n=== Update process finished ===" -ForegroundColor Green
}
