# The engine licence text that must ship wherever the Flutter engine is
# redistributed. Official embedder archives name it LICENSE.embedder-archive.md;
# an engine directory assembled another way has LICENSE.
function Resolve-EngineLicense {
    param(
        [Parameter(Mandatory = $true)][string]$EngineDir
    )
    foreach ($name in @('LICENSE.embedder-archive.md', 'LICENSE')) {
        $candidate = Join-Path $EngineDir $name
        if (Test-Path $candidate) { return $candidate }
    }
    throw "missing engine licence: neither LICENSE.embedder-archive.md nor LICENSE exists in $EngineDir"
}
