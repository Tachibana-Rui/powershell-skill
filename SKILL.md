---
name: powershell-skill
description: Execute, compose, debug, and review PowerShell commands reliably on Windows, preferring PowerShell 7 (`pwsh`) over Windows PowerShell 5.1. Cover native executables, paths, pipelines, HTTP requests, JSON, SSH, and PowerShell-to-Bash/Python handoffs. Use whenever Codex runs shell commands in PowerShell, translates Bash examples to Windows, diagnoses parser or quoting failures, automates Windows files/processes, or sends scripts to Linux hosts over SSH.
---

# PowerShell Skill

## Establish the runtime

1. Detect `pwsh` first and use it when available. Prefer PowerShell 7+ (`PSEdition = Core`) for all new commands and scripts.
2. Fall back to `powershell.exe` only when `pwsh` is unavailable or the task explicitly requires Windows PowerShell 5.1 compatibility.
3. State which runtime executes a command when version-sensitive behavior matters. Inspect `$PSVersionTable.PSVersion` and `$PSVersionTable.PSEdition` before relying on version-specific behavior.
4. Assume the command is parsed by PowerShell, not Bash or `cmd.exe`. Prefer PowerShell-native commands and syntax; invoke another shell only when its semantics are required.
5. Set the tool working directory explicitly instead of repeatedly using `Set-Location`.

```powershell
if (Get-Command pwsh -ErrorAction SilentlyContinue) {
    pwsh -NoProfile -Command '$PSVersionTable.PSVersion; $PSVersionTable.PSEdition'
} else {
    powershell.exe -NoProfile -Command '$PSVersionTable.PSVersion; $PSVersionTable.PSEdition'
}
```

Use `pwsh -NoProfile -File .\task.ps1` for standalone scripts. Keep scripts compatible with 5.1 only when that compatibility is a stated requirement; otherwise use PowerShell 7 behavior intentionally and document it.

## Build commands safely

- Prefer single-quoted strings for literal text.
- Use double quotes only when PowerShell interpolation is intended.
- Use `-LiteralPath` for paths discovered at runtime or containing wildcard characters.
- Build paths with `Join-Path`; do not manually concatenate separators.
- Pass native arguments as an array when values are dynamic. Never construct one large command string and evaluate it with `Invoke-Expression`.
- Quote URIs containing `&`, `?`, or `#`.
- Parenthesize expressions passed as one parameter, such as `Select-Object -Index (100..170)`.
- Verify a producer returned data before passing its result to a consumer.
- Prefer `rg`/`rg --files` for searching; fall back only if unavailable.

## Handle errors deliberately

Use `$ErrorActionPreference = 'Stop'` or `-ErrorAction Stop` for cmdlets whose failure must stop the operation. After a native executable, inspect `$LASTEXITCODE`; `$?` alone loses detail and does not make native stderr terminating.

```powershell
$ErrorActionPreference = 'Stop'
& git @('status', '--short')
if ($LASTEXITCODE -ne 0) {
    throw "git failed with exit code $LASTEXITCODE"
}
```

Treat nonzero exit codes according to the program contract. For example, search tools may use a nonzero code for “no matches”; distinguish that state from execution failure before continuing.

## Translate Bash patterns

Do not paste Bash heredocs, redirections, substitutions, or chaining operators into Windows PowerShell without translation.

```powershell
# Feed an inline Python program without Bash's << syntax.
@'
print("hello")
'@ | python -

# Quote a URI so & remains data.
Invoke-RestMethod -Uri 'http://127.0.0.1:8080/api/top?k=3&minutes=60&direction=all'
```

Use `; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }` when a later step must run only after a native command succeeds. PowerShell 7 supports `&&` and `||`; avoid them only when the script must also run in Windows PowerShell 5.1.

## Cross the SSH boundary

Avoid nesting a complex Bash or Python program inside a double-quoted `ssh "..."` argument. PowerShell may expand `$name`, `$()`, quotes, and backticks before the remote shell sees them.

For a nontrivial remote program:

1. Put the remote script in a single-quoted here-string.
2. Keep the terminators at the start of their lines with no indentation.
3. Encode the text as UTF-8 **without BOM**.
4. Pipe bytes or a BOM-free temporary file to `ssh host 'bash -s'` or the required interpreter.
5. Pass secrets through a protected environment/config mechanism, not by interpolating them into the command or logging them.

```powershell
$remote = @'
set -euo pipefail
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
printf '%s\n' 'remote shell expands this script'
'@

$previousOutputEncoding = $OutputEncoding
try {
    $OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $remote | & ssh host 'bash -s'
    if ($LASTEXITCODE -ne 0) { throw "Remote script failed: $LASTEXITCODE" }
} finally {
    $OutputEncoding = $previousOutputEncoding
}
```

Prefer uploading a script and invoking it when quoting would otherwise span PowerShell, SSH, Bash, JSON, and Python. Keep each parser boundary visible.

## Protect secrets and output

- Never embed tokens, passwords, private keys, or cookies directly in a command string.
- Never print configuration lines that contain secrets as a verification step.
- Redact secrets from diagnostics already captured in logs.
- Use `SecureString`/credential stores where supported, environment variables only for short-lived process scope, and restrictive temporary files when a target tool requires a file.
- Report fingerprints, presence, length, or status instead of secret values.

## Perform filesystem mutations safely

- Inspect and resolve source and destination paths before recursive delete or move operations.
- Confirm resolved targets remain inside the intended workspace or explicitly named directory.
- Keep the operation in PowerShell; do not enumerate paths in PowerShell and pass them to another shell for deletion.
- Use `Remove-Item`, `Move-Item`, and `Copy-Item` with `-LiteralPath`.
- Preserve unrelated user changes in a dirty worktree.

## Validate before execution

Run `scripts/Test-PowerShellSyntax.ps1` on substantial `.ps1` files before executing them. This checks parser errors without running the script and reports a UTF-8 BOM, which is especially important before sending content to Linux.

```powershell
pwsh -NoProfile -File scripts/Test-PowerShellSyntax.ps1 -Path .\task.ps1
```

If `pwsh` is unavailable, use `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ...` and treat the result as a 5.1 compatibility check.

For detailed failure patterns and corrected examples, read [references/pitfalls.md](references/pitfalls.md). Read it whenever the command crosses shell boundaries, passes complex native arguments, or fails at parse/binding time.

## Completion checklist

Before reporting success:

1. Check the cmdlet result or native exit code.
2. Verify the intended artifact/state with a separate read-only command.
3. Avoid treating partial output followed by an error as success.
4. State what was verified and identify any remaining external blocker.
