@echo off
rem 40HX 关闭显示输出（等价 40HXInstaller.exe -display-disable）
rem 清除 DISPLAY.CFG，并恢复显示输出开启前的驱动类键 / GSP / HDCP 设置；不动 EFI / 算力 / PCIe。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 40HX 关闭显示输出
if not exist "%~dp0..\scripts\显示补丁迁移.ps1" goto nops1
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 关闭显示输出（会弹 UAC）
echo ============================================================
echo   清除显示输出启用状态（DISPLAY.CFG），并恢复之前的驱动类键 / GSP / HDCP。
echo   不会卸载 EFI / 算力 / PCIe 设置。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\显示补丁迁移.ps1" -Restore
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 关闭显示输出没有成功（退出码 %RC%）。请看上方输出和 logs\显示补丁迁移-*.log。
) else (
  echo [OK] 已关闭显示输出。必须完全关机再开机才生效。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\显示补丁迁移.ps1，请先完整解压本包。
if not "%NO_PAUSE%"=="1" pause
exit /b 1
