# RUN IT WITH:
# powershell -ExecutionPolicy Bypass -File .\startcoppeliaindocker.ps1

Write-Host "Opening shell in furbo-app container..." -ForegroundColor Green
Write-Host ""
Write-Host "To start CoppeliaSim, type:" -ForegroundColor Cyan
Write-Host "  coppeliaSim &" -ForegroundColor White
Write-Host ""

docker exec -it furbo-app bash
