@echo off
rem 40HX 显示补丁迁移（V17/V19 VBIOS + 16 个 RM 注册表键）
rem 需要管理员（会弹 UAC）；不会改 ESP/EFI，也不会改驱动。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 40HX 显示输出解锁（自动生成 V19 + 迁移）
if not exist "%~dp0scripts\显示补丁迁移.ps1" goto nops1
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 显示补丁迁移（会弹 UAC）
echo ============================================================
echo   直接给原版 40HX VBIOS 会自动生成 V19 并迁移；已有 V17/V19 也可。
echo   用于 DEVID 换 ID（1F0B 到 1F07/1F06）或官方驱动重装后。
echo   J5 DVI 口解锁后实际输出 HDMI 2.0 信号，接 HDMI 显示器需要 DVI→HDMI 转接头。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\显示补丁迁移.ps1"
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 显示补丁迁移没有完成（退出码 %RC%）。请把本窗口截图和 logs\显示补丁迁移-*.log 发回。
) else (
  echo [OK] 显示补丁迁移完成。必须完全关机再开机。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\显示补丁迁移.ps1，请先完整解压本包。
echo 当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
