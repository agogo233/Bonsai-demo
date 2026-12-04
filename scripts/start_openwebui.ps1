# Start Open WebUI with a ChatGPT-like interface on Windows.
# Auto-starts llama-server and the Jupyter code interpreter, seeds demo tools,
# and cleans up everything it started on exit.
#
# Usage: .\scripts\start_openwebui.ps1
# Then open http://localhost:9090

$ErrorActionPreference = "Stop"

$ScriptDir = $PSScriptRoot
$DemoDir = Split-Path $ScriptDir -Parent
Set-Location $DemoDir

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Info([string]$Message) { Write-Host "[OK] $Message" -ForegroundColor Green }
function Write-Warn([string]$Message) { Write-Host "[WARN] $Message" -ForegroundColor Yellow }
function Write-Err([string]$Message) { Write-Host "[ERR] $Message" -ForegroundColor Red }

# ── Model / backend validation ─────────────────────────────────────────────
$BonsaiModel = if ($env:BONSAI_MODEL) { $env:BONSAI_MODEL.ToUpperInvariant() } else { "27B" }
$BonsaiFamily = if ($env:BONSAI_FAMILY) { $env:BONSAI_FAMILY.ToLowerInvariant() } elseif ($BonsaiModel -eq "27B") { "bonsai25" } else { "bonsai2" }
$BonsaiBackend = if ($env:BONSAI_BACKEND) { $env:BONSAI_BACKEND.ToLowerInvariant() } else { "llama" }

if ($BonsaiBackend -ne "llama") {
    Write-Err "Windows Open WebUI supports BONSAI_BACKEND=llama only (got '$BonsaiBackend')."
    exit 1
}
if ($BonsaiModel -notin @("27B", "9B", "8B", "4B", "2B", "1.7B")) {
    Write-Err "Unknown BONSAI_MODEL='$BonsaiModel'."
    exit 1
}
if ($BonsaiFamily -notin @("bonsai25", "bonsai2", "bonsai", "ternary")) {
    Write-Err "Unknown BONSAI_FAMILY='$BonsaiFamily'."
    exit 1
}
$Bonsai2Sizes = if ($env:BONSAI2_SIZES) { $env:BONSAI2_SIZES -split '\s+' } else { @("27B", "9B", "4B", "2B") }
$Bonsai25Sizes = if ($env:BONSAI25_SIZES) { $env:BONSAI25_SIZES -split '\s+' } else { @("27B") }
if ($BonsaiFamily -eq "bonsai25" -and $BonsaiModel -notin $Bonsai25Sizes) {
    Write-Err "Bonsai 2.5 is 27B (got $BonsaiModel)."
    exit 1
}
if ($BonsaiFamily -eq "bonsai2" -and $BonsaiModel -notin $Bonsai2Sizes) {
    Write-Err "Bonsai 2 sizes: $($Bonsai2Sizes -join ', ') (got $BonsaiModel)."
    exit 1
}
if ($BonsaiFamily -in @("bonsai", "ternary") -and $BonsaiModel -in @("9B", "2B")) {
    Write-Err "$BonsaiModel requires BONSAI_FAMILY=bonsai2."
    exit 1
}
if ($BonsaiFamily -eq "bonsai2" -and $BonsaiModel -in @("2B", "4B", "9B")) {
    Write-Err "Small-model Open WebUI integration is not configured yet."
    Write-Host "  Use .\scripts\start_llama_server.ps1 for browser chat." -ForegroundColor Yellow
    exit 1
}

$Display = if ($BonsaiFamily -eq "bonsai25") { "Bonsai-2.5" } elseif ($BonsaiFamily -eq "bonsai2") { "Bonsai-2" } elseif ($BonsaiFamily -eq "ternary") { "Ternary-Bonsai" } else { "Bonsai" }
$ModelDir = if ($BonsaiFamily -eq "bonsai25") {
    Join-Path $DemoDir "models\bonsai25-gguf\$BonsaiModel"
} elseif ($BonsaiFamily -eq "bonsai2") {
    Join-Path $DemoDir "models\bonsai2-gguf\$BonsaiModel"
} elseif ($BonsaiFamily -eq "ternary") {
    Join-Path $DemoDir "models\ternary-gguf\$BonsaiModel"
} else {
    Join-Path $DemoDir "models\gguf\$BonsaiModel"
}

