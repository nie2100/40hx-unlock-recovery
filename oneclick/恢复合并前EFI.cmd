@echo off
rem 恢复部署合并 EFI 之前的 v3 EFI（不自动恢复旧 ReBAR 链）
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 恢复合并前 v3 EFI
if not exist "%~dp0scripts\启用合并Gen3-ReBAR.ps1" goto nops1
if /i "%~1"=="elevated" shift
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -VerbRunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\启用合并Gen3-ReBAR.ps1" -Restore
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%
if %RC% NEQ 0 echo [X] 恢复未完成，请截图。
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\启用合并Gen3-ReBAR.ps1，请先完整解压本包。
if not "%NO_PAUSE%"=="1" pause
exit /b 1
