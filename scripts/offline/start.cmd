@echo off
REM Double-click launcher for the Bonsai offline runtime.
REM A .bat file is not subject to the PowerShell execution policy, and it
REM relaunches run.ps1 with Bypass, so packages downloaded from the web
REM (MOTW-tagged files) start without changing any system policy.
REM
REM Usage:  start.cmd [-Backend auto|hip|vulkan|cpu] [-LlamaOnly] [-DownloadModel] [-NoBrowser]
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run.ps1" %*
echo.
pause
