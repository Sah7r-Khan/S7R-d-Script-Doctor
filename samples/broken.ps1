function Show-Gateway {
    param($gateway)
    Write-Host "Gateway: $gateway"
    Write-Host "Scope test: $env:COMPUTERNAME"
    if ($gateway) {
        Write-Host "Using $gateway: ready"
