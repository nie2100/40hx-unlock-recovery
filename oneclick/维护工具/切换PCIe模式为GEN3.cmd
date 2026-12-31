@echo off
rem 40HX 从 PCIe Gen2-only 切回 Gen3（写 RMPcieLinkSpeed=0x5 + 登录任务改 -gen3）
rem 用法：正常启动 Windows 后运行；只改 Windows 侧 PCIe 策略，不改 EFI/DEVID/ReBAR/显示输出。
rem Gen3 在部分卡/平台可能 0x40/掉卡/蓝屏；如卡已确认 Gen3 不稳定，请保持 Gen2-only。
rem 需要管理员；ESP 上必须是当前 v3.2.1 EFI。写完后需完全关机再开机才会请求 Gen3。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 40HX 切换到 PCIe Gen3
if not exist "%~dp0..\scripts\切换到GEN3.ps1" goto nops1
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 切换到 PCIe Gen3（会弹 UAC）
echo ============================================================
echo   把 Gen2-only 切回 Gen3；只改 Windows 侧 PCIe 策略，不改 EFI/DEVID/ReBAR/显示输出。
echo   切换前会再次提示 Gen3 风险并要求输入 GEN3 确认；写完后需完全关机再开机。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\切换到GEN3.ps1"
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 切换到 PCIe Gen3 没有全部成功（退出码 %RC%）。请把本窗口截图和 %TEMP%\40HX_installer.log 发回。
) else (
  echo [OK] 已写入 PCIe Gen3 策略。请完全关机，再开机时选 40HX Unlock 启动。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\切换到GEN3.ps1，请先完整解压本包。
echo 当前目录: "%~dp0.."
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
