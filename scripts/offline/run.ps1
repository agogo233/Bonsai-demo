# Launch the Bonsai Windows offline runtime.
# Double-click start.cmd (bypasses the PowerShell execution policy), or:
# Usage: .\run.ps1 [-Backend auto|hip|vulkan|cpu] [-LlamaOnly] [-DownloadModel] [-NoBrowser]

param(
    [ValidateSet("auto", "hip", "vulkan", "cpu")]
    [string]$Backend = "auto",
    [switch]$LlamaOnly,
    [switch]$DownloadModel,
    [switch]$NoBrowser,
    [switch]$ForceBootstrap
)

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Info([string]$Message) { Write-Host "[OK] $Message" -ForegroundColor Green }
function Write-Warn([string]$Message) { Write-Host "[WARN] $Message" -ForegroundColor Yellow }
function Write-Err([string]$Message) { Write-Host "[ERR] $Message" -ForegroundColor Red }

$BonsaiModel = if ($env:BONSAI_MODEL) { $env:BONSAI_MODEL.ToUpperInvariant() } else { "27B" }
$BonsaiFamily = if ($env:BONSAI_FAMILY) { $env:BONSAI_FAMILY.ToLowerInvariant() } elseif ($BonsaiModel -eq "27B") { "bonsai25" } else { "bonsai2" }
if (-not $env:BONSAI_GGUF -and ($BonsaiFamily -ne "bonsai25" -or $BonsaiModel -ne "27B")) {
    Write-Err "This offline runtime is packaged for Bonsai 2.5 27B only (got $BonsaiFamily/$BonsaiModel)."
    Write-Host "  Use setup.ps1 for other families, or set BONSAI_GGUF to a custom model." -ForegroundColor Yellow
    exit 1
}

$OpenWebUI = if ($LlamaOnly) { "0" } elseif ($env:BONSAI_OPENWEBUI) { $env:BONSAI_OPENWEBUI } else { "1" }

$EnvNames = @("BONSAI_LLAMA_BACKEND", "BONSAI_OPENWEBUI", "BONSAI_NO_BROWSER", "PATH", "HIP_PATH", "ROCM_PATH", "HF_HOME")
$Saved = @{}
$SavedPresent = @{}
foreach ($n in $EnvNames) {
    if (Test-Path -LiteralPath "Env:$n") { $Saved[$n] = (Get-Item -LiteralPath "Env:$n").Value; $SavedPresent[$n] = $true }
    else { $SavedPresent[$n] = $false }
}
function Restore-RunEnv {
    foreach ($n in $SavedPresent.Keys) {
        if ($SavedPresent[$n]) { Set-Item -LiteralPath "Env:$n" -Value $Saved[$n] }
        else { Remove-Item -LiteralPath "Env:$n" -ErrorAction SilentlyContinue }
    }
}

