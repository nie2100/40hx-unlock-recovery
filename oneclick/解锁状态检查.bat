@echo off
rem CMP 40HX 解锁状态检查（算力 / PCIe Gen3 / ReBAR；只读，不写硬件）
rem 颜色：绿色=解锁成功项；红色=未解锁/未达标项；黄色=未开启/未实测项。
rem 2026-12-24：替代旧版「状态自检.bat」，实测恢复 算力检查 + PCIe 速度检测。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 40HX 解锁状态检查
if not exist "%~dp0scripts\解锁状态检查.ps1" goto nops
fltmc >nul 2>&1
if errorlevel 1 echo     [提示] 当前不是管理员：本检查照常跑；只有个别项（需管理员的）会显示未实测。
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
