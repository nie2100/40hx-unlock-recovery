@echo off
setlocal EnableExtensions
chcp 936 >nul
cd /d "%~dp0"
title CMP 40HX 一键解锁
rem ============================================================================
rem 一键解锁40HX.bat
rem   唯一入口：首次部署先在终端里选路线（1F0B 魔改驱动 / 官方驱动 DEVID）
rem   首次运行 = 部署（选路线 + 勾选项目 + 确认）；装好驱动后再次运行 = 自动收尾
rem   已有部署会自动沿用状态文件里的路线；要换路线请先运行 一键卸载 后重新运行
rem   交互：↑↓ 移动、空格勾选/选择、Enter 下一步、Esc 退出/返回上一步
rem   实现：scripts\一键解锁40HX.ps1 -PickRoute
rem   可带参数（高级）：1/2/3/4 = 直接使用内部组合之一；force = 强制模式
rem ============================================================================
if not exist "%~dp0scripts\一键解锁40HX.ps1" goto nops
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 一键解锁
echo ============================================================
echo   [*] 正在申请管理员权限：会弹 UAC，然后在新窗口继续
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated %* -Verb RunAs"
exit /b 0

:run
set "ARG=-PickRoute"
if /i "%~1"=="1" set "ARG=%ARG% -Choice 1"
if /i "%~1"=="2" set "ARG=%ARG% -Choice 2"
if /i "%~1"=="3" set "ARG=%ARG% -Choice 3"
if /i "%~1"=="4" set "ARG=%ARG% -Choice 4"
if /i "%~1"=="force" set "ARG=%ARG% -Force"
if /i "%~2"=="force" set "ARG=%ARG% -Force"
echo ============================================================
echo   一键解锁 40HX
echo ============================================================
echo   首次运行 = 部署（先选路线）；装好驱动后再次运行 = 自动收尾
echo   已有部署会自动沿用原路线；换路线请先 一键卸载
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\一键解锁40HX.ps1" %ARG%
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%   (0 = 本次步骤成功；请按上方提示操作)
if "%RC%"=="0" goto runend
echo ! 本次没有全部完成：黄色 ! 可继续按提示处理，红色 × 请先处理；详情见上方结果页与 logs 目录。
:runend
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops
echo [注意] 找不到 scripts\一键解锁40HX.ps1
echo   请先把 zip 完整解压到一个本机文件夹再运行（不要从压缩包里直接双击）。
echo   当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause
exit /b 1
