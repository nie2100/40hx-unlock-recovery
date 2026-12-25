@echo off
rem 启用旧 ReBAR + PCIe Gen3 链（保留 v3 算力/Gen3）
rem 需要先装好 v3 Gen3（一键解锁40HX.bat 选 1 或 2）。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 启用旧 ReBAR（Gen3 链式）
if not exist "%~dp0scripts\启用旧ReBAR-Gen3.ps1" goto nops1
if /i "%~1"=="elevated" shift
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   用旧 ReBAR 接在 v3 Gen3 后面（会弹 UAC）
echo ============================================================
echo   会改系统盘 ESP 的 Windows Boot Manager（bootmgfw.efi），
echo   并创建 "Windows Direct (no Gen3/ReBAR)" 备用启动项。
echo   链失败时可在 BIOS 启动菜单选 Windows Direct。
echo   Windows 更新可能覆盖链，之后重跑本脚本即可。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\启用旧ReBAR-Gen3.ps1"
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%
if %RC% NEQ 0 (
  echo [X] 未完成。把本窗口截图和 logs\ReBAR-Chain-*.log 发回。
) else (
  echo [OK] 完成。请【完全关机】再开机，不是重启。
)
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\启用旧ReBAR-Gen3.ps1，请先完整解压本包。
echo 当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause
exit /b 1
