@echo off
setlocal
rem Double-click with no arguments to open the GUI. Pass arguments to use the command-line builder.
if not "%~1"=="" goto commandLine
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0TPOSBuilderUI.ps1"
exit /b %errorlevel%
:commandLine
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Build-TPOS.ps1" %*
set "TPOS_EXIT=%errorlevel%"
echo.
if "%TPOS_EXIT%"=="0" (echo Build-TPOS finished. Exit code 0.) else (echo Build-TPOS did NOT succeed. Exit code %TPOS_EXIT%.)
echo See the build summary above for the DLL and log locations.
echo.
pause
exit /b %TPOS_EXIT%
