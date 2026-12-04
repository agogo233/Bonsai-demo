Bonsai 2.5 27B - Windows 11 x64 AMD offline runtime
===================================================

This package contains the runtime only. The model is downloaded separately.

1. Extract part1 and part2 into the SAME folder, for example D:\Bonsai.
2. Start (first run initializes .venv, .venv-webui and .venv-jupyter offline):
      start.cmd -DownloadModel
    Double-clicking start.cmd works too; without -DownloadModel it prints the
    exact model download command instead. start.cmd is a .bat launcher, so it
    bypasses the PowerShell execution policy (no "scripts are disabled" error
    for packages downloaded from the web). `-DownloadModel` uses the mirror
    configured in HF_ENDPOINT.
3. Open http://localhost:9090

Manual model download (after step 2 or after .\bootstrap.ps1):
     $env:HF_ENDPOINT = "https://hf-mirror.com"
     .\.venv\Scripts\hf.exe download prism-ml/Ternary-Bonsai-2.5-27B-GGUF `
       --revision 28a7093cc25bc151cc2b284c5570f12ce343fdcf `
       --local-dir models\bonsai25-gguf\27B `
       --include "Ternary-Bonsai-2.5-27B-PTQ1_0-mtp.gguf" `
       --include "Ternary-Bonsai-2.5-27B-mmproj-Q8_0.gguf"

Requirements
------------
- Windows 11 x64.
- AMD Adrenalin driver (the GPU driver is not bundled).
- RX 7900 XT / gfx1100 is supported by the bundled HIP build. Other supported
  gfx targets: gfx1030/1031/1032/1035, gfx1100/1101/1102/1103,
  gfx1150/1151, gfx1200/1201.
- About 30 GB free disk space (runtime + extracted venvs + model + caches).
- Extract to a short, writable local path (D:\Bonsai). Do not move the folder
  after the first bootstrap; run .\bootstrap.ps1 -Force if you must move it.

Fallbacks
---------
- HIP failed?  start.cmd -Backend vulkan
- CPU only?     start.cmd -Backend cpu
- No UI?        start.cmd -LlamaOnly
- Verify:       .\verify.ps1

Notes
-----
- Open WebUI/Jupyter use CPU-only Python packages; AMD/NVIDIA do not matter there.
- MCP servers (Hugging Face, DeepWiki, Parallel) and yfinance need network.
- Brave Search MCP is not enabled in this MVP.
- The package is unsigned; verify SHA256SUMS.txt before use.
- CI validates packaging, imports, HIP DLL presence, and gfx1100 kernels. It does
  not have an AMD GPU, so real HIP inference must be validated on your card.
