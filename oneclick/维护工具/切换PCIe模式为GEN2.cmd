@echo off
rem 40HX 蓝屏/掉卡后降级到 PCIe Gen2-only（清除 RMPcieLinkSpeed=0x5 + 登录任务改 -gen2-only）
rem 用法：Gen3 进系统蓝屏/掉卡时，启动时选原 Windows 启动项（不要选 40HX Unlock，即“不跑码”）进入系统，
rem       确认平台支持 Gen3、想切回 Gen3 时，改用 维护工具\切换PCIe模式为GEN3.cmd。
rem       然后运行本脚本；只改 Windows 侧 PCIe 策略，不改 EFI/DEVID/ReBAR/显示输出。
rem 需要管理员；ESP 上必须是当前 v3.2.1 EFI。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 40HX 切换到 PCIe Gen2-only
if not exist "%~dp0..\scripts\降级到GEN2.ps1" goto nops1
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 切换到 PCIe Gen2-only（会弹 UAC）
echo ============================================================
echo   把 Gen3 降为 Gen2-only（用于 Gen3 蓝屏/掉卡）；要切回 Gen3 请改用 切换PCIe模式为GEN3.cmd。
echo   只改 Windows 侧 PCIe 策略，不改 EFI/DEVID/ReBAR/显示输出。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\降级到GEN2.ps1"
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 切换到 Gen2-only 没有全部成功（退出码 %RC%）。请把本窗口截图和 %TEMP%\40HX_installer.log 发回。
) else (
  echo [OK] 已降级到 PCIe Gen2-only。请完全关机，再开机时选 40HX Unlock 启动。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\降级到GEN2.ps1，请先完整解压本包。
echo 当前目录: "%~dp0.."
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
