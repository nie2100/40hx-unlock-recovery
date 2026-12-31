@echo off
rem 收集 ESP 上的 v3 Rust EFI 日志 / 旧 ReBAR 日志（只读，不改 ESP）
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 收集 EFI 启动日志
if not exist "%~dp0..\scripts\收集EFI日志.ps1" goto nops1
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\收集EFI日志.ps1"
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%
if %RC% NEQ 0 echo [X] 收集失败，请截图。
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\收集EFI日志.ps1，请先完整解压本包。
if not "%NO_PAUSE%"=="1" pause
exit /b 1
