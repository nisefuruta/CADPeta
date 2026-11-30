@echo off
rem CADPeta compat-CAD (ARES / IJCAD / BricsCAD) auto-load removal.
rem No administrator rights required. Delegates to unregister.ps1 next to this file.
rem This window always stays open until you press a key, even on failure.
rem Japanese guide: see README-compat.txt
rem Delayed expansion is turned off: when the parent cmd was started with /V:ON (or DelayedExpansion is 1 in the registry),
rem an exclamation mark in a path would be removed by delayed expansion.
setlocal EnableExtensions DisableDelayedExpansion
set "PS1=%~dp0unregister.ps1"
set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
rem From a 32-bit cmd, System32 is redirected to SysWOW64 and a 32-bit PowerShell reads HKLM through WOW6432Node,
rem so it cannot find the 64-bit ARES. Sysnative (present only in a 32-bit process) reaches the 64-bit PowerShell.
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PSEXE=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

if not exist "%PS1%" (
  echo [ERROR] unregister.ps1 not found next to this script: "%PS1%"
  echo         Run this file inside the extracted zip folder.
  goto :failed
)

"%PSEXE%" -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%PS1%" -NoPause %*
if errorlevel 1 goto :failed

echo.
echo Press any key to close this window.
pause > nul
endlocal
exit /b 0

:failed
echo.
echo [FAILED] Uninstall did not complete. See the message above.
echo          Japanese guide: README-compat.txt
echo.
echo Press any key to close this window.
pause > nul
endlocal
exit /b 1
