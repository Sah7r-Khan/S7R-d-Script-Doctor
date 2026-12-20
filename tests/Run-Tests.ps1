# Quick self-check: run the doctor on samples/broken.ps1 and confirm the output parses.
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $env:TEMP 'doctor_test_fixed.ps1'
& (Join-Path $root 'S7R-Doctor-Ultra.ps1') -FilePath (Join-Path $root 'samples/broken.ps1') -OutputPath $out | Out-Null
$tokens = $null; $errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($out, [ref]$tokens, [ref]$errors)
if ($errors.Count -eq 0) { Write-Host 'PASS: fixed sample parses cleanly' -ForegroundColor Green; exit 0 }
Write-Host "FAIL: $($errors.Count) parse error(s)" -ForegroundColor Red; exit 1
