@echo off
setlocal EnableExtensions
chcp 936 >nul
cd /d "%~dp0"
title CMP 40HX 一键解锁（改 DEVID / 官方驱动）
rem ============================================================================
rem 一键解锁40HX（改DEVID-官方驱动）.bat
rem   入口：改 DEVID / 官方驱动；首次部署 = 写 EFI / PCIe 策略（Gen3 或 Gen2-only）/ DEVID；
rem   首次部署时 40HX 仍为 1F0B 的话，末尾自动卸载本机 NVIDIA 显示驱动（不重启，不需要 DDU）
rem   完全关机再开机 -> 安装官方 NVIDIA 驱动 -> 再次运行本入口 = 自动收尾
rem   选项 1：算力 + Gen3 + RT/光追 + 开核SM（仅非缺陷）+ 7-Gate 显示探针 + ReBAR 8GiB
rem   选项 2：同上，不启用 ReBAR
rem   选项 3：算力 + Gen2-only + RT/光追 + 开核SM（仅非缺陷）+ 7-Gate 显示探针 + ReBAR 8GiB
rem   选项 4：同上，不启用 ReBAR（Gen3 若蓝屏/掉卡，选 3 或 4）
rem   实现：scripts\一键解锁40HX.ps1 -Route official
rem   可带参数：1/2 = Gen3（带/不带 ReBAR）；3/4 = Gen2-only（带/不带 ReBAR）；force
rem ============================================================================
if not exist "%~dp0scripts\一键解锁40HX.ps1" goto nops
if /i "%~1"=="elevated" shift
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 一键解锁（改 DEVID / 官方驱动）
echo ============================================================
echo   [*] 正在申请管理员权限：会弹 UAC，然后在新窗口继续
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated %* -Verb RunAs"
exit /b 0

:run
set "ARG=-Route official"
if /i "%~1"=="1" set "ARG=%ARG% -Choice 1"
if /i "%~1"=="2" set "ARG=%ARG% -Choice 2"
if /i "%~1"=="3" set "ARG=%ARG% -Choice 3"
if /i "%~1"=="4" set "ARG=%ARG% -Choice 4"
if /i "%~1"=="force" set "ARG=%ARG% -Force"
if /i "%~2"=="force" set "ARG=%ARG% -Force"
echo ============================================================
echo   一键解锁 40HX —— 改 DEVID / 官方驱动
echo ============================================================
echo   首次运行 = 部署（1F0B 时末尾自动卸载 NVIDIA 显示驱动）；关机再开机、装官方驱动后，再次运行 = 自动收尾
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\一键解锁40HX.ps1" %ARG%
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%   (0 = 本次步骤成功；请按上方“下一步”操作)
if "%RC%"=="0" goto runend
echo [X] 没有全部成功：先看上面的 [失败] / [注意] 行，再查看 logs 目录里最新的日志。
:runend
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops
echo [注意] 找不到 scripts\一键解锁40HX.ps1
echo   请先把 zip 完整解压到一个本机文件夹再运行（不要从压缩包里直接双击）。
echo   当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause
exit /b 1