# ── Bind address guard (auth is off; code execution may be on) ──────────────
$BonsaiHost = if ($env:BONSAI_HOST) { $env:BONSAI_HOST } else { "127.0.0.1" }
if ($BonsaiHost -notin @("127.0.0.1", "::1", "localhost") -and $env:BONSAI_ALLOW_REMOTE -ne "1") {
    Write-Err "Refusing to bind Open WebUI to '$BonsaiHost': auth is disabled and a host-level code interpreter may be enabled."
    Write-Host "  Keep the localhost bind, or set BONSAI_ALLOW_REMOTE=1 on a trusted network." -ForegroundColor Yellow
    exit 1
}
if ($BonsaiHost -notin @("127.0.0.1", "::1", "localhost")) {
    Write-Warn "Binding Open WebUI to '$BonsaiHost' (BONSAI_ALLOW_REMOTE=1): trusted networks only."
}

# ── Paths / prerequisites ─────────────────────────────────────────────────
$WebUiExe = Join-Path $DemoDir ".venv-webui\Scripts\open-webui.exe"
$WebUiPy = Join-Path $DemoDir ".venv-webui\Scripts\python.exe"
$JupyterExe = Join-Path $DemoDir ".venv-jupyter\Scripts\jupyter.exe"
$LlamaScript = Join-Path $ScriptDir "start_llama_server.ps1"
$SeedScript = Join-Path $ScriptDir "openwebui\seed_openwebui.py"
$DemoDbScript = Join-Path $ScriptDir "openwebui\make_demo_db.py"
$McpScript = Join-Path $ScriptDir "openwebui\mcp_servers.ps1"

if (-not (Test-Path -LiteralPath $WebUiExe) -or -not (Test-Path -LiteralPath $WebUiPy)) {
    Write-Err "Open WebUI is not installed (.venv-webui missing open-webui.exe or python.exe)."
    Write-Host "  Run .\setup.ps1 with BONSAI_OPENWEBUI=1, or use the offline runtime package." -ForegroundColor Yellow
    exit 1
}
if (-not (Test-Path -LiteralPath $LlamaScript)) { Write-Err "Missing $LlamaScript"; exit 1 }
if (-not (Test-Path -LiteralPath $SeedScript)) { Write-Err "Missing $SeedScript"; exit 1 }
if (-not (Test-Path -LiteralPath $McpScript)) { Write-Err "Missing $McpScript"; exit 1 }

function Get-FreeTcpPort([int]$Start, [int]$End) {
    for ($p = $Start; $p -le $End; $p++) {
        $listener = $null
        try {
            $listener = New-Object -TypeName System.Net.Sockets.TcpListener -ArgumentList ([System.Net.IPAddress]::Loopback), $p
            $listener.Start()
            $listener.Stop()
            return $p
        } catch {
            if ($listener) { try { $listener.Stop() } catch {} }
        }
    }
    throw "No free port found in range $Start-$End."
}

function Test-Http([string]$Url, [int]$TimeoutSec = 2) {
    try {
        Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec | Out-Null
        return $true
    } catch { return $false }
}

# "Server up" probe: any HTTP response (including 401/403) means the port is
# serving; only connect failures / timeouts count as not-ready. This keeps the
# probe forward-compatible with jupyter-server token-handling changes.
function Test-ServerUp([string]$Url, [int]$TimeoutSec = 2) {
    try {
        Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec | Out-Null
        return $true
    } catch {
        $ex = $_.Exception
        while ($ex -and -not $ex.Response) { $ex = $ex.InnerException }
        return [bool]($ex -and $ex.Response)
    }
}

# ── Environment save/restore ──────────────────────────────────────────────
$script:SavedEnv = @{}
$script:SavedEnvPresent = @{}
function Save-BonsaiEnv([string[]]$Names) {
    foreach ($n in $Names) {
        if (Test-Path -LiteralPath "Env:$n") {
            $script:SavedEnv[$n] = (Get-Item -LiteralPath "Env:$n").Value
            $script:SavedEnvPresent[$n] = $true
        } else {
            $script:SavedEnvPresent[$n] = $false
        }
    }
}
function Restore-BonsaiEnv {
    foreach ($n in $script:SavedEnvPresent.Keys) {
        if ($script:SavedEnvPresent[$n]) {
            Set-Item -LiteralPath "Env:$n" -Value $script:SavedEnv[$n]
        } else {
            Remove-Item -LiteralPath "Env:$n" -ErrorAction SilentlyContinue
        }
    }
}

