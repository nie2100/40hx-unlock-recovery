@echo off
setlocal EnableExtensions
set "HX_NO_STAGE2=1"
set "G2W=%ProgramData%\CMP40HXGen2\windows"
if not exist "%G2W%\logs" md "%G2W%\logs" >nul 2>&1
set "WLOG=%G2W%\logs\gen2win-rebind.log"
>>"%WLOG%" echo ==== Gen2Win Rebind start %DATE% %TIME% ====
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%G2W%\Unpack-Drivers.ps1" -All -Quiet >>"%WLOG%" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%G2W%\40hx-retrain-inpout.ps1" -AllowPrime -Apply >>"%WLOG%" 2>&1
set "RC=%ERRORLEVEL%"
>>"%WLOG%" echo ==== Gen2Win Rebind exit %RC% ====
exit /b %RC%
