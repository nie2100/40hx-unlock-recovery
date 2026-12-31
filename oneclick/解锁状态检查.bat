@echo off
rem CMP 40HX 解锁状态检查（算力 / PCIe Gen3+Gen2-only / ReBAR / 显示输出；只读，不写硬件）
rem 颜色：绿色=解锁成功项；红色=未解锁/未达标项；黄色=未开启/未实测项。
rem 2026-12-24：替代旧版「状态自检.bat」，实测恢复 算力检查 + PCIe 速度检测。
rem 2026-12-31：非管理员自动请求 UAC 提权后立即关闭外层窗口，只保留管理员窗口继续检查；不提权不继续跑以免 PCIe 任务误报。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 40HX 解锁状态检查
if not exist "%~dp0scripts\解锁状态检查.ps1" goto nops
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
set "HXSELF=%~f0"
rem 提权后外层立即退出，只保留管理员窗口；UAC 取消时用户已知情，不再多弹提示。
powershell -NoProfile -Command "try { Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs -ErrorAction Stop } catch { }" >nul 2>&1
exit /b 0

:run
echo ============================================================
echo             40HX 解锁状态检查
echo ============================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\解锁状态检查.ps1"
set "RC=%ERRORLEVEL%"
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops
echo [注意] 找不到 scripts\解锁状态检查.ps1，请先把 zip 完整解压到一个文件夹。
echo 当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
