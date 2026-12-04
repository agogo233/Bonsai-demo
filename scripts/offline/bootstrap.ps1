# Offline runtime bootstrap. Creates venvs at the actual extraction path and
# installs only from the bundled wheelhouses. No network access required.
#
# Usage: .\bootstrap.ps1 [-Force]

param([switch]$Force)

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
. (Join-Path $Root "scripts\env_bundles.ps1")

$Uv = Join-Path $Root "uv.exe"
$Python = Join-Path $Root "python\python.exe"
$StampPath = Join-Path $Root ".bootstrap.json"

if (-not (Test-Path -LiteralPath $Uv -PathType Leaf)) { throw "uv.exe missing from runtime package." }
if (-not (Test-Path -LiteralPath $Python -PathType Leaf)) { throw "python\python.exe missing from runtime package." }
if (-not (Test-Path -LiteralPath (Join-Path $Root "manifest.json"))) { throw "manifest.json missing; incomplete extraction?" }

$BonsaiOpenWebUI = if ($env:BONSAI_OPENWEBUI) { $env:BONSAI_OPENWEBUI } else { "1" }
$BonsaiCodeInterpreter = if ($env:BONSAI_CODE_INTERPRETER) { $env:BONSAI_CODE_INTERPRETER } else { "1" }
$DesiredWebUI = ($BonsaiOpenWebUI -ne "0")
$DesiredCode = ($DesiredWebUI -and $BonsaiCodeInterpreter -ne "0")

$ManifestHash = (Get-FileHash -LiteralPath (Join-Path $Root "manifest.json") -Algorithm SHA256).Hash
$NeedsBootstrap = $Force
$BootExit = 0
if (-not $Force -and (Test-Path -LiteralPath $StampPath)) {
    try {
        $stamp = Get-Content -Raw -LiteralPath $StampPath | ConvertFrom-Json
        if ($stamp.root -ne $Root) {
            Write-Host "[WARN] Runtime was moved since bootstrap; rebuilding environments." -ForegroundColor Yellow
            $NeedsBootstrap = $true
            $Force = $true
        } elseif ($stamp.manifest_sha256 -ne $ManifestHash) {
            Write-Host "[WARN] Runtime manifest changed; rebuilding environments." -ForegroundColor Yellow
            $NeedsBootstrap = $true
            $Force = $true
        } elseif (([bool]$stamp.openwebui -ne $DesiredWebUI) -or ([bool]$stamp.code_interpreter -ne $DesiredCode)) {
            Write-Host "[WARN] Requested runtime features changed; updating environments." -ForegroundColor Yellow
            $NeedsBootstrap = $true
        }
    } catch { $NeedsBootstrap = $true }
} else {
    $NeedsBootstrap = $true
}

if (-not $NeedsBootstrap) {
    Write-Host "[OK] Offline environment already initialized." -ForegroundColor Green
    exit 0
}

function New-OfflineVenv([string]$Dir) {
    if ($Force -and (Test-Path -LiteralPath $Dir)) { Remove-Item -LiteralPath $Dir -Recurse -Force }
    if ((Test-Path -LiteralPath $Dir) -and -not (Test-Path -LiteralPath (Join-Path $Dir "Scripts\python.exe"))) {
        Remove-Item -LiteralPath $Dir -Recurse -Force
    }
    if (-not (Test-Path -LiteralPath $Dir)) {
        Write-Host "==> Creating $Dir ..." -ForegroundColor Cyan
        & $Uv venv $Dir --python $Python
        if ($LASTEXITCODE -ne 0) { throw "uv venv failed for $Dir" }
    }
}

function Install-Offline([string]$VenvPython, [string]$Bundle, [string[]]$ImportCheck) {
    $wh = Join-Path $Root "wheelhouse\$Bundle"
    $req = Join-Path $wh "requirements.txt"
    if (-not (Test-Path -LiteralPath $req)) { throw "Missing wheelhouse\$Bundle\requirements.txt (part1 incomplete?)" }
    Write-Host "==> Installing $Bundle offline ..." -ForegroundColor Cyan
    Install-BonsaiWheelhouse -UvExe $Uv -VenvPython $VenvPython -WheelhouseDir $wh -RequirementsFile $req
    if ($ImportCheck -and $ImportCheck.Count -gt 0) {
        $code = "import " + ($ImportCheck -join ", ")
        & $VenvPython -c $code
        if ($LASTEXITCODE -ne 0) { throw "Import check failed for $Bundle" }
    }
}

$EnvNames = @("UV_CACHE_DIR", "UV_OFFLINE", "UV_PYTHON_DOWNLOADS", "MPLBACKEND")
$Saved = @{}
$SavedPresent = @{}
foreach ($n in $EnvNames) {
    if (Test-Path -LiteralPath "Env:$n") { $Saved[$n] = (Get-Item -LiteralPath "Env:$n").Value; $SavedPresent[$n] = $true }
    else { $SavedPresent[$n] = $false }
}
function Restore-BootstrapEnv {
    foreach ($n in $SavedPresent.Keys) {
        if ($SavedPresent[$n]) { Set-Item -LiteralPath "Env:$n" -Value $Saved[$n] }
        else { Remove-Item -LiteralPath "Env:$n" -ErrorAction SilentlyContinue }
    }
}

try {
    $env:UV_CACHE_DIR = Join-Path $Root ".cache\uv"
    $env:UV_OFFLINE = "1"
    $env:UV_PYTHON_DOWNLOADS = "never"
    $env:MPLBACKEND = "Agg"
    New-Item -ItemType Directory -Path $env:UV_CACHE_DIR -Force | Out-Null

    New-OfflineVenv (Join-Path $Root ".venv")
    Install-Offline (Join-Path $Root ".venv\Scripts\python.exe") "base" @("huggingface_hub", "certifi")

    if ($DesiredWebUI) {
        New-OfflineVenv (Join-Path $Root ".venv-webui")
        Install-Offline (Join-Path $Root ".venv-webui\Scripts\python.exe") "webui" @("open_webui")
        if ($DesiredCode) {
            New-OfflineVenv (Join-Path $Root ".venv-jupyter")
            Install-Offline (Join-Path $Root ".venv-jupyter\Scripts\python.exe") "jupyter" @("jupyter_server", "matplotlib", "pandas", "numpy", "scipy", "sympy", "yfinance", "PIL")
        }
    }

    $stamp = [ordered]@{
        root             = $Root
        manifest_sha256  = $ManifestHash
        created_at       = (Get-Date).ToString("o")
        openwebui        = $DesiredWebUI
        code_interpreter = $DesiredCode
    }
    $stamp | ConvertTo-Json | Set-Content -LiteralPath $StampPath -Encoding utf8
    Write-Host ""
    Write-Host "[OK] Offline environment ready." -ForegroundColor Green
    Write-Host "     Next: start.cmd (or .\run.ps1)" -ForegroundColor Green
} catch {
    Write-Host "[ERR] Bootstrap failed: $($_.Exception.Message)" -ForegroundColor Red
    $BootExit = 1
} finally {
    Restore-BootstrapEnv
}
exit $BootExit
