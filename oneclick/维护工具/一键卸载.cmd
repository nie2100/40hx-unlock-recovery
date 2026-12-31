@echo off
rem 40HX 卸载入口（v3.2.1 / PCIe Gen3+Gen2-only）
rem 40HXInstaller.exe -uninstall 由主脚本调用；提权后由主脚本显示详细说明并要求输入 YES 确认。
chcp 936 >nul 2>&1
setlocal EnableDelayedExpansion
cd /d "%~dp0.."
title CMP 40HX 一键卸载
if not exist "%~dp0..\scripts\一键解锁40HX.ps1" goto nops1

rem 提权后的子进程带 elevated 标记，避免重复提权
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 一键卸载（会弹 UAC）
echo ============================================================
echo   卸载会移除 40HX 解锁 EFI、算力/PCIe 设置、ReBAR 和旧 Gen2 任务。
echo   提权后会显示详细说明，并要求输入 YES 确认；卸载后需完全关机再开机。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\一键解锁40HX.ps1" -Choice uninstall
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%
if %RC% NEQ 0 (
  echo [X] 卸载没有全部成功。请把本窗口截图和 logs\Gen3-*.log 发回。
) else (
  echo 流程已结束。请以上方主脚本显示的结果为准；取消时不会改动任何东西。
)
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 卸载没能开始：PowerShell 没有读到 scripts\一键解锁40HX.ps1
echo 请先把 zip 完整解压再运行本文件；当前目录: "%~dp0.."
if not "%NO_PAUSE%"=="1" pause
exit /b 1
