@echo off
rem 40HX PCIe Gen3 Windows 侧设置修复（GEN3.CFG + RMPcieLinkSpeed=0x5 + Gen3 登录任务）
rem 需要系统里已经装有 v317 的 40HX 解锁 EFI（旧 v3.0.0/v315 请先按当前模式选 1/4 原生或 2/5 官方重装）。不会改算力 EFI，也不会动 ReBAR。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 40HX 一键修复 PCIe Gen3
if not exist "%~dp0scripts\一键解锁40HX.ps1" goto nops1
if /i "%~1"=="elevated" shift
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 一键修复 PCIe Gen3（会弹 UAC）
echo ============================================================
echo   只修复 Windows 侧 Gen3 设置；v3.1.5 会校验 ESP 上的 EFI 但不重写，不改算力 EFI/启动项/ReBAR。需要 ESP 上是 v317 EFI。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\一键解锁40HX.ps1" -Choice 3
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 修复没有全部成功（退出码 %RC%）。请把本窗口截图和 logs\Gen3-*.log 发回。
) else (
  echo [OK] 修复流程完成。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\一键解锁40HX.ps1，请先完整解压本包。
echo 当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
