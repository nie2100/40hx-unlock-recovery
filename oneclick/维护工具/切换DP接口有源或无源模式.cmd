@echo off
rem 40HX 切换显示 profile（随包零售 RTX 2070 profile / 旧版 V19 J1 DP++ / 旧版 V19 / 旧版 V20）
rem 只切换显示镜像，不改 EFI / DEVID / ReBAR；会关闭 GSP。需要管理员（会弹 UAC）。
rem 用法：双击后选 1/2/3/4；或带参数 retail / dpplus / v19 / v20（兼容旧参数 on / off）。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 40HX 切换 DP 接口有源或无源模式
if not exist "%~dp0..\scripts\切换被动转接头.ps1" goto nops1
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 切换 DP 接口有源或无源模式（会弹 UAC）
echo ============================================================
echo   1 = 随包零售 RTX 2070 profile（默认，推荐；原生 J1 DP++ / J5 / 自动 Gen3）
echo   2 = 旧版 V19 J1 DP++（回退）
echo   3 = 切回旧版 V19（回退）
echo   4 = 旧版 V20 J1 DP++（回退，被动转接头）
echo   也可带参数：retail / dpplus / v19 / v20（兼容旧参数 on / off）
set "HXSELF=%~f0"
if /i "%~1"=="on" (
  powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated','on' -Verb RunAs"
) else if /i "%~1"=="off" (
  powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated','off' -Verb RunAs"
) else if /i "%~1"=="retail" (
  powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated','retail' -Verb RunAs"
) else if /i "%~1"=="dpplus" (
  powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated','dpplus' -Verb RunAs"
) else if /i "%~1"=="v19" (
  powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated','v19' -Verb RunAs"
) else if /i "%~1"=="v20" (
  powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated','v20' -Verb RunAs"
) else (
  powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated' -Verb RunAs"
)
exit /b 0

:run
if /i "%~1"=="on" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\切换被动转接头.ps1" -Mode on
) else if /i "%~1"=="off" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\切换被动转接头.ps1" -Mode off
) else if /i "%~1"=="retail" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\切换被动转接头.ps1" -Mode retail
) else if /i "%~1"=="dpplus" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\切换被动转接头.ps1" -Mode dpplus
) else if /i "%~1"=="v19" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\切换被动转接头.ps1" -Mode v19
) else if /i "%~1"=="v20" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\切换被动转接头.ps1" -Mode v20
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\切换被动转接头.ps1"
)
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 切换 DP 接口模式没有成功（退出码 %RC%）。请看上方输出和 logs\ 下的最新日志。
) else (
  echo [OK] 切换完成。必须完全关机再开机才生效。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\切换被动转接头.ps1，请先完整解压本包。
echo 当前目录: "%~dp0.."
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
