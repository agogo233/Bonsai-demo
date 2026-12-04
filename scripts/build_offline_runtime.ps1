# Stage and split the Windows AMD offline runtime package.
# Inputs are prepared by .github/workflows/build-offline-runtime.yml.
param(
    [Parameter(Mandatory = $true)][string]$StageRoot,
    [Parameter(Mandatory = $true)][string]$RepoRoot,
    [Parameter(Mandatory = $true)][string]$PythonDir,
    [Parameter(Mandatory = $true)][string]$UvExe,
    [Parameter(Mandatory = $true)][string]$WheelhouseRoot,
    [Parameter(Mandatory = $true)][string]$HipZip,
    [string]$VulkanZip,
    [string]$CpuZip,
    [Parameter(Mandatory = $true)][string]$RoCmCoreWheel,
    [string]$LlamaTag = "prism-b12220-41c86f7",
    [string]$RocmVersion = "7.14.0",
    [string]$Revision = (Get-Date -Format "yyyyMMdd")
)

$ErrorActionPreference = "Stop"
$SevenZip = (Get-Command 7z -ErrorAction Stop).Source
$Part1 = Join-Path $StageRoot "part1"
$Part2 = Join-Path $StageRoot "part2"
$OutDir = Join-Path $StageRoot "out"
$TmpRoCm = Join-Path $StageRoot "rocm-wheel"

if (Test-Path -LiteralPath $StageRoot) { Remove-Item -LiteralPath $StageRoot -Recurse -Force }
foreach ($d in @($Part1, $Part2, $OutDir, $TmpRoCm)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }

function Copy-Tree([string]$From, [string]$To) {
    if (-not (Test-Path -LiteralPath $From)) { throw "Missing input: $From" }
    New-Item -ItemType Directory -Path $To -Force | Out-Null
    Copy-Item -Path (Join-Path $From "*") -Destination $To -Recurse -Force
}

# part1: Python + deps + scripts
Copy-Tree $PythonDir (Join-Path $Part1 "python")
Copy-Item -LiteralPath $UvExe -Destination (Join-Path $Part1 "uv.exe") -Force
foreach ($bundle in @("base", "webui", "jupyter")) {
    $src = Join-Path $WheelhouseRoot $bundle
    if (-not (Test-Path -LiteralPath (Join-Path $src "requirements.txt"))) { throw "Missing wheelhouse $bundle" }
    Copy-Tree $src (Join-Path $Part1 "wheelhouse\$bundle")
}
Copy-Tree (Join-Path $RepoRoot "scripts") (Join-Path $Part1 "scripts")
foreach ($f in @("bootstrap.ps1", "run.ps1", "verify.ps1")) {
    Copy-Item -LiteralPath (Join-Path $RepoRoot "scripts\offline\$f") -Destination (Join-Path $Part1 $f) -Force
}
Copy-Item -LiteralPath (Join-Path $RepoRoot "scripts\offline\README.txt") -Destination (Join-Path $Part1 "README.txt") -Force
Copy-Item -LiteralPath (Join-Path $RepoRoot "scripts\offline\start.cmd") -Destination (Join-Path $Part1 "start.cmd") -Force
Copy-Item -LiteralPath (Join-Path $RepoRoot "THIRD_PARTY_NOTICES.txt") -Destination (Join-Path $Part1 "THIRD_PARTY_NOTICES.txt") -Force
if (Test-Path -LiteralPath (Join-Path $RepoRoot "LICENSE")) {
    Copy-Item -LiteralPath (Join-Path $RepoRoot "LICENSE") -Destination (Join-Path $Part1 "LICENSE") -Force
}

# part2: binaries + HIP runtime
& $SevenZip x $HipZip "-o$(Join-Path $Part2 'bin\hip')" -y | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to extract HIP zip" }
if ($VulkanZip -and (Test-Path -LiteralPath $VulkanZip)) {
    & $SevenZip x $VulkanZip "-o$(Join-Path $Part2 'bin\vulkan')" -y | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to extract Vulkan zip" }
}
if ($CpuZip -and (Test-Path -LiteralPath $CpuZip)) {
    & $SevenZip x $CpuZip "-o$(Join-Path $Part2 'bin\cpu')" -y | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to extract CPU zip" }
}

& $SevenZip x $RoCmCoreWheel "-o$TmpRoCm" -y | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to extract TheRock core wheel" }
$RoCmDst = Join-Path $Part2 "rocm\bin"
New-Item -ItemType Directory -Path $RoCmDst -Force | Out-Null
$HipDst = Join-Path $Part2 "bin\hip"
if (Test-Path -LiteralPath (Join-Path $TmpRoCm "_rocm_sdk_core\share\doc")) {
    Copy-Tree (Join-Path $TmpRoCm "_rocm_sdk_core\share\doc") (Join-Path $Part1 "licenses\rocm")
}
foreach ($dll in @("amdhip64_7.dll", "rocm_kpack.dll", "amd_comgr.dll")) {
    $src = Join-Path $TmpRoCm "_rocm_sdk_core\bin\$dll"
    if (-not (Test-Path -LiteralPath $src)) { throw "TheRock core wheel is missing $dll" }
    Copy-Item -LiteralPath $src -Destination (Join-Path $RoCmDst $dll) -Force
    Copy-Item -LiteralPath $src -Destination (Join-Path $HipDst $dll) -Force
}