$EnvNames = @(
    "TOOL_SERVER_CONNECTIONS", "BONSAI_MCP_IDS", "BONSAI_WEB_SEARCH_NOTE",
    "BONSAI_DEMO_DB", "BONSAI_CODE_INTERPRETER_ON", "BONSAI_MAX_TOOL_ITERS",
    "ENABLE_PERSISTENT_CONFIG", "OPENAI_API_BASE_URLS", "OPENAI_API_KEYS",
    "WEBUI_AUTH", "ENABLE_OLLAMA_API", "RAG_EMBEDDING_ENGINE",
    "ENABLE_RAG_WEB_SEARCH", "DATA_DIR", "ENABLE_TITLE_GENERATION",
    "ENABLE_TAGS_GENERATION", "ENABLE_FOLLOW_UP_GENERATION",
    "CHAT_RESPONSE_MAX_TOOL_CALL_ITERATIONS", "ENABLE_CODE_EXECUTION",
    "ENABLE_CODE_INTERPRETER", "CODE_EXECUTION_ENGINE", "CODE_INTERPRETER_ENGINE",
    "CODE_EXECUTION_JUPYTER_URL", "CODE_EXECUTION_JUPYTER_AUTH",
    "CODE_EXECUTION_JUPYTER_AUTH_TOKEN", "CODE_EXECUTION_JUPYTER_TIMEOUT",
    "CODE_INTERPRETER_JUPYTER_URL", "CODE_INTERPRETER_JUPYTER_AUTH",
    "CODE_INTERPRETER_JUPYTER_AUTH_TOKEN", "CODE_INTERPRETER_JUPYTER_TIMEOUT",
    "HOST", "PYTHONUTF8", "PYTHONIOENCODING", "MPLBACKEND",
    "JUPYTER_RUNTIME_DIR", "JUPYTER_CONFIG_DIR", "IPYTHONDIR",
    "BRAVE_API_KEY", "BONSAI_TOKEN", "HF_TOKEN", "PRISM_HF_TOKEN",
    "BONSAI_HOST", "BONSAI_SPECULATIVE", "BONSAI_LLAMA_BACKEND", "BONSAI_LOG", "BONSAI_NO_BROWSER", "PATH", "HIP_PATH", "ROCM_PATH"
)
Save-BonsaiEnv $EnvNames

# ── Logs ──────────────────────────────────────────────────────────────────
$RunTs = Get-Date -Format "yyyyMMdd-HHmmss"
$LogDir = Join-Path $DemoDir ".openwebui\logs"
$LogEnabled = $env:BONSAI_LOG -ne "0"
if ($LogEnabled) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
function New-BonsaiLog([string]$Name) {
    if ($LogEnabled) { return Join-Path $LogDir "$Name-$RunTs.log" }
    return Join-Path ([System.IO.Path]::GetTempPath()) "bonsai-$Name-$RunTs.log"
}
$LlamaLog = New-BonsaiLog "llama"
$LlamaErr = New-BonsaiLog "llama-err"
$JupLog = New-BonsaiLog "jupyter"
$JupErr = New-BonsaiLog "jupyter-err"
$WebUiLog = New-BonsaiLog "openwebui"
$WebUiErr = New-BonsaiLog "openwebui-err"

$script:StartedPids = @()
function Stop-BonsaiProcess([int]$ProcessId) {
    if (-not $ProcessId) { return }
    try { & taskkill /PID $ProcessId /T /F 2>$null | Out-Null } catch {}
}
function Show-LogTail([string]$Path, [int]$Lines = 20) {
    if ($Path -and (Test-Path -LiteralPath $Path)) {
        Write-Host "  --- $([IO.Path]::GetFileName($Path)) ---" -ForegroundColor DarkGray
        Get-Content -LiteralPath $Path -Tail $Lines -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
    }
}

# ── Select ports ──────────────────────────────────────────────────────────
try { $Port = Get-FreeTcpPort 9090 9099 } catch { Write-Err $_; exit 1 }
$LlamaPort = 8080
$JupyterPort = if ($env:BONSAI_JUPYTER_PORT) { [int]$env:BONSAI_JUPYTER_PORT } else { Get-FreeTcpPort 8888 8898 }
$LlamaReadyTimeout = if ($env:BONSAI_LLAMA_READY_TIMEOUT) { [int]$env:BONSAI_LLAMA_READY_TIMEOUT } else { 180 }

$PreexistingLlama = Test-Http "http://localhost:$LlamaPort/health" 2

