#Requires -Version 5.1
# =============================================================================
# 切换到GEN3.ps1 —— 把已安装的 40HX PCIe 策略从 Gen2-only 切回 Gen3
#
# 用法：
#   正常启动 Windows 后，右键 维护工具\切换PCIe模式为GEN3.cmd
#   → 以管理员身份运行（会自动提权），按提示输入 GEN3 确认。
#
# 写 RMPcieLinkSpeed=0x5，把登录任务（历史任务名 40HX PCIe Gen3 Bring-up）
# 的动作改回 -gen3，并移除 GEN2.CFG 与旧 Gen2 Windows 重训任务。不改 EFI
# 文件本体、DEVID、ReBAR、显示输出，也不改算力/RT/+SM 解锁；不会立即请求
# Gen3，需完全关机再开机后由登录任务请求。
# 需要管理员权限。Gen3 在部分卡/平台上可能 0x40/掉卡/蓝屏，使用前请确认。
# =============================================================================
$ErrorActionPreference = 'Continue'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$script:Installer = Join-Path $script:Here 'payload\gen3\40HXInstaller.exe'
$script:Efi = Join-Path $script:Here 'payload\gen3\files\40HXUNLK.EFI'
$script:EfiArg = '"' + $script:Efi + '"'
$script:StateFile = Join-Path $script:Here 'state\unlock-state.json'
$script:TaskName = '40HX PCIe Gen3 Bring-up'
$script:ExpectedInstaller = '36fc840dc195273bac7597632dd7cc5105f378ae859343f36cc41949227fa104'
$script:ExpectedEfi = 'f3a88fd18346e20875b9109d456da8e202c6c7325b757c9738d2446b5f94e506'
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
Say '         CMP 40HX 切换到 PCIe Gen3' 'Cyan'
Say '============================================================' 'Cyan'
Say '  写 PCIe 策略并移除 GEN2.CFG/旧重训任务；不改 EFI 文件本体/DEVID/ReBAR/显示输出。' 'Gray'
Say '  不会立即请求 Gen3；写入后需要完全关机再开机。' 'Gray'

if (-not (Test-Admin)) {
  Fail '需要管理员权限：请右键 维护工具\切换PCIe模式为GEN3.cmd → 以管理员身份运行（会自动提权）'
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

Say ''
Say '  [风险] Gen3 在部分卡/平台上会 SET_PCIE_SPEED(3) 返回 0x40，' 'Red'
Say '         导致 GPU is lost 或进系统蓝屏。已被证实 Gen3 不稳定的卡，请保持 Gen2-only。' 'Red'
Say '  [前提] NVIDIA 驱动已就绪；ESP 上是本包 v3.2.1 EFI；本次只切 Windows 策略。' 'Yellow'
Say '  [恢复] 若切换后蓝屏/掉卡：开机选原 Windows 启动项（不跑码）进入系统，运行 维护工具\切换PCIe模式为GEN2.cmd。' 'Yellow'
Say ''
Write-Host '  >> 输入 GEN3 后回车继续；其它任意键取消（不改任何东西）：' -ForegroundColor Yellow
$ans = Read-Host '  >'
if ($ans -ne 'GEN3') {
  Say '已取消，什么都没改。' 'Yellow'
  exit 0
}

$g3 = Invoke-Installer @('-gen3-enable', '-lang', 'zh', '-efi', $script:EfiArg) '写入 Gen3 策略'
if ($g3.Code -ne 0) {
  Fail ('写入 Gen3 策略失败（exit=' + $g3.Code + '）')
  Say '  请确认 NVIDIA 驱动已就绪（40HX 显示类键存在）、ESP 上是本包 v3.2.1 EFI，并以管理员运行。' 'Yellow'
  Say '  也可以先运行 解锁状态检查.bat 看设备码/驱动/EFI；修好后重试。' 'Yellow'
  exit 1
}

# 核对：任务动作必须是 -gen3；RMPcieLinkSpeed 必须是 0x5，target 必须是 3。
$taskOk = $false
try {
  $task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction Stop
  $act = ((@($task.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ')
  $taskOk = ($act -match '(?i)(^|\s)-gen3(\s|$)' -or $act -match '(?i)\-gen3\s+-silent')
  if (-not $taskOk) { Fail ('登录任务动作不是 -gen3: ' + $act) }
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
$regOk = ($regTxt -match '(?i)^0x5$')
if (-not $regOk) { Fail ('RMPcieLinkSpeed 当前为 ' + $regTxt + '（Gen3 期望 0x5）') }
else { Ok ('RMPcieLinkSpeed: ' + $regTxt) }
if ($target -gt 0) {
  if ($target -eq 3) { Ok 'PCIe 登录目标: 3（Gen3）' }
  else { Fail ('PCIe 登录目标仍为 ' + $target + '（期望 3 = Gen3）') }
} else {
  Warn 'status 输出里没读到 PCIe 登录目标（0 = unavailable）；以任务动作和 RMPcieLinkSpeed 为准'
}

if (-not $taskOk -or -not $regOk -or ($target -gt 0 -and $target -ne 3) -or $st.Code -ne 0) {
  Fail '核对未全部通过；Gen3 可能未完全生效。'
  Say '  请把本窗口截图和 %TEMP%\40HX_installer.log 发回；也可再运行一次本脚本。' 'Yellow'
  Say '  若仍失败：运行 解锁状态检查.bat 确认当前任务/0x5；需要回退时运行 维护工具\切换PCIe模式为GEN2.cmd。' 'Yellow'
  Say '  开关已写但查询失败时，不要多次重复请求 Gen3；先按提示完全关机再看结果。' 'Yellow'
  exit 1
}

# Gen3 模式不能留下旧的 Gen2 Windows 侧重训任务/驱动副本；否则下次登录
# 旧任务会再次改 PCIe 策略并尝试把链路拉回 Gen2。
$compatScript = Join-Path $script:ScriptDir 'Gen2兼容任务.ps1'
if (-not (Test-Path -LiteralPath $compatScript -PathType Leaf)) {
  Fail ('缺少 Gen2 兼容任务脚本: ' + $compatScript)
  exit 1
}
$compatOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $compatScript -Action Remove 2>&1
$compatRc = $LASTEXITCODE
if ($compatOut) { $compatOut | ForEach-Object { Say ([string]$_) 'Gray' } }
if ($compatRc -ne 0) {
  Fail ('移除旧 Gen2 兼容重训任务失败（exit=' + $compatRc + '）')
  exit 1
}

# 同步本包状态文件里的 PCIe 模式（如存在）。不改 route/phase/显示等字段。
try {
  if (Test-Path -LiteralPath $script:StateFile -PathType Leaf) {
    $raw = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
      $obj = $raw | ConvertFrom-Json
      $obj | Add-Member -NotePropertyName 'pcieMode' -NotePropertyValue 'gen3' -Force
      $obj | Add-Member -NotePropertyName 'updatedAt' -NotePropertyValue (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss') -Force
      $tmpState = $script:StateFile + '.tmp'
      [IO.File]::WriteAllText($tmpState, ($obj | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
      Move-Item -LiteralPath $tmpState -Destination $script:StateFile -Force -ErrorAction Stop
      Say '已把 state\unlock-state.json 的 pcieMode 更新为 gen3' 'Gray'
    }
  } else {
    Warn '没有找到 state\unlock-state.json；Windows 策略已写入，但一键包下次可能要求重新部署'
  }
} catch {
  Warn ('状态文件更新失败（不影响已写入的 PCIe 策略）：' + $_.Exception.Message)
}

Say ''
Ok '已切回 PCIe Gen3。'
Say '  - RMPcieLinkSpeed=0x5 已写入' 'Green'
Say '  - 登录任务动作已改为 -gen3（任务名仍为 40HX PCIe Gen3 Bring-up）' 'Green'
Say '  - GEN2.CFG 与旧 Gen2 重训任务已移除' 'Green'
Say '  - 本次没有立即请求 Gen3，避免当场触发 0x40/掉卡' 'Green'
Say ''
Say '下一步：完全关机，再开机（不是重启）；开机走 40HX Unlock。' 'Yellow'
Say '登录约 15 秒后任务会请求 Gen3；若开机过程中掉卡/蓝屏，改用 维护工具\切换PCIe模式为GEN2.cmd。' 'Yellow'
Say '复查：解锁状态检查.bat。切换不改 EFI 文件本体/DEVID/ReBAR/显示输出。' 'Yellow'
exit 0
