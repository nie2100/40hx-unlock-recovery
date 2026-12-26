@echo off
rem 40HX 恢复显示设置（等价 40HXInstaller.exe -display-disable）
rem 清除 DISPLAY.CFG，并恢复显示输出开启前的驱动类键 / GSP / HDCP 设置；不动 EFI / 算力 / Gen3。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 40HX 恢复显示设置
if not exist "%~dp0scripts\显示补丁迁移.ps1" goto nops1
if /i "%~1"=="elevated" shift
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 恢复显示设置（会弹 UAC）
echo ============================================================
echo   清除显示输出启用状态（DISPLAY.CFG），并恢复之前的驱动类键 / GSP / HDCP。
echo   不会卸载 EFI / 算力 / Gen3 设置。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\显示补丁迁移.ps1" -Restore
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 恢复显示设置没有成功（退出码 %RC%）。请看上方输出和 logs\显示补丁迁移-*.log。
) else (
  echo [OK] 显示设置已还原。必须完全关机再开机才生效。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\显示补丁迁移.ps1，请先完整解压本包。
if not "%NO_PAUSE%"=="1" pause
exit /b 1
