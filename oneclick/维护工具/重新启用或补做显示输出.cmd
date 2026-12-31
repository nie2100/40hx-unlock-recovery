@echo off
rem 40HX 重新启用或补做显示输出（V19 + 上游 -display-enable；会关闭 GSP）
rem 需要管理员（会弹 UAC）；校验 ESP EFI 后由 40HXInstaller.exe 写 DISPLAY.CFG 和当前驱动类键。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 40HX 重新启用或补做显示输出
if not exist "%~dp0..\scripts\显示补丁迁移.ps1" goto nops1
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 重新启用或补做显示输出（会弹 UAC）
echo ============================================================
echo   直接给原版 40HX VBIOS 会自动生成 V19；已有 V19 也可。成功后会关闭 GSP。
echo   用于 DEVID 换 ID（1F0B 到 1F07/1F06）或官方驱动重装后。
echo   J5 DVI 口解锁后实际输出 HDMI 2.0 信号，接 HDMI 显示器需要 DVI→HDMI 转接头。
echo   回滚显示设置：运行 维护工具\关闭显示输出.cmd（等价 40HXInstaller.exe -display-disable）。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\显示补丁迁移.ps1"
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 重新启用或补做显示输出没有完成（退出码 %RC%）。请把本窗口截图和 logs\显示补丁迁移-*.log、logs\Display-*.log 发回。
) else (
  echo [OK] 显示输出已重新启用或补做完成。必须完全关机再开机。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\显示补丁迁移.ps1，请先完整解压本包。
echo 当前目录: "%~dp0.."
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