# gfx1100 is the RX 7900 XT target; verify the HIP zip carries its rocblas kernels.
$gfx1100 = Get-ChildItem -Path (Join-Path $HipDst "rocblas\library") -Filter "*gfx1100*" -File -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $gfx1100) { throw "HIP package does not contain gfx1100 rocblas kernels" }

$Manifest = [ordered]@{
    schema         = 1
    bundle         = "bonsai-offline-runtime-win-x64-amd"
    revision       = $Revision
    created_at     = (Get-Date).ToString("o")
    llama_tag      = $LlamaTag
    rocm_version   = $RocmVersion
    python_version = "3.11"
    platform       = "win-x64"
    gfx_targets    = @("gfx1030", "gfx1031", "gfx1032", "gfx1035", "gfx1100", "gfx1101", "gfx1102", "gfx1103", "gfx1150", "gfx1151", "gfx1200", "gfx1201")
    tested_gfx     = @("gfx1100")
    model          = [ordered]@{
        repo     = "prism-ml/Ternary-Bonsai-2.5-27B-GGUF"
        revision = "28a7093cc25bc151cc2b284c5570f12ce343fdcf"
        files    = @("Ternary-Bonsai-2.5-27B-PTQ1_0-mtp.gguf", "Ternary-Bonsai-2.5-27B-mmproj-Q8_0.gguf")
    }
    parts          = @(
        "bonsai-offline-runtime-win-x64-amd-$Revision-part1.zip",
        "bonsai-offline-runtime-win-x64-amd-$Revision-part2.zip"
    )
}
$ManifestJson = $Manifest | ConvertTo-Json -Depth 8
$ManifestJson | Set-Content -LiteralPath (Join-Path $Part1 "manifest.json") -Encoding utf8
$ManifestJson | Set-Content -LiteralPath (Join-Path $OutDir "manifest.json") -Encoding utf8

$Part1Zip = Join-Path $OutDir "bonsai-offline-runtime-win-x64-amd-$Revision-part1.zip"
$Part2Zip = Join-Path $OutDir "bonsai-offline-runtime-win-x64-amd-$Revision-part2.zip"
$Limit = 1887436800
Push-Location $Part1
try { & $SevenZip a -tzip -mx=1 $Part1Zip ".\*" | Out-Null } finally { Pop-Location }
if ($LASTEXITCODE -ne 0) { throw "Failed to create part1 zip" }

# Keep each release asset below 1.8 GiB. If the Python/webui/jupyter half is
# too large, move the Jupyter wheelhouse into part2 and rebuild part1.
if ((Get-Item -LiteralPath $Part1Zip).Length -ge $Limit) {
    $jupSrc = Join-Path $Part1 "wheelhouse\jupyter"
    if (-not (Test-Path -LiteralPath $jupSrc)) { throw "part1 is over 1.8 GiB and no jupyter wheelhouse can be moved." }
    Write-Host "[WARN] part1 exceeds 1.8 GiB; moving jupyter wheelhouse to part2." -ForegroundColor Yellow
    New-Item -ItemType Directory -Path (Join-Path $Part2 "wheelhouse") -Force | Out-Null
    Move-Item -LiteralPath $jupSrc -Destination (Join-Path $Part2 "wheelhouse\jupyter") -Force
    Remove-Item -LiteralPath $Part1Zip -Force
    Push-Location $Part1
    try { & $SevenZip a -tzip -mx=1 $Part1Zip ".\*" | Out-Null } finally { Pop-Location }
    if ($LASTEXITCODE -ne 0) { throw "Failed to recreate part1 zip" }
}

Push-Location $Part2
try { & $SevenZip a -tzip -mx=1 $Part2Zip ".\*" | Out-Null } finally { Pop-Location }
if ($LASTEXITCODE -ne 0) { throw "Failed to create part2 zip" }

foreach ($z in @($Part1Zip, $Part2Zip)) {
    $size = (Get-Item -LiteralPath $z).Length
    if ($size -ge $Limit) { throw "Release part too large ($([math]::Round($size/1GB,2)) GiB): $z" }
}

$sums = foreach ($z in @($Part1Zip, $Part2Zip)) {
    $h = (Get-FileHash -LiteralPath $z -Algorithm SHA256).Hash.ToLowerInvariant()
    "$h  $([IO.Path]::GetFileName($z))"
}
$sums | Set-Content -LiteralPath (Join-Path $OutDir "SHA256SUMS.txt") -Encoding utf8

Write-Host "[OK] Offline runtime staged:"
Get-ChildItem -LiteralPath $OutDir | Select-Object Name, Length | Format-Table -AutoSize
