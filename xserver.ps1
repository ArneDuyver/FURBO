# RUN IT WITH:
# powershell -ExecutionPolicy Bypass -File .\xserver.ps1 start
# powershell -ExecutionPolicy Bypass -File .\xserver.ps1 stop

Param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("start", "stop")]
    [string]$Action
)

# === CONFIG ===
# Path to VcXsrv (adjust if needed)
$VcXsrvPath   = "C:\Program Files\VcXsrv\vcxsrv.exe"

# VcXsrv arguments (don't name this $Args, PowerShell reserves that)
$VcXsrvArgs   = ":0 -multiwindow -ac -clipboard"

# Firewall rule name
$FirewallRuleName = "VcXsrv X11 Server"

# === HELPERS ===

function Test-IsAdmin {
    $currentUser = New-Object Security.Principal.WindowsPrincipal(
        [Security.Principal.WindowsIdentity]::GetCurrent()
    )
    return $currentUser.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Ensure-FirewallRule {
    Write-Host "Checking Windows Firewall rule for VcXsrv..."

    $rule = Get-NetFirewallRule -DisplayName $FirewallRuleName -ErrorAction SilentlyContinue

    if ($rule) {
        Write-Host "Firewall rule '$FirewallRuleName' already exists." -ForegroundColor Green
        return
    }

    if (-not (Test-IsAdmin)) {
        Write-Host "WARNING: Not running as Administrator, cannot create firewall rule automatically." -ForegroundColor Yellow
        Write-Host "         Run this script as Admin once, or add the firewall rule manually." -ForegroundColor Yellow
        return
    }

    if (!(Test-Path $VcXsrvPath)) {
        Write-Host "WARNING: VcXsrv not found at '$VcXsrvPath'. Cannot create firewall rule for it." -ForegroundColor Yellow
        return
    }

    Write-Host "Creating firewall rule '$FirewallRuleName' for $VcXsrvPath..." -ForegroundColor Yellow

    try {
        New-NetFirewallRule `
            -DisplayName $FirewallRuleName `
            -Direction Inbound `
            -Program $VcXsrvPath `
            -Action Allow `
            -Profile Any `
            -ErrorAction Stop | Out-Null

        Write-Host "Firewall rule created." -ForegroundColor Green
    }
    catch {
        Write-Host "ERROR: Failed to create firewall rule. Are you running PowerShell as Administrator?" -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red
    }
}

function Start-XServer {
    if (!(Test-Path $VcXsrvPath)) {
        Write-Host "ERROR: Could not find VcXsrv at: $VcXsrvPath" -ForegroundColor Red
        exit 1
    }

    # Try to ensure firewall rule exists (if not admin, it will just warn and continue)
    Ensure-FirewallRule

    # Check if already running
    $existing = Get-Process -Name "vcxsrv" -ErrorAction SilentlyContinue
    if ($existing) {
        Write-Host "VcXsrv is already running (PID: $($existing.Id))." -ForegroundColor Yellow
    } else {
        Write-Host "Starting VcXsrv..." -ForegroundColor Green
        Start-Process $VcXsrvPath -ArgumentList $VcXsrvArgs
        Write-Host "VcXsrv started on display :0" -ForegroundColor Green
    }

    $env:DISPLAY = "host.docker.internal:0.0"
    Write-Host "DISPLAY set to: $env:DISPLAY" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "You can now run:" -ForegroundColor Cyan
    Write-Host "  docker compose up --build   (first time)" -ForegroundColor White
    Write-Host "  docker compose up           (subsequent runs)" -ForegroundColor White
    Write-Host ""
    Write-Host "Inside the container, start CoppeliaSim with:" -ForegroundColor Cyan
    Write-Host "  .\startcoppeliaindocker.ps1 start" -ForegroundColor White
}

function Stop-XServer {
    $procs = Get-Process -Name "vcxsrv" -ErrorAction SilentlyContinue

    if (!$procs) {
        Write-Host "VcXsrv is not running." -ForegroundColor Yellow
        return
    }

    Write-Host "Stopping VcXsrv..." -ForegroundColor Green
    $procs | Stop-Process -Force
    Write-Host "VcXsrv stopped." -ForegroundColor Green

    Write-Host "You can now run:" -ForegroundColor Cyan
    Write-Host "  docker compose down" -ForegroundColor White
}

# === MAIN ===

switch ($Action) {
    "start" { Start-XServer }
    "stop"  { Stop-XServer }
}


# === FINAL PAUSE ===
Write-Host "`nAll done. Press any key to exit..."
$null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")