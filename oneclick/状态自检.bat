@echo off
rem CMP 40HX 状态自检（Gen3 + ReBAR，只读，不写硬件）
rem 2026-12-24：适配最新解锁方案（v3 Gen3 EFI + 合并 Gen3+ReBAR EFI）：
rem   检查 算力解锁 / PCIe 最大 Gen3 / BAR1=8192（ReBAR）/ Gen3 任务 / GSP / 设备状态码，
rem   末尾给出一行「结论」（全绿 -- 算力满血 + PCIe 最大 Gen3 x16 + ReBAR 8 GiB）。
rem   旧 Gen2 PostBind 版自检留档在 归档-旧版本\Gen2-20261222-0040\状态自检.bat。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 40HX 状态自检（算力 + Gen3 + ReBAR）
if not exist "%~dp0一键解锁40HX.ps1" goto nops
fltmc >nul 2>&1
if errorlevel 1 echo     [提示] 当前不是管理员：以下只读体检能看算力/Gen3/ReBAR 读数，但看不到固件启动项；想完整复核请右键以管理员身份运行本文件。
echo ============================================================
echo        40HX 状态自检（算力 + PCIe Gen3 + ReBAR 8 GiB）
echo ============================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0一键解锁40HX.ps1" -Choice check
set "RC=%ERRORLEVEL%"
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops
echo [注意] 找不到 一键解锁40HX.ps1，请先把 zip 完整解压到一个文件夹。
echo 当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
