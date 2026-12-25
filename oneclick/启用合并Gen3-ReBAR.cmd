@echo off
rem 部署合并版 EFI：v3 算力/Gen3 + ReBAR（Gen3 策略后、PLM 关门前后 ReBAR）
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 启用合并 Gen3 + ReBAR EFI
if not exist "%~dp0scripts\启用合并Gen3-ReBAR.ps1" goto nops1
if /i "%~1"=="elevated" shift
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\启用合并Gen3-ReBAR.ps1"
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%
if %RC% NEQ 0 echo [X] 部署未完成，请截图并保留 logs 目录。
echo   成功后请【完全关机】再开机，不是重启。
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\启用合并Gen3-ReBAR.ps1，请先完整解压本包。
if not "%NO_PAUSE%"=="1" pause
exit /b 1
