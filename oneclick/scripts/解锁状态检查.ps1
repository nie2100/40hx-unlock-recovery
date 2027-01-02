#Requires -Version 5.1
# =============================================================================
# 解锁状态检查.ps1 —— CMP 40HX 解锁状态检查（只读，不写硬件）
#   · 算力解锁（SS0，unlocked=true）        · 算力实测（CUDA FP32/FP16/Tensor/显存带宽）
#   · PCIe 链路（Gen2 或 Gen3 x16，按所选模式）   · PCIe 速度检测（实测 H2D/D2H 带宽）
#   · ReBAR 8 GiB（BAR1）                   · PCIe 登录任务（Gen3 或 Gen2-only）/ RMPcieLinkSpeed / 设备状态码
#   · 视频输出口硬件能力（NVAPI allOut / 连接 / EDID）与显示类键 vbios 识别（随包零售 RTX 2070 profile / 旧版 V19 / DP++）
#   · 当前版本部署状态（state\unlock-state.json：路线 / 阶段 / 所选 PCIe 模式）
#   · PCIe 请求暂停标记（HKLM\SOFTWARE\CMP40HX\PCIePaused）
# 颜色：解锁成功项 = 绿色；未解锁/未达标项 = 红色；未开启/未实测项（含可选显示输出未解锁）= 黄色
# 退出码：0 = 核心项全绿（算力 + PCIe 当前模式达标 + 对应任务、实测达标）；2 = 有未解锁/未达标项；3 = 核心状态通过但未测全、尚未收尾或 state 未确认
# 需要管理员：PCIe 任务在非管理员下会被读成未注册（误报）；从 解锁状态检查.bat 启动会自动请求 UAC。
# =============================================================================
$ErrorActionPreference = 'Continue'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$script:Green = 0; $script:Red = 0; $script:Yellow = 0
$script:RedList = New-Object System.Collections.ArrayList
$script:Res = @{}

function Say([string]$T, [string]$C = 'Gray') { Write-Host $T -ForegroundColor $C }
function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}
function Item([string]$Status, [string]$Label, [string]$Text) {
  # Status: OK=绿 / NG=红 / OFF=黄 / INFO=灰
  if ($Status -eq 'OK') { $script:Green++; Say ('  √  ' + $Label + ' : ' + $Text) 'Green' }
  elseif ($Status -eq 'NG') { $script:Red++; [void]$script:RedList.Add($Label); Say ('  ×  ' + $Label + ' : ' + $Text) 'Red' }
  elseif ($Status -eq 'OFF') { $script:Yellow++; Say ('  !  ' + $Label + ' : ' + $Text) 'Yellow' }
  else { Say ('  ·  ' + $Label + ' : ' + $Text) 'Gray' }
}
function Get-V20BaseV19Sha256([byte[]]$b) {
  # V20 = V19 + DCB[4] TMDS 双模通路 + Conn[0].dp=2；还原这两处后计算 V19 哈希。
  if ($null -eq $b -or $b.Length -ne 327168) { return '' }
  $dcb = @(0x62, 0x0F, 0x80, 0x02, 0x20, 0x00, 0x02, 0x00)
  for ($i = 0; $i -lt 8; $i++) { if ($b[0x53EF + $i] -ne $dcb[$i]) { return '' } }
  $conn = @(0x46, 0x80, 0x02, 0x00)
  for ($i = 0; $i -lt 4; $i++) { if ($b[0x55CA + $i] -ne $conn[$i]) { return '' } }
  $segments = @(0x00000, 0x0F400, 0x20400, 0x2BA00, 0x4E200, 0x4FE00)
  for ($n = 0; $n -lt 5; $n++) {
    $sum = 0
    for ($i = $segments[$n]; $i -lt $segments[$n + 1]; $i++) { $sum = ($sum + $b[$i]) -band 0xFF }
    if ($sum -ne 0) { return '' }
  }
  $copy = New-Object byte[] $b.Length
  [Array]::Copy($b, 0, $copy, 0, $b.Length)
  $copy[0x53EF] = 0x0F
  for ($i = 1; $i -lt 8; $i++) { $copy[0x53EF + $i] = 0 }
  $copy[0x55CA] = 0x46; $copy[0x55CB] = 0; $copy[0x55CC] = 0x02; $copy[0x55CD] = 0
  $s = 0
  for ($i = 0; $i -lt 0xF3FF; $i++) { $s = ($s + $copy[$i]) -band 0xFF }
  $copy[0xF3FF] = [byte]((256 - $s) -band 0xFF)
  return ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($copy)) -replace '-', '').ToLowerInvariant()
}
function Show-StatusResultPanel {
  param(
    [string]$Headline,
    [string]$Outcome = 'ok',
    [string[]]$UserActions = @(),
    [string[]]$Notes = @(),
    [string]$Footer = ''
  )
  $icon = switch ($Outcome) { 'ok' { '√' } 'warn' { '!' } 'fail' { '×' } default { '√' } }
  $color = switch ($Outcome) { 'ok' { 'Green' } 'warn' { 'Yellow' } 'fail' { 'Red' } default { 'Green' } }
  Say ''
  Say ('=' * 66) 'DarkGray'
  Say ('  ' + $icon + ' ' + $Headline) $color
  if (@($Notes).Count -gt 0) {
    Say ('-' * 66) 'DarkGray'
    foreach ($n in @($Notes)) { Say ('  ' + [string]$n) 'Yellow' }
  }
  if (@($UserActions).Count -gt 0) {
    Say ('-' * 66) 'DarkGray'
    Write-Host '  ★ 接下来你需要做' -ForegroundColor Black -BackgroundColor Yellow
    for ($n = 0; $n -lt @($UserActions).Count; $n++) {
      Say ('    ' + ($n + 1) + '. ' + [string]$UserActions[$n]) 'White'
    }
  }
  if ($Footer) { Say ('  ' + $Footer) 'Gray' }
  Say ('=' * 66) 'DarkGray'
  Say ''
}
function Get-OutputMaskNames([long]$Mask) {
  $names = @()
  if ($Mask -band 0x400) { $names += 'J1 DP' }
  if ($Mask -band 0x100) { $names += 'J5 DVI' }
  if ($names.Count -gt 0) { return ($names -join ' / ') }
  if ($Mask -ne 0) { return ('其他位=0x' + $Mask.ToString('x')) }
  return '无'
}

Say ''
Say ('=' * 66) 'Cyan'
Say '           40HX 解锁状态检查（算力 / PCIe / ReBAR / 显示输出）' 'Cyan'
Say ('=' * 66) 'Cyan'
$isAdmin = Test-Admin
if ($isAdmin) { Say '  管理员: 是' 'Gray' } else { Say '  管理员: 否（PCIe 任务可能被误读成未注册；请用 解锁状态检查.bat 启动以自动请求管理员）' 'Yellow' }

# ---------------------------------------------------------------- 当前版本 state / 阶段
$script:StateFile = Join-Path $script:Here 'state\unlock-state.json'
$state = $null; $stateErr = ''
if (Test-Path -LiteralPath $script:StateFile -PathType Leaf) {
  try {
    $rawState = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($rawState)) { throw 'state 文件为空' }
    $state = $rawState | ConvertFrom-Json
    if ($null -eq $state) { throw 'state 文件内容为空' }
  } catch { $stateErr = $_.Exception.Message }
}
$stateReadFailed = ($stateErr -ne '')
$statePhase = if ($state -and $state.phase) { [string]$state.phase } else { '' }
$statePcie = if ($state -and ([string]$state.pcieMode -in @('gen2','gen3'))) { [string]$state.pcieMode } else { '' }
$stateRoute = if ($state -and ([string]$state.route -in @('native','official'))) { [string]$state.route } else { '' }
$pendingState = ($statePhase -in @('deploying','deployed'))
Say ''
Say '==== 部署状态 ====' 'Cyan'
if ($stateReadFailed) { Item 'OFF' '部署状态' ('state 读取失败：' + $stateErr + '（下面按任务/注册表判断；重新运行入口可重建）') }
elseif (-not $state) { Item 'INFO' '部署状态' '未找到 state\unlock-state.json（旧包/未从本包入口运行/已卸载）' }
else {
  $routeTxt = if ($stateRoute -eq 'official') { '官方驱动（DEVID）' } elseif ($stateRoute -eq 'native') { '原生 1F0B' } else { '未记录' }
  $phaseTxt = switch ($statePhase) {
    'deploying' { '部署未完成' }
    'deployed' { '首次部署完成，待收尾' }
    'finish-done' { '收尾完成' }
    default { '未记录' }
  }
  $modeTxt = if ($statePcie -eq 'gen2') { 'Gen2 兼容特殊模式' } elseif ($statePcie -eq 'gen3') { 'Gen3 新机制' } else { '未记录' }
  Item $(if ($statePhase -eq 'finish-done') { 'OK' } elseif ($pendingState) { 'OFF' } else { 'INFO' }) '部署状态' ('路线 ' + $routeTxt + ' / 阶段 ' + $phaseTxt + ' / 所选 PCIe ' + $modeTxt)
}

