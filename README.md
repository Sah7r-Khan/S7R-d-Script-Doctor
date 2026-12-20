# S7R-d Script Doctor

A best-effort checker and fixer for PowerShell scripts, by **S7R-d [Built Different]**. It uses PowerShell's own parser to find problems, applies a few conservative fixes, and writes a **new** file and a report. Your original is never touched.

```powershell
.\S7R-Doctor-Ultra.ps1 -FilePath .\broken.ps1
```

Options: `-OutputPath <file>`, `-RemoveDuplicates`, `-NoIndent`.

## What it fixes

- Missing closing braces at the end of the file (counted from parser tokens, so braces in strings and comments are ignored)
- Unterminated single-line strings, when the parser reports one
- `"$name: ..."` inside double-quoted strings, rewritten to `"${name}: ..."` (`$env:`, `$script:` and other scopes are left alone)
- Indentation (here-strings and block comments are not touched)

## What it only reports

- `"$(name)"` that runs a command called `name`
- Consecutive duplicate lines (delete them with `-RemoveDuplicates`)

It prints the parser error count before and after, so you can see whether the result is actually valid. It cannot repair logic errors, and appended braces go at the end of the file, which may not be where they belong.

## Status

Requires Windows PowerShell 5.1 or PowerShell 7. The script and `tests/Run-Tests.ps1` were written without access to a PowerShell runtime, so they have **not been run yet**. Run `tests/Run-Tests.ps1` once on your machine and open an issue if anything fails.
