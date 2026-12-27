$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
    foreach ($target in 'prepare', 'windows', 'android') {
        python scripts/build_client.py $target
        if ($LASTEXITCODE -ne 0) { throw "Build failed for $target" }
    }
} finally {
    Pop-Location
}
