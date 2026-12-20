<#
.SYNOPSIS
  S7R Script Doctor Ultra: best-effort checker and fixer for PowerShell scripts.

.DESCRIPTION
  Reads a .ps1 file, uses the real PowerShell parser to find problems, applies a small
  set of conservative fixes, and writes a NEW file plus a report. The original is never
  modified. It is not a replacement for the PowerShell parser: always review the output.

  Fixes applied automatically:
    - missing closing braces at the end of the file (counted from parser tokens, so
      braces inside strings and comments are ignored)
    - unterminated single-line strings, when the parser reports one
    - "$var:" inside double-quoted strings, rewritten to "${var}:" (scope names such as
      env, script, global are left alone)
    - consistent indentation (here-strings and block comments are left untouched)

  Reported only (never changed): suspicious "$(name)" subexpressions, consecutive
  duplicate lines (use -RemoveDuplicates to delete them).

.PARAMETER FilePath
  Path to the .ps1 file to check.

.PARAMETER OutputPath
  Where to write the fixed script. Default: <name>_ULTRA_FIXED.ps1 next to the input.

.PARAMETER RemoveDuplicates
  Also delete consecutive duplicate non-trivial lines.

.PARAMETER NoIndent
  Skip re-indenting.

.EXAMPLE
  .\S7R-Doctor-Ultra.ps1 -FilePath .\broken.ps1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$FilePath,
    [string]$OutputPath,
    [switch]$RemoveDuplicates,
    [switch]$NoIndent
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
    Write-Host "File not found: $FilePath" -ForegroundColor Red
    exit 1
}

$resolved = (Resolve-Path -LiteralPath $FilePath).Path
$dir  = Split-Path -Parent $resolved
$base = [System.IO.Path]::GetFileNameWithoutExtension($resolved)

if (-not $OutputPath) { $OutputPath = Join-Path $dir ($base + '_ULTRA_FIXED.ps1') }
$reportPath = [System.IO.Path]::ChangeExtension($OutputPath, $null).TrimEnd('.') + '_REPORT.txt'

if ([System.IO.Path]::GetFullPath($OutputPath) -eq $resolved) {
    Write-Host "Refusing to overwrite the input file. Choose a different -OutputPath." -ForegroundColor Red
    exit 1
}

$report = New-Object System.Collections.Generic.List[string]

function Get-ParseInfo([string]$text) {
    $tokens = $null; $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
    [pscustomobject]@{ Tokens = $tokens; Errors = $errors }
}

$lines = [string[]](Get-Content -LiteralPath $resolved)
if ($null -eq $lines) { $lines = @() }
$fixed = New-Object System.Collections.Generic.List[string]
$fixed.AddRange($lines)

$before = Get-ParseInfo ($fixed -join "`n")
$report.Add("Parser errors before: $($before.Errors.Count)")
foreach ($e in $before.Errors) {
    $report.Add("  line $($e.Extent.StartLineNumber): $($e.Message)")
}

# ---- 1. Unterminated single-line strings (only when the parser says so) ----
foreach ($e in $before.Errors) {
    if ($e.ErrorId -eq 'TerminatorExpectedAtEndOfString') {
        $idx = $e.Extent.StartLineNumber - 1
        if ($idx -ge 0 -and $idx -lt $fixed.Count) {
            $text = $fixed[$idx]
            $startCol = $e.Extent.StartColumnNumber - 1
            if ($startCol -ge 0 -and $startCol -lt $text.Length) {
                $q = $text[$startCol]
                if ($q -eq '"' -or $q -eq "'") {
                    $fixed[$idx] = $text + $q
                    $report.Add("FIXED line $($idx + 1): closed an unterminated string with $q")
                }
            }
        }
    }
}

# ---- 2. Missing closing braces (token based) ----
$mid = Get-ParseInfo ($fixed -join "`n")
$open  = @($mid.Tokens | Where-Object { $_.Kind -eq 'LCurly' -or $_.Kind -eq 'AtCurly' }).Count
$close = @($mid.Tokens | Where-Object { $_.Kind -eq 'RCurly' }).Count
if ($open -gt $close) {
    for ($i = 0; $i -lt ($open - $close); $i++) { $fixed.Add('}') }
    $report.Add("FIXED: appended $($open - $close) missing closing brace(s) at the end of the file. Check where they really belong.")
} elseif ($close -gt $open) {
    $report.Add("WARNING: $($close - $open) extra closing brace(s). Not auto-fixed; remove them by hand.")
}

