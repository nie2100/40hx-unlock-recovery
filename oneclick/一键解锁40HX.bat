@echo off
setlocal EnableExtensions
chcp 936 >nul
cd /d "%~dp0"
title CMP 40HX 一键解锁（算力 + PCIe Gen3 + ReBAR）
rem ============================================================================
rem 一键解锁40HX.bat —— 本包唯一入口（算力 + PCIe Gen3 + ReBAR）
rem   双击它 = 先只读体检 -> 打印推荐项 -> 再问你要做哪个
rem   也可带参直跑（跳过菜单）：一键解锁40HX.bat 1（或 2 / 3 / 4 / 5 / r / u，末尾可加 force；2/5 仍需确认 DEVID）
rem   实现脚本：scripts\一键解锁40HX.ps1（本 .bat 只负责提权、参数透传与结果文案）
rem
rem 2026-12-22：Gen2 方案（WinRing0/inpoutx64 + Gen2 开机任务）已替换为
rem   CMP40HX-Windows v3.2.0（统一 Fuse 阶段）：
rem   EFI 清 Fuse 影子 + RMPcieLinkSpeed=0x5 + 40HX PCIe Gen3 Bring-up 登录任务
rem   算力/Gen3 由 EFI 提供；1 原生+ReBAR，2 官方+DEVID+ReBAR，3 只修Gen3，4 原生无ReBAR，5 官方+DEVID 无ReBAR
rem   显示输出可选：装好驱动后运行 官方驱动收尾.cmd（V19 + -display-enable；会关闭 GSP）
rem ============================================================================

rem ---- 前置检查：单行 + 末尾标号，避免括号块在「目录名含 ) 或 &」时炸掉 ----
if not exist "%~dp0scripts\一键解锁40HX.ps1" goto nops1

rem 已提权的那一份带 elevated 标记：先把标记吃掉，后面参数解析才能拿到用户原本的参数
if /i "%~1"=="elevated" shift
rem fltmc 不依赖 Server 服务（net session 在精简系统上会把管理员误判成非管理员，多弹一次 UAC）
fltmc >nul 2>&1
if errorlevel 1 net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo ============================================================
echo   CMP 40HX 一键解锁（算力 + PCIe Gen3 + ReBAR 8 GiB；官方驱动 DEVID 可选）
echo ============================================================
echo   [*] 正在申请管理员权限：会弹 UAC，然后在新的窗口里继续（先体检、再给推荐、最后问你）
rem 2026-10-12：提权命令不把路径嵌进命令串（路径含单引号会截断）；
rem   改走环境变量 HXSELF：由未提权的 powershell 展开成字面量路径再交给 ShellExecuteEx。
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList elevated %* -Verb RunAs"
exit /b 0

:run
set "ARG="
if /i "%~1"=="6" goto oldarg
if /i "%~1"=="7" goto oldarg
if /i "%~1"=="f" goto oldarg
if /i "%~1"=="force" goto oldarg
if /i "%~1"=="1" set "ARG=-Choice 1"
if /i "%~1"=="2" set "ARG=-Choice 2"
if /i "%~1"=="3" set "ARG=-Choice 3"
if /i "%~1"=="4" set "ARG=-Choice 4"
if /i "%~1"=="5" set "ARG=-Choice 5"
if /i "%~1"=="r" set "ARG=-Choice check"
if /i "%~1"=="check" set "ARG=-Choice check"
if /i "%~1"=="u" set "ARG=-Choice undo"
if /i "%~1"=="undo" set "ARG=-Choice undo"
if /i "%~2"=="force" set "ARG=%ARG% -Force"
echo ============================================================
echo   一键解锁 40HX —— 先只读体检（不碰硬件），再给推荐与菜单
echo ============================================================
echo   [*] 开始（首次约 1 分钟；进 Windows 后还要等约 15 秒让 Gen3 任务切换）
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\一键解锁40HX.ps1" %ARG%
set "RC=%ERRORLEVEL%"
echo.
echo 退出码 = %RC%   (0 = 步骤全部成功)
if "%RC%"=="0" goto ok
if "%RC%"=="6" goto userquit
if "%RC%"=="-196608" goto nops1
if "%RC%"=="196608" goto nops1
goto runfail

:ok
echo.
rem 本次做了什么 -> 看 ps1 落的 一键解锁40HX-上次退出码.txt 里的 state=
rem   判不出来（文件缺失 / 没有 exit=0 行）一律按"装过"处理 -> 宁可多提示一次【完全关机】，也不能把装过的当只读放过
set "SF=%~dp0一键解锁40HX-上次退出码.txt"
set "ST="
if not exist "%SF%" goto ok-install
for /f "tokens=2 delims= " %%s in ('findstr /b /c:"exit=0" "%SF%" 2^>nul') do set "ST=%%s"
if not defined ST goto ok-install
echo %ST%| findstr /i /c:"state=check-only" >nul 2>&1
if not errorlevel 1 goto ok-readonly
echo %ST%| findstr /i /c:"state=user-go-bios" >nul 2>&1
if not errorlevel 1 goto ok-readonly
echo %ST%| findstr /i /c:"state=user-abort" >nul 2>&1
if not errorlevel 1 goto ok-readonly
echo %ST%| findstr /i /c:"state=undo" >nul 2>&1
if not errorlevel 1 goto ok-undo
goto ok-install

