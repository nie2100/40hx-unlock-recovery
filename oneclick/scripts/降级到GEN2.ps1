#Requires -Version 5.1
# =============================================================================
# 降级到GEN2.ps1 —— 把已安装的 40HX PCIe 策略切到 Gen2-only
#
# 用法（蓝屏/掉卡恢复）：
#   1. 开机时在启动菜单选原来的 Windows 启动项（不要选 40HX Unlock，即“不跑码”）
#   2. 进入 Windows 后，右键 维护工具\切换PCIe模式为GEN2.cmd → 以管理员身份运行（会自动提权）
#   3. 确认平台支持 Gen3、要切回 Gen3：改用 维护工具\切换PCIe模式为GEN3.cmd（写 0x5 + 任务 -gen3）
#
# 写入 GEN2.CFG 让 EFI 在下次开机按 Gen2 模式预埋，并安装旧版 Windows 侧
# 重训任务；同时清除 RMPcieLinkSpeed=0x5、把登录任务（历史任务名
# 40HX PCIe Gen3 Bring-up）的动作改为 -gen2-only。不改 EFI 文件本体、
# DEVID、ReBAR、显示输出，也不改算力/RT/+SM 解锁；不会请求 Gen3。需要管理员权限。
# =============================================================================
$ErrorActionPreference = 'Continue'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$script:Installer = Join-Path $script:Here 'payload\gen3\40HXInstaller.exe'
$script:Efi = Join-Path $script:Here 'payload\gen3\files\40HXUNLK.EFI'
$script:EfiArg = '"' + $script:Efi + '"'
$script:StateFile = Join-Path $script:Here 'state\unlock-state.json'
$script:TaskName = '40HX PCIe Gen3 Bring-up'
$script:ExpectedInstaller = '8e0e03e80c04b2b6657672e181ac6ac74fd1f5da3b46c3dfc991c0f385289b90'
$script:ExpectedEfi = '89165a832916118e43758329003d4b18975b46ed537c983f7bb74a278e88779b'
$script:StableDir = Join-Path $env:ProgramData 'CMP40HXGen3\app'
$script:StableInstaller = Join-Path $script:StableDir '40HXInstaller.exe'
$script:StableEfi = Join-Path $script:StableDir '40HXUNLK.EFI'

function Say { param([string]$T = '', [string]$Color = 'Gray') Write-Host $T -ForegroundColor $Color }
function Fail { param([string]$T) Say ('[失败] ' + $T) 'Red' }
function Warn { param([string]$T) Say ('[注意] ' + $T) 'Yellow' }
function Ok   { param([string]$T) Say ('[OK] ' + $T) 'Green' }
function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Get-Sha256Hex {
  param([string]$Path)
  try { return ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()) } catch { return '' }
}

function Ensure-StableTools {
  if ((Test-Path -LiteralPath $script:StableInstaller) -and (Get-Sha256Hex $script:StableInstaller) -eq $script:ExpectedInstaller -and
      (Test-Path -LiteralPath $script:StableEfi) -and (Get-Sha256Hex $script:StableEfi) -eq $script:ExpectedEfi) {
    return $true
  }
  try {
    New-Item -ItemType Directory -Force -Path $script:StableDir | Out-Null
    try {
      & icacls.exe $script:StableDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /C /Q 2>&1 | Out-Null
    } catch { }
    Copy-Item -LiteralPath $script:Installer -Destination $script:StableInstaller -Force -ErrorAction Stop
    Copy-Item -LiteralPath $script:Efi -Destination $script:StableEfi -Force -ErrorAction Stop
    $filesDir = Join-Path $script:StableDir 'files'
    if (-not (Test-Path -LiteralPath $filesDir)) { New-Item -ItemType Directory -Force -Path $filesDir | Out-Null }
    Copy-Item -LiteralPath $script:Efi -Destination (Join-Path $filesDir '40HXUNLK.EFI') -Force -ErrorAction Stop
    if ((Get-Sha256Hex $script:StableInstaller) -ne $script:ExpectedInstaller -or (Get-Sha256Hex $script:StableEfi) -ne $script:ExpectedEfi) {
      Fail '复制稳定工具后回读哈希不符'
      return $false
    }
    return $true
  } catch {
    Fail ('复制稳定工具失败：' + $_.Exception.Message)
    return $false
  }
}

