#Requires -Version 5.1
<#
.SYNOPSIS
    Build the Tobii Hub Windows installer.

.DESCRIPTION
    Builds the release executable, stages dist\windows with the Flutter engine,
    assets, ICU data, licence files and the Visual C++ runtime, then packs
    dist\Tobii-Hub-<version>-setup.exe with NSIS.

.PARAMETER EngineDir
    Directory with flutter_engine.dll (and flutter_engine.dll.lib).

.PARAMETER OutDir
    Base output directory, absolute or relative to the repository root.

.PARAMETER IcuData
    icudtl.dat to ship. Defaults to
    $env:FLUTTER_ROOT\bin\cache\artifacts\engine\windows-x64\icudtl.dat.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$EngineDir,
    [string]$OutDir = "dist",
    [string]$IcuData
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
. (Join-Path $PSScriptRoot "engine-license.ps1")
$EngineDir = (Resolve-Path $EngineDir).Path
if ([System.IO.Path]::IsPathRooted($OutDir)) {
    $DistRoot = $OutDir
} else {
    $DistRoot = Join-Path $RepoRoot $OutDir
}
New-Item -ItemType Directory -Force -Path $DistRoot | Out-Null

# 1. The engine import library is the `flutter_engine.dll.lib` name in the
#    embedder zip; the fork's build script links `flutter_engine.lib`.
$EngineDll = Join-Path $EngineDir "flutter_engine.dll"
if (-not (Test-Path $EngineDll)) {
    throw "flutter_engine.dll not found in $EngineDir"
}
$EngineLib = Join-Path $EngineDir "flutter_engine.lib"
if (-not (Test-Path $EngineLib)) {
    $ImportLib = Join-Path $EngineDir "flutter_engine.dll.lib"
    if (-not (Test-Path $ImportLib)) {
        throw "neither flutter_engine.lib nor flutter_engine.dll.lib found in $EngineDir"
    }
    Copy-Item $ImportLib $EngineLib
}

# 2. Build the Dart bundle and the release executable.
Push-Location (Join-Path $RepoRoot "example")
try {
    & flutter build bundle
    if ($LASTEXITCODE -ne 0) { throw "flutter build bundle failed" }
    $env:FLUTTER_ENGINE_LIB_DIR = $EngineDir
    & cargo build --release
    if ($LASTEXITCODE -ne 0) { throw "cargo build --release failed" }
} finally {
    Pop-Location
}

