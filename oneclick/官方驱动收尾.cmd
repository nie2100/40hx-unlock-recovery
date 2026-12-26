@echo off
rem 官方驱动收尾：自动完成 Gen3 修复 + 显示输出解锁（V19 + 上游 -display-enable；会关闭 GSP）
rem 需要已经装好官方驱动（设备状态码 0）并接回核显/备用输出。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 40HX 官方驱动收尾（Gen3 + 显示输出）
if /i "%~1"=="elevated" (
  shift
  goto run
)
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 官方驱动收尾（会弹 UAC）
echo ============================================================
echo   自动完成：Gen3 修复 + 显示输出解锁（生成 V19 + 上游 -display-enable/-display-enable-swap；会关闭 GSP）
echo   前提：官方驱动已装好（设备状态码 0），显示器先接回核显/备用输出。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated' -Verb RunAs"
exit /b 0

:run
set "ORIG_NO_PAUSE=%NO_PAUSE%"
set "NO_PAUSE=1"
echo.
echo ============================================================
echo   官方驱动收尾 1/2：Gen3 修复
echo ============================================================
call "%~dp0一键修复Gen3.cmd"
set "RC=%ERRORLEVEL%"
if %RC% NEQ 0 goto fail
echo.
echo ============================================================
echo   官方驱动收尾 2/2：显示输出解锁（生成 V19 + 上游 -display-enable；会关闭 GSP）
echo ============================================================
call "%~dp0显示补丁迁移.cmd"
set "RC=%ERRORLEVEL%"
if %RC% NEQ 0 goto fail
echo.
echo [OK] Gen3 修复和显示输出解锁已完成。
echo 必须【完全关机】再开机（不是“重启”），然后运行 解锁状态检查.bat。
set "NO_PAUSE=%ORIG_NO_PAUSE%"
if not "%NO_PAUSE%"=="1" pause
exit /b 0

:fail
set "NO_PAUSE=%ORIG_NO_PAUSE%"
echo.
echo [失败] 官方驱动收尾没有全部完成（退出码 %RC%）。请看上方错误行。
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%
