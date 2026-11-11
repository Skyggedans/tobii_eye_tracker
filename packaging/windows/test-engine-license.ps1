# Tests for engine-license.ps1. Run with: powershell -File test-engine-license.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'engine-license.ps1')

$script:failed = 0
function Fail($message) {
    Write-Host "FAIL: $message"
    $script:failed = 1
}

$tmp = Join-Path $env:TEMP ([guid]::NewGuid().ToString())
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
try {
    $archive = Join-Path $tmp 'archive'
    New-Item -ItemType Directory -Force -Path $archive | Out-Null
    Set-Content -Path (Join-Path $archive 'LICENSE.embedder-archive.md') -Value 'x'
    $got = Resolve-EngineLicense -EngineDir $archive
    if ($got -ne (Join-Path $archive 'LICENSE.embedder-archive.md')) {
        Fail "archive layout: got '$got'"
    }

    $plain = Join-Path $tmp 'plain'
    New-Item -ItemType Directory -Force -Path $plain | Out-Null
    Set-Content -Path (Join-Path $plain 'LICENSE') -Value 'x'
    $got = Resolve-EngineLicense -EngineDir $plain
    if ($got -ne (Join-Path $plain 'LICENSE')) {
        Fail "plain layout: got '$got'"
    }

    $both = Join-Path $tmp 'both'
    New-Item -ItemType Directory -Force -Path $both | Out-Null
    Set-Content -Path (Join-Path $both 'LICENSE') -Value 'x'
    Set-Content -Path (Join-Path $both 'LICENSE.embedder-archive.md') -Value 'x'
    $got = Resolve-EngineLicense -EngineDir $both
    if ($got -ne (Join-Path $both 'LICENSE.embedder-archive.md')) {
        Fail "both names: got '$got'"
    }

    $neither = Join-Path $tmp 'neither'
    New-Item -ItemType Directory -Force -Path $neither | Out-Null
    $threw = $false
    try {
        Resolve-EngineLicense -EngineDir $neither | Out-Null
    } catch {
        $threw = $true
        if ($_.Exception.Message -notmatch 'LICENSE\.embedder-archive\.md') {
            Fail "neither: message does not name the file: $($_.Exception.Message)"
        }
    }
    if (-not $threw) {
        Fail 'neither: no exception'
    }
} finally {
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}

if ($failed) { exit 1 }
Write-Host 'ok: engine licence resolved from either name; none refused'
