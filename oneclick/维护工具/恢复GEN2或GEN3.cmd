@echo off
rem 40HX 恢复 GEN2/GEN3 解锁（修复当前 PCIe 模式；不会切换模式）
rem 用法：升级/重装驱动或更换显卡插槽后，出现解锁不了 GEN2 或 GEN3（PCIe 登录任务丢失/动作不对/0x5 与模式不一致）时运行。
rem 按当前模式恢复 Windows 侧 PCIe（Gen3 写 0x5 + 任务 -gen3；Gen2-only 清 0x5 + 任务 -gen2-only）；不改 EFI、DEVID、ReBAR、显示输出。
rem 若当前是 Gen3 且进系统蓝屏/掉卡：启动时选原 Windows 启动项（不跑 40HX EFI）进入系统，改用 维护工具\切换PCIe模式为GEN2.cmd；不要用本脚本继续请求 Gen3。
rem 需要管理员运行，且 ESP 上必须是当前 v3.2.1 EFI（旧版/v317 请先用对应的一键解锁入口重新部署）。
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0.."
title 40HX 恢复 GEN2/GEN3（修复当前 PCIe 模式）
if not exist "%~dp0..\scripts\一键解锁40HX.ps1" goto nops1
if /i "%~1"=="elevated" shift
rem 用 whoami 高完整性 SID 判断是否已提权（不依赖 Server 服务/fltmc，避免管理员被误判后重复弹 UAC）
whoami /groups 2>nul | findstr /i /r /c:"S-1-16-12288" /c:"S-1-16-16384" >nul
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 恢复 GEN2/GEN3（会弹 UAC）
echo ============================================================
echo   按当前模式恢复 Windows 侧 PCIe（不切换 Gen3/Gen2-only）；v3.2.1 安装器会校验 ESP 上的 EFI 但不重写，不改算力 EFI/启动项/ReBAR。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
echo   注意：本脚本按当前 PCIe 模式恢复；若当前是 Gen3 且曾蓝屏/掉卡，请关闭本窗口并改用 维护工具\切换PCIe模式为GEN2.cmd。
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\一键解锁40HX.ps1" -Choice 3
set "RC=%ERRORLEVEL%"
echo.
if %RC% NEQ 0 (
  echo [X] 恢复没有全部成功（退出码 %RC%）。请把本窗口截图和 logs\Gen3-*.log 发回。
) else (
  echo [OK] 恢复流程完成。
)
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:nops1
echo [注意] 找不到 scripts\一键解锁40HX.ps1，请先完整解压本包。
echo 当前目录: "%~dp0.."
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
