@echo off
rem HakiLance: double-click this file. The first time it prepares Windows (Git Bash, Python, adb/fastboot,
rem USB driver) with tools\setup\setup.ps1, then it opens the menu of every tool (tools\menu.sh) in Git Bash.
setlocal
cd /d "%~dp0"
title HakiLance

:find
set "HKBASH="
if exist "%ProgramFiles%\Git\bin\bash.exe" set "HKBASH=%ProgramFiles%\Git\bin\bash.exe"
if not defined HKBASH if exist "%LocalAppData%\Programs\Git\bin\bash.exe" set "HKBASH=%LocalAppData%\Programs\Git\bin\bash.exe"
if not defined HKBASH if exist "%ProgramFiles(x86)%\Git\bin\bash.exe" set "HKBASH=%ProgramFiles(x86)%\Git\bin\bash.exe"
if defined HKBASH goto menu
if defined HKTRIED goto nobash
set "HKTRIED=1"
echo Git Bash belum dipasang. Menjalankan persediaan Windows (tools\setup\setup.ps1)...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\setup\setup.ps1"
goto find

:nobash
echo.
echo Git Bash masih tiada. Pasang Git for Windows (git-scm.com, pilihan lalai), kemudian double-click fail ini lagi.
pause
exit /b 1

:menu
rem a login shell stays in this folder only with CHERE_INVOKING
set "CHERE_INVOKING=1"
"%HKBASH%" -l tools/menu.sh
endlocal