:ok-install
echo ============================================================
echo   安装类选项做完后：请【完全关机】再开机（必须，不是重启）
echo   算力解锁和 Gen3 熔丝影子清除都在开机 EFI 阶段完成；
echo   进 Windows 后约 15 秒，任务 40HX PCIe Gen3 Bring-up 会把链路切到 Gen3 x16。
echo   若本次选了 ReBAR，冷启动后解锁状态检查里 BAR1 应显示 8192 MiB。
echo   做法：开始菜单-关机，最好拔电 10 秒再开机；开机后双击 解锁状态检查.bat 看结论。
echo   需要 DP/DVI 显示：装好驱动后运行 官方驱动收尾.cmd（V19 + -display-enable；会关闭 GSP），再完全关机。
echo   上面若列了"重启前请先处理"的事项，请先处理再重启。
echo   选项 2/5（DEVID）：完全关机再开机后先用 DDU 卸载旧驱动，再装官方驱动，然后运行 官方驱动收尾.cmd（不接显示器可只选 3）。
echo   回退：用 一键卸载.cmd；显示输出用 恢复显示设置.cmd；旧 ReBAR 链仅保留 恢复Gen3原引导.cmd 清理历史链。
echo ============================================================
echo.
goto runend
:ok-readonly
echo ============================================================
echo   本次没有任何改动（只体检 / 你先去 BIOS 改设置项 / 在告警处选择了放弃）
echo   —— 直接关窗口即可；改完或想好了回来重跑本入口，它会重新体检、再给推荐。
echo ============================================================
echo.
goto runend
:ok-undo
echo ============================================================
echo   本次做的是撤销 ReBAR：已关闭 v3 ReBAR 策略，旧 ReBAR 链（如有）会回滚到原生 Windows 启动。
echo   算力解锁和 PCIe Gen3 的设置没有动。
echo   完全关机再开机后，BAR1 应回到 64 MiB。
echo ============================================================
echo.
goto runend
:userquit
echo.
echo ============================================================
echo   已按你的选择退出（没有安装任何东西）—— 没装 EFI/启动项/任务，
echo   开机时不会有任何本包动作，机器保持原样可用。详见上方说明。
echo ============================================================
echo.
goto runend
:runfail
echo.
echo [X] 没有全部成功（退出码 %RC%）—— 别急着关机，先看上面 [失败] 行
echo     把本窗口截图和 logs 目录里最新的 Gen3-*.log 或 ReBAR-Chain-*.log 发给技术；
echo     自查：打开 README.md（Gen3 说明）或 排查指引.md按退出码/日志索引。
echo.
goto runend

:runend
if exist "%~dp0一键解锁40HX-上次退出码.txt" type "%~dp0一键解锁40HX-上次退出码.txt"
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%

:oldarg
echo ============================================================
echo   [X] 参数 %~1 不再使用。
echo   新版安装选项：1 原生1F0B+ReBAR；2 DEVID+ReBAR；3 只修Gen3；4 原生1F0B无ReBAR；5 DEVID无ReBAR。
echo   旧 6/7 已分别改为新 5/2；旧 4/5 辅助脚本已移出菜单，请直接运行对应 .cmd。
echo   强制安装请用：一键解锁40HX.bat 1 force（或其他选项号 + force）。
echo ============================================================
if not "%NO_PAUSE%"=="1" pause
exit /b 2

:nops1
echo ============================================================
echo   [注意] 没能开始：PowerShell 没有读到 scripts\一键解锁40HX.ps1
echo.
echo   退出码 -196608 就是十六进制 0xFFFD0000 —— 这是 PowerShell 自己
echo   "脚本没能跑起来"的错误码，不是安装脚本报的错。也就是说下面这些
echo   一件都还没做：没改注册表、没写驱动、没动启动项、没改引导。
echo.
echo   常见原因，按可能性排序：
echo     1. 直接从压缩包里双击运行 —— 请先把 zip 完整解压到一个文件夹再运行
echo     2. 杀软把 scripts\一键解锁40HX.ps1 删了或隔离了（请到隔离区恢复，并把本目录加进信任区）
echo     3. 只把 一键解锁40HX.bat 拷了出来 —— 请整包拷贝
echo     4. 包放在映射的网络盘或共享目录上，提权后读不到 —— 请拷到本机硬盘
echo.
echo   正确解压后，本目录里应当能看到：
echo     一键解锁40HX.bat   scripts\一键解锁40HX.ps1   解锁状态检查.bat   payload\gen3\40HXInstaller.exe
echo   当前目录（可截图发回）
echo      "%~dp0"
echo.
echo   详细处置见 排查指引.md 第 5 节
echo ============================================================
if not "%NO_PAUSE%"=="1" pause >nul
exit /b 1
