@echo off
rem 40HX 保留设置的覆盖升级入口（同路线；不卸载 NVIDIA 显示驱动）
rem 只覆盖本包 EFI/策略并保留旧设置；不调用 一键卸载，不卸载 EFI/服务/注册表后重装。
rem 用法：双击后自动识别当前系统已部署的设置（找不到旧包 state 也无需输入目录）；自动识别失败才按提示输入旧包目录，再输入 UPGRADE 确认开始；也可带参数：-OldDir "D:\旧包目录"。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 40HX 保留设置的覆盖升级
if not exist "%~dp0..\scripts\升级解锁脚本.ps1" goto nops1
rem 提权后的子进程带 elevated 标记，避免重复提权
if /i "%~1"=="elevated" goto run
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 保留设置的覆盖升级（会弹 UAC）
echo ============================================================
echo   同路线升级：保留路线、ReBAR、Gen3/Gen2、显示输出（含 DP++）、音频。
echo   不卸载 NVIDIA 显示驱动，也不卸载 EFI/服务/注册表后重装。
echo   旧 state 找不到时会自动识别当前系统已部署的设置（无需旧包）；识别失败才提示输入旧包目录。
echo   开始前请把显示器接到核显或备用输出（不要接 40HX）；收尾完成并重新开机后再接回。
echo   运行后会要求输入 UPGRADE 确认开始；直接回车或其它 = 取消，不做任何改动。
echo   完成后：完全关机再开机，再运行 一键解锁40HX.bat 自动收尾。
echo   换路线不能用本工具：请先 维护工具\一键卸载.cmd，完全关机后再重装。
set "HXSELF=%~f0"
set "HXARGS=%*"
rem 用 cmd.exe 作为提权目标，参数里的空格/引号（如带空格的旧包目录）不会被 ShellExecute 拆开
powershell -NoProfile -Command "if ($env:HXARGS) { $c = '/c \"\"' + $env:HXSELF + '\" elevated ' + $env:HXARGS + '\"' } else { $c = '/c \"\"' + $env:HXSELF + '\" elevated\"' }; Start-Process -FilePath $env:ComSpec -ArgumentList $c -Verb RunAs"
exit /b 0

:run
set "HXARGS=%*"
if /i "%~1"=="elevated" set "HXARGS=%HXARGS:~9%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\升级解锁脚本.ps1" %HXARGS%
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [!] 升级没有完成（退出码 %RC%）。请看上方红色失败行；若已调用主脚本，再看 logs\ 下最新日志。
) else (
  echo [OK] 升级工具已结束（退出码 0）。请按上方“★ 接下来你需要做”操作；如果已取消则没有改动。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\升级解锁脚本.ps1，请先完整解压本包。
echo 当前目录: "%~dp0.."
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