# ---------------------------------------------------------------- v3 状态
$st = @{ Available = $false; Gpu = $false; Unlocked = $null; PcieCur = -1; PcieMax = -1; Width = -1; Bar1 = -1; TaskReg = $null; TaskTarget = -1; TaskAction = ''; RmPcie = ''; SecureBoot = $null }
$inst = Join-Path $script:Here 'payload\gen3\40HXInstaller.exe'
if (Test-Path -LiteralPath $inst) {
  $tmp = Join-Path $env:TEMP ('40hx_state_' + $PID + '.txt')
  try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { }
  try {
    $p = Start-Process -FilePath $inst -ArgumentList @('-elevated', '-status', '-lang', 'zh', '-log', ('"' + $tmp + '"')) -PassThru -WindowStyle Hidden -WorkingDirectory (Split-Path -Parent $inst) -ErrorAction Stop
    if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { } }
    if (Test-Path -LiteralPath $tmp) {
      $t = [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8)
      $m = [regex]::Match($t, '(?im)^\s*GPU 40HX detected:\s*(true|false)\s*$')
      if ($m.Success) { $st.Gpu = ($m.Groups[1].Value -eq 'true'); $st.Available = $true }
      $m = [regex]::Match($t, '(?im)^\s*RMPcieLinkSpeed:\s*(.+?)\s*$')
      if ($m.Success) { $st.RmPcie = $m.Groups[1].Value.Trim() }
      $m = [regex]::Match($t, '(?im)^\s*(?:Gen3 task|PCIe task) \(40HX PCIe Gen3 Bring-up\):\s*registered=(true|false)')
      if ($m.Success) { $st.TaskReg = ($m.Groups[1].Value -eq 'true') }
      $m = [regex]::Match($t, '(?im)^\s*PCIe logon target \(0 = unavailable\):\s*(\d+)')
      if ($m.Success) { $st.TaskTarget = [int]$m.Groups[1].Value }
      $m = [regex]::Match($t, '(?im)^\s*GPU\s+\S+:\s+PCIe Gen(\d+) x(\d+) \(max Gen(\d+)\)')
      if ($m.Success) { $st.PcieCur = [int]$m.Groups[1].Value; $st.Width = [int]$m.Groups[2].Value; $st.PcieMax = [int]$m.Groups[3].Value }
      $m = [regex]::Match($t, '(?im)^\s*GPU\s+\S+:.*?BAR1\s+(\d+)\s+MiB')
      if ($m.Success) { $st.Bar1 = [int]$m.Groups[1].Value }
      $m = [regex]::Match($t, '(?im)^\s*GPU\s+\S+:.*?unlocked=(true|false)')
      if ($m.Success) { $st.Unlocked = ($m.Groups[1].Value -eq 'true') }
    }
    try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { }
  } catch { }
}
$gen2Win = $false
try { $gen2Win = [bool](Get-ScheduledTask -TaskName 'Gen2Win Rebind' -ErrorAction SilentlyContinue) } catch { }
try {
  $to = Get-ScheduledTask -TaskName '40HX PCIe Gen3 Bring-up' -ErrorAction SilentlyContinue
  if ($to) {
    $st.TaskReg = $true
    $st.TaskAction = ((@($to.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ')
  } elseif ($null -eq $st.TaskReg) {
    $st.TaskReg = $false
  }
} catch { }
$policyMode = 'unknown'
if ($st.TaskReg -eq $true) {
  $act = [string]$st.TaskAction
  if (($st.TaskTarget -eq 2 -or $st.TaskTarget -le 0) -and ($act -match '(?i)-gen2-only' -or ($st.TaskTarget -eq 2 -and $act -eq '')) -and ($st.RmPcie -notmatch '(?i)0x5|^5$|0x05')) { $policyMode = 'gen2' }
  elseif (($st.TaskTarget -eq 3 -or $st.TaskTarget -le 0) -and ($act -match '(?i)-gen3(\s|$)' -or ($st.TaskTarget -eq 3 -and $act -eq '')) -and ($st.RmPcie -match '(?i)0x5|^5$|0x05')) { $policyMode = 'gen3' }
}
$observedMode = $policyMode
if ($statePcie) { $policyMode = $statePcie }
$targetMode = if ($policyMode -ne 'unknown') { $policyMode } elseif ($observedMode -ne 'unknown') { $observedMode } else { '' }
$pendingPcie = $pendingState

# ---------------------------------------------------------------- nvidia-smi 兜底（名称/驱动/显存/BAR1）
$smi = Join-Path $env:WINDIR 'System32\nvidia-smi.exe'
$gpuName = ''; $drv = ''; $bar1 = $st.Bar1; $smiOk = $false
$smiPresent = (Test-Path -LiteralPath $smi); $smiRaw = ''
if ($smiPresent) {
  try {
    $smiOut = (& $smi '--query-gpu=name,driver_version' '--format=csv,noheader' 2>&1 | Out-String)
    $smiRaw = $smiOut.Trim()
    foreach ($ln in (@($smiOut -split '\r?\n'))) {
      $a = @($ln.Trim() -split ',')
      if ($a.Count -ge 2 -and $a[0].Trim() -and $a[1].Trim()) { $gpuName = $a[0].Trim(); $drv = $a[1].Trim(); $smiOk = $true; break }
    }
  } catch { $smiRaw = $_.Exception.Message }
  if ($bar1 -lt 0) {
    try {
      $q = (& $smi -q -d MEMORY 2>$null | Out-String)
      $m = [regex]::Match($q, '(?s)BAR1 Memory Usage.*?Total\s*:\s*(\d+)\s*MiB')
      if ($m.Success) { $bar1 = [int]$m.Groups[1].Value; $st.Bar1 = $bar1 }
    } catch { }
  }
}

# ---------------------------------------------------------------- 设备管理器状态码
$devCode = $null
$devId = ''
try {
  $cand = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_(1F0B|1F06|1F07)' })
  $devs = @()
  foreach ($d in $cand) {
    if ($d.InstanceId -match 'DEV_1F0B' -or $d.InstanceId -match 'SUBSYS_88041043') { $devs += $d; continue }
    $hw = @()
    try { $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction SilentlyContinue).Data) } catch { }
    if ((($hw -join ',') -match '(?i)CC_0302')) { $devs += $d }
  }
  foreach ($d in $devs) {
    if (-not $devId -and $d.InstanceId -match 'DEV_([0-9A-Fa-f]{4})') { $devId = $Matches[1].ToUpperInvariant() }
    $pc = (Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue).Data
    if ($null -ne $pc -and ([string]$pc) -match '^\d+$') { if ($null -eq $devCode -or [int]$pc -gt $devCode) { $devCode = [int]$pc } }
  }
  if ($devs.Count -eq 0) { $devCode = -2 }
} catch { }

# ---------------------------------------------------------------- 驱动是否真的可用（nvidia-smi 能枚举到卡）
$devPresent = ($st.Gpu -or ($devCode -ge 0))
# v3 状态已通过 RM 读到链路/SS0 时，即使 nvidia-smi 枚举失败也不判驱动缺失
$rmAuthoritative = ($st.PcieMax -ge 1) -or ($st.Unlocked -eq $true)
$driverMissing = (-not $smiOk) -and $devPresent -and (-not $rmAuthoritative)
$driverMissingTxt = ''
if ($driverMissing) {
  if (-not $smiPresent) { $driverMissingTxt = 'nvidia-smi.exe 不存在（NVIDIA 驱动未安装）' }
  elseif ($smiRaw -match '(?i)No devices were found') { $driverMissingTxt = 'nvidia-smi 报告 No devices were found' }
  elseif ($smiRaw -match '(?i)NVIDIA-SMI has failed|Failed to initialize NVML|Driver/library version mismatch') { $driverMissingTxt = 'nvidia-smi 报错：' + ($smiRaw -replace '\s+', ' ') }
  elseif ($smiRaw) { $driverMissingTxt = 'nvidia-smi 读不到显卡：' + ($smiRaw -replace '\s+', ' ') }
  else { $driverMissingTxt = 'nvidia-smi 没有输出' }
}

# ---------------------------------------------------------------- 设备 / 驱动
Say ''
Say '==== 设备 / 驱动 ====' 'Cyan'
if ($smiOk) {
  Item 'INFO' '显卡' ($gpuName + $(if ($drv) { '   驱动 ' + $drv } else { '' }))
} elseif ($devPresent) {
  Item 'NG' 'NVIDIA 驱动' ('没起来（' + $driverMissingTxt + '）：卡能在设备管理器看到，但没有 nvlddmkm/RM，PCIe 链路训练和 CUDA 实测都跑不了。先修驱动（DDU 后只装一种与当前设备 ID 匹配的驱动），不要先归因 EFI/PCIe')
} else {
  Item 'NG' '显卡' '没检测到 CMP 40HX（卡不在位 / 驱动没装 / 设备被禁用）'
}
if ($devId) {
  $idMode = if ($devId -in @('1F06','1F07')) { 'DEVID 换 ID 成功（官方驱动模式）' } else { '原生 1F0B（未换 ID）' }
  Item 'INFO' '设备 ID' ($devId + '（' + $idMode + '）')
}
if ($null -eq $devCode -or $devCode -eq -1) { Item 'OFF' '设备管理器状态码' '读不到（以其它项为准）' }
elseif ($devCode -eq -2) { Item 'OFF' '设备管理器状态码' '没匹配到 40HX 设备（1F0B/1F06/1F07）' }
elseif ($devCode -eq 0) { Item 'OK' '设备管理器状态码' ('0（工作正常）' + $(if ($driverMissing) { ' —— 可能绑定的是系统基本显示驱动，不代表 NVIDIA 驱动在工作' } else { '' })) }
else {
  $desc = @{ 1='未安装或未正确配置'; 3='驱动损坏或资源不足'; 10='设备无法启动（重装驱动 / 完全关机）'; 12='分不到 PCI 地址空间（开 Above 4G）'; 14='改了配置要重启（完全关机再开机）'; 18='需要重装驱动'; 19='注册表配置损坏（重装/DDU）'; 21='正在被移除（重启即可）'; 22='设备被禁用（设备管理器里启用）'; 24='设备不在位/驱动没装全'; 28='驱动没装'; 31='驱动加载失败（重装驱动/杀软信任）'; 43='驱动报告问题并停用（先禁用→启用设备，再完全关机）'; 45='设备当前不在位'; 52='驱动签名验不过（重装官方驱动）' }
  $d2 = if ($desc.ContainsKey([int]$devCode)) { $desc[[int]$devCode] } else { '未收录状态码' }
  Item 'NG' '设备管理器状态码' ([string]$devCode + '（' + $d2 + '）')
}

# ---------------------------------------------------------------- 解锁状态
Say ''
Say '==== 解锁状态 ====' 'Cyan'
if (-not $st.Available) {
  Item 'OFF' 'v3 状态接口' '读不到（payload\gen3\40HXInstaller.exe 缺失或无法运行；下面用 nvidia-smi/注册表兜底）'
}
if ($st.Unlocked -eq $true) { Item 'OK' '算力解锁 (SS0)' 'unlocked=true —— 已解锁' }
elseif ($st.Unlocked -eq $false -and $driverMissing) { Item 'OFF' '算力解锁 (SS0)' '读不到真实 SS0（NVIDIA 驱动没起来，RM 读不到；不能据此判断 EFI 没跑，先修驱动）' }
elseif ($st.Unlocked -eq $false) { Item 'NG' '算力解锁 (SS0)' 'unlocked=false —— 未解锁（完全关机再开机，让解锁 EFI 跑一次）' }
else { Item 'OFF' '算力解锁 (SS0)' '读不到（看下面算力实测）' }

if ($statePcie -eq 'gen3' -and (($observedMode -eq 'gen3') -or ($st.TaskReg -eq $true) -or ($st.RmPcie -match '0x5|^5$|0x05'))) {
  Item 'NG' 'PCIe 模式一致性' ('state 记录 Gen3 新机制，但检测到旧 PCIe 登录任务/0x5 策略 —— 运行 维护工具\恢复GEN2或GEN3.cmd 或重新运行入口')
} elseif ($statePcie -eq 'gen2' -and $observedMode -ne 'gen2' -and ($st.TaskReg -eq $true -or ($st.RmPcie -match '0x5|^5$|0x05'))) {
  Item 'NG' 'PCIe 模式一致性' ('state 记录 Gen2 兼容，但任务/注册表检测为 ' + $observedMode + ' —— 运行 维护工具\恢复GEN2或GEN3.cmd')
}
$needGen = if ($targetMode -eq 'gen3') { 3 } elseif ($targetMode -eq 'gen2') { 2 } else { 2 }
$pcieLinkOk = $false
if ($pendingPcie) {
  $linkNowTxt = if ($st.PcieMax -ge 1) { '当前 Gen' + $st.PcieCur + ' x' + $st.Width + ' / 最大 Gen' + $st.PcieMax + ' x' + $st.Width } else { '当前读不到链路' }
  Item 'OFF' 'PCIe 链路' ($linkNowTxt + ' —— 尚未收尾（所选模式 ' + $(if ($targetMode) { $targetMode } else { '未记录' }) + '，收尾后再核对）')
} elseif ($targetMode -eq 'gen2') {
  if ($st.PcieMax -eq 2 -and $st.Width -ge 16) {
    $pcieLinkOk = $true
    Item 'OK' 'PCIe 链路' ('当前 Gen' + $st.PcieCur + ' x' + $st.Width + ' / 最大 Gen2 x16（Gen2-only 目标达标）')
  } elseif ($st.PcieMax -eq 2) {
    Item 'NG' 'PCIe 链路' ('当前 Gen' + $st.PcieCur + ' x' + $st.Width + ' / 最大 Gen2 x' + $st.Width + ' —— Gen2 已达但宽度不是 x16（插槽/延长线/转接卡）')
  } elseif ($st.PcieMax -gt 2) {
    Item 'NG' 'PCIe 链路' ('当前 Gen' + $st.PcieCur + ' x' + $st.Width + ' / 最大 Gen' + $st.PcieMax + ' x' + $st.Width + ' —— Gen2-only 模式却读到更高代数，Gen2-only 未生效（检查 GEN2.CFG/0x5/任务）')
  } elseif ($st.PcieMax -ge 1) {
    Item 'NG' 'PCIe 链路' ('当前 Gen' + $st.PcieCur + ' x' + $st.Width + ' / 最大 Gen' + $st.PcieMax + ' x' + $st.Width + ' —— 没到 Gen2（看 PCIe 任务/BIOS/EFI）')
  } else {
    Item 'OFF' 'PCIe 链路' $(if ($driverMissing) { '读不到（NVIDIA 驱动没起来；先修驱动）' } else { '读不到' })
  }
} elseif ($st.PcieMax -ge $needGen -and $st.Width -ge 16) {
  $pcieLinkOk = $true
  Item 'OK' 'PCIe 链路' ('当前 Gen' + $st.PcieCur + ' x' + $st.Width + ' / 最大 Gen' + $st.PcieMax + ' x' + $st.Width + '（目标 Gen' + $needGen + '）')
}
elseif ($st.PcieMax -ge 2) { Item 'NG' 'PCIe 链路' ('当前 Gen' + $st.PcieCur + ' x' + $st.Width + ' / 最大 Gen' + $st.PcieMax + ' x' + $st.Width + ' —— 没到目标 Gen' + $needGen + ' 或宽度不是 x16（插槽/延长线/转接卡）') }
elseif ($st.PcieMax -ge 1) { Item 'NG' 'PCIe 链路' ('当前 Gen' + $st.PcieCur + ' x' + $st.Width + ' / 最大 Gen' + $st.PcieMax + ' —— 没到 Gen2（看 PCIe 任务/BIOS/EFI）') }
else { Item 'OFF' 'PCIe 链路' $(if ($driverMissing) { '读不到（NVIDIA 驱动没起来；先修驱动）' } else { '读不到' }) }

if ($st.Bar1 -eq 8192) { Item 'OK' 'ReBAR 8 GiB' '已开启（BAR1 = 8192 MiB）' }
elseif ($st.Bar1 -eq 64) { Item 'OFF' 'ReBAR 8 GiB' '未开启（BAR1 = 64 MiB，可选功能；要开见 README 的 ReBAR 说明）' }
elseif ($st.Bar1 -gt 0) { Item 'OFF' 'ReBAR 8 GiB' ('BAR1 = ' + $st.Bar1 + ' MiB') }
else { Item 'OFF' 'ReBAR 8 GiB' '读不到' }

if ($policyMode -eq 'gen2') {
  if ($st.TaskReg -eq $true -and $st.TaskAction -match '(?i)-gen2-only') { Item 'OK' 'PCIe 登录任务' '已注册，Gen2 兼容动作 -gen2-only（特殊模式正常）' }
  elseif ($pendingState) { Item 'OFF' 'PCIe 登录任务' ('尚未写入（阶段=' + $statePhase + '；收尾时写入）') }
  else { Item 'NG' 'PCIe 登录任务' 'Gen2 兼容模式缺少 -gen2-only 登录任务 —— 运行 维护工具\切换PCIe模式为GEN2.cmd' }
} elseif ($policyMode -eq 'gen3') {
  if ($st.TaskReg -eq $true) { Item 'NG' 'PCIe 登录任务' ('Gen3 新机制不应有登录任务（发现 ' + $st.TaskAction + '）—— 运行 维护工具\恢复GEN2或GEN3.cmd') }
  elseif ($pendingState) { Item 'OFF' 'PCIe 登录任务' '收尾后确认（Gen3 新机制应无登录任务）' }
  else { Item 'OK' 'PCIe 登录任务' '无（Gen3 新机制正常；自动升速依赖随包零售 RTX 2070 显示 profile）' }
} else { Item 'OFF' 'PCIe 登录任务' '读不到（需管理员 / state 未记录）' }

if ($policyMode -eq 'gen2') {
  if ($gen2Win) { Item 'OK' 'Gen2 重训任务' 'Gen2Win Rebind 已注册（登录后约 30 秒运行）' }
  elseif ($pendingState) { Item 'OFF' 'Gen2 重训任务' '尚未写入（收尾时安装）' }
  else { Item 'NG' 'Gen2 重训任务' '缺少 Gen2Win Rebind —— 运行 维护工具\切换PCIe模式为GEN2.cmd' }
} elseif ($policyMode -eq 'gen3' -and $gen2Win) {
  Item 'NG' 'Gen2 重训任务' 'Gen3 新机制不应保留 Gen2Win Rebind —— 运行 维护工具\切换PCIe模式为GEN3.cmd'
} elseif ($policyMode -eq 'gen3') {
  Item 'OK' 'Gen2 重训任务' '无（Gen3 新机制正常）'
}

if ($policyMode -eq 'gen3') {
  if ($st.RmPcie -match '0x5|^5$|0x05') { Item 'NG' 'RMPcieLinkSpeed' ($st.RmPcie + '（Gen3 新机制不应保留 0x5）—— 运行 维护工具\恢复GEN2或GEN3.cmd') }
  elseif ($st.RmPcie) { Item 'OK' 'RMPcieLinkSpeed' ($st.RmPcie + '（Gen3 新机制正常）') }
  else { Item 'OFF' 'RMPcieLinkSpeed' '读不到' }
} elseif ($policyMode -eq 'gen2') {
  if ($st.RmPcie -match '0x5|^5$|0x05') { Item 'NG' 'RMPcieLinkSpeed' ($st.RmPcie + '（Gen2 兼容不应保留 0x5）—— 运行 维护工具\切换PCIe模式为GEN2.cmd') }
  elseif ($st.RmPcie -eq 'absent') { Item 'OK' 'RMPcieLinkSpeed' 'absent（Gen2 兼容正常）' }
  elseif ($st.RmPcie) { Item 'OK' 'RMPcieLinkSpeed' ($st.RmPcie + '（非 0x5；Gen2 兼容不需要该键）') }
  else { Item 'OFF' 'RMPcieLinkSpeed' '读不到' }
} else {
  if ($st.RmPcie) { Item 'INFO' 'RMPcieLinkSpeed' $st.RmPcie } else { Item 'OFF' 'RMPcieLinkSpeed' '读不到' }
}

# ---------------------------------------------------------------- PCIe 请求暂停标记（当前版本）
$pauseTxt = @()
$pauseReadOk = $true
$pauseErr = ''
try {
  $pk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\CMP40HX\PCIePaused', $false)
  if ($null -ne $pk) {
    try {
      foreach ($n in @($pk.GetValueNames())) {
        if ($n -notmatch '^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[01][0-9a-fA-F]\.0$') { continue }
        $v = [string]$pk.GetValue($n, '')
        if ([string]::IsNullOrEmpty($v)) { $v = '空暂停记录' }
        $pauseTxt += ($n + ' ' + $v)
      }
    } finally { $pk.Close() }
  }
} catch { $pauseReadOk = $false; $pauseErr = $_.Exception.Message }
if (-not $pauseReadOk) {
  Item 'NG' 'PCIe 请求暂停' ('读取暂停标记失败：' + $pauseErr + '；无法确认是否暂停，按已暂停处理（先彻底断电，再检查 HKLM\SOFTWARE\CMP40HX\PCIePaused 并运行 40HXInstaller.exe -pcie-resume <槽位>）')
} elseif ($pauseTxt.Count -gt 0) {
  Item 'NG' 'PCIe 请求暂停' (($pauseTxt -join '；') + ' —— 先彻底断电，再按 排查指引.md 清除暂停记录（40HXInstaller.exe -pcie-resume <槽位>），然后重跑 维护工具\恢复GEN2或GEN3.cmd')
} else {
  Item 'INFO' 'PCIe 请求暂停' '无（安装器/NVAPI 可以请求速率）'
}

# ---------------------------------------------------------------- 显示输出解锁（NVAPI）
$disp = @{ Ok = $false; Err = ''; Name = ''; DevId = ''; AllOut = -1; Conn = -1; Active = -1; EdidOk = -1; ConnErr = 0; ActErr = 0 }
if (-not $devId) {
  $disp.Err = '没有检测到 40HX 设备'
} else {
  try {
    if (-not ('NvApiDisplayReader' -as [type])) {
      Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public class NvDisplayState {
  public bool Found;
  public int Status;
  public string Name = "";
  public uint DeviceId;
  public uint SubsystemId;
  public uint AllOutputs;
  public uint ConnectedOutputs;
  public uint ActiveOutputs;
  public uint EdidOkOutputs;
  public int ConnStatus;
  public int ActStatus;
}

public static class NvApiDisplayReader {
  [DllImport("nvapi64.dll", CallingConvention = CallingConvention.Cdecl)]
  private static extern IntPtr nvapi_QueryInterface(uint id);

  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int InitFn();
  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int EnumFn(IntPtr[] handles, out uint count);
  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int PciFn(IntPtr gpu, out uint dev, out uint sub, out uint rev, out uint ext);
  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int NameFn(IntPtr gpu, IntPtr name);
  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int MaskFn(IntPtr gpu, out uint mask);
  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int EdidFn(IntPtr gpu, uint displayMask, IntPtr edid);

  public static NvDisplayState Read() {
    NvDisplayState res = new NvDisplayState();
    IntPtr initPtr = nvapi_QueryInterface(0x0150E828u);
    IntPtr enumPtr = nvapi_QueryInterface(0xE5AC921Fu);
    IntPtr pciPtr = nvapi_QueryInterface(0x2DDFB66Eu);
    IntPtr namePtr = nvapi_QueryInterface(0xCEEE8E9Fu);
    IntPtr allPtr = nvapi_QueryInterface(0x7D554F8Eu);
    IntPtr connPtr = nvapi_QueryInterface(0x1730BFC9u);
    IntPtr actPtr = nvapi_QueryInterface(0xE3E89B6Fu);
    IntPtr edidPtr = nvapi_QueryInterface(0x37D32E69u);
    if (initPtr == IntPtr.Zero || enumPtr == IntPtr.Zero || pciPtr == IntPtr.Zero ||
        namePtr == IntPtr.Zero || allPtr == IntPtr.Zero || connPtr == IntPtr.Zero ||
        actPtr == IntPtr.Zero || edidPtr == IntPtr.Zero) { res.Status = -100; return res; }

    InitFn init = (InitFn)Marshal.GetDelegateForFunctionPointer(initPtr, typeof(InitFn));
    int rc = init();
    if (rc != 0) { res.Status = rc; return res; }

    EnumFn enumerate = (EnumFn)Marshal.GetDelegateForFunctionPointer(enumPtr, typeof(EnumFn));
    PciFn getPci = (PciFn)Marshal.GetDelegateForFunctionPointer(pciPtr, typeof(PciFn));
    NameFn getName = (NameFn)Marshal.GetDelegateForFunctionPointer(namePtr, typeof(NameFn));
    MaskFn getAll = (MaskFn)Marshal.GetDelegateForFunctionPointer(allPtr, typeof(MaskFn));
    MaskFn getConn = (MaskFn)Marshal.GetDelegateForFunctionPointer(connPtr, typeof(MaskFn));
    MaskFn getAct = (MaskFn)Marshal.GetDelegateForFunctionPointer(actPtr, typeof(MaskFn));
    EdidFn getEdid = (EdidFn)Marshal.GetDelegateForFunctionPointer(edidPtr, typeof(EdidFn));

    IntPtr[] handles = new IntPtr[64];
    uint count = 0;
    rc = enumerate(handles, out count);
    if (rc != 0) { res.Status = rc; return res; }

    int chosen = -1;
    uint chosenDev = 0, chosenSub = 0;
    int alt = -1, altCount = 0;
    uint altDev = 0, altSub = 0;
    for (uint i = 0; i < count && i < 64u; i++) {
      uint dev, sub, rev, ext;
      if (handles[i] == IntPtr.Zero) continue;
      if (getPci(handles[i], out dev, out sub, out rev, out ext) != 0) continue;
      uint vendor = dev & 0xFFFFu;
      uint device = (dev >> 16) & 0xFFFFu;
      if (vendor != 0x10DEu) continue;
      bool hit = (device == 0x1F0Bu) || ((device == 0x1F06u || device == 0x1F07u) && sub == 0x88041043u);
      if (hit) { chosen = (int)i; chosenDev = device; chosenSub = sub; break; }
      if (device == 0x1F06u || device == 0x1F07u) { alt = (int)i; altDev = device; altSub = sub; altCount++; }
    }
    if (chosen < 0) {
      if (altCount == 1) { chosen = alt; chosenDev = altDev; chosenSub = altSub; }
      else { res.Status = -101; return res; }
    }

    IntPtr nb = Marshal.AllocHGlobal(64);
    try {
      for (int k = 0; k < 64; k++) Marshal.WriteByte(nb, k, 0);
      if (getName(handles[chosen], nb) == 0) res.Name = Marshal.PtrToStringAnsi(nb) ?? "";
    } finally { Marshal.FreeHGlobal(nb); }

    uint all, conn, active;
    if (getAll(handles[chosen], out all) != 0) { res.Status = -102; return res; }
    int connRc = getConn(handles[chosen], out conn);
    int actRc = getAct(handles[chosen], out active);
    res.Found = true;
    res.DeviceId = chosenDev;
    res.SubsystemId = chosenSub;
    res.AllOutputs = all;
    res.ConnStatus = connRc;
    res.ActStatus = actRc;
    if (connRc == 0) res.ConnectedOutputs = conn;
    if (actRc == 0) res.ActiveOutputs = active;

    uint edidOk = 0;
    uint[] bits = new uint[] { 0x100u, 0x200u, 0x400u, 0x800u, 0x1000u, 0x2000u, 0x4000u, 0x8000u };
    IntPtr eb = Marshal.AllocHGlobal(280);
    try {
      foreach (uint bit in bits) {
        if ((all & bit) == 0) continue;
        for (int k = 0; k < 280; k++) Marshal.WriteByte(eb, k, 0);
        Marshal.WriteInt32(eb, 0, (int)((3u << 16) | 272u));
        if (getEdid(handles[chosen], bit, eb) == 0) {
          int sz = Marshal.ReadInt32(eb, 260);
          if (sz > 0) edidOk |= bit;
        }
      }
    } finally { Marshal.FreeHGlobal(eb); }
    res.EdidOkOutputs = edidOk;
    res.Status = 0;
    return res;
  }
}
'@
    }
    $d = [NvApiDisplayReader]::Read()
    if ($d.Found -and $d.Status -eq 0) {
      $disp.Ok = $true
      $disp.Name = [string]$d.Name
      $disp.DevId = ('{0:X4}' -f $d.DeviceId)
      $disp.AllOut = [int64]$d.AllOutputs
      $disp.Conn = if ($d.ConnStatus -eq 0) { [int64]$d.ConnectedOutputs } else { -1 }
      $disp.Active = if ($d.ActStatus -eq 0) { [int64]$d.ActiveOutputs } else { -1 }
      $disp.ConnErr = [int]$d.ConnStatus
      $disp.ActErr = [int]$d.ActStatus
      $disp.EdidOk = [int64]$d.EdidOkOutputs
    } elseif ($d.Status -eq -100) {
      $disp.Err = 'nvapi64.dll 不支持所需显示接口'
    } elseif ($d.Status -eq -101) {
      $disp.Err = '无法唯一识别 40HX 的 NvAPI GPU 句柄'
    } elseif ($d.Status -eq -102) {
      $disp.Err = 'NvAPI_GPU_GetAllOutputs 调用失败'
    } else {
      $disp.Err = 'NvAPI 返回 ' + $d.Status
    }
  } catch {
    $disp.Err = $_.Exception.Message
  }
}
$script:DisplayProfileInfo = @{ Label = ''; Hash = ''; Len = 0; Known = $false; Error = '' }
try {
  $knownRetail = @(); $knownV19 = @(); $knownDpPlus = @(); $knownV20 = @()
  $migration = Join-Path $script:ScriptDir '显示补丁迁移.ps1'
  if (Test-Path -LiteralPath $migration -PathType Leaf) {
    $txt = Get-Content -LiteralPath $migration -Raw -Encoding UTF8 -ErrorAction Stop
    $m = [regex]::Match($txt, '(?s)\$knownRetail\s*=\s*@\((.*?)\)')
    if ($m.Success) { $knownRetail = @([regex]::Matches($m.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
    $m = [regex]::Match($txt, '(?s)\$knownV19\s*=\s*@\((.*?)\)')
    if ($m.Success) { $knownV19 = @([regex]::Matches($m.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
    $m = [regex]::Match($txt, '(?s)\$knownDpPlus\s*=\s*@\((.*?)\)')
    if ($m.Success) { $knownDpPlus = @([regex]::Matches($m.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
    $m = [regex]::Match($txt, '(?s)\$knownV20\s*=\s*@\((.*?)\)')
    if ($m.Success) { $knownV20 = @([regex]::Matches($m.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
  }
  $rel = 'SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
  $base = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($rel)
  if ($null -eq $base) {
    $script:DisplayProfileInfo.Error = '打不开显示类注册表键'
  } else {
    try {
      $cands = @()
      foreach ($name in @($base.GetSubKeyNames())) {
        if ($name -notmatch '^\d{4}$') { continue }
        $slot = $null
        try {
          $slot = $base.OpenSubKey($name)
          if ($null -eq $slot) { continue }
          $backup = $slot.GetValue('CMP40HXDisplayBackupV1')
          $vb = $slot.GetValue('vbios')
          if ($null -eq $backup -and $null -eq $vb) { continue }
          if ($null -ne $vb -and ($vb -is [byte[]])) {
            $sha = [Security.Cryptography.SHA256]::Create().ComputeHash([byte[]]$vb)
            $hex = ([BitConverter]::ToString($sha) -replace '-', '').ToLowerInvariant()
            $v20Base = Get-V20BaseV19Sha256 ([byte[]]$vb)
            $cands += [pscustomobject]@{ Slot = $name; HasBackup = ($null -ne $backup); Hash = $hex; Len = ([byte[]]$vb).Length; V20Base = $v20Base }
          }
        } catch { }
        finally { if ($null -ne $slot) { $slot.Close() } }
      }
      if ($cands.Count -gt 0) {
        $preferred = @($cands | Where-Object { $_.HasBackup })
        $pool = if ($preferred.Count -gt 0) { $preferred } else { $cands }
        $pick = $pool[0]
        $script:DisplayProfileInfo.Hash = [string]$pick.Hash
        $script:DisplayProfileInfo.Len = [int]$pick.Len
        if ($knownRetail -contains $pick.Hash) {
          $script:DisplayProfileInfo.Label = '随包零售 RTX 2070 profile（Option ROM + 显示 RM 键）'
          $script:DisplayProfileInfo.Known = $true
        } elseif ($knownDpPlus -contains $pick.Hash) {
          $script:DisplayProfileInfo.Label = '旧版 V19 J1 DP++（被动转接头）'
          $script:DisplayProfileInfo.Known = $true
        } elseif (($knownV20 -contains $pick.Hash) -or ($pick.V20Base -and ($knownV19 -contains $pick.V20Base))) {
          $script:DisplayProfileInfo.Label = '旧版 V20 J1 DP++（被动转接头）'
          $script:DisplayProfileInfo.Known = $true
        } elseif ($knownV19 -contains $pick.Hash) {
          $script:DisplayProfileInfo.Label = '旧版 V19（回退）'
          $script:DisplayProfileInfo.Known = $true
        } else {
          $script:DisplayProfileInfo.Label = '未识别（vbios ' + $pick.Len + ' 字节）'
        }
      }
    } finally { $base.Close() }
  }
} catch { $script:DisplayProfileInfo.Error = $_.Exception.Message }
Say ''
Say '==== 显示输出能力（NVAPI；v3.2.1 开关为 DISPLAY.CFG）====' 'Cyan'
if ($disp.Ok) {
  $allOut = $disp.AllOut
  if (($allOut -band 0x500) -ne 0) {
    Item 'OK' 'NVAPI 输出能力' ('allOut=0x' + $allOut.ToString('x') + ' —— 硬件输出能力已解锁（' + (Get-OutputMaskNames $allOut) + '）；v3.2.1 显示 profile 需另行确认')
  } else {
    Item 'OFF' 'NVAPI 输出能力' ('allOut=0x' + $allOut.ToString('x') + ' —— 未解锁（锁定时通常为 0x1；v3.2.1 显示输出需 DISPLAY.CFG opt-in：首次部署时选择启用显示，装好驱动后再次运行 一键解锁40HX.bat 自动收尾（写入随包零售 RTX 2070 Option ROM + 显示 RM 键并关闭 GSP）；之后完全关机再开机；不接显示器可忽略）')
  }
  $conn = $disp.Conn
  $act = $disp.Active
  $ed = $disp.EdidOk
  $connTxt = if ($conn -ge 0) { 'conn=0x' + $conn.ToString('x') + '（' + (Get-OutputMaskNames $conn) + '）' } else { 'conn=读不到（NvAPI 返回 ' + $disp.ConnErr + '）' }
  $actTxt = if ($act -ge 0) { 'active=0x' + $act.ToString('x') + '（' + (Get-OutputMaskNames $act) + '）' } else { 'active=读不到（NvAPI 返回 ' + $disp.ActErr + '）' }
  Item 'INFO' '视频输出口连接' ($connTxt + ' / ' + $actTxt + ' / EDID 可读=0x' + $ed.ToString('x') + '（' + (Get-OutputMaskNames $ed) + '）')
  Item 'INFO' 'NvAPI 设备' ($disp.Name + '（' + $disp.DevId + '）')
  if ($script:DisplayProfileInfo.Error) {
    Item 'INFO' '显示 profile（只读类键 vbios）' ('读取失败：' + $script:DisplayProfileInfo.Error + '；DISPLAY.CFG 用 40HXInstaller.exe -display-status 验收')
  } elseif ($script:DisplayProfileInfo.Label) {
    Item 'INFO' '显示 profile（只读类键 vbios）' ($script:DisplayProfileInfo.Label + '；SHA256=' + $script:DisplayProfileInfo.Hash.Substring(0,12) + '…；DISPLAY.CFG 用 40HXInstaller.exe -display-status 验收')
  } else {
    Item 'INFO' '显示 profile（只读类键 vbios）' '未检测到显示类键 vbios；启用/重做显示运行 维护工具\重新启用或补做显示输出.cmd'
  }
} else {
  Item 'OFF' 'NVAPI 输出能力' ('读不到（' + $disp.Err + '）；需要显示时先确认 40HX 驱动正常，再运行 维护工具\重新启用或补做显示输出.cmd（随包零售 RTX 2070 profile + -display-enable；会关闭 GSP）')
}

# ---------------------------------------------------------------- 实测：算力 + PCIe 带宽（CUDA 现场编译）
Say ''
Say '==== 实测（CUDA，现场编译运行）====' 'Cyan'
# 实测需要显卡空闲；Chrome/浏览器硬件加速、视频、游戏、渲染等占用会拖低 FP32/显存/PCIe 数据。
$gpuUtil = -1
function Get-GpuUtilNow {
  try {
    $u = (& $smi '--query-gpu=utilization.gpu' '--format=csv,noheader,nounits' 2>$null | Select-Object -First 1)
    if ([string]$u -match '^\s*(\d+)') { return [int]$Matches[1] }
  } catch { }
  return -1
}
if ($smiOk) { $gpuUtil = Get-GpuUtilNow }
if ($gpuUtil -ge 20) {
  Say ('  [注意] 检测到 GPU 占用 ' + $gpuUtil + '%；算力基准需要显卡空闲，Chrome/浏览器硬件加速、视频播放、直播、游戏等会拖低数据。') 'Yellow'
  Say '         请最小化 Chrome/关闭 GPU 占用程序；最多自动等待 20 秒。' 'Yellow'
  for ($wi = 0; $wi -lt 10; $wi++) {
    Start-Sleep -Seconds 2
    $gpuUtil = Get-GpuUtilNow
    if ($gpuUtil -ge 0 -and $gpuUtil -lt 15) { Say '         GPU 已空闲，继续实测。' 'Green'; break }
  }
  if ($gpuUtil -ge 15) { Say ('         GPU 仍占用 ' + $gpuUtil + '%；下面实测可能低于基线——请最小化占用程序后重跑 解锁状态检查.bat。') 'Yellow' }
}
$bench = @{ Ok = $false; Err = ''; SM = -1; FP32 = -1.0; FP16 = -1.0; TC = -1.0; VRAM = -1.0; H2D = -1.0; D2H = -1.0 }
$b64 = @'
Ly8gNDBIWCBQQ0llL0NVREEgc2VsZi10ZXN0IHByb2JlIC0gY29tcGlsZWQgb24gdGhlIGZseSBieSBjc2MuZXhlIChubyBQeXRob24gbmVlZGVkKS4KLy8gTWlycm9ycyB0aGUgcHJldmlvdXMgUHl0aG9uIGN0eXBlcyBwcm9iZTogbnZjdWRhLmRsbCBtZW1jcHkgYmFuZHdpZHRoICsgRlAzMi9GUDE2L1RlbnNvckNvcmUgcGVhay4KLy8gRW1pdHM6IFNNIENPUkVTIEZQMzIgRlAzMklOVCBGUDE2IEZQMTZJTlQgVEMgVENJTlQgVlJBTSBWUkFNSU5UIEgyRCBIMkRJTlQgRDJIIFZFUkRJQ1QKdXNpbmcgU3lzdGVtOwp1c2luZyBTeXN0ZW0uRGlhZ25vc3RpY3M7CnVzaW5nIFN5c3RlbS5HbG9iYWxpemF0aW9uOwp1c2luZyBTeXN0ZW0uUnVudGltZS5JbnRlcm9wU2VydmljZXM7CnVzaW5nIFN5c3RlbS5UZXh0OwoKY2xhc3MgR3B1QmVuY2gKewogICAgW0RsbEltcG9ydCgibnZjdWRhLmRsbCIpXSBzdGF0aWMgZXh0ZXJuIGludCBjdUluaXQodWludCBmbGFncyk7CiAgICBbRGxsSW1wb3J0KCJudmN1ZGEuZGxsIildIHN0YXRpYyBleHRlcm4gaW50IGN1RGV2aWNlR2V0KG91dCBpbnQgZGV2LCBpbnQgb3JkaW5hbCk7CiAgICBbRGxsSW1wb3J0KCJudmN1ZGEuZGxsIildIHN0YXRpYyBleHRlcm4gaW50IGN1RGV2aWNlR2V0QXR0cmlidXRlKG91dCBpbnQgdiwgaW50IGF0dHJpYiwgaW50IGRldik7CiAgICBbRGxsSW1wb3J0KCJudmN1ZGEuZGxsIildIHN0YXRpYyBleHRlcm4gaW50IGN1Q3R4Q3JlYXRlX3YyKG91dCBJbnRQdHIgY3R4LCB1aW50IGZsYWdzLCBpbnQgZGV2KTsKICAgIFtEbGxJbXBvcnQoIm52Y3VkYS5kbGwiKV0gc3RhdGljIGV4dGVybiBpbnQgY3VNZW1BbGxvY192MihvdXQgSW50UHRyIHAsIFVJbnRQdHIgc2l6ZSk7CiAgICBbRGxsSW1wb3J0KCJudmN1ZGEuZGxsIildIHN0YXRpYyBleHRlcm4gaW50IGN1TWVtSG9zdEFsbG9jKG91dCBJbnRQdHIgcCwgVUludFB0ciBzaXplLCB1aW50IGZsYWdzKTsKICAgIFtEbGxJbXBvcnQoIm52Y3VkYS5kbGwiKV0gc3RhdGljIGV4dGVybiBpbnQgY3VNZW1jcHlIdG9EX3YyKEludFB0ciBkc3QsIEludFB0ciBzcmMsIFVJbnRQdHIgbik7CiAgICBbRGxsSW1wb3J0KCJudmN1ZGEuZGxsIildIHN0YXRpYyBleHRlcm4gaW50IGN1TWVtY3B5RHRvSF92MihJbnRQdHIgZHN0LCBJbnRQdHIgc3JjLCBVSW50UHRyIG4pOwogICAgW0RsbEltcG9ydCgibnZjdWRhLmRsbCIpXSBzdGF0aWMgZXh0ZXJuIGludCBjdU1lbWNweUR0b0RfdjIoSW50UHRyIGRzdCwgSW50UHRyIHNyYywgVUludFB0ciBuKTsKICAgIFtEbGxJbXBvcnQoIm52Y3VkYS5kbGwiKV0gc3RhdGljIGV4dGVybiBpbnQgY3VDdHhTeW5jaHJvbml6ZSgpOwogICAgW0RsbEltcG9ydCgibnZjdWRhLmRsbCIpXSBzdGF0aWMgZXh0ZXJuIGludCBjdU1vZHVsZUxvYWREYXRhKG91dCBJbnRQdHIgbW9kLCBJbnRQdHIgaW1hZ2UpOwogICAgW0RsbEltcG9ydCgibnZjdWRhLmRsbCIpXSBzdGF0aWMgZXh0ZXJuIGludCBjdU1vZHVsZUdldEZ1bmN0aW9uKG91dCBJbnRQdHIgZm4sIEludFB0ciBtb2QsIHN0cmluZyBuYW1lKTsKICAgIFtEbGxJbXBvcnQoIm52Y3VkYS5kbGwiKV0gc3RhdGljIGV4dGVybiBpbnQgY3VMYXVuY2hLZXJuZWwoSW50UHRyIGZuLCB1aW50IGd4LCB1aW50IGd5LCB1aW50IGd6LAogICAgICAgIHVpbnQgYngsIHVpbnQgYnksIHVpbnQgYnosIHVpbnQgc2htZW0sIEludFB0ciBzdHJlYW0sIEludFB0ciBhcmdzLCBJbnRQdHIgZXh0cmEpOwoKICAgIGNvbnN0IGxvbmcgU0laRSA9IDUxMkwgKiAxMDI0ICogMTAyNDsKICAgIGNvbnN0IGludCBSRVBTID0gMTA7CiAgICBjb25zdCBpbnQgRFJFUFMgPSA1MDsKCiAgICBzdGF0aWMgSW50UHRyIGRwdHIgPSBJbnRQdHIuWmVybzsKICAgIHN0YXRpYyBJbnRQdHIgaHB0ciA9IEludFB0ci5aZXJvOwoKICAgIHN0YXRpYyBzdHJpbmcgUFRYX0ZQMzIgPSBAIgoudmVyc2lvbiA3LjAKLnRhcmdldCBzbV83NQouYWRkcmVzc19zaXplIDY0CgoudmlzaWJsZSAuZW50cnkgZnAzMl9wZWFrKAogICAgLnBhcmFtIC51NjQgcF9vdXQsCiAgICAucGFyYW0gLnUzMiBwX2l0ZXJzCikKewogICAgLnJlZyAucHJlZCAlcDE7CiAgICAucmVnIC5iMzIgJXIxLCAlcjIsICVyMywgJXI0OwogICAgLnJlZyAuYjY0ICVyZDEsICVyZDI7CiAgICAucmVnIC5mMzIgJWYxLCAlZjIsICVmMywgJWY0LCAlZjUsICVmNiwgJWY3LCAlZjgsICVmOSwgJWYxMDsKCiAgICBsZC5wYXJhbS51NjQgJXJkMSwgW3Bfb3V0XTsKICAgIGxkLnBhcmFtLnUzMiAlcjEsIFtwX2l0ZXJzXTsKICAgIGN2dGEudG8uZ2xvYmFsLnU2NCAlcmQyLCAlcmQxOwogICAgbW92LnUzMiAlcjIsICV0aWQueDsKICAgIG1vdi51MzIgJXIzLCAlY3RhaWQueDsKICAgIG1vdi51MzIgJXI0LCAlbnRpZC54OwogICAgbWFkLmxvLnMzMiAlcjIsICVyMywgJXI0LCAlcjI7CiAgICBjdnQucm4uZjMyLnUzMiAlZjEsICVyMjsKICAgIG1vdi5mMzIgJWYyLCAwZjNGODAwMDAwOwogICAgbW92LmYzMiAlZjMsIDBmM0YwMDAwMDA7CiAgICBtb3YuZjMyICVmNCwgJWYxOwogICAgbW92LmYzMiAlZjUsICVmMTsKICAgIG1vdi5mMzIgJWY2LCAlZjE7CiAgICBtb3YuZjMyICVmNywgJWYxOwogICAgbW92LmYzMiAlZjgsICVmMTsKICAgIG1vdi5mMzIgJWY5LCAlZjE7CiAgICBtb3YuZjMyICVmMTAsICVmMTsKCiRMX2xvb3A6CiAgICBmbWEucm4uZjMyICVmMSwgJWYxLCAlZjIsICVmMzsKICAgIGZtYS5ybi5mMzIgJWY0LCAlZjQsICVmMiwgJWYzOwogICAgZm1hLnJuLmYzMiAlZjUsICVmNSwgJWYyLCAlZjM7CiAgICBmbWEucm4uZjMyICVmNiwgJWY2LCAlZjIsICVmMzsKICAgIGZtYS5ybi5mMzIgJWY3LCAlZjcsICVmMiwgJWYzOwogICAgZm1hLnJuLmYzMiAlZjgsICVmOCwgJWYyLCAlZjM7CiAgICBmbWEucm4uZjMyICVmOSwgJWY5LCAlZjIsICVmMzsKICAgIGZtYS5ybi5mMzIgJWYxMCwgJWYxMCwgJWYyLCAlZjM7CiAgICBzdWIuczMyICVyMSwgJXIxLCAxOwogICAgc2V0cC5uZS5zMzIgJXAxLCAlcjEsIDA7CiAgICBAJXAxIGJyYSAkTF9sb29wOwoKICAgIGFkZC5mMzIgJWYxLCAlZjEsICVmNDsKICAgIGFkZC5mMzIgJWY1LCAlZjUsICVmNjsKICAgIGFkZC5mMzIgJWY3LCAlZjcsICVmODsKICAgIGFkZC5mMzIgJWY5LCAlZjksICVmMTA7CiAgICBhZGQuZjMyICVmMSwgJWYxLCAlZjU7CiAgICBhZGQuZjMyICVmNywgJWY3LCAlZjk7CiAgICBhZGQuZjMyICVmMSwgJWYxLCAlZjc7CiAgICBzdC5nbG9iYWwuZjMyIFslcmQyXSwgJWYxOwogICAgcmV0Owp9CiI7CiAgICBzdGF0aWMgc3RyaW5nIFBUWF9GUDE2ID0gQCIKLnZlcnNpb24gNy4wCi50YXJnZXQgc21fNzUKLmFkZHJlc3Nfc2l6ZSA2NAoKLnZpc2libGUgLmVudHJ5IGZwMTZfcGVhaygKICAgIC5wYXJhbSAudTY0IHBfb3V0LAogICAgLnBhcmFtIC51MzIgcF9pdGVycwopCnsKICAgIC5yZWcgLnByZWQgJXAxOwogICAgLnJlZyAuYjMyICVyMSwgJXIyLCAlcjMsICVyNDsKICAgIC5yZWcgLmIzMiAlYTEsICVhMiwgJWEzLCAlYTQsICVhNSwgJWE2LCAlYTcsICVhODsKICAgIC5yZWcgLmI2NCAlcmQxLCAlcmQyOwoKICAgIGxkLnBhcmFtLnU2NCAlcmQxLCBbcF9vdXRdOwogICAgbGQucGFyYW0udTMyICVyMSwgW3BfaXRlcnNdOwogICAgY3Z0YS50by5nbG9iYWwudTY0ICVyZDIsICVyZDE7CiAgICBtb3YudTMyICVyMiwgJXRpZC54OwogICAgbW92LmIzMiAlcjMsIDB4M0MwMDNDMDA7CiAgICBtb3YuYjMyICVyNCwgMHgzQzAwM0MwMDsKICAgIG1vdi5iMzIgJWExLCAlcjI7CiAgICBtb3YuYjMyICVhMiwgJXIyOwogICAgbW92LmIzMiAlYTMsICVyMjsKICAgIG1vdi5iMzIgJWE0LCAlcjI7CiAgICBtb3YuYjMyICVhNSwgJXIyOwogICAgbW92LmIzMiAlYTYsICVyMjsKICAgIG1vdi5iMzIgJWE3LCAlcjI7CiAgICBtb3YuYjMyICVhOCwgJXIyOwoKJExfbG9vcDoKICAgIGZtYS5ybi5mMTZ4MiAlYTEsICVhMSwgJXIzLCAlcjQ7CiAgICBmbWEucm4uZjE2eDIgJWEyLCAlYTIsICVyMywgJXI0OwogICAgZm1hLnJuLmYxNngyICVhMywgJWEzLCAlcjMsICVyNDsKICAgIGZtYS5ybi5mMTZ4MiAlYTQsICVhNCwgJXIzLCAlcjQ7CiAgICBmbWEucm4uZjE2eDIgJWE1LCAlYTUsICVyMywgJXI0OwogICAgZm1hLnJuLmYxNngyICVhNiwgJWE2LCAlcjMsICVyNDsKICAgIGZtYS5ybi5mMTZ4MiAlYTcsICVhNywgJXIzLCAlcjQ7CiAgICBmbWEucm4uZjE2eDIgJWE4LCAlYTgsICVyMywgJXI0OwogICAgc3ViLnMzMiAlcjEsICVyMSwgMTsKICAgIHNldHAubmUuczMyICVwMSwgJXIxLCAwOwogICAgQCVwMSBicmEgJExfbG9vcDsKCiAgICB4b3IuYjMyICVhMSwgJWExLCAlYTI7CiAgICB4b3IuYjMyICVhMywgJWEzLCAlYTQ7CiAgICB4b3IuYjMyICVhNSwgJWE1LCAlYTY7CiAgICB4b3IuYjMyICVhNywgJWE3LCAlYTg7CiAgICB4b3IuYjMyICVhMSwgJWExLCAlYTM7CiAgICB4b3IuYjMyICVhNSwgJWE1LCAlYTc7CiAgICB4b3IuYjMyICVhMSwgJWExLCAlYTU7CiAgICBzdC5nbG9iYWwuYjMyIFslcmQyXSwgJWExOwogICAgcmV0Owp9CiI7CiAgICBzdGF0aWMgc3RyaW5nIFBUWF9UQyA9IEAiCi52ZXJzaW9uIDcuMAoudGFyZ2V0IHNtXzc1Ci5hZGRyZXNzX3NpemUgNjQKCi52aXNpYmxlIC5lbnRyeSB0Y19wZWFrKAogICAgLnBhcmFtIC51NjQgcF9vdXQsCiAgICAucGFyYW0gLnUzMiBwX2l0ZXJzCikKewogICAgLnJlZyAucHJlZCAlcDE7CiAgICAucmVnIC5iMzIgJXIxLCAlcjIsICVyMywgJXI0LCAlcjU7CiAgICAucmVnIC5iNjQgJXJkMSwgJXJkMjsKICAgIC5yZWcgLmYzMiAlZjEsICVmMiwgJWYzLCAlZjQsICVmNSwgJWY2LCAlZjcsICVmODsKICAgIC5yZWcgLmYzMiAlZjksICVmMTAsICVmMTEsICVmMTIsICVmMTMsICVmMTQsICVmMTUsICVmMTY7CgogICAgbGQucGFyYW0udTY0ICVyZDEsIFtwX291dF07CiAgICBsZC5wYXJhbS51MzIgJXIxLCBbcF9pdGVyc107CiAgICBjdnRhLnRvLmdsb2JhbC51NjQgJXJkMiwgJXJkMTsKICAgIG1vdi51MzIgJXIyLCAldGlkLng7CiAgICBtb3YuYjMyICVyMywgMHgzQzAwM0MwMDsKICAgIG1vdi5iMzIgJXI0LCAweDNDMDAzQzAwOwogICAgbW92LmIzMiAlcjUsIDB4M0MwMDNDMDA7CiAgICBtb3YuZjMyICVmMSwgMGYwMDAwMDAwMDsKICAgIG1vdi5mMzIgJWYyLCAwZjAwMDAwMDAwOwogICAgbW92LmYzMiAlZjMsIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmNCwgMGYwMDAwMDAwMDsKICAgIG1vdi5mMzIgJWY1LCAwZjAwMDAwMDAwOwogICAgbW92LmYzMiAlZjYsIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmNywgMGYwMDAwMDAwMDsKICAgIG1vdi5mMzIgJWY4LCAwZjAwMDAwMDAwOwogICAgbW92LmYzMiAlZjksIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmMTAsIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmMTEsIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmMTIsIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmMTMsIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmMTQsIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmMTUsIDBmMDAwMDAwMDA7CiAgICBtb3YuZjMyICVmMTYsIDBmMDAwMDAwMDA7CgokTF9sb29wOgogICAgbW1hLnN5bmMuYWxpZ25lZC5tMTZuOGs4LnJvdy5jb2wuZjMyLmYxNi5mMTYuZjMyIHslZjEsJWYyLCVmMywlZjR9LCB7JXIzLCVyNH0sIHslcjV9LCB7JWYxLCVmMiwlZjMsJWY0fTsKICAgIG1tYS5zeW5jLmFsaWduZWQubTE2bjhrOC5yb3cuY29sLmYzMi5mMTYuZjE2LmYzMiB7JWY1LCVmNiwlZjcsJWY4fSwgeyVyMywlcjR9LCB7JXI1fSwgeyVmNSwlZjYsJWY3LCVmOH07CiAgICBtbWEuc3luYy5hbGlnbmVkLm0xNm44azgucm93LmNvbC5mMzIuZjE2LmYxNi5mMzIgeyVmOSwlZjEwLCVmMTEsJWYxMn0sIHslcjMsJXI0fSwgeyVyNX0sIHslZjksJWYxMCwlZjExLCVmMTJ9OwogICAgbW1hLnN5bmMuYWxpZ25lZC5tMTZuOGs4LnJvdy5jb2wuZjMyLmYxNi5mMTYuZjMyIHslZjEzLCVmMTQsJWYxNSwlZjE2fSwgeyVyMywlcjR9LCB7JXI1fSwgeyVmMTMsJWYxNCwlZjE1LCVmMTZ9OwogICAgc3ViLnMzMiAlcjEsICVyMSwgMTsKICAgIHNldHAubmUuczMyICVwMSwgJXIxLCAwOwogICAgQCVwMSBicmEgJExfbG9vcDsKCiAgICBhZGQuZjMyICVmMSwgJWYxLCAlZjU7CiAgICBhZGQuZjMyICVmMiwgJWYyLCAlZjY7CiAgICBhZGQuZjMyICVmMywgJWYzLCAlZjc7CiAgICBhZGQuZjMyICVmNCwgJWY0LCAlZjg7CiAgICBhZGQuZjMyICVmMSwgJWYxLCAlZjk7CiAgICBhZGQuZjMyICVmMiwgJWYyLCAlZjEwOwogICAgYWRkLmYzMiAlZjMsICVmMywgJWYxMTsKICAgIGFkZC5mMzIgJWY0LCAlZjQsICVmMTI7CiAgICBhZGQuZjMyICVmMSwgJWYxLCAlZjEzOwogICAgYWRkLmYzMiAlZjIsICVmMiwgJWYxNDsKICAgIGFkZC5mMzIgJWYzLCAlZjMsICVmMTU7CiAgICBhZGQuZjMyICVmNCwgJWY0LCAlZjE2OwogICAgc3QuZ2xvYmFsLmYzMiBbJXJkMl0sICVmMTsKICAgIHJldDsKfQoiOwoKICAgIHN0YXRpYyB2b2lkIEZhaWwoc3RyaW5nIG1zZykKICAgIHsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiRVJST1IgIiArIG1zZyk7CiAgICAgICAgRW52aXJvbm1lbnQuRXhpdCgxKTsKICAgIH0KCiAgICBzdGF0aWMgSW50UHRyIEdldEtlcm5lbChzdHJpbmcgbmFtZSwgc3RyaW5nIHB0eCkKICAgIHsKICAgICAgICBieXRlW10gaW1nID0gRW5jb2RpbmcuQVNDSUkuR2V0Qnl0ZXMocHR4ICsgIlwwIik7CiAgICAgICAgSW50UHRyIGJ1ZiA9IE1hcnNoYWwuQWxsb2NIR2xvYmFsKGltZy5MZW5ndGgpOwogICAgICAgIE1hcnNoYWwuQ29weShpbWcsIDAsIGJ1ZiwgaW1nLkxlbmd0aCk7CiAgICAgICAgSW50UHRyIG1vZDsKICAgICAgICBpZiAoY3VNb2R1bGVMb2FkRGF0YShvdXQgbW9kLCBidWYpICE9IDApIHJldHVybiBJbnRQdHIuWmVybzsKICAgICAgICBJbnRQdHIgZm47CiAgICAgICAgaWYgKGN1TW9kdWxlR2V0RnVuY3Rpb24ob3V0IGZuLCBtb2QsIG5hbWUpICE9IDApIHJldHVybiBJbnRQdHIuWmVybzsKICAgICAgICByZXR1cm4gZm47CiAgICB9CgogICAgc3RhdGljIGRvdWJsZSBCZW5jaChJbnRQdHIgZm4sIHVpbnQgZ3JpZCwgdWludCBibG9jaywgdWludCBpdGVycywgZG91YmxlIGZsb3BpKQogICAgewogICAgICAgIGlmIChmbiA9PSBJbnRQdHIuWmVybykgcmV0dXJuIDAuMDsKICAgICAgICBJbnRQdHIgb3V0cDsKICAgICAgICBpZiAoY3VNZW1BbGxvY192MihvdXQgb3V0cCwgKFVJbnRQdHIpKHVsb25nKTQpICE9IDApIHJldHVybiAwLjA7CiAgICAgICAgSW50UHRyIGFPdXQgPSBNYXJzaGFsLkFsbG9jSEdsb2JhbChJbnRQdHIuU2l6ZSk7CiAgICAgICAgSW50UHRyIGFJdCA9IE1hcnNoYWwuQWxsb2NIR2xvYmFsKDQpOwogICAgICAgIE1hcnNoYWwuV3JpdGVJbnRQdHIoYU91dCwgb3V0cCk7CiAgICAgICAgTWFyc2hhbC5Xcml0ZUludDMyKGFJdCwgKGludClpdGVycyk7CiAgICAgICAgSW50UHRyIGFyZ3MgPSBNYXJzaGFsLkFsbG9jSEdsb2JhbCgyICogSW50UHRyLlNpemUpOwogICAgICAgIE1hcnNoYWwuV3JpdGVJbnRQdHIoYXJncywgMCwgYU91dCk7CiAgICAgICAgTWFyc2hhbC5Xcml0ZUludFB0cihhcmdzLCBJbnRQdHIuU2l6ZSwgYUl0KTsKICAgICAgICBpZiAoY3VMYXVuY2hLZXJuZWwoZm4sIGdyaWQsIDEsIDEsIGJsb2NrLCAxLCAxLCAwLCBJbnRQdHIuWmVybywgYXJncywgSW50UHRyLlplcm8pICE9IDApIHJldHVybiAwLjA7CiAgICAgICAgaWYgKGN1Q3R4U3luY2hyb25pemUoKSAhPSAwKSByZXR1cm4gMC4wOwogICAgICAgIGRvdWJsZSBiZXN0ID0gMC4wOwogICAgICAgIGZvciAoaW50IGkgPSAwOyBpIDwgMjsgaSsrKQogICAgICAgIHsKICAgICAgICAgICAgaWYgKGN1TGF1bmNoS2VybmVsKGZuLCBncmlkLCAxLCAxLCBibG9jaywgMSwgMSwgMCwgSW50UHRyLlplcm8sIGFyZ3MsIEludFB0ci5aZXJvKSAhPSAwKSBicmVhazsKICAgICAgICAgICAgU3RvcHdhdGNoIHN3ID0gU3RvcHdhdGNoLlN0YXJ0TmV3KCk7CiAgICAgICAgICAgIGlmIChjdUN0eFN5bmNocm9uaXplKCkgIT0gMCkgYnJlYWs7CiAgICAgICAgICAgIHN3LlN0b3AoKTsKICAgICAgICAgICAgZG91YmxlIGR0ID0gc3cuRWxhcHNlZC5Ub3RhbFNlY29uZHM7CiAgICAgICAgICAgIGlmIChkdCA+IDApCiAgICAgICAgICAgIHsKICAgICAgICAgICAgICAgIGRvdWJsZSB2ID0gKGRvdWJsZSlncmlkICogKGRvdWJsZSlibG9jayAqIChkb3VibGUpaXRlcnMgKiBmbG9waSAvIGR0IC8gMWUxMjsKICAgICAgICAgICAgICAgIGlmICh2ID4gYmVzdCkgYmVzdCA9IHY7CiAgICAgICAgICAgIH0KICAgICAgICB9CiAgICAgICAgcmV0dXJuIGJlc3Q7CiAgICB9CgogICAgc3RhdGljIGRvdWJsZSBYZmVyKGJvb2wgdG9EZXYpCiAgICB7CiAgICAgICAgaWYgKHRvRGV2KSBjdU1lbWNweUh0b0RfdjIoZHB0ciwgaHB0ciwgKFVJbnRQdHIpKHVsb25nKVNJWkUpOwogICAgICAgIGVsc2UgY3VNZW1jcHlEdG9IX3YyKGhwdHIsIGRwdHIsIChVSW50UHRyKSh1bG9uZylTSVpFKTsKICAgICAgICBTdG9wd2F0Y2ggc3cgPSBTdG9wd2F0Y2guU3RhcnROZXcoKTsKICAgICAgICBmb3IgKGludCBpID0gMDsgaSA8IFJFUFM7IGkrKykKICAgICAgICB7CiAgICAgICAgICAgIGlmICh0b0RldikgY3VNZW1jcHlIdG9EX3YyKGRwdHIsIGhwdHIsIChVSW50UHRyKSh1bG9uZylTSVpFKTsKICAgICAgICAgICAgZWxzZSBjdU1lbWNweUR0b0hfdjIoaHB0ciwgZHB0ciwgKFVJbnRQdHIpKHVsb25nKVNJWkUpOwogICAgICAgIH0KICAgICAgICBjdUN0eFN5bmNocm9uaXplKCk7CiAgICAgICAgc3cuU3RvcCgpOwogICAgICAgIGRvdWJsZSBkdCA9IHN3LkVsYXBzZWQuVG90YWxTZWNvbmRzOwogICAgICAgIHJldHVybiBkdCA8PSAwID8gMC4wIDogUkVQUyAqIFNJWkUgLyBkdCAvIDFlOTsKICAgIH0KCiAgICBzdGF0aWMgdm9pZCBNYWluKCkKICAgIHsKICAgICAgICBpZiAoY3VJbml0KDApICE9IDApIEZhaWwoImN1SW5pdCBmYWlsZWQiKTsKICAgICAgICBpbnQgZGV2OwogICAgICAgIGlmIChjdURldmljZUdldChvdXQgZGV2LCAwKSAhPSAwKSBGYWlsKCJjdURldmljZUdldCBmYWlsZWQiKTsKICAgICAgICBpbnQgc20gPSAwOwogICAgICAgIGN1RGV2aWNlR2V0QXR0cmlidXRlKG91dCBzbSwgMTYsIGRldik7CiAgICAgICAgSW50UHRyIGN0eDsKICAgICAgICBpZiAoY3VDdHhDcmVhdGVfdjIob3V0IGN0eCwgMCwgZGV2KSAhPSAwKSBGYWlsKCJjdUN0eENyZWF0ZSBmYWlsZWQiKTsKCiAgICAgICAgaWYgKGN1TWVtQWxsb2NfdjIob3V0IGRwdHIsIChVSW50UHRyKSh1bG9uZylTSVpFKSAhPSAwKSBGYWlsKCJjdU1lbUFsbG9jIGZhaWxlZCIpOwogICAgICAgIGlmIChjdU1lbUhvc3RBbGxvYyhvdXQgaHB0ciwgKFVJbnRQdHIpKHVsb25nKVNJWkUsIDUpICE9IDApCiAgICAgICAgICAgIGlmIChjdU1lbUhvc3RBbGxvYyhvdXQgaHB0ciwgKFVJbnRQdHIpKHVsb25nKVNJWkUsIDEpICE9IDApIEZhaWwoImN1TWVtSG9zdEFsbG9jIGZhaWxlZCIpOwoKICAgICAgICBkb3VibGUgaGJ3ID0gMC4wOwogICAgICAgIGRvdWJsZSBkYncgPSAwLjA7CiAgICAgICAgZm9yIChpbnQgcGFzcyA9IDA7IHBhc3MgPCAyOyBwYXNzKyspCiAgICAgICAgewogICAgICAgICAgICBkb3VibGUgaCA9IFhmZXIodHJ1ZSk7CiAgICAgICAgICAgIGRvdWJsZSBkID0gWGZlcihmYWxzZSk7CiAgICAgICAgICAgIGlmIChoID4gaGJ3KSBoYncgPSBoOwogICAgICAgICAgICBpZiAoZCA+IGRidykgZGJ3ID0gZDsKICAgICAgICB9CgogICAgICAgIC8vIFNhbXBsaW5nIG5vdGU6IHRoZSBwZWFrIG9mIHR3byBwYXNzZXMgaXMga2VwdCBmb3IgZXZlcnkgZmlndXJlIGJlbG93LCBiZWNhdXNlIGEKICAgICAgICAvLyAgIHNpbmdsZSBwYXNzIGNhbiBkaXAgKGJ1c3kgb3IgcG93ZXItc2F2ZWQgR1BVLCBhbm90aGVyIENVREEgY2xpZW50KSBhbmQgd291bGQgdGhlbgogICAgICAgIC8vICAgdHJpcCBhIGJhc2VsaW5lIG9uIGEgcGVyZmVjdGx5IGhlYWx0aHkgY2FyZC4KICAgICAgICBJbnRQdHIgYnB0cjsKICAgICAgICBkb3VibGUgdnJhbSA9IDAuMDsKICAgICAgICBpZiAoY3VNZW1BbGxvY192MihvdXQgYnB0ciwgKFVJbnRQdHIpKHVsb25nKVNJWkUpID09IDApCiAgICAgICAgewogICAgICAgICAgICBjdU1lbWNweUR0b0RfdjIoYnB0ciwgZHB0ciwgKFVJbnRQdHIpKHVsb25nKVNJWkUpOwogICAgICAgICAgICBmb3IgKGludCBwYXNzID0gMDsgcGFzcyA8IDI7IHBhc3MrKykKICAgICAgICAgICAgewogICAgICAgICAgICAgICAgU3RvcHdhdGNoIHN3ID0gU3RvcHdhdGNoLlN0YXJ0TmV3KCk7CiAgICAgICAgICAgICAgICBmb3IgKGludCBpID0gMDsgaSA8IERSRVBTOyBpKyspIGN1TWVtY3B5RHRvRF92MihicHRyLCBkcHRyLCAoVUludFB0cikodWxvbmcpU0laRSk7CiAgICAgICAgICAgICAgICBjdUN0eFN5bmNocm9uaXplKCk7CiAgICAgICAgICAgICAgICBzdy5TdG9wKCk7CiAgICAgICAgICAgICAgICBkb3VibGUgZHQgPSBzdy5FbGFwc2VkLlRvdGFsU2Vjb25kczsKICAgICAgICAgICAgICAgIGRvdWJsZSB2ID0gZHQgPD0gMCA/IDAuMCA6IERSRVBTICogMi4wICogU0laRSAvIGR0IC8gMWU5OwogICAgICAgICAgICAgICAgaWYgKHYgPiB2cmFtKSB2cmFtID0gdjsKICAgICAgICAgICAgfQogICAgICAgIH0KCiAgICAgICAgdWludCBHUklEID0gKHVpbnQpKHNtICogOCk7CiAgICAgICAgdWludCBCTE9DSyA9IDI1NjsKICAgICAgICBkb3VibGUgZnAzMiA9IEJlbmNoKEdldEtlcm5lbCgiZnAzMl9wZWFrIiwgUFRYX0ZQMzIpLCBHUklELCBCTE9DSywgNjAwMDAwMCwgMTYuMCk7CiAgICAgICAgZG91YmxlIGZwMTYgPSBCZW5jaChHZXRLZXJuZWwoImZwMTZfcGVhayIsIFBUWF9GUDE2KSwgR1JJRCwgQkxPQ0ssIDMwMDAwMDAsIDMyLjApOwogICAgICAgIGRvdWJsZSB0YyA9IEJlbmNoKEdldEtlcm5lbCgidGNfcGVhayIsIFBUWF9UQyksIEdSSUQsIEJMT0NLLCAyMDAwMDAwLCAyNTYuMCk7CgogICAgICAgIEN1bHR1cmVJbmZvIGNpID0gQ3VsdHVyZUluZm8uSW52YXJpYW50Q3VsdHVyZTsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiU00gIiArIHNtLlRvU3RyaW5nKGNpKSk7CiAgICAgICAgQ29uc29sZS5Xcml0ZUxpbmUoIkNPUkVTICIgKyAoc20gKiA2NCkuVG9TdHJpbmcoY2kpKTsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiRlAzMiAiICsgZnAzMi5Ub1N0cmluZygiRjIiLCBjaSkpOwogICAgICAgIENvbnNvbGUuV3JpdGVMaW5lKCJGUDMySU5UICIgKyAoKGludCkoZnAzMiAqIDEwMCkpLlRvU3RyaW5nKGNpKSk7CiAgICAgICAgQ29uc29sZS5Xcml0ZUxpbmUoIkZQMTYgIiArIGZwMTYuVG9TdHJpbmcoIkYyIiwgY2kpKTsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiRlAxNklOVCAiICsgKChpbnQpKGZwMTYgKiAxMDApKS5Ub1N0cmluZyhjaSkpOwogICAgICAgIENvbnNvbGUuV3JpdGVMaW5lKCJUQyAiICsgdGMuVG9TdHJpbmcoIkYyIiwgY2kpKTsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiVENJTlQgIiArICgoaW50KSh0YyAqIDEwMCkpLlRvU3RyaW5nKGNpKSk7CiAgICAgICAgQ29uc29sZS5Xcml0ZUxpbmUoIlZSQU0gIiArIHZyYW0uVG9TdHJpbmcoIkYxIiwgY2kpKTsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiVlJBTUlOVCAiICsgKChpbnQpdnJhbSkuVG9TdHJpbmcoY2kpKTsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiSDJEICIgKyBoYncuVG9TdHJpbmcoIkYyIiwgY2kpKTsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiSDJESU5UICIgKyAoKGludCkoaGJ3ICogMTAwKSkuVG9TdHJpbmcoY2kpKTsKICAgICAgICBDb25zb2xlLldyaXRlTGluZSgiRDJIICIgKyBkYncuVG9TdHJpbmcoIkYyIiwgY2kpKTsKICAgICAgICAvLyBUaHJlc2hvbGQgdW5jaGFuZ2VkICg0LjUgR0IvcykgYnV0IHRha2VuIGZyb20gdGhlIGJldHRlciBvZiB0aGUgdHdvIGRpcmVjdGlvbnM6CiAgICAgICAgLy8gICBhIHNpbmdsZSBIMkQgc2FtcGxlIG9uIGEgaGVhbHRoeSBHZW4yIGxpbmsgY2FuIGRpcCBjbG9zZSB0byB0aGUgdGhyZXNob2xkLgogICAgICAgIENvbnNvbGUuV3JpdGVMaW5lKCJWRVJESUNUICIgKyAoTWF0aC5NYXgoaGJ3LCBkYncpID49IDQuNSA/ICJHRU4yIiA6ICJHRU4xIikpOwogICAgfQp9Cg==
'@
$cs = Join-Path $env:TEMP ('40hx_bench_' + $PID + '.cs')
$exe = Join-Path $env:TEMP ('40hx_bench_' + $PID + '.exe')
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (-not (Test-Path -LiteralPath $csc)) { $bench.Err = '找不到 csc.exe（.NET Framework 4 缺失）' }
else {
  try {
    [IO.File]::WriteAllBytes($cs, [Convert]::FromBase64String(($b64 -replace '\s', '')))
    $cout = Join-Path $env:TEMP ('40hx_bench_' + $PID + '.log')
    $cp = Start-Process -FilePath $csc -ArgumentList @('/nologo', '/optimize+', '/platform:x64', ('/out:' + $exe), $cs) -PassThru -WindowStyle Hidden -RedirectStandardOutput $cout -RedirectStandardError ($cout + '.err')
    if (-not $cp.WaitForExit(60000)) { try { $cp.Kill() } catch { } }
    if ((Test-Path -LiteralPath $exe)) {
      $bo = Join-Path $env:TEMP ('40hx_bench_' + $PID + '.out')
      $bp = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden -RedirectStandardOutput $bo -RedirectStandardError ($bo + '.err')
      if (-not $bp.WaitForExit(120000)) { try { $bp.Kill() } catch { } }
      if (Test-Path -LiteralPath $bo) {
        $lines = Get-Content -LiteralPath $bo -ErrorAction SilentlyContinue
        foreach ($ln in $lines) {
          if ($ln -match '^SM\s+(\d+)') { $bench.SM = [int]$Matches[1] }
          elseif ($ln -match '^FP32\s+([0-9.]+)') { $bench.FP32 = [double]$Matches[1] }
          elseif ($ln -match '^FP16\s+([0-9.]+)') { $bench.FP16 = [double]$Matches[1] }
          elseif ($ln -match '^TC\s+([0-9.]+)') { $bench.TC = [double]$Matches[1] }
          elseif ($ln -match '^VRAM\s+([0-9.]+)') { $bench.VRAM = [double]$Matches[1] }
          elseif ($ln -match '^H2D\s+([0-9.]+)') { $bench.H2D = [double]$Matches[1] }
          elseif ($ln -match '^D2H\s+([0-9.]+)') { $bench.D2H = [double]$Matches[1] }
        }
        if ($bench.FP32 -gt 0 -and $bench.H2D -gt 0) { $bench.Ok = $true }
      }
      $errTxt = ''
      if (Test-Path -LiteralPath ($bo + '.err')) { $errTxt = ([IO.File]::ReadAllText($bo + '.err') -replace '\s+', ' ').Trim() }
      if (-not $bench.Ok -and $errTxt) { $bench.Err = $errTxt }
      try { Remove-Item -LiteralPath $bo, ($bo + '.err') -Force -ErrorAction SilentlyContinue } catch { }
    } else {
      $e2 = ''
      if (Test-Path -LiteralPath ($cout + '.err')) { $e2 = ([IO.File]::ReadAllText($cout + '.err') -replace '\s+', ' ').Trim() }
      $bench.Err = '编译失败 ' + $e2
    }
    try { Remove-Item -LiteralPath $cout, ($cout + '.err'), $cs, $exe -Force -ErrorAction SilentlyContinue } catch { }
  } catch { $bench.Err = $_.Exception.Message }
}

if ($bench.Ok) {
  $cOk = ($bench.FP32 -ge 7.0 -and $bench.FP16 -ge 13.0 -and $bench.TC -ge 40.0 -and $bench.VRAM -ge 330.0)
  if ($cOk) { Item 'OK' '算力检查（实测）' ('SM ' + $bench.SM + ' / FP32 ' + $bench.FP32.ToString('F2') + ' TFLOPS / FP16 ' + $bench.FP16.ToString('F2') + ' / Tensor ' + $bench.TC.ToString('F2') + ' / 显存 ' + $bench.VRAM.ToString('F1') + ' GB/s —— 满血') }
  else { Item 'NG' '算力检查（实测）' ('SM ' + $bench.SM + ' / FP32 ' + $bench.FP32.ToString('F2') + ' TFLOPS / FP16 ' + $bench.FP16.ToString('F2') + ' / Tensor ' + $bench.TC.ToString('F2') + ' / 显存 ' + $bench.VRAM.ToString('F1') + ' GB/s —— 低于满血基线（FP32≥7.0 FP16≥13 Tensor≥40 显存≥330）') }
  $bw = [Math]::Max($bench.H2D, $bench.D2H)
  $bwTxt = ('H2D ' + $bench.H2D.ToString('F2') + ' GB/s / D2H ' + $bench.D2H.ToString('F2') + ' GB/s')
  $bwNeed = if ($targetMode -eq 'gen3') { 9.0 } else { 5.0 }
  if ($pendingPcie) { Item 'OFF' 'PCIe 速度检测（实测）' ($bwTxt + ' → 尚未收尾，暂不按 Gen2-only/Gen3 档判') }
  elseif ($targetMode -eq 'gen2' -and $bw -ge 9.0) { Item 'NG' 'PCIe 速度检测（实测）' ($bwTxt + ' → Gen3 档；Gen2-only 目标为 Gen2（检查 GEN2.CFG/0x5/任务）') }
  elseif ($bw -ge 9.0) { Item 'OK' 'PCIe 速度检测（实测）' ($bwTxt + $(if ($targetMode -eq 'gen3') { ' → Gen3 档达标' } else { ' → Gen3 档（超过 Gen2-only 目标）' })) }
  elseif ($bw -ge 5.0) {
    if ($targetMode -eq 'gen3') { Item 'NG' 'PCIe 速度检测（实测）' ($bwTxt + ' → 只有 Gen2 档（Gen3 目标未达标）') }
    else { Item 'OK' 'PCIe 速度检测（实测）' ($bwTxt + ' → Gen2 档 x16（Gen2-only 目标）') }
  }
  else { Item 'NG' 'PCIe 速度检测（实测）' ($bwTxt + ' → 只有 Gen1 档（PCIe 解锁未生效？）') }
  $script:Res.Bench = ($cOk -and $bw -ge $bwNeed -and -not $pendingPcie -and -not ($targetMode -eq 'gen2' -and $bw -ge 9.0))
  $script:Res.Compute = $cOk
  $script:Res.Bw = ($bw -ge $bwNeed -and -not $pendingPcie -and -not ($targetMode -eq 'gen2' -and $bw -ge 9.0))
} else {
  $benchWhy = if ($driverMissing) { 'NVIDIA 驱动没起来（' + $driverMissingTxt + '）' } elseif ($bench.Err) { $bench.Err } else { 'CUDA 初始化失败 / 无输出（驱动没起来？）' }
  Item 'OFF' '算力检查（实测）' ('未实测：' + $benchWhy)
  Item 'OFF' 'PCIe 速度检测（实测）' '未实测（同上）'
  $script:Res.Bench = $false; $script:Res.Compute = $false; $script:Res.Bw = $false
}

# ---------------------------------------------------------------- 结论
$stateOk = ($st.Unlocked -eq $true) -and $pcieLinkOk -and ($policyMode -ne 'unknown') -and (-not $pendingState) -and (-not $stateReadFailed)
$measured = $bench.Ok
$hasRed = ($script:Red -gt 0)
$rebarOn = ($st.Bar1 -eq 8192)
$dispUnlocked = ($disp.Ok -and (($disp.AllOut -band 0x500) -ne 0))
$headline = ''
$outcome = 'warn'
$actions = @()
$notes = @()
if ($pendingState -and -not $hasRed) {
  $outcome = 'warn'
  if ($statePhase -eq 'deployed') {
    $headline = '首次部署完成，尚未收尾'
    $actions += '装好驱动后再次运行 一键解锁40HX.bat（自动收尾）；只修 PCIe 可运行 维护工具\恢复GEN2或GEN3.cmd'
  } else {
    $headline = '上次部署未完成'
    $actions += '再次运行 一键解锁40HX.bat 重新部署；当前状态不算解锁完成'
  }
  $notes += ('所选 PCIe 模式：' + $(if ($statePcie) { $statePcie } else { 'state 未记录' }) + '；收尾前音频/显示/PCIe 兼容模式尚未配置。')
} elseif ((-not $hasRed) -and $stateOk -and $measured) {
  $outcome = 'ok'
  $headline = '全绿 -- 算力满血 + ' + $(if ($policyMode -eq 'gen3') { 'PCIe Gen3 x16（新机制）' } elseif ($policyMode -eq 'gen2') { 'PCIe Gen2 x16（兼容特殊模式）' } else { 'PCIe 链路' })
  if ($dispUnlocked) { $headline = $headline + ' + NVAPI 输出能力已解锁' }
  if ($rebarOn) { $headline = $headline + ' + ReBAR 8 GiB' } else { $headline = $headline + '（ReBAR 未开，属可选功能）' }
  if (-not $dispUnlocked) {
    if ($disp.Ok) { $headline = $headline + '；NVAPI 输出能力未解锁（不接显示器可忽略）' } else { $headline = $headline + '；NVAPI 输出能力未确认' }
  }
  if ($policyMode -eq 'gen3') { $notes += '当前是 Gen3 新机制：无登录任务/无 0x5；自动升速依赖随包零售 RTX 2070 显示 profile。如遇 0x40/掉卡/蓝屏，可运行 维护工具\切换PCIe模式为GEN2.cmd 切到 Gen2 兼容特殊模式。' }
} elseif ($hasRed) {
  $outcome = 'fail'
  $headline = '有未解锁/未达标项'
  $notes += ('红色项：' + ($script:RedList -join '、'))
  if ($driverMissing) { $notes += ('首要问题：NVIDIA 驱动没起来（' + $driverMissingTxt + '）—— 先修驱动；在此之前 SS0/PCIe 的红色项不能当作 EFI 没跑的证据。') }
  if ($script:RedList -contains 'PCIe 请求暂停') { $actions += '先彻底断电，再按 排查指引.md 清除暂停记录（40HXInstaller.exe -pcie-resume <槽位>），然后重跑 维护工具\恢复GEN2或GEN3.cmd' }
  if (($script:RedList -contains 'PCIe 链路') -or ($script:RedList -contains 'PCIe 登录任务') -or ($script:RedList -contains 'RMPcieLinkSpeed') -or ($script:RedList -contains 'PCIe 模式一致性')) { $actions += '运行 维护工具\恢复GEN2或GEN3.cmd（按当前模式）；Gen3 蓝屏/掉卡改用 维护工具\切换PCIe模式为GEN2.cmd' }
  if (($script:RedList -contains '算力解锁 (SS0)') -or ($script:RedList -contains '算力检查（实测）')) { $actions += '完全关机再开机，让解锁 EFI 跑一次；驱动没起来先修驱动' }
  if (($script:RedList -contains '设备管理器状态码') -or ($script:RedList -contains 'NVIDIA 驱动')) { $actions += '按 排查指引.md 处理驱动/设备状态码（代码 28 先装匹配驱动；43 先禁用→启用设备）' }
  if ($script:RedList -contains 'PCIe 速度检测（实测）') { $actions += '最小化 Chrome/占用 GPU 的程序后重跑 解锁状态检查.bat' }
  if ($actions.Count -eq 0) { $actions += '按上方红色项处理；仍不行运行 维护工具\收集EFI日志.cmd 发给作者' }
} else {
  $outcome = 'warn'
  $headline = '核心项已通过，但状态/实测未测全'
  if ($stateReadFailed) { $actions += 'state\unlock-state.json 读取失败：重新运行 一键解锁40HX.bat 生成状态，或检查文件权限' }
  $actions += '确认 NVIDIA 驱动、CUDA 和 csc.exe 可用，并关闭占用 GPU 的程序后重跑 解锁状态检查.bat'
}
$stat = '统计：绿 ' + $script:Green + ' 项 / 红 ' + $script:Red + ' 项 / 黄 ' + $script:Yellow + ' 项（本检查只读，不改任何设置）'
Show-StatusResultPanel -Headline $headline -Outcome $outcome -UserActions $actions -Notes $notes -Footer $stat

if ((-not $hasRed) -and $stateOk -and $measured) { exit 0 } elseif ($hasRed) { exit 2 } else { exit 3 }