# 3. Version of the host crate.
$metadata = & cargo metadata --format-version 1 --no-deps `
    --manifest-path (Join-Path $RepoRoot "example\Cargo.toml") | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw "cargo metadata failed" }
$package = $metadata.packages | Where-Object { $_.name -eq "tobii-hub-example" } | Select-Object -First 1
if (-not $package) { throw "package tobii-hub-example not found in cargo metadata" }
$Version = $package.version

# 4. Stage the payload.
$Dist = Join-Path $DistRoot "windows"
if (Test-Path $Dist) { Remove-Item -Recurse -Force $Dist }
New-Item -ItemType Directory -Force -Path $Dist | Out-Null

Copy-Item (Join-Path $RepoRoot "example\target\release\tobii-hub.exe") $Dist
Copy-Item $EngineDll $Dist

if (-not $IcuData) {
    if (-not $env:FLUTTER_ROOT) {
        throw "FLUTTER_ROOT is not set; pass -IcuData <path to icudtl.dat>"
    }
    $IcuData = Join-Path $env:FLUTTER_ROOT "bin\cache\artifacts\engine\windows-x64\icudtl.dat"
}
if (-not (Test-Path $IcuData)) { throw "icudtl.dat not found: $IcuData" }
Copy-Item $IcuData $Dist

Copy-Item -Recurse (Join-Path $RepoRoot "example\build\flutter_assets") (Join-Path $Dist "flutter_assets")
Copy-Item (Join-Path $RepoRoot "LICENSE") $Dist
Copy-Item (Join-Path $RepoRoot "NOTICE") $Dist
# The installer redistributes the engine, so its licence text ships too.
Copy-Item (Resolve-EngineLicense -EngineDir $EngineDir) (Join-Path $Dist "Flutter-engine-LICENSE")

# 5. App-local Visual C++ runtime: both the Rust executable and
#    flutter_engine.dll import it, and a clean Windows install may lack the
#    redistributable.
$VsWhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $VsWhere)) {
    throw "vswhere.exe not found; install the Visual Studio Build Tools"
}
$Dumpbin = (& $VsWhere -latest -find "VC\Tools\MSVC\**\bin\Hostx64\x64\dumpbin.exe" |
    Sort-Object -Descending | Select-Object -First 1)
if (-not $Dumpbin) {
    # A Build Tools instance that vswhere cannot see (an incomplete install)
    # still provides dumpbin inside a vcvars64 environment.
    $OnPath = Get-Command dumpbin.exe -ErrorAction SilentlyContinue
    if ($OnPath) { $Dumpbin = $OnPath.Source }
}
if (-not $Dumpbin) { throw "dumpbin.exe not found via vswhere or PATH" }

$Dependencies = @()
foreach ($binary in @((Join-Path $Dist "tobii-hub.exe"), (Join-Path $Dist "flutter_engine.dll"))) {
    $output = & $Dumpbin /dependents $binary
    if ($LASTEXITCODE -ne 0) { throw "dumpbin /dependents failed for $binary" }
    $Dependencies += $output
}

$RuntimeDlls = @("msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll")
$Needed = $RuntimeDlls | Where-Object { $Dependencies -match [regex]::Escape($_) }
if ($Needed) {
    if ($env:VCToolsRedistDir) {
        # vcvars64 sets this; it points at VC\Redist\MSVC\<version>.
        $RedistDir = Join-Path $env:VCToolsRedistDir "x64\Microsoft.VC143.CRT"
    } else {
        $RedistFile = (& $VsWhere -latest -find "VC\Redist\MSVC\**\x64\Microsoft.VC143.CRT\vcruntime140.dll" |
            Sort-Object -Descending | Select-Object -First 1)
        if (-not $RedistFile) { throw "VC++ redistributable runtime not found via vswhere" }
        $RedistDir = Split-Path -Parent $RedistFile
    }
    if (-not (Test-Path $RedistDir)) { throw "VC++ runtime directory not found: $RedistDir" }
    foreach ($dll in $Needed) {
        $source = Join-Path $RedistDir $dll
        if (-not (Test-Path $source)) {
            throw "$dll is a dependency but is not present in $RedistDir"
        }
        Copy-Item $source $Dist
    }
}

# 6. Pack the installer.
$MakeNsis = Get-Command makensis.exe -ErrorAction SilentlyContinue
if ($MakeNsis) {
    $MakeNsis = $MakeNsis.Source
} else {
    foreach ($candidate in @(
            (Join-Path ${env:ProgramFiles(x86)} "NSIS\makensis.exe"),
            (Join-Path $env:ProgramFiles "NSIS\makensis.exe"))) {
        if (Test-Path $candidate) { $MakeNsis = $candidate; break }
    }
}
if (-not $MakeNsis) { throw "makensis.exe not found; install NSIS" }

$OutFile = Join-Path $DistRoot "Tobii-Hub-$Version-setup.exe"
& $MakeNsis "/DAPP_VERSION=$Version" "/DDIST_DIR=$Dist" "/DOUTFILE=$OutFile" `
    (Join-Path $RepoRoot "packaging\windows\tobii-hub.nsi")
if ($LASTEXITCODE -ne 0) { throw "makensis failed" }
if (-not (Test-Path $OutFile)) { throw "installer was not produced: $OutFile" }

Write-Host "installer: $OutFile"
