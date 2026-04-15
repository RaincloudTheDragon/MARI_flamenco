@echo off
setlocal EnableExtensions EnableDelayedExpansion
cd /d "%~dp0"
REM Set before any IF (...) block: %~dp0 and %CD% inside parentheses expand at parse time and can break -File.
set "DEPLOY_PS1_FILE=%~dp0deploy_to_flamenco.ps1"
set "DEPLOY_SCRIPT_ROOT=%CD%"

REM Deploy HoloMARI.js to Flamenco Manager scripts folder.
REM   deploy_to_flamenco.bat
REM   deploy_to_flamenco.bat --skip-ssdp
REM   deploy_to_flamenco.bat --interactive
REM   deploy_to_flamenco.bat --path R:\Flamenco\software\Flamenco\scripts
REM   deploy_to_flamenco.bat --path "R:\path with spaces\Flamenco\scripts"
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
set "DEPLOY_SCRIPTS_PATH="
:argloop
if "%~1"=="" goto :argdone
if /I "%~1"=="--skip-ssdp" set "PSOPTS=!PSOPTS! -SkipSsdp"
if /I "%~1"=="--interactive" set "PSOPTS=!PSOPTS! -Interactive"
if /I "%~1"=="--path" (
  if "%~2"=="" (
    echo ERROR: --path requires an absolute directory. Example: deploy_to_flamenco.bat --path "R:\Flamenco\software\Flamenco\scripts"
    exit /b 1
  )
  set "DEPLOY_SCRIPTS_PATH=%~2"
  shift
  shift
  goto :argloop
)
shift
goto :argloop
:argdone

REM Pass %CD% for -ScriptRoot: quoting "%~dp0" breaks when the path ends with \ before " .
if defined DEPLOY_SCRIPTS_PATH (
  powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "!DEPLOY_PS1_FILE!" -ScriptRoot "!DEPLOY_SCRIPT_ROOT!" -ScriptsPath "!DEPLOY_SCRIPTS_PATH!" !PSOPTS!
) else (
  powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "!DEPLOY_PS1_FILE!" -ScriptRoot "!DEPLOY_SCRIPT_ROOT!" !PSOPTS!
)
set "EC=%ERRORLEVEL%"
if not "%EC%"=="0" exit /b %EC%
exit /b 0