try {
    $env:BONSAI_OPENWEBUI = $OpenWebUI
    if ($NoBrowser) { $env:BONSAI_NO_BROWSER = "1" }

    # Bootstrap is idempotent and also detects a moved/re-extracted runtime.
    & (Join-Path $Root "bootstrap.ps1") -Force:$ForceBootstrap
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    if ($BonsaiFamily -eq "bonsai25") {
        $ModelDir = Join-Path $Root "models\bonsai25-gguf\$BonsaiModel"
    } elseif ($BonsaiFamily -eq "bonsai2") {
        $ModelDir = Join-Path $Root "models\bonsai2-gguf\$BonsaiModel"
    } elseif ($BonsaiFamily -eq "ternary") {
        $ModelDir = Join-Path $Root "models\ternary-gguf\$BonsaiModel"
    } else {
        $ModelDir = Join-Path $Root "models\gguf\$BonsaiModel"
    }

    $ModelPresent = $false
    if ($env:BONSAI_GGUF) {
        $p = if ([IO.Path]::IsPathRooted($env:BONSAI_GGUF)) { $env:BONSAI_GGUF } else { Join-Path $Root $env:BONSAI_GGUF }
        $ModelPresent = Test-Path -LiteralPath $p -PathType Leaf
    } else {
        $ModelPresent = ([bool](Get-ChildItem -Path $ModelDir -Filter "*-PTQ1_0-mtp.gguf" -File -ErrorAction SilentlyContinue | Select-Object -First 1) -or
                         [bool](Get-ChildItem -Path $ModelDir -Filter "*-PQ2_0-mtp.gguf" -File -ErrorAction SilentlyContinue | Select-Object -First 1))
    }

    $MmprojPresent = $false
    if ($env:BONSAI_MMPROJ) {
        $m = if ([IO.Path]::IsPathRooted($env:BONSAI_MMPROJ)) { $env:BONSAI_MMPROJ } else { Join-Path $Root $env:BONSAI_MMPROJ }
        $MmprojPresent = Test-Path -LiteralPath $m -PathType Leaf
    } else {
        $MmprojPresent = [bool](Get-ChildItem -Path $ModelDir -Filter "*mmproj*.gguf" -File -ErrorAction SilentlyContinue | Select-Object -First 1)
    }

    if ($DownloadModel -and (-not $ModelPresent -or -not $MmprojPresent)) {
        $HfExe = Join-Path $Root ".venv\Scripts\hf.exe"
        if (-not (Test-Path -LiteralPath $HfExe)) { Write-Err "hf.exe missing; cannot download the model."; exit 1 }
        Write-Step "Downloading Bonsai 2.5 27B (PTQ1_0-mtp + mmproj) ..."
        if (-not $env:HF_HOME) { $env:HF_HOME = Join-Path $Root ".hf_cache" }
        & $HfExe download prism-ml/Ternary-Bonsai-2.5-27B-GGUF `
            --revision 28a7093cc25bc151cc2b284c5570f12ce343fdcf `
            --local-dir $ModelDir `
            --include "Ternary-Bonsai-2.5-27B-PTQ1_0-mtp.gguf" `
            --include "Ternary-Bonsai-2.5-27B-mmproj-Q8_0.gguf"
        if ($LASTEXITCODE -ne 0) { Write-Err "Model download failed."; exit 1 }
        $ModelPresent = $true
        $MmprojPresent = $true
    }

    if (-not $ModelPresent) {
        Write-Err "Model not found in $ModelDir"
        Write-Host ""
        Write-Host "  Initialize the runtime first, then download the model:" -ForegroundColor Yellow
        $downloadHint = @'
    .\bootstrap.ps1
    $env:HF_ENDPOINT = "https://hf-mirror.com"
    .\.venv\Scripts\hf.exe download prism-ml/Ternary-Bonsai-2.5-27B-GGUF `
      --revision 28a7093cc25bc151cc2b284c5570f12ce343fdcf `
      --local-dir __MODELDIR__ `
      --include "Ternary-Bonsai-2.5-27B-PTQ1_0-mtp.gguf" `
      --include "Ternary-Bonsai-2.5-27B-mmproj-Q8_0.gguf"
'@
        Write-Host $downloadHint.Replace("__MODELDIR__", $ModelDir) -ForegroundColor Yellow
        Write-Host ""
        Write-Host "  Or re-run with -DownloadModel." -ForegroundColor Yellow
        exit 1
    }
    if (-not $MmprojPresent) { Write-Warn "Vision projector missing; image input will be unavailable." }

    $HipDir = Join-Path $Root "bin\hip"
    $VulkanDir = Join-Path $Root "bin\vulkan"
    $CpuDir = Join-Path $Root "bin\cpu"
    $HasHip = Test-Path -LiteralPath (Join-Path $HipDir "llama-server.exe")
    $HasVulkan = Test-Path -LiteralPath (Join-Path $VulkanDir "llama-server.exe")
    $HasCpu = Test-Path -LiteralPath (Join-Path $CpuDir "llama-server.exe")

    $IsAmd = $false
    try {
        $IsAmd = [bool](Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match "AMD|Radeon" } | Select-Object -First 1)
    } catch {}

    if ($Backend -eq "auto") {
        if ($IsAmd -and $HasHip) { $Backend = "hip" }
        elseif ($HasVulkan) { $Backend = "vulkan" }
        elseif ($HasCpu) { $Backend = "cpu" }
        elseif ($HasHip) { $Backend = "hip" }
        else { Write-Err "No llama-server found; extract part2 into the same folder."; exit 1 }
    }

    switch ($Backend) {
        "hip" { if (-not $HasHip) { Write-Err "bin\hip missing; extract part2."; exit 1 } }
        "vulkan" { if (-not $HasVulkan) { Write-Err "bin\vulkan missing; extract part2."; exit 1 } }
        "cpu" { if (-not $HasCpu) { Write-Err "bin\cpu missing; extract part2."; exit 1 } }
    }

    $RoCmBin = Join-Path $Root "rocm\bin"
    $PathParts = @()
    if (Test-Path -LiteralPath $RoCmBin) { $PathParts += $RoCmBin }
    foreach ($d in @($HipDir, $VulkanDir, $CpuDir)) { if (Test-Path -LiteralPath $d) { $PathParts += $d } }
    $env:PATH = ($PathParts -join ";") + ";" + $env:PATH
    if (Test-Path -LiteralPath $RoCmBin) {
        $env:HIP_PATH = $Root + "\rocm"
        $env:ROCM_PATH = $Root + "\rocm"
    }

    if ($Backend -eq "hip") {
        foreach ($dll in @("amdhip64_7.dll", "rocm_kpack.dll", "amd_comgr.dll")) {
            if (-not (Test-Path -LiteralPath (Join-Path $HipDir $dll))) {
                Write-Warn "HIP runtime DLL missing next to llama-server.exe: $dll"
            }
        }
    }

    $env:BONSAI_LLAMA_BACKEND = $Backend
    Write-Info "Backend: $Backend"

    if ($OpenWebUI -eq "0") {
        & (Join-Path $Root "scripts\start_llama_server.ps1")
    } else {
        & (Join-Path $Root "scripts\start_openwebui.ps1")
    }
    $code = $LASTEXITCODE
} finally {
    Restore-RunEnv
}
exit $code