function Invoke-Installer {
  param([string[]]$ArgList, [string]$Tag)
  $res = @{ Code = -1; Log = ''; TimedOut = $false; StartFailed = $false }
  $vlog = Join-Path $env:TEMP '40HX_installer.log'
  try { Remove-Item -LiteralPath $vlog -Force -ErrorAction SilentlyContinue } catch { }
  Say ('[*] ' + $Tag + ' ...') 'Cyan'
  try {
    $p = Start-Process -FilePath $script:Installer -ArgumentList (@('-elevated') + $ArgList) -PassThru -WindowStyle Hidden `
      -WorkingDirectory (Split-Path -Parent $script:Installer) -ErrorAction Stop
  } catch {
    $res.StartFailed = $true
    Fail ($Tag + ' 启动失败：' + $_.Exception.Message)
    return $res
  }
  $exited = $false
  try { $exited = $p.WaitForExit(600000) } catch { }
  if (-not $exited) {
    try { $p.Kill() } catch { }
    try { & taskkill /T /F /PID $p.Id 2>&1 | Out-Null } catch { }
    $res.TimedOut = $true
    $res.Code = 124
    Fail ($Tag + ' 超时（600 秒）')
    return $res
  }
  try { $res.Code = [int]$p.ExitCode } catch { $res.Code = -1 }
  Start-Sleep -Milliseconds 250
  if (Test-Path -LiteralPath $vlog) {
    try { $res.Log = (Get-Content -LiteralPath $vlog -Raw -Encoding UTF8 -ErrorAction Stop) } catch { $res.Log = '' }
    if ($res.Log) { Say $res.Log }
  }
  return $res
}

Say ''
Say '============================================================' 'Cyan'
Say '         CMP 40HX 切换到 PCIe Gen2-only' 'Cyan'
Say '============================================================' 'Cyan'
Say '  本脚本不需要先跑 40HX 解锁 EFI；在正常 Windows 里运行即可。' 'Gray'
Say '  写入 GEN2.CFG（不改 EFI 文件本体）并安装旧 Windows 重训任务；不改 DEVID/ReBAR/显示输出。' 'Gray'

if (-not (Test-Admin)) {
  Fail '需要管理员权限：请右键 维护工具\切换PCIe模式为GEN2.cmd → 以管理员身份运行（会自动提权）'
  exit 2
}
if (-not (Test-Path -LiteralPath $script:Installer -PathType Leaf)) {
  Fail ('找不到 ' + $script:Installer + '；请重新解压完整包')
  exit 1
}
if ((Get-Sha256Hex $script:Installer) -ne $script:ExpectedInstaller) {
  Fail '包内 40HXInstaller.exe 哈希不符；请重新解压完整包'
  exit 1
}
if (-not (Test-Path -LiteralPath $script:Efi -PathType Leaf)) {
  Fail ('找不到 ' + $script:Efi + '；请重新解压完整包')
  exit 1
}
if ((Get-Sha256Hex $script:Efi) -ne $script:ExpectedEfi) {
  Fail '包内 40HXUNLK.EFI 哈希不符；请重新解压完整包'
  exit 1
}
# 登录任务必须指向管理员可写、普通用户不可改的稳定副本；不能指向用户下载目录里的 exe。
if (-not (Ensure-StableTools)) { exit 1 }
$script:Installer = $script:StableInstaller

# 先撤销 Gen3 任务/0x5（即使下一步失败，也不会留下强上 Gen3 的策略），再写 Gen2-only 任务。
$off = Invoke-Installer @('-gen3-disable', '-lang', 'zh', '-efi', $script:EfiArg) '清除 Gen3 策略'
if ($off.Code -ne 0) {
  Warn ('清除旧 Gen3 策略返回 ' + $off.Code + '；继续尝试写 Gen2-only')
}
$g2 = Invoke-Installer @('-gen2-enable', '-lang', 'zh', '-efi', $script:EfiArg) '写入 Gen2-only 策略'
if ($g2.Code -ne 0) {
  Fail ('写入 Gen2-only 策略失败（exit=' + $g2.Code + '）')
  Say '  请确认 ESP 上是本包 v3.2.1 EFI，并以管理员运行。' 'Yellow'
  Say '  如反复失败：先运行 解锁状态检查.bat；若当前仍是 Gen3，不要运行 维护工具\恢复GEN2或GEN3.cmd，先确认 ESP/管理员/包哈希，必要时用上游 40HXInstaller.exe -gen3-disable 重试。' 'Yellow'
  exit 1
}

# 核对：任务动作必须是 -gen2-only；-status 里 RMPcieLinkSpeed 不能是 0x5，target 必须是 2。
$taskOk = $false
try {
  $task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction Stop
  $act = ((@($task.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ')
  $taskOk = ($act -match '(?i)-gen2-only')
  if (-not $taskOk) { Fail ('登录任务动作不是 -gen2-only: ' + $act) }
} catch {
  Fail ('读不到登录任务 ' + $script:TaskName + '：' + $_.Exception.Message)
}

$st = Invoke-Installer @('-status', '-lang', 'en') '核对 PCIe 策略'
$regTxt = ''
$target = -1
if ($st.Log) {
  $m = [regex]::Match($st.Log, '(?im)^\s*RMPcieLinkSpeed:\s*(.+?)\s*$')
  if ($m.Success) { $regTxt = $m.Groups[1].Value.Trim() }
  $m = [regex]::Match($st.Log, '(?im)^\s*PCIe logon target \(0 = unavailable\):\s*(\d+)')
  if ($m.Success) { $target = [int]$m.Groups[1].Value }
}
$regOk = ($regTxt -ne '' -and $regTxt -notmatch '(?i)0x5')
if ($regTxt -eq '') { Warn 'status 输出里没读到 RMPcieLinkSpeed；无法确认 0x5 已清除，本次按失败处理' }
elseif (-not $regOk) { Fail ('RMPcieLinkSpeed 仍为 ' + $regTxt + '（Gen2-only 必须清除 0x5）') }
else { Ok ('RMPcieLinkSpeed: ' + $regTxt) }
if ($target -gt 0) {
  if ($target -eq 2) { Ok 'PCIe 登录目标: 2（Gen2-only）' }
  else { Fail ('PCIe 登录目标仍为 ' + $target + '（期望 2 = Gen2-only）') }
} else {
  Warn 'status 输出里没读到 PCIe 登录目标（0 = unavailable）；以任务动作和 RMPcieLinkSpeed 为准'
}

if (-not $taskOk -or -not $regOk -or ($target -gt 0 -and $target -ne 2) -or $st.Code -ne 0) {
  Fail '核对未全部通过；Gen2-only 可能未完全生效。'
  Say '  请把本窗口截图和 %TEMP%\40HX_installer.log 发回；也可再运行一次本脚本。' 'Yellow'
  Say '  若仍失败：运行 解锁状态检查.bat 确认当前任务/0x5；不要改用 -gen3 或 恢复GEN2或GEN3 请求 Gen3。' 'Yellow'
  exit 1
}

# 同步本包状态文件里的 PCIe 模式（如存在）。不改 route/phase/显示等字段。
try {
  if (Test-Path -LiteralPath $script:StateFile -PathType Leaf) {
    $raw = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
      $obj = $raw | ConvertFrom-Json
      $obj | Add-Member -NotePropertyName 'pcieMode' -NotePropertyValue 'gen2' -Force
      $obj | Add-Member -NotePropertyName 'updatedAt' -NotePropertyValue (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss') -Force
      $tmpState = $script:StateFile + '.tmp'
      [IO.File]::WriteAllText($tmpState, ($obj | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
      Move-Item -LiteralPath $tmpState -Destination $script:StateFile -Force -ErrorAction Stop
      Say '已把 state\unlock-state.json 的 pcieMode 更新为 gen2' 'Gray'
    }
  }
} catch {
  Warn ('状态文件更新失败（不影响已写入的 PCIe 策略）：' + $_.Exception.Message)
}

# 安装旧的 Windows 侧重训任务。EFI 已经写入 GEN2.CFG；下一次开机由
# 兼容任务在驱动就绪后恢复策略并触发 root retrain。
$compatScript = Join-Path $script:ScriptDir 'Gen2兼容任务.ps1'
if (-not (Test-Path -LiteralPath $compatScript -PathType Leaf)) {
  Fail ('缺少 Gen2 兼容任务脚本: ' + $compatScript)
  exit 1
}
$compatOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $compatScript -Action Install 2>&1
$compatRc = $LASTEXITCODE
if ($compatOut) { $compatOut | ForEach-Object { Say ([string]$_) 'Gray' } }
if ($compatRc -ne 0) {
  Fail ('Gen2 兼容重训任务安装失败（exit=' + $compatRc + '）')
  exit 1
}

Say ''
Ok '已写入 Gen2-only 模式（EFI 预埋 + Windows 旧重训任务）。'
Say '  - RMPcieLinkSpeed=0x5 已清除' 'Green'
Say '  - 登录任务动作已改为 -gen2-only（任务名仍为 40HX PCIe Gen3 Bring-up）' 'Green'
Say '  - 旧 Gen2 重训任务 Gen2Win Rebind 已安装（登录后约 30 秒执行）' 'Green'
Say ''
Say '下一步：完全关机，再开机时选 40HX Unlock（恢复算力/DEVID 解锁）；' 'Yellow'
Say '开机时 EFI 会按 GEN2.CFG 做 Gen2 预埋；登录后旧重训任务会恢复策略并重训。' 'Yellow'
Say '如果你刚才是不跑码的正常启动：本次算力/DEVID 未解锁，属于正常现象；' 'Yellow'
Say '冷启动走 40HX Unlock 后才会恢复算力解锁，但 PCIe 只请求 Gen2。' 'Yellow'
Say '复查：解锁状态检查.bat。当前已是 Gen2-only，不要再用 -gen3 手动请求 Gen3；恢复GEN2或GEN3 只按当前模式修，不会切回 Gen3。' 'Yellow'
Say '确认平台支持 Gen3、要切回 Gen3：运行 维护工具\切换PCIe模式为GEN3.cmd（要求输入 GEN3 确认；写入后完全关机）。' 'Yellow'
exit 0
