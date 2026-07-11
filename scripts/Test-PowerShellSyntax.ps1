[CmdletBinding(DefaultParameterSetName = 'Path')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'Path')]
    [string]$Path,

    [Parameter(Mandatory = $true, ParameterSetName = 'Text')]
    [string]$ScriptText
)

$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$hasUtf8Bom = $false

if ($PSCmdlet.ParameterSetName -eq 'Path') {
    $resolved = (Resolve-Path -LiteralPath $Path).Path
    $bytes = [System.IO.File]::ReadAllBytes($resolved)
    $hasUtf8Bom = $bytes.Length -ge 3 -and
        $bytes[0] -eq 0xEF -and
        $bytes[1] -eq 0xBB -and
        $bytes[2] -eq 0xBF
    [void][System.Management.Automation.Language.Parser]::ParseFile(
        $resolved,
        [ref]$tokens,
        [ref]$errors
    )
} else {
    [void][System.Management.Automation.Language.Parser]::ParseInput(
        $ScriptText,
        [ref]$tokens,
        [ref]$errors
    )
}

if ($hasUtf8Bom) {
    Write-Warning 'UTF-8 BOM detected. Remove it before piping this script to a Linux interpreter.'
}

if ($errors.Count -gt 0) {
    $errors | ForEach-Object {
        [pscustomobject]@{
            Message = $_.Message
            Line = $_.Extent.StartLineNumber
            Column = $_.Extent.StartColumnNumber
            Text = $_.Extent.Text
        }
    } | Format-Table -AutoSize
    exit 1
}

[pscustomobject]@{
    Valid = $true
    TokenCount = $tokens.Count
    Utf8Bom = $hasUtf8Bom
    Source = if ($PSCmdlet.ParameterSetName -eq 'Path') { $resolved } else { '<text>' }
} | Format-List
