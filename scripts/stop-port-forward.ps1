$pidFile = Join-Path $PSScriptRoot "pf-pids.txt"

if (Test-Path $pidFile) {
    $pids = Get-Content $pidFile | Where-Object { $_ -match '^\d+$' }
    foreach ($pid_ in $pids) {
        $proc = Get-Process -Id ([int]$pid_) -ErrorAction SilentlyContinue
        if ($proc) {
            Write-Host "Stopping PID $pid_ ($($proc.ProcessName))..." -ForegroundColor Yellow
            Stop-Process -Id ([int]$pid_) -Force -ErrorAction SilentlyContinue
        }
    }
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
    Write-Host "Port-forwards stopped." -ForegroundColor Green
} else {
    Write-Host "No active port-forward PID file found." -ForegroundColor Yellow
}