# ---- 3. Variable followed by colon, inside double-quoted strings ----
$evaluator = {
    param($m)
    $scopeNames = @('global','script','local','private','using','env','variable','function','alias','cert','hklm','hkcu','wsman','workflow')
    $name = $m.Groups[1].Value
    if ($scopeNames -contains $name.ToLowerInvariant()) { return $m.Value }
    return '${' + $name + '}:'
}
$strTokens = @((Get-ParseInfo ($fixed -join "`n")).Tokens | Where-Object { $_.Kind -eq 'StringExpandable' })
foreach ($t in $strTokens) {
    $n = $t.Extent.StartLineNumber - 1
    if ($n -lt 0 -or $n -ge $fixed.Count) { continue }
    if ($t.Extent.StartLineNumber -ne $t.Extent.EndLineNumber) { continue }
    $old = $fixed[$n]
    $new = [regex]::Replace($old, '\$([A-Za-z_]\w*):(?![:\w])', $evaluator)
    if ($new -ne $old) {
        $fixed[$n] = $new
        $report.Add("FIXED line $($n + 1): wrapped variable before ':' as `${name}:")
    }
}

# ---- 4. Report-only checks ----
for ($i = 0; $i -lt $fixed.Count; $i++) {
    if ($fixed[$i] -match '"[^"]*\$\((\w+)\)[^"]*"') {
        $report.Add("CHECK line $($i + 1): `$($($Matches[1])) runs a command named '$($Matches[1])'. If you meant the variable, write `$$($Matches[1]).")
    }
}

# ---- 5. Duplicate consecutive lines ----
$trivial = '^\s*[\{\}\(\)\[\]]*\s*$|^\s*(else|try|finally|begin|process|end)\s*$|^\s*#'
$dedup = New-Object System.Collections.Generic.List[string]
for ($i = 0; $i -lt $fixed.Count; $i++) {
    $cur = $fixed[$i]
    if ($i -gt 0 -and $cur.Trim() -eq $fixed[$i - 1].Trim() -and $cur -notmatch $trivial) {
        if ($RemoveDuplicates) {
            $report.Add("FIXED line $($i + 1): removed duplicate line: $($cur.Trim())")
            continue
        } else {
            $report.Add("CHECK line $($i + 1): duplicate of the previous line (use -RemoveDuplicates to delete): $($cur.Trim())")
        }
    }
    $dedup.Add($cur)
}
$fixed = $dedup

# ---- 6. Indentation (skips here-strings and block comments) ----
if (-not $NoIndent) {
    $protected = New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($t in (Get-ParseInfo ($fixed -join "`n")).Tokens) {
        $multi = $t.Extent.EndLineNumber -gt $t.Extent.StartLineNumber
        if ($multi -and ($t.Kind.ToString() -in 'HereStringExpandable','HereStringLiteral','Comment','StringExpandable','StringLiteral')) {
            for ($ln = $t.Extent.StartLineNumber + 1; $ln -le $t.Extent.EndLineNumber; $ln++) { [void]$protected.Add($ln) }
        }
    }
    $indent = 0
    $out = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $fixed.Count; $i++) {
        $line = $fixed[$i]
        if ($protected.Contains($i + 1)) { $out.Add($line); continue }
        $t = $line.Trim()
        if ($t -match '^\}') { $indent = [Math]::Max($indent - 1, 0) }
        if ($t -eq '') { $out.Add('') } else { $out.Add((' ' * (4 * $indent)) + $t) }
        $opens  = ([regex]::Matches($t, '\{')).Count
        $closes = ([regex]::Matches($t, '\}')).Count
        $net = $opens - $closes
        if ($t -match '^\}') { $net += 1 }   # leading brace was already applied above
        $indent = [Math]::Max($indent + $net, 0)
    }
    $fixed = $out
}

# ---- 7. Verify and write ----
$after = Get-ParseInfo ($fixed -join "`n")
$report.Add("Parser errors after: $($after.Errors.Count)")
foreach ($e in $after.Errors) { $report.Add("  line $($e.Extent.StartLineNumber): $($e.Message)") }

Set-Content -LiteralPath $OutputPath -Value $fixed -Encoding UTF8
Set-Content -LiteralPath $reportPath -Value $report -Encoding UTF8

Write-Host ''
Write-Host '============================' -ForegroundColor Cyan
Write-Host 'S7R SCRIPT DOCTOR ULTRA' -ForegroundColor Cyan
Write-Host '============================' -ForegroundColor Cyan
Write-Host "Fixed file  : $OutputPath" -ForegroundColor Green
Write-Host "Report file : $reportPath" -ForegroundColor Yellow
Write-Host ''
Write-Host 'Summary:' -ForegroundColor Cyan
foreach ($r in $report) { Write-Host " - $r" -ForegroundColor DarkYellow }
Write-Host ''
if ($after.Errors.Count -eq 0) { Write-Host 'Result: parses cleanly.' -ForegroundColor Green }
else { Write-Host "Result: $($after.Errors.Count) parser error(s) remain. Review by hand." -ForegroundColor Red }
