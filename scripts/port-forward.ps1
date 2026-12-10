param(
    [int]$LifeFlowPort = 3002,
    [int]$GrafanaPort = 3003,
    [int]$PrometheusPort = 9090,
    [int]$AlertmanagerPort = 9093
)

$ErrorActionPreference = 'Continue'

Write-Host "Starting port-forwards..." -ForegroundColor Cyan

$p1 = Start-Process kubectl -ArgumentList "port-forward service/lifeflow ${LifeFlowPort}:3001 -n lifeflow" -PassThru -WindowStyle Hidden
$p2 = Start-Process kubectl -ArgumentList "port-forward service/grafana ${GrafanaPort}:3000 -n monitoring" -PassThru -WindowStyle Hidden
$p3 = Start-Process kubectl -ArgumentList "port-forward service/prometheus ${PrometheusPort}:9090 -n monitoring" -PassThru -WindowStyle Hidden
$p4 = Start-Process kubectl -ArgumentList "port-forward service/alertmanager ${AlertmanagerPort}:9093 -n monitoring" -PassThru -WindowStyle Hidden

$pids = @($p1.Id, $p2.Id, $p3.Id, $p4.Id)
$pidFile = Join-Path $PSScriptRoot "pf-pids.txt"
$pids | Out-File -FilePath $pidFile -Encoding utf8

Write-Host "Port-forwards active with PIDs: $($pids -join ', ')" -ForegroundColor Green
Write-Host "LifeFlow:     http://localhost:$LifeFlowPort"
Write-Host "Grafana:      http://localhost:$GrafanaPort"
Write-Host "Prometheus:   http://localhost:$PrometheusPort"
Write-Host "Alertmanager: http://localhost:$AlertmanagerPort"

Wait-Process -Id $pids
