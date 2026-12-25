@echo off
rem 回滚旧 ReBAR + Gen3 链：恢复 bootmgfw.efi，删除 bootwin1.efi / Windows Direct 备用项
rem 不卸载 v3 EFI / 算力 / Gen3。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 恢复 Gen3 原引导
if not exist "%~dp0scripts\启用旧ReBAR-Gen3.ps1" goto nops1
if /i "%~1"=="elevated" shift
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   恢复 Gen3 原引导（会弹 UAC）
echo ============================================================
echo   恢复 bootmgfw.efi，删除 bootwin1.efi 和 Windows Direct 备用项。
echo   不会卸载 v3 EFI / 算力 / Gen3。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\启用旧ReBAR-Gen3.ps1" -Rollback
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%
if %RC% NEQ 0 (
  echo [X] 回滚未完成。把本窗口截图和 logs\ReBAR-Chain-*.log 发回。
) else (
  echo [OK] 已回滚。完全关机再开机即可。
)
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\启用旧ReBAR-Gen3.ps1，请先完整解压本包。
echo 当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause
exit /b 1
