# Shared helpers for offline Python dependency bundles.
# Sourced by setup.ps1 and by the generated offline runtime's bootstrap.ps1.

function Resolve-BonsaiBundlePath {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }

    $resolved = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).Path
    if (Test-Path -LiteralPath $resolved -PathType Container) { return $resolved }

    if ($resolved -notmatch '\.zip$') {
        throw "BONSAI_ENV_BUNDLE_PATH must be a directory or .zip: $resolved"
    }

    $dest = Join-Path (Split-Path $resolved -Parent) (".bonsai-env-" + [IO.Path]::GetFileNameWithoutExtension($resolved))
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Expand-Archive -LiteralPath $resolved -DestinationPath $dest -Force
    return $dest
}

function Assert-BonsaiBundleLayout {
    param(
        [Parameter(Mandatory = $true)][string]$BundleRoot,
        [string[]]$RequiredDirs = @("wheelhouse\base")
    )

    if (-not (Test-Path -LiteralPath $BundleRoot -PathType Container)) {
        throw "Bundle root not found: $BundleRoot"
    }
    foreach ($rel in $RequiredDirs) {
        $p = Join-Path $BundleRoot $rel
        if (-not (Test-Path -LiteralPath $p -PathType Container)) {
            throw "Bundle is missing $rel (incomplete extraction?)"
        }
    }
    $manifest = Join-Path $BundleRoot "manifest.json"
    if (Test-Path -LiteralPath $manifest) {
        try { Get-Content -Raw -LiteralPath $manifest | ConvertFrom-Json | Out-Null } catch {
            throw "Bundle manifest.json is not valid JSON: $_"
        }
    }
}

function Install-BonsaiWheelhouse {
    param(
        [Parameter(Mandatory = $true)][string]$UvExe,
        [Parameter(Mandatory = $true)][string]$VenvPython,
        [Parameter(Mandatory = $true)][string]$WheelhouseDir,
        [Parameter(Mandatory = $true)][string]$RequirementsFile
    )

    if (-not (Test-Path -LiteralPath $UvExe -PathType Leaf)) { throw "uv.exe not found: $UvExe" }
    if (-not (Test-Path -LiteralPath $VenvPython -PathType Leaf)) { throw "venv python not found: $VenvPython" }
    if (-not (Test-Path -LiteralPath $WheelhouseDir -PathType Container)) { throw "wheelhouse not found: $WheelhouseDir" }
    if (-not (Test-Path -LiteralPath $RequirementsFile -PathType Leaf)) { throw "requirements file not found: $RequirementsFile" }

    & $UvExe pip install --python $VenvPython --offline --no-index --no-build `
        --find-links $WheelhouseDir -r $RequirementsFile
    if ($LASTEXITCODE -ne 0) {
        throw "Offline install failed from $WheelhouseDir"
    }
}
