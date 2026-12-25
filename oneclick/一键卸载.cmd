@echo off
rem 40HX 卸载入口（v3 Gen3）
rem 2026-12-25f：改由主脚本调用 40HXInstaller.exe -uninstall（不再需要单独的 40HXUninstaller.exe）。
chcp 936 >nul 2>&1
setlocal EnableDelayedExpansion
cd /d "%~dp0"
title CMP 40HX 一键卸载
if not exist "%~dp0scripts\一键解锁40HX.ps1" goto nops1

rem 提权后的子进程带 elevated 标记；标记之后的流程不再重复询问
if /i "%~1"=="elevated" goto after_prompt
echo ============================================================
echo   CMP 40HX 一键卸载（算力 + PCIe Gen3 + ReBAR）
echo ============================================================
echo   会移除：v3 解锁 EFI、固件启动项、算力/Gen3 设置与任务、
echo           ReBAR 策略、旧 Gen2 任务/驱动，并清理旧 Gen2 ReBAR 启动项。
echo   如果启用了旧 ReBAR 链（旧版选项 4 / 独立辅助脚本），会先恢复原 Windows Boot Manager。
echo   如果手动部署过合并 EFI（旧版选项 5 / 独立辅助脚本），会先恢复合并前的 v3 EFI。
echo   官方驱动 + DEVID 模式：卸载流程会删除 DEVID.CFG；下次开机 ID 回到 1F0B，需重装 1F0B 驱动。
echo   卸载后请重启一次。
echo.
set /p "ANS=确认卸载请输入 YES 后回车（其它任意输入取消）: "
if /i not "%ANS%"=="YES" goto cancel

:after_prompt
if /i "%~1"=="elevated" shift
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated -Verb RunAs"
exit /b 0

:run
if not exist "%~dp0scripts\启用旧ReBAR-Gen3.ps1" goto run_merged
if not exist "%~dp0state\rebar-chain.applied" goto run_merged
echo [*] 检测旧 ReBAR 链：先恢复原 Windows 引导...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\启用旧ReBAR-Gen3.ps1" -Rollback -Yes
if errorlevel 1 echo [注意] 旧 ReBAR 链回滚未全部成功（继续卸载）。
:run_merged
if not exist "%~dp0state\merged-efi.applied" goto run_uninstall
echo [*] 恢复手动合并 EFI 之前的 v3 EFI...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\启用合并Gen3-ReBAR.ps1" -Restore -Yes
if errorlevel 1 echo [注意] 合并 EFI 恢复未全部成功（继续卸载）。
:run_uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\一键解锁40HX.ps1" -Choice uninstall -Yes
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%
if %RC% NEQ 0 (
  echo [X] 卸载没有全部成功。请把本窗口截图和 logs\Gen3-*.log 或 ReBAR-Chain-*.log 发回。
) else (
  echo [OK] 卸载流程完成。请重启一次确认。
)
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:cancel
echo 已取消，什么都没改。
if not "%NO_PAUSE%"=="1" pause
exit /b 0

:nops1
echo [注意] 卸载没能开始：PowerShell 没有读到 scripts\一键解锁40HX.ps1
echo 请先把 zip 完整解压再运行本文件；当前目录: "%~dp0"
if not "%NO_PAUSE%"=="1" pause
exit /b 1
