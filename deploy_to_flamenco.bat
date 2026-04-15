@echo off
setlocal EnableExtensions
cd /d "%~dp0"

REM Deploy HoloMARI.js to Flamenco Manager scripts folder.
REM   deploy_to_flamenco.bat
REM   deploy_to_flamenco.bat --skip-ssdp
REM   deploy_to_flamenco.bat --interactive
REM
REM Persists last manager URL, scripts dir, and options in cfg.json (same folder).
REM Next run: tries cfg.json first, then SSDP (unless skipped), then prompts.
REM
REM 1) Optional SSDP discovery (Flamenco when autodiscoverable: true)
REM 2) Prompt for manager base URL if needed
REM 3) GET /api/v3/configuration/file and infer ...\scripts
REM 4) Prompt for scripts path if needed
REM 5) Copy HoloMARI.js (overwrite prompt unless remembered)

set "PSOPTS="
:argloop
if "%~1"=="" goto :argdone
if /I "%~1"=="--skip-ssdp" set "PSOPTS=%PSOPTS% -SkipSsdp"
if /I "%~1"=="--interactive" set "PSOPTS=%PSOPTS% -Interactive"
shift
goto :argloop
:argdone

REM Pass %CD% for -ScriptRoot: quoting "%~dp0" breaks when the path ends with \ before " .
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy_to_flamenco.ps1" -ScriptRoot "%CD%" %PSOPTS%
set "EC=%ERRORLEVEL%"
if not "%EC%"=="0" exit /b %EC%
exit /b 0
