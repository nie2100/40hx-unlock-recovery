@echo off
rem Copyright 2026 nie2100 - All rights reserved; redistribution or resale not permitted.
chcp 936 >nul
setlocal EnableDelayedExpansion
cd /d "%~dp0.."
title 40HX 准备：MBR 转 GPT

if not exist "%~dp0..\scripts\MBR转GPT.ps1" goto nops1

if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ==============================================================
echo   MBR 系统盘一键转 GPT（会弹 UAC）
echo ==============================================================
echo   提权后的窗口会先做预检并显示风险说明，要求输入大写 YES 确认；
echo   校验不过就什么都不改。转换后必须进 BIOS 把引导从 Legacy/CSM 改成 UEFI。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated %*' -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\MBR转GPT.ps1"
set "RC=%ERRORLEVEL%"
echo.
if "%RC%"=="-196608" goto nops1
if "%RC%"=="196608"  goto nops1
if not "%RC%"=="0" goto runfail
goto runend
:runfail
echo [X] 转换没有完成（退出码 %RC%）—— 按上面提示处理；磁盘没被动过的居多
echo     拿不准就把本窗口截图发给技术
:runend
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 没能开始：PowerShell 没有读到 scripts\MBR转GPT.ps1（没解压全/被杀软拦）
if not "%NO_PAUSE%"=="1" pause
exit /b 1
