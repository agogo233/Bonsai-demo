# Verify the extracted offline runtime package.
# Usage: .\verify.ps1

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
$Failed = $false

function Check([string]$Label, [bool]$Condition) {
    if ($Condition) { Write-Host "[OK] $Label" -ForegroundColor Green }
    else { Write-Host "[FAIL] $Label" -ForegroundColor Red; $script:Failed = $true }
}

Write-Host "Verifying $Root" -ForegroundColor Cyan

Check "manifest.json" (Test-Path -LiteralPath (Join-Path $Root "manifest.json"))
if (Test-Path -LiteralPath (Join-Path $Root "manifest.json")) {
    try { Get-Content -Raw -LiteralPath (Join-Path $Root "manifest.json") | ConvertFrom-Json | Out-Null; Check "manifest.json is valid JSON" $true }
    catch { Check "manifest.json is valid JSON" $false }
}

foreach ($rel in @("python\python.exe", "uv.exe", "scripts\start_openwebui.ps1", "scripts\start_llama_server.ps1")) {
    Check $rel (Test-Path -LiteralPath (Join-Path $Root $rel))
}
foreach ($rel in @("wheelhouse\base\requirements.txt", "wheelhouse\webui\requirements.txt", "wheelhouse\jupyter\requirements.txt")) {
    Check $rel (Test-Path -LiteralPath (Join-Path $Root $rel))
}

$Hip = Join-Path $Root "bin\hip"
$Vulkan = Join-Path $Root "bin\vulkan"
$Cpu = Join-Path $Root "bin\cpu"
Check "part2: bin\hip or bin\vulkan or bin\cpu" ((Test-Path -LiteralPath (Join-Path $Hip "llama-server.exe")) -or (Test-Path -LiteralPath (Join-Path $Vulkan "llama-server.exe")) -or (Test-Path -LiteralPath (Join-Path $Cpu "llama-server.exe")))

if (Test-Path -LiteralPath (Join-Path $Hip "llama-server.exe")) {
    foreach ($dll in @("amdhip64_7.dll", "rocm_kpack.dll", "amd_comgr.dll")) {
        Check "bin\hip\$dll" (Test-Path -LiteralPath (Join-Path $Hip $dll))
    }
    Check "bin\hip gfx1100 rocblas kernel" ([bool](Get-ChildItem -Path (Join-Path $Hip "rocblas\library") -Filter "*gfx1100*" -File -ErrorAction SilentlyContinue | Select-Object -First 1))
}

Check "rocm\bin" (Test-Path -LiteralPath (Join-Path $Root "rocm\bin"))
$Bootstrapped = Test-Path -LiteralPath (Join-Path $Root ".bootstrap.json")
if (-not $Bootstrapped) {
    Write-Host "[INFO] Bootstrap not run yet (.bootstrap.json missing); checking package content only." -ForegroundColor DarkGray
} else {
    Check ".venv\Scripts\python.exe" (Test-Path -LiteralPath (Join-Path $Root ".venv\Scripts\python.exe"))
}
$OpenWebUI = if ($env:BONSAI_OPENWEBUI) { $env:BONSAI_OPENWEBUI } else { "1" }
if ($Bootstrapped -and $OpenWebUI -ne "0") {
    Check ".venv-webui\Scripts\open-webui.exe" (Test-Path -LiteralPath (Join-Path $Root ".venv-webui\Scripts\open-webui.exe"))
    $CodeInterpreter = if ($env:BONSAI_CODE_INTERPRETER) { $env:BONSAI_CODE_INTERPRETER } else { "1" }
    if ($CodeInterpreter -ne "0") {
        Check ".venv-jupyter\Scripts\jupyter.exe" (Test-Path -LiteralPath (Join-Path $Root ".venv-jupyter\Scripts\jupyter.exe"))
    }
}
foreach ($dll in @("amdhip64_7.dll", "rocm_kpack.dll", "amd_comgr.dll")) {
    Check "rocm\bin\$dll" (Test-Path -LiteralPath (Join-Path $Root "rocm\bin\$dll"))
}

if ($Failed) { exit 1 }
Write-Host ""
Write-Host "[OK] Runtime package looks complete." -ForegroundColor Green
