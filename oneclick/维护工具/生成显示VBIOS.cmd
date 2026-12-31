@echo off
rem 40HX 显示 VBIOS 生成（PowerShell 移植自 cat3399/cmp40hx-display-unlock，MIT）
rem 需要用户自己的原版 40HX VBIOS；不刷写 SPI，只生成供 Windows 显示覆盖用的 ROM。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 40HX 生成显示VBIOS
if not exist "%~dp0..\scripts\生成显示VBIOS.ps1" goto nops1
set "STOCK=%~1"
if "%STOCK%"=="" (
  echo ============================================================
  echo   CMP 40HX 显示 VBIOS 生成
  echo ============================================================
  echo   请把你自己的原版 40HX VBIOS 拖进本窗口后回车。
  echo   支持 327168 字节 VBIOS 镜像，也支持 1047040 字节整颗闪存备份。
  set /p "STOCK=原版 VBIOS 文件: "
)
if "%STOCK%"=="" goto nofile
for %%I in ("%STOCK%") do set "STOCK=%%~fI"
if not exist "%STOCK%" goto nofile
set "PROFILE=%~2"
if "%PROFILE%"=="" set "PROFILE=v19"
if /I "%PROFILE%"=="v19" set "OUT=%~dp0..\显示覆盖-V19.rom"
if /I "%PROFILE%"=="v17" set "OUT=%~dp0..\显示覆盖-V17.rom"
if /I "%PROFILE%"=="v16" set "OUT=%~dp0..\显示覆盖-V16.rom"
if "%OUT%"=="" goto badprofile
echo 正在生成 %PROFILE% ...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\生成显示VBIOS.ps1" -InputPath "%STOCK%" -OutputPath "%OUT%" -PatchProfile "%PROFILE%"
set "RC=%ERRORLEVEL%"
if %RC% NEQ 0 goto fail
echo.
echo [OK] 已生成：%OUT%
echo 下一步：运行 维护工具\重新启用或补做显示输出.cmd，选择生成的 V19；上游 v3.2.0 显示输出只接受 V19（v17/v16 仅供旧版/研究）。
echo 上游脚本与移植许可：payload\vbios\LICENSE、payload\gen3\display\LICENSE（MIT）
if not "%NO_PAUSE%"=="1" pause
exit /b 0

:nofile
echo [失败] 没有提供可用的原版 VBIOS 文件。
if not "%NO_PAUSE%"=="1" pause
exit /b 1

:badprofile
echo [失败] 只支持 v19 / v17 / v16 三种 profile。
if not "%NO_PAUSE%"=="1" pause
exit /b 1

:nops1
echo [注意] 找不到 scripts\生成显示VBIOS.ps1，请先完整解压本包。
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1

:fail
echo [失败] 生成显示 VBIOS 没有完成（退出码 %RC%）。
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%
