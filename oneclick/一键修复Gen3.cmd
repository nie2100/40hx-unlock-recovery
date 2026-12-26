@echo off
rem 40HX PCIe Gen3 Windows 侧设置修复（RMPcieLinkSpeed=0x5 + Gen3 登录任务）
rem 用法：驱动更新/重装或换插槽后类键重建，导致只有 Gen2、Gen3 任务异常或 RMPcieLinkSpeed 不对时运行。
rem 只修 Windows 侧 Gen3（RMPcieLinkSpeed=0x5 + 重建/触发登录任务）；不改 EFI、DEVID、ReBAR、显示输出。
rem 需要管理员运行，且 ESP 上必须是当前 v3.2.0 EFI（旧版/v317 请先用对应的一键解锁入口重新部署）。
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
echo   只修复 Windows 侧 Gen3 设置；v3.2.0 安装器会校验 ESP 上的 EFI 但不重写，不改算力 EFI/启动项/ReBAR。需要 ESP 上是 v3.2.0 EFI。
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
