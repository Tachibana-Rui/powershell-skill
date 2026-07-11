# PowerShell pitfalls and recovery patterns

## Contents

- Parser mismatches
- Quoting and interpolation
- Native executables
- Parameter binding and pipelines
- Paths and discovery
- Encoding and remote execution
- Error and verification discipline
- Secret handling

## Parser mismatches

### Bash heredoc pasted into PowerShell

Bad:

```powershell
python - <<'PY'
print('hello')
PY
```

PowerShell interprets `<` itself and raises a parser error. Pipe a single-quoted here-string instead:

```powershell
@'
print('hello')
'@ | python -
```

### Unquoted query string

Bad:

```powershell
Invoke-RestMethod -Uri http://localhost/api?k=3&minutes=60
```

PowerShell parses `&` as syntax. Quote the entire URI:

```powershell
Invoke-RestMethod -Uri 'http://localhost/api?k=3&minutes=60'
```

### Shell-specific chaining

Windows PowerShell 5.1 does not support `&&` and `||` as pipeline-chain operators. Run the first native command, inspect `$LASTEXITCODE`, then decide whether to continue.

## Quoting and interpolation

### Local expansion inside an SSH command

Bad:

```powershell
ssh host "tmp=$(mktemp); echo $tmp"
```

PowerShell attempts to evaluate `$(mktemp)` and `$tmp` locally. For a short literal command use single quotes. For a multiline program, pipe or upload a script.

### Excessive nested quoting

Avoid placing JSON inside Python inside Bash inside a double-quoted PowerShell argument. A parse failure at any layer can surface as an unrelated error such as an unterminated remote quote or PowerShell trying to parse Python method calls.

Split the operation:

1. Construct structured data with `ConvertTo-Json`.
2. Save or pipe one script across the boundary.
3. Invoke one remote interpreter explicitly.
4. Validate each stage independently.

### Here-string terminators

Place `'@` or `"@` at the beginning of a line with no leading spaces. When a remote heredoc is inside the here-string, also keep its terminator unindented and exclude accidental trailing text.

## Native executables

### Prefer PowerShell 7 for new work

Detect and use `pwsh` before `powershell.exe`. PowerShell 7 offers current language features, cross-platform behavior, and improved native-command argument passing. Run scripts with `pwsh -NoProfile -File .\script.ps1` unless Windows PowerShell 5.1 compatibility is explicitly required.

Do not silently use PowerShell 7-only syntax in a script advertised as 5.1-compatible. If compatibility is required, test under both runtimes. In particular, `&&` and `||` are available in PowerShell 7 but are parser errors in Windows PowerShell 5.1.

### Empty arguments

Native argument passing differs between Windows PowerShell 5.1 and PowerShell 7. Empty values such as `ssh-keygen -N ''` can disappear or be re-tokenized in 5.1. Prefer PowerShell 7, then a tool-native noninteractive option, a temporary config/input file, or explicitly tested native-argument settings. Verify the actual result rather than retrying increasingly complicated quoting.

### Aliases versus executables

On Windows, `curl` can resolve to a PowerShell alias in older environments. Use `Invoke-RestMethod`/`Invoke-WebRequest` for PowerShell semantics or `curl.exe` when curl semantics are required. Check with `Get-Command curl -All`.

### Exit codes

Cmdlet failures and native failures use different mechanisms. Use terminating errors for cmdlets and `$LASTEXITCODE` for native programs. Some tools intentionally return nonzero for a valid negative result; consult their contract.

## Parameter binding and pipelines

### Range expression passed without parentheses

Bad:

```powershell
Get-Content .\app.ps1 | Select-Object -Index 100..170
```

Correct:

```powershell
Get-Content -LiteralPath .\app.ps1 | Select-Object -Index (100..170)
```

### Array passed to a scalar parameter

Do not assume comma-separated values bind to a parameter typed as one string. Iterate explicitly:

```powershell
'host-a', 'host-b' | ForEach-Object {
    Resolve-DnsName -Name $_ -ErrorAction SilentlyContinue
}
```

### Empty producer causes a second failure

Bad:

```powershell
$file = rg -l 'needle' . | Select-Object -First 1
Get-Content $file
```

Correct:

```powershell
$files = @(rg -l 'needle' .)
if ($LASTEXITCODE -gt 1) { throw "rg failed: $LASTEXITCODE" }
if ($files.Count -eq 0) { throw 'No matching file found' }
Get-Content -LiteralPath $files[0]
```

## Paths and discovery

Do not guess filenames such as `docker-compose.yml` when the repository may use `compose.yaml`. Discover candidates first with `rg --files` or `Get-ChildItem`, then validate with `Test-Path -LiteralPath`.

JSON-encoded logs escape backslashes. Searching raw JSON for an exact Windows path can fail even though the decoded field matches. Prefer parsing JSON and inspecting its path field; otherwise search a stable basename and validate decoded results.

## Encoding and remote execution

Windows PowerShell 5.1 commonly writes UTF-8 with a BOM. Linux can interpret the leading BOM as part of the first command, producing errors such as `﻿set: command not found`, or causing a rules/config parser to reject its first token.

Write cross-platform text explicitly without BOM:

```powershell
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($path, $content, $utf8NoBom)
```

Do not assume that piping a here-string to `ssh` preserves the desired encoding. For fragile operations, create a BOM-free temporary file, inspect its first bytes, then transmit it. Remove the temporary file in a `finally` block.

A pipeline cannot provide the same stdin simultaneously to a program and its embedded script. For example, `curl ... | python3 - <<'PY'` asks Python to read both the program and JSON payload from stdin. Use `python3 -c '...'`, save the response to a file, or pass the program as a file.

## Error and verification discipline

Do not infer success from partial output. A script may complete several API calls and then fail on its last line, leaving remote state changed. Make mutation steps idempotent where possible, stop on failure, and verify final state separately.

Distinguish these classes before retrying:

- Parser error: fix PowerShell syntax before invoking anything.
- Parameter-binding error: inspect the cmdlet signature with `Get-Help` or `Get-Command`.
- Authentication failure: stop repeated operational probes and fix credentials/authorization.
- Timeout/network failure: test DNS, route, and endpoint connectivity separately.
- Remote interpreter error: capture the exact remote script and run a syntax check there.
- Application failure: preserve logs and avoid disguising it as a shell issue.

## Secret handling

Never place a real token directly in a recorded command, URI, header literal, or diagnostic output. Command histories and agent session logs can retain both commands and stdout.

Prefer this order:

1. Use the platform credential/secret store.
2. Pass a credential object or secure input supported by the tool.
3. Use a process-scoped environment variable without printing it.
4. Use a restrictive, short-lived file and delete it in `finally`.

Verify only that a secret is configured or accepted. If a historical log already contains a secret, recommend rotating it; redaction does not invalidate an exposed credential.