# Offline runtime: make the bundled HIP runtime visible to llama-server even
# when this launcher is invoked directly (not through run.ps1).
$RoCmBin = Join-Path $DemoDir "rocm\bin"
$HipDir = Join-Path $DemoDir "bin\hip"
if (Test-Path -LiteralPath $RoCmBin) {
    $env:PATH = "$RoCmBin;$HipDir;" + $env:PATH
    $env:HIP_PATH = Join-Path $DemoDir "rocm"
    $env:ROCM_PATH = Join-Path $DemoDir "rocm"
}

try {
    # ── Start llama-server ────────────────────────────────────────────────
    if ($PreexistingLlama) {
        Write-Info "llama-server already running on port $LlamaPort"
    } else {
        Write-Step "Starting llama-server on port $LlamaPort ..."
        $env:BONSAI_HOST = "127.0.0.1"
        $env:BONSAI_SPECULATIVE = "0"
        # Prefer pwsh 7 when available: the llama launcher's 5.1 branch passes
        # --chat-template-kwargs with literal backslashes (small-model paths).
        $PowerShellExe = (Get-Command pwsh.exe -ErrorAction SilentlyContinue).Source
        if (-not $PowerShellExe) { $PowerShellExe = (Get-Command powershell.exe -ErrorAction Stop).Source }
        $LlamaProc = Start-Process -FilePath $PowerShellExe `
            -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$LlamaScript`"") `
            -WorkingDirectory $DemoDir -PassThru -WindowStyle Hidden `
            -RedirectStandardOutput $LlamaLog -RedirectStandardError $LlamaErr
        $script:StartedPids += $LlamaProc.Id
        Restore-BonsaiEnv
        Save-BonsaiEnv $EnvNames

        $waited = 0
        $ready = $false
        while ($waited -lt $LlamaReadyTimeout) {
            if ($LlamaProc.HasExited) { break }
            if (Test-Http "http://localhost:$LlamaPort/health" 2) { $ready = $true; break }
            if ($waited -gt 0 -and $waited % 30 -eq 0) { Write-Host "  ... still waiting for llama-server /health ($waited s)" -ForegroundColor DarkGray }
            Start-Sleep -Seconds 2
            $waited += 2
        }
        if ($LlamaProc.HasExited) {
            Write-Err "llama-server exited during startup."
            Show-LogTail $LlamaErr
            Show-LogTail $LlamaLog
            exit 1
        }
        if ($ready) {
            Write-Info "llama-server ready on port $LlamaPort"
        } else {
            Write-Warn "llama-server did not answer /health within ${LlamaReadyTimeout}s; it may still be loading."
            Show-LogTail $LlamaErr
            Show-LogTail $LlamaLog
        }
    }

    # ── Start Jupyter ────────────────────────────────────────────────────
    $CodeInterpreterOn = $false
    if ($env:BONSAI_CODE_INTERPRETER -ne "0" -and (Test-Path -LiteralPath $JupyterExe)) {
        Write-Step "Starting Jupyter code interpreter on port $JupyterPort ..."
        $bytes = New-Object byte[] 24
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        $rng.GetBytes($bytes); $rng.Dispose()
        $JupToken = -join ($bytes | ForEach-Object { $_.ToString("x2") })
        $JupRoot = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "BonsaiDemo" } else { Join-Path ([IO.Path]::GetTempPath()) "BonsaiDemo" }
        $JupWork = Join-Path $JupRoot "jupyter-work"
        New-Item -ItemType Directory -Path $JupWork -Force | Out-Null

        $env:MPLBACKEND = "Agg"
        $env:JUPYTER_RUNTIME_DIR = Join-Path $JupWork ".runtime"
        $env:JUPYTER_CONFIG_DIR = Join-Path $JupWork ".config"
        $env:IPYTHONDIR = Join-Path $JupWork ".ipython"
        foreach ($secret in @("BRAVE_API_KEY", "BONSAI_TOKEN", "HF_TOKEN", "PRISM_HF_TOKEN")) {
            Remove-Item -LiteralPath "Env:$secret" -ErrorAction SilentlyContinue
        }
        $JupArgs = @(
            "server", "--ip", "127.0.0.1", "--port", "$JupyterPort",
            "--no-browser", "--ServerApp.root_dir=`"$JupWork`"",
            "--ServerApp.token=$JupToken", "--ServerApp.disable_check_xsrf=True"
        )
        $JupProc = Start-Process -FilePath $JupyterExe -ArgumentList $JupArgs `
            -WorkingDirectory $JupWork -PassThru -WindowStyle Hidden `
            -RedirectStandardOutput $JupLog -RedirectStandardError $JupErr
        $script:StartedPids += $JupProc.Id
        Restore-BonsaiEnv
        Save-BonsaiEnv $EnvNames

        $jwait = 0
        while ($jwait -lt 30) {
            if ($JupProc.HasExited) { break }
            if (Test-ServerUp "http://127.0.0.1:$JupyterPort/api/status?token=$JupToken" 2) { $CodeInterpreterOn = $true; break }
            Start-Sleep -Seconds 1
            $jwait++
        }
        if ($CodeInterpreterOn) {
            Write-Info "Code interpreter ready (Jupyter on 127.0.0.1:$JupyterPort)"
        } else {
            Write-Warn "Jupyter did not become ready; disabling the code interpreter for this run."
            Stop-BonsaiProcess $JupProc.Id
        }
    } else {
        Write-Warn "Code interpreter disabled (BONSAI_CODE_INTERPRETER=0 or .venv-jupyter missing)."
    }

    # ── Open WebUI configuration ─────────────────────────────────────────
    $DataDir = Join-Path $DemoDir ".openwebui"
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
    $DemoDb = Join-Path $DataDir "demo.db"
    $env:BONSAI_DEMO_DB = $DemoDb
    Remove-Item -LiteralPath "Env:TOOL_SERVER_CONNECTIONS" -ErrorAction SilentlyContinue
    . $McpScript

    $env:ENABLE_PERSISTENT_CONFIG = "false"
    $env:OPENAI_API_BASE_URLS = "http://localhost:$LlamaPort/v1"
    $env:OPENAI_API_KEYS = "none"
    $env:WEBUI_AUTH = "false"
    $env:ENABLE_OLLAMA_API = "false"
    $env:RAG_EMBEDDING_ENGINE = ""
    $env:ENABLE_RAG_WEB_SEARCH = "false"
    $env:DATA_DIR = $DataDir
    $env:ENABLE_TITLE_GENERATION = "false"
    $env:ENABLE_TAGS_GENERATION = "false"
    $env:ENABLE_FOLLOW_UP_GENERATION = "false"
    $env:CHAT_RESPONSE_MAX_TOOL_CALL_ITERATIONS = if ($env:BONSAI_MAX_TOOL_ITERS) { $env:BONSAI_MAX_TOOL_ITERS } else { "30" }
    $env:BONSAI_CODE_INTERPRETER_ON = if ($CodeInterpreterOn) { "1" } else { "0" }
    foreach ($n in @("ENABLE_CODE_EXECUTION", "ENABLE_CODE_INTERPRETER", "CODE_EXECUTION_ENGINE", "CODE_INTERPRETER_ENGINE", "CODE_EXECUTION_JUPYTER_URL", "CODE_EXECUTION_JUPYTER_AUTH", "CODE_EXECUTION_JUPYTER_AUTH_TOKEN", "CODE_EXECUTION_JUPYTER_TIMEOUT", "CODE_INTERPRETER_JUPYTER_URL", "CODE_INTERPRETER_JUPYTER_AUTH", "CODE_INTERPRETER_JUPYTER_AUTH_TOKEN", "CODE_INTERPRETER_JUPYTER_TIMEOUT")) { Remove-Item -LiteralPath "Env:$n" -ErrorAction SilentlyContinue }
    if ($CodeInterpreterOn) {
        $env:ENABLE_CODE_EXECUTION = "true"
        $env:ENABLE_CODE_INTERPRETER = "true"
        $env:CODE_EXECUTION_ENGINE = "jupyter"
        $env:CODE_INTERPRETER_ENGINE = "jupyter"
        $env:CODE_EXECUTION_JUPYTER_URL = "http://127.0.0.1:$JupyterPort"
        $env:CODE_EXECUTION_JUPYTER_AUTH = "token"
        $env:CODE_EXECUTION_JUPYTER_AUTH_TOKEN = $JupToken
        $env:CODE_EXECUTION_JUPYTER_TIMEOUT = "120"
        $env:CODE_INTERPRETER_JUPYTER_URL = "http://127.0.0.1:$JupyterPort"
        $env:CODE_INTERPRETER_JUPYTER_AUTH = "token"
        $env:CODE_INTERPRETER_JUPYTER_AUTH_TOKEN = $JupToken
        $env:CODE_INTERPRETER_JUPYTER_TIMEOUT = "120"
    }
    $env:HOST = $BonsaiHost
    $env:PYTHONUTF8 = "1"
    $env:PYTHONIOENCODING = "utf-8"

    if (Test-Path -LiteralPath $DemoDbScript) {
        & $WebUiPy $DemoDbScript $DemoDb 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Warn "Demo database creation failed; the SQL demo tool may not work." }
    }

    $Mmproj = $null
    if ($env:BONSAI_MMPROJ) {
        $mm = if ([IO.Path]::IsPathRooted($env:BONSAI_MMPROJ)) { $env:BONSAI_MMPROJ } else { Join-Path $DemoDir $env:BONSAI_MMPROJ }
        if (Test-Path -LiteralPath $mm -PathType Leaf) { $Mmproj = Get-Item -LiteralPath $mm }
    } elseif ($env:BONSAI_GGUF) {
        $gm = if ([IO.Path]::IsPathRooted($env:BONSAI_GGUF)) { $env:BONSAI_GGUF } else { Join-Path $DemoDir $env:BONSAI_GGUF }
        if (Test-Path -LiteralPath $gm -PathType Leaf) {
            $Mmproj = Get-ChildItem -Path (Split-Path $gm -Parent) -Filter *mmproj*.gguf -File -ErrorAction SilentlyContinue | Select-Object -First 1
        }
    } else {
        $Mmproj = Get-ChildItem -Path $ModelDir -Filter *mmproj*.gguf -File -ErrorAction SilentlyContinue | Select-Object -First 1
    }

    Write-Step "Starting Open WebUI on port $Port ..."
    $WebUiProc = Start-Process -FilePath $WebUiExe `
        -ArgumentList @("serve", "--host", $BonsaiHost, "--port", "$Port") `
        -WorkingDirectory $DemoDir -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $WebUiLog -RedirectStandardError $WebUiErr
    $script:StartedPids += $WebUiProc.Id

    $wwait = 0
    while ($wwait -lt 120) {
        if ($WebUiProc.HasExited) { break }
        if (Test-Http "http://localhost:$Port/api/config" 2) { break }
        Start-Sleep -Seconds 2
        $wwait += 2
    }
    if ($WebUiProc.HasExited) {
        Write-Err "Open WebUI exited during startup."
        Show-LogTail $WebUiErr
        Show-LogTail $WebUiLog
        exit 1
    }

    $SeedArgs = @("--url", "http://localhost:$Port", "--llama-url", "http://localhost:$LlamaPort/v1")
    if ($Mmproj) { $SeedArgs += "--llama-vision" }
    & $WebUiPy $SeedScript @SeedArgs
    if ($LASTEXITCODE -ne 0) { Write-Warn "Demo tool seeding failed; Open WebUI still works without the seeded demo tools." }

    Write-Host ""
    Write-Host "=========================================" -ForegroundColor Green
    Write-Host "   Open WebUI ready!" -ForegroundColor Green
    Write-Host "   http://localhost:$Port" -ForegroundColor Green
    Write-Host "=========================================" -ForegroundColor Green
    Write-Host ""
    Write-Host "  Demo tools seeded: weather, web fetch, SQL demo database."
    Write-Host "  MCP servers available (per-chat opt-in): $($env:BONSAI_MCP_IDS)."
    Write-Host "  Web search: $($env:BONSAI_WEB_SEARCH_NOTE)"
    if ($CodeInterpreterOn) { Write-Host "  Code interpreter: Jupyter (plots, pandas/numpy, yfinance)." }
    if ($LogEnabled) { Write-Host "  Logs (this run): $LogDir (BONSAI_LOG=0 to disable)." }
    Write-Host "  Press Ctrl+C to stop everything."
    Write-Host ""
    if ($env:BONSAI_NO_BROWSER -ne "1") {
        try { Start-Process "http://localhost:$Port" | Out-Null } catch {}
    }

    while (-not $WebUiProc.HasExited) { Start-Sleep -Seconds 1 }
    exit $WebUiProc.ExitCode
} finally {
    Write-Host ""
    if ($script:StartedPids.Count -gt 0) { Write-Step "Shutting down servers we started ..." }
    foreach ($procId in $script:StartedPids) { Stop-BonsaiProcess $procId }
    if ($PreexistingLlama) { Write-Info "llama-server on port $LlamaPort was already running; leaving it up." }
    Restore-BonsaiEnv
    if (-not $LogEnabled) {
        foreach ($p in @($LlamaLog, $LlamaErr, $JupLog, $JupErr, $WebUiLog, $WebUiErr)) {
            Remove-Item -LiteralPath $p -ErrorAction SilentlyContinue
        }
    }
}
