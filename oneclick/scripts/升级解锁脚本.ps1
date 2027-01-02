#Requires -Version 5.1
# =============================================================================
# 升级解锁脚本.ps1 —— 40HX 保留设置的覆盖升级
#   · 只做同路线升级（native 与 official 之间切换仍需 一键卸载 → 完全关机 → 重装）。
#   · 保留旧设置：route、ReBAR、Gen3/Gen2、显示输出（含随包零售 RTX 2070 profile 与旧版 V19/DP++）、音频。
#   · 不动 NVIDIA 显示驱动；不卸载 EFI/服务/注册表；不调用 一键卸载；
#     只把旧设置写入新包 state，再调用主脚本按旧设置重新部署（覆盖本包 EFI/策略）。
#   · 旧设置来源：当前包 state\unlock-state.json → -OldDir → 同目录旧包自动探测；
#     都没有时自动识别当前系统已部署的设置（ESP 配置 + 显示注册表 + 设备/任务），无需旧包；
#     自动识别失败才提示输入旧包目录；旧设置备份到新包 backup-upgrade\。
#   · 升级工具先要求输入 UPGRADE 确认；主脚本保留自己的确认提示（本脚本不传 -Yes / -Force）。
#   · 开始前把显示器接到核显或备用输出（不要接 40HX）；收尾完成并重新开机后再接回。
#   · 部署完成后仍需：完全关机再开机 → 再运行 一键解锁40HX.bat 自动收尾。
#   · 退出码：0 成功或已取消；1 备份/写 state/部署失败；2 参数或前置条件不满足。
# =============================================================================
[CmdletBinding()]
param(
  [string]$OldDir = ''
)

$ErrorActionPreference = 'Continue'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$script:StateDir = Join-Path $script:Here 'state'
$script:StateFile = Join-Path $script:StateDir 'unlock-state.json'
$script:BackupDir = Join-Path $script:Here 'backup-upgrade'
$script:MainScript = Join-Path $script:ScriptDir '一键解锁40HX.ps1'
$script:DisplayMigrationScript = Join-Path $script:ScriptDir '显示补丁迁移.ps1'
$script:RcFile = Join-Path $script:Here '一键解锁40HX-上次退出码.txt'
$script:TaskName = '40HX PCIe Gen3 Bring-up'
$script:UpgradeEspPart = $null
$script:UpgradeEspRoot = $null
$script:UpgradeEspPreMounted = $false

function Say { param([string]$T = '', [string]$Color = 'Gray') Write-Host $T -ForegroundColor $Color }
function FailMsg { param([string]$T) Say ('[失败] ' + $T) 'Red' }
function WarnMsg { param([string]$T) Say ('[注意] ' + $T) 'Yellow' }
function OkMsg { param([string]$T) Say ('[OK] ' + $T) 'Green' }
function InfoMsg { param([string]$T) Say ('  - ' + $T) 'Gray' }

function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Ensure-Dir {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Force -Path $Path -ErrorAction Stop | Out-Null }
}

function Read-UpgradeStateFile {
  param([string]$Path)
  $res = @{ Ok = $false; State = $null; Error = '' }
  if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { $res.Error = '找不到 state 文件'; return $res }
  try {
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'state 文件为空' }
    $obj = $raw | ConvertFrom-Json -ErrorAction Stop
    if ($null -eq $obj) { throw 'state 文件内容为空' }
    $res.State = $obj
    $res.Ok = $true
  } catch { $res.Error = $_.Exception.Message }
  return $res
}

function ConvertTo-UpgradeSettings {
  param($State)
  $errors = New-Object System.Collections.ArrayList
  $notes = New-Object System.Collections.ArrayList
  $out = @{ Ok = $false; Errors = @(); Notes = @(); Settings = $null }
  if ($null -eq $State) { [void]$errors.Add('状态内容为空'); $out.Errors = @($errors); return $out }
  if (-not ($State -is [System.Management.Automation.PSCustomObject])) {
    [void]$errors.Add('state 不是 JSON 对象')
    $out.Errors = @($errors)
    return $out
  }
  $names = @($State.PSObject.Properties | ForEach-Object { [string]$_.Name })
  if ($names -contains 'version') {
    if ([string]$State.version -ne '1') { [void]$errors.Add('不支持的 state version: ' + [string]$State.version) }
  }
  $route = ''
  if ($names -notcontains 'route') { [void]$errors.Add('缺少 route 字段') }
  elseif ([string]$State.route -in @('native', 'official')) { $route = [string]$State.route }
  else { [void]$errors.Add('route 无效: ' + [string]$State.route) }
  $pcie = ''
  if ($names -notcontains 'pcieMode') { [void]$errors.Add('缺少 pcieMode 字段') }
  elseif ([string]$State.pcieMode -in @('gen2', 'gen3')) { $pcie = [string]$State.pcieMode }
  else { [void]$errors.Add('pcieMode 无效: ' + [string]$State.pcieMode) }
  $rebar = $false
  if ($names -notcontains 'rebar') { [void]$errors.Add('缺少 rebar 字段') }
  elseif ($State.rebar -is [bool]) { $rebar = [bool]$State.rebar }
  else { [void]$errors.Add('rebar 字段不是 true/false') }
  $displayWanted = $false
  if ($names -notcontains 'displayWanted') { [void]$errors.Add('缺少 displayWanted 字段') }
  elseif ($State.displayWanted -is [bool]) { $displayWanted = [bool]$State.displayWanted }
  else { [void]$errors.Add('displayWanted 字段不是 true/false') }
  $audio = $true
  if ($names -contains 'audio') {
    if ($State.audio -is [bool]) { $audio = [bool]$State.audio }
    else { [void]$errors.Add('audio 字段不是 true/false') }
  } else { [void]$notes.Add('旧 state 没有 audio 字段，按默认开启处理') }
  $profile = 'standard'
  if ($names -contains 'displayProfile' -and -not [string]::IsNullOrWhiteSpace([string]$State.displayProfile)) {
    $pv = [string]$State.displayProfile
    if ($pv -in @('rtx2070', 'standard', 'dpplus', 'v20')) { $profile = $pv }
    else { [void]$errors.Add('displayProfile 无效: ' + $pv) }
  } else { [void]$notes.Add('旧 state 没有 displayProfile，按旧版 V19（standard）处理') }
  $phase = ''
  if ($names -notcontains 'phase') { [void]$errors.Add('缺少 phase 字段') }
  elseif ([string]$State.phase -in @('deploying', 'deployed', 'finish-done')) { $phase = [string]$State.phase }
  else { [void]$errors.Add('phase 无效: ' + [string]$State.phase) }
  if ($errors.Count -gt 0) {
    $out.Errors = @($errors)
    $out.Notes = @($notes)
    return $out
  }
  if ($phase -ne 'finish-done') {
    [void]$notes.Add('旧包 phase=' + $phase + '（不是 finish-done）；升级会按旧设置重新部署，完成后仍需冷启动并运行 一键解锁40HX.bat 收尾')
  }
  $out.Ok = $true
  $out.Errors = @()
  $out.Notes = @($notes)
  $out.Settings = @{
    Route = $route
    Rebar = [bool]$rebar
    PcieMode = $pcie
    DisplayWanted = [bool]$displayWanted
    DisplayProfile = $profile
    Audio = [bool]$audio
    Phase = $phase
  }
  return $out
}

function Get-UpgradeRouteLabel {
  param([string]$R)
  if ($R -eq 'official') { return '官方驱动（DEVID 换 ID）' }
  if ($R -eq 'native') { return '原生 1F0B 魔改驱动' }
  return '未记录'
}

function Get-UpgradePcieLabel {
  param([string]$P)
  if ($P -eq 'gen2') { return 'Gen2 兼容特殊模式' }
  if ($P -eq 'gen3') { return 'Gen3 新机制' }
  return '未记录'
}

function Get-UpgradeDisplayLabel {
  param($Settings)
  if (-not $Settings.DisplayWanted) { return '未启用' }
  if ([string]$Settings.DisplayProfile -eq 'dpplus') { return '启用（旧版 V19 J1 DP++ / 被动转接头）' }
  if ([string]$Settings.DisplayProfile -eq 'v20') { return '启用（旧版 V20 J1 DP++ / 被动转接头）' }
  if ([string]$Settings.DisplayProfile -eq 'rtx2070') { return '启用（随包零售 RTX 2070 profile）' }
  return '启用（旧版 V19 / 回退）'
}

function Get-UpgradePhaseLabel {
  param([string]$P)
  if ($P -eq 'finish-done') { return '已完成收尾' }
  if ($P -eq 'deployed') { return '部署完成、待收尾' }
  if ($P -eq 'deploying') { return '部署未完成' }
  return ($P + '（未识别）')
}

function Get-UpgradeSettingsShort {
  param($Settings)
  $disp = if ($Settings.DisplayWanted) { '开（' + $(if ([string]$Settings.DisplayProfile -eq 'dpplus') { '旧版 DP++' } elseif ([string]$Settings.DisplayProfile -eq 'v20') { '旧版 V20' } elseif ([string]$Settings.DisplayProfile -eq 'rtx2070') { '零售 RTX 2070' } else { '旧版 V19' }) + '）' } else { '关' }
  return ((Get-UpgradeRouteLabel $Settings.Route) + ' / ' + (Get-UpgradePcieLabel $Settings.PcieMode) + ' / ReBAR ' + $(if ($Settings.Rebar) { '开' } else { '关' }) + ' / 显示 ' + $disp + ' / 音频 ' + $(if ($Settings.Audio) { '开' } else { '关' }))
}

function Get-StatePathFromInput {
  param([string]$InputPath)
  if ([string]::IsNullOrWhiteSpace($InputPath)) { return '' }
  $p = $InputPath.Trim()
  $p = $p.Trim('"')
  if (-not $p) { return '' }
  try { if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path (Get-Location).Path $p } } catch { }
  try { $p = [IO.Path]::GetFullPath($p) } catch { }
  if (Test-Path -LiteralPath $p -PathType Leaf) {
    if ($p -match '(?i)\.json$') { return $p }
    return ''
  }
  if (Test-Path -LiteralPath $p -PathType Container) {
    $c1 = Join-Path $p 'state\unlock-state.json'
    if (Test-Path -LiteralPath $c1 -PathType Leaf) { return $c1 }
    $c2 = Join-Path $p 'unlock-state.json'
    if (Test-Path -LiteralPath $c2 -PathType Leaf) { return $c2 }
  }
  return ''
}

function Get-SiblingStateCandidates {
  param([string]$CurrentDir)
  $out = New-Object System.Collections.ArrayList
  $parent = Split-Path -Parent $CurrentDir
  if (-not $parent -or -not (Test-Path -LiteralPath $parent -PathType Container)) { return @() }
  $dirs = @()
  try {
    $dirs = @(Get-ChildItem -LiteralPath $parent -Directory -ErrorAction Stop | Where-Object {
      $_.FullName -ne $CurrentDir -and $_.Name -match '(?i)^40hx-oneclick'
    })
  } catch { $dirs = @() }
  foreach ($d in $dirs) {
    $cand = Join-Path $d.FullName 'state\unlock-state.json'
    if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { continue }
    $rd = Read-UpgradeStateFile $cand
    if (-not $rd.Ok) { WarnMsg ('跳过同目录旧包（state 读取失败）: ' + $d.Name + ' — ' + $rd.Error); continue }
    $val = ConvertTo-UpgradeSettings $rd.State
    if (-not $val.Ok) { WarnMsg ('跳过同目录旧包（state 字段无效）: ' + $d.Name + ' — ' + ((@($val.Errors)) -join '；')); continue }
    $mtime = $null
    try { $mtime = (Get-Item -LiteralPath $cand -ErrorAction Stop).LastWriteTime } catch { }
    [void]$out.Add([pscustomobject]@{ Path = $cand; Dir = $d.FullName; Name = $d.Name; Modified = $mtime; Settings = $val.Settings })
  }
  return @($out | Sort-Object Modified -Descending)
}

function Select-UpgradeOldState {
  param([string]$ExplicitDir)
  if (Test-Path -LiteralPath $script:StateFile -PathType Leaf) {
    return @{ Ok = $true; Path = $script:StateFile; Source = 'current'; Canceled = $false; Error = '' }
  }
  if (-not [string]::IsNullOrWhiteSpace($ExplicitDir)) {
    $p = Get-StatePathFromInput $ExplicitDir
    if (-not $p) {
      return @{ Ok = $false; Path = ''; Source = 'olddir'; Canceled = $false; Error = ('-OldDir 没有找到 state\unlock-state.json：' + $ExplicitDir) }
    }
    return @{ Ok = $true; Path = $p; Source = 'olddir'; Canceled = $false; Error = '' }
  }
  $cands = @(Get-SiblingStateCandidates $script:Here)
  if ($cands.Count -eq 1) {
    return @{ Ok = $true; Path = $cands[0].Path; Source = 'sibling'; Canceled = $false; Error = '' }
  }
  if ($cands.Count -gt 1) {
    Say ''
    Say '发现多个同目录旧包可提供旧设置：' 'Yellow'
    for ($i = 0; $i -lt $cands.Count; $i++) {
      Say ('  [' + ($i + 1) + '] ' + $cands[$i].Name + '（' + (Get-UpgradeSettingsShort $cands[$i].Settings) + '）') 'White'
    }
    Say '  输入序号或旧包完整路径（直接回车 = [1] 最新；输入 q 取消）' 'Gray'
    for ($try = 1; $try -le 5; $try++) {
      $ans = $null
      try { $ans = Read-Host '  >' } catch { $ans = '' }
      if ($null -eq $ans) { $ans = '' }
      $a = $ans.Trim()
      if ($a -eq '') {
        return @{ Ok = $true; Path = $cands[0].Path; Source = 'sibling'; Canceled = $false; Error = '' }
      }
      if ($a -eq 'q' -or $a -eq 'Q') { return @{ Ok = $false; Path = ''; Source = 'sibling'; Canceled = $true; Error = '已取消' } }
      if ($a -match '^\d+$') {
        $n = [int]$a
        if ($n -ge 1 -and $n -le $cands.Count) {
          return @{ Ok = $true; Path = $cands[$n - 1].Path; Source = 'sibling'; Canceled = $false; Error = '' }
        }
        WarnMsg ('序号超出范围（1-' + $cands.Count + '）')
        continue
      }
      $p = Get-StatePathFromInput $a
      if ($p) { return @{ Ok = $true; Path = $p; Source = 'prompt'; Canceled = $false; Error = '' } }
      WarnMsg ('没有找到 state\unlock-state.json：' + $a)
    }
    return @{ Ok = $false; Path = ''; Source = 'sibling'; Canceled = $false; Error = '选择旧包目录失败（没有可用的旧 state）' }
  }
  return @{ Ok = $false; Path = ''; Source = 'none'; NoState = $true; Canceled = $false; Error = '未找到旧包 state' }
}

function Prompt-UpgradeOldStatePath {
  Say ''
  Say '请输入旧包解压目录（或 state\unlock-state.json 的完整路径；输入 q 取消）：' 'White'
  for ($try = 1; $try -le 5; $try++) {
    $ans = $null
    try { $ans = Read-Host '  >' } catch { $ans = '' }
    if ($null -eq $ans) { $ans = '' }
    $a = $ans.Trim()
    if ($a -eq '') { return @{ Ok = $false; Path = ''; Source = 'prompt'; Canceled = $false; Error = '没有输入旧包目录；请用 -OldDir 指定旧包解压目录后重试' } }
    if ($a -eq 'q' -or $a -eq 'Q') { return @{ Ok = $false; Path = ''; Source = 'prompt'; Canceled = $true; Error = '已取消' } }
    $p = Get-StatePathFromInput $a
    if ($p) { return @{ Ok = $true; Path = $p; Source = 'prompt'; Canceled = $false; Error = '' } }
    WarnMsg ('没有找到 state\unlock-state.json：' + $a)
  }
  return @{ Ok = $false; Path = ''; Source = 'prompt'; Canceled = $false; Error = '没有找到旧包 state；请用 -OldDir 指定旧包解压目录后重试' }
}

function Get-40HXDevices {
  # 与主脚本相同的设备定位：优先原生 1F0B，其次 ASUS SUBSYS_88041043，最后按 CC_0302 回退。
  $native = @()
  $asus = @()
  $cc = @()
  try {
    $all = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_(1F0B|1F06|1F07)' })
    foreach ($d in $all) {
      if ($d.InstanceId -match 'DEV_1F0B') { $native += $d; continue }
      if ($d.InstanceId -match 'SUBSYS_88041043') { $asus += $d; continue }
      $hw = @()
      try { $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction SilentlyContinue).Data) } catch { }
      if ((($hw -join ',') -match '(?i)CC_0302')) { $cc += $d }
    }
  } catch { }
  $combined = @()
  if ($native.Count -gt 0) { $combined += $native }
  if ($asus.Count -gt 0) { $combined += $asus }
  if ($combined.Count -gt 0) { return $combined }
  return $cc
}

function Get-UpgradeDeviceState {
  $res = @{
    Found = $false; Count = 0; Ambiguous = $false; InstanceId = ''; FriendlyName = ''
    DevId = ''; DevCode = ''; IsSwapped = $false; DriverReady = $false; DriverName = ''; DriverVersion = ''
  }
  try { $devs = @(Get-40HXDevices) } catch { $devs = @() }
  $res.Count = @($devs).Count
  $res.Ambiguous = ($res.Count -gt 1)
  if ($res.Count -gt 0) {
    $dev = @($devs)[0]
    $res.Found = $true
    $res.InstanceId = [string]$dev.InstanceId
    $res.FriendlyName = [string]$dev.FriendlyName
    if ($res.InstanceId -match 'DEV_([0-9A-Fa-f]{4})') { $res.DevId = $Matches[1].ToUpperInvariant() }
    $res.IsSwapped = ($res.DevId -in @('1F06', '1F07'))
    try {
      $pc = (Get-PnpDeviceProperty -InstanceId $dev.InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue).Data
      $res.DevCode = if ($null -eq $pc) { '' } else { [string]$pc }
    } catch { $res.DevCode = '' }
    try {
      $vc = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object {
        $_.PNPDeviceID -and ([string]$_.PNPDeviceID).Trim() -ieq $res.InstanceId
      })
      if ($vc.Count -gt 0) {
        $res.DriverName = [string]$vc[0].Name
        $res.DriverVersion = [string]$vc[0].DriverVersion
        $res.DriverReady = (-not [string]::IsNullOrWhiteSpace($res.DriverName)) -and (($res.DevCode -eq '') -or ($res.DevCode -eq '0'))
      }
    } catch { }
  }
  return $res
}

function Get-UpgradeDeviceText {
  param($Dev)
  if (-not $Dev.Found) { return '未检测到 40HX' }
  $id = if ($Dev.DevId) { [string]$Dev.DevId } else { '未知' }
  $name = if ($Dev.FriendlyName) { [string]$Dev.FriendlyName } else { '名称未知' }
  $code = if ($Dev.DevCode -ne '') { [string]$Dev.DevCode } else { '未知' }
  $drv = if ($Dev.DriverName) { (' / 驱动 ' + [string]$Dev.DriverName + $(if ($Dev.DriverVersion) { ' ' + [string]$Dev.DriverVersion } else { '' })) } else { '' }
  return ($id + ' / ' + $name + ' / 状态码 ' + $code + $drv)
}

function Test-UpgradeDeviceForRoute {
  param([string]$Route, $Dev)
  $errors = New-Object System.Collections.ArrayList
  if (-not $Dev.Found) {
    [void]$errors.Add('没有检测到 CMP 40HX（DEV_1F0B / 1F06 / 1F07）。请确认显卡在位且驱动正常。')
  } elseif ($Dev.Ambiguous) {
    [void]$errors.Add('检测到多个 40HX 候选设备，无法确定要升级哪一张。')
  } else {
    if ($Route -eq 'official') {
      if ($Dev.DevId -notin @('1F06', '1F07')) {
        [void]$errors.Add('旧 state 路线是“官方驱动（DEVID 换 ID）”，但当前设备是 ' + (Get-UpgradeDeviceText $Dev) + '，与路线不一致。升级只支持同路线，且为避免主入口自动卸载 NVIDIA 驱动，已中止。')
      } elseif ($Dev.FriendlyName -and $Dev.FriendlyName -notmatch '(?i)(RTX\s*2070|RTX\s*2060\s*SUPER)') {
        [void]$errors.Add('当前设备名不是 RTX 2070 / RTX 2060 SUPER（' + [string]$Dev.FriendlyName + '），旧官方驱动路线未就绪。')
      }
    } elseif ($Route -eq 'native') {
      if ($Dev.DevId -ne '1F0B') {
        [void]$errors.Add('旧 state 路线是“原生 1F0B 魔改驱动”，但当前设备是 ' + (Get-UpgradeDeviceText $Dev) + '，与路线不一致。升级只支持同路线，已中止。')
      }
    }
    if ($errors.Count -eq 0) {
      if ($Dev.DevCode -ne '' -and $Dev.DevCode -ne '0') {
        [void]$errors.Add('40HX 当前设备状态码 ' + [string]$Dev.DevCode + '（驱动未就绪）。请先安装/恢复旧包对应驱动并完成收尾后再升级。')
      } elseif (-not $Dev.DriverReady) {
        [void]$errors.Add('40HX 当前没有可用的显示驱动（未找到匹配的 Win32_VideoController 条目）。请先安装/恢复旧包对应驱动后再升级。')
      }
    }
  }
  return @{ Ok = ($errors.Count -eq 0); Errors = @($errors) }
}

function Get-UpgradeEspPartition {
  $espType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
  $cands = @()
  try { $cands = @(Get-Partition -ErrorAction Stop | Where-Object { ([string]$_.GptType).ToLower() -eq $espType }) } catch { $cands = @() }
  if ($cands.Count -eq 0) { return $null }
  $sysDisk = $null
  try { $sysDisk = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':'))).DiskNumber } catch { }
  $sameDisk = @($cands | Where-Object { $_.DiskNumber -eq $sysDisk })
  if ($sameDisk.Count -ge 1) { return ($sameDisk | Sort-Object PartitionNumber | Select-Object -First 1) }
  if ($cands.Count -eq 1) { return $cands[0] }
  return $null
}

function Get-UpgradeEspGuid {
  param([string]$Letter)
  $o = (mountvol $Letter /L 2>&1 | Out-String)
  $m = [regex]::Match($o, '(?i)Volume\{([0-9a-f-]{36})\}')
  if ($m.Success) { return $m.Groups[1].Value.ToLower() }
  return ''
}

function Remove-UpgradeEspLetter {
  param([string]$Letter)
  if (-not $Letter) { return $true }
  $null = (mountvol ($Letter) /D 2>&1)
  $code = $LASTEXITCODE
  $still = Test-Path (($Letter.TrimEnd('\')) + '\')
  return ((-not $still) -and ($code -eq 0))
}

function Mount-UpgradeEspRead {
  if ($script:UpgradeEspRoot -and (Test-Path ($script:UpgradeEspRoot + '\EFI'))) { return $script:UpgradeEspRoot }
  $script:UpgradeEspRoot = $null
  $script:UpgradeEspPreMounted = $false
  if (-not $script:UpgradeEspPart) { $script:UpgradeEspPart = Get-UpgradeEspPartition }
  if (-not $script:UpgradeEspPart) { return $null }
  $wantGuid = ([string]$script:UpgradeEspPart.Guid).Trim('{', '}').ToLower()
  if (-not $wantGuid) { return $null }
  $letters = @('Y','X','W','V','U','T','S','R','Q','P','O','N','M','L','K')
  foreach ($dl in $letters) {
    if ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft'))) {
      $gotGuid = Get-UpgradeEspGuid ($dl + ':')
      if ($gotGuid -eq $wantGuid) {
        $script:UpgradeEspRoot = $dl + ':'
        $script:UpgradeEspPreMounted = $true
        return $script:UpgradeEspRoot
      }
    }
  }
  foreach ($dl in $letters) {
    if (Test-Path ($dl + ':\')) { continue }
    $null = (mountvol ($dl + ':') /S 2>&1)
    if (-not ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft')))) {
      if (Test-Path ($dl + ':\')) { [void](Remove-UpgradeEspLetter ($dl + ':')) }
      continue
    }
    $gotGuid = Get-UpgradeEspGuid ($dl + ':')
    if ($gotGuid -ne $wantGuid) {
      [void](Remove-UpgradeEspLetter ($dl + ':'))
      continue
    }
    $script:UpgradeEspRoot = $dl + ':'
    $script:UpgradeEspPreMounted = $false
    return $script:UpgradeEspRoot
  }
  return $null
}

function Dismount-UpgradeEspRead {
  if (-not $script:UpgradeEspRoot) { return $true }
  $ok = $true
  if (-not $script:UpgradeEspPreMounted) {
    if (-not (Remove-UpgradeEspLetter $script:UpgradeEspRoot)) { $ok = $false }
  }
  $script:UpgradeEspRoot = $null
  $script:UpgradeEspPreMounted = $false
  return $ok
}

function Get-UpgradeEspState {
  $res = @{
    Ok = $false; Error = ''; Root = ''; DisplayOn = $false; DevidOn = $false
    RebarOn = $false; Gen2On = $false; AudioOn = $false; AudioCfgPresent = $false
    Gen2CfgPresent = $false; EfiPresent = $false; EfiHash = ''
  }
  $root = Mount-UpgradeEspRead
  if (-not $root) { $res.Error = '无法只读挂载 ESP'; return $res }
  $res.Root = $root
  try {
    $dir = Join-Path $root 'EFI\40HX'
    $efi = Join-Path $dir '40HXUNLK.EFI'
    if (Test-Path -LiteralPath $efi -PathType Leaf) {
      $res.EfiPresent = $true
      try { $res.EfiHash = (Get-FileHash -LiteralPath $efi -Algorithm SHA256).Hash.ToLowerInvariant() } catch { }
    }
    $p = Join-Path $dir 'DISPLAY.CFG'
    if (Test-Path -LiteralPath $p -PathType Leaf) {
      try {
        $c = [IO.File]::ReadAllText($p).Trim()
        $res.DisplayOn = ($c -ne '' -and $c -notmatch '(?i)CMP40HX_DISPLAY_V1=0')
      } catch { }
    }
    $p = Join-Path $dir 'DEVID.CFG'
    if (Test-Path -LiteralPath $p -PathType Leaf) {
      try {
        $c = [IO.File]::ReadAllText($p).Trim()
        $res.DevidOn = ($c -match '(?i)CMP40HX_DEVID_SWAP_V1\s*=\s*1')
      } catch { }
    }
    $p = Join-Path $dir 'REBAR.CFG'
    if (Test-Path -LiteralPath $p -PathType Leaf) {
      try {
        $c = [IO.File]::ReadAllText($p).Trim()
        $res.RebarOn = ($c -match '(?i)CMP40HX_REBAR_V1\s*=\s*1')
      } catch { }
    }
    $p = Join-Path $dir 'GEN2.CFG'
    if (Test-Path -LiteralPath $p -PathType Leaf) {
      $res.Gen2CfgPresent = $true
      try {
        $c = [IO.File]::ReadAllText($p).Trim()
        $res.Gen2On = ($c -match '(?i)CMP40HX_GEN2_V1\s*=\s*1')
      } catch { }
    }
    $p = Join-Path $dir 'AUDIO.CFG'
    if (Test-Path -LiteralPath $p -PathType Leaf) {
      $res.AudioCfgPresent = $true
      try {
        $c = [IO.File]::ReadAllText($p).Trim()
        $res.AudioOn = ($c -match '(?i)CMP40HX_AUDIO_V1\s*=\s*1')
      } catch { }
    }
  } catch { $res.Error = $_.Exception.Message }
  finally { [void](Dismount-UpgradeEspRead) }
  if (-not $res.Error) { $res.Ok = $true }
  return $res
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

function Get-UpgradeDisplayProfileFromRegistry {
  $res = @{ Ok = $false; Profile = 'standard'; Known = $false; Hash = ''; Reason = ''; Error = '' }
  $knownRetail = @()
  $knownV19 = @()
  $knownDpPlus = @()
  $knownV20 = @()
  try {
    if (Test-Path -LiteralPath $script:DisplayMigrationScript -PathType Leaf) {
      $txt = Get-Content -LiteralPath $script:DisplayMigrationScript -Raw -Encoding UTF8 -ErrorAction Stop
      $m = [regex]::Match($txt, '(?s)\$knownRetail\s*=\s*@\((.*?)\)')
      if ($m.Success) { $knownRetail = @([regex]::Matches($m.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
      $m = [regex]::Match($txt, '(?s)\$knownV19\s*=\s*@\((.*?)\)')
      if ($m.Success) { $knownV19 = @([regex]::Matches($m.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
      $m = [regex]::Match($txt, '(?s)\$knownDpPlus\s*=\s*@\((.*?)\)')
      if ($m.Success) { $knownDpPlus = @([regex]::Matches($m.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
      $m = [regex]::Match($txt, '(?s)\$knownV20\s*=\s*@\((.*?)\)')
      if ($m.Success) { $knownV20 = @([regex]::Matches($m.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
    }
  } catch { }
  $rel = 'SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
  $base = $null
  try {
    $base = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($rel)
    if ($null -eq $base) { $res.Error = '打不开显示类注册表键'; return $res }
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
    if ($cands.Count -eq 0) { $res.Error = '未找到 40HX 显示配置或 vbios 注册表值'; return $res }
    $preferred = @($cands | Where-Object { $_.HasBackup })
    $pool = if ($preferred.Count -gt 0) { $preferred } else { $cands }
    $pick = $null
    foreach ($c in $pool) {
      if (($knownRetail -contains $c.Hash) -or ($knownDpPlus -contains $c.Hash) -or ($knownV20 -contains $c.Hash) -or ($knownV19 -contains $c.Hash) -or ($c.V20Base -and ($knownV19 -contains $c.V20Base))) { $pick = $c; break }
    }
    if ($null -eq $pick) { $pick = $pool[0] }
    $res.Hash = [string]$pick.Hash
    if ($knownRetail.Count -eq 0 -and $knownV19.Count -eq 0 -and $knownDpPlus.Count -eq 0 -and $knownV20.Count -eq 0) {
      $res.Reason = '未能从 显示补丁迁移.ps1 读取已知零售/V19/V20/DP++ 哈希，按旧版 V19 处理'
    } elseif ($knownRetail -contains $pick.Hash) {
      $res.Profile = 'rtx2070'
      $res.Known = $true
    } elseif ($knownDpPlus -contains $pick.Hash) {
      $res.Profile = 'dpplus'
      $res.Known = $true
    } elseif (($knownV20 -contains $pick.Hash) -or ($pick.V20Base -and ($knownV19 -contains $pick.V20Base))) {
      $res.Profile = 'v20'
      $res.Known = $true
    } elseif ($knownV19 -contains $pick.Hash) {
      $res.Profile = 'standard'
      $res.Known = $true
    } else {
      $res.Reason = '当前显示 VBIOS 哈希不在已知零售/V19/V20/DP++ 列表，按旧版 V19 处理'
    }
    $res.Ok = $true
  } catch { $res.Error = $_.Exception.Message }
  finally { if ($null -ne $base) { $base.Close() } }
  return $res
}

function Get-UpgradePcieModeFromSystem {
  param($EspState)
  if ($EspState.Gen2On) { return @{ Mode = 'gen2'; Why = 'GEN2.CFG=1'; OldResidue = $false } }
  $oldResidue = $false
  try {
    $t = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($t) {
      $act = ((@($t.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ')
      if ($act -match '(?i)-gen2-only') { return @{ Mode = 'gen2'; Why = '登录任务动作 -gen2-only'; OldResidue = $false } }
      if ($act -match '(?i)-gen3') { $oldResidue = $true }
    }
    $bind = Get-ScheduledTask -TaskName 'Gen2Win Rebind' -ErrorAction SilentlyContinue
    if ($bind) { return @{ Mode = 'gen2'; Why = '检测到 Gen2Win Rebind 任务'; OldResidue = $false } }
  } catch { }
  $why = if ($oldResidue) { '检测到旧版 Gen3 登录任务（升级时清理）' } else { '未发现 Gen2 配置/任务' }
  return @{ Mode = 'gen3'; Why = $why; OldResidue = $oldResidue }
}

function Get-UpgradeSettingsFromSystem {
  $errors = New-Object System.Collections.ArrayList
  $notes = New-Object System.Collections.ArrayList
  $res = @{ Ok = $false; State = $null; Errors = @(); Notes = @(); Source = '' }
  $dev = Get-UpgradeDeviceState
  if (-not $dev.Found) { [void]$errors.Add('没有检测到 40HX，无法从当前系统识别旧设置'); $res.Errors = @($errors); return $res }
  if ($dev.Ambiguous) { [void]$errors.Add('检测到多个 40HX 候选设备，无法自动识别旧设置'); $res.Errors = @($errors); return $res }
  $esp = Get-UpgradeEspState
  if (-not $esp.Ok) { [void]$errors.Add('读取 ESP 配置失败（' + $esp.Error + '）'); $res.Errors = @($errors); return $res }
  if (-not $esp.EfiPresent) { [void]$errors.Add('当前 ESP 没有 \EFI\40HX\40HXUNLK.EFI，未检测到已部署的 40HX 解锁'); $res.Errors = @($errors); return $res }
  $devRoute = ''
  if ($dev.DevId -in @('1F06', '1F07')) { $devRoute = 'official' }
  elseif ($dev.DevId -eq '1F0B') { $devRoute = 'native' }
  if (-not $devRoute) { [void]$errors.Add('当前设备 ID 无法识别（' + [string]$dev.DevId + '）'); $res.Errors = @($errors); return $res }
  $cfgRoute = if ($esp.DevidOn) { 'official' } else { 'native' }
  if ($devRoute -ne $cfgRoute) {
    [void]$errors.Add('DEVID.CFG（' + (Get-UpgradeRouteLabel $cfgRoute) + '）与当前设备 ID（' + [string]$dev.DevId + '，' + (Get-UpgradeRouteLabel $devRoute) + '）不一致；请先完成旧包收尾，或走 维护工具\一键卸载.cmd 后完全关机重装')
    $res.Errors = @($errors)
    return $res
  }
  $pcieInfo = Get-UpgradePcieModeFromSystem -EspState $esp
  $pcie = [string]$pcieInfo.Mode
  if ($pcieInfo.OldResidue) { [void]$notes.Add('检测到旧版 Gen3 PCIe 登录任务/策略残留；本次升级会按 Gen3 新机制清理') }
  $rebar = [bool]$esp.RebarOn
  $displayWanted = [bool]$esp.DisplayOn
  $profile = 'standard'
  if ($displayWanted) {
    $prof = Get-UpgradeDisplayProfileFromRegistry
    if (-not $prof.Ok) {
      [void]$notes.Add('未能识别当前显示 profile（' + $prof.Error + '）；按旧版 V19 处理')
    } else {
      $profile = [string]$prof.Profile
      if (-not $prof.Known) { [void]$notes.Add($prof.Reason) }
    }
  }
  $audio = if ($esp.AudioCfgPresent) { [bool]$esp.AudioOn } else { $true }
  if (-not $esp.AudioCfgPresent) {
    [void]$notes.Add('当前系统没有 AUDIO.CFG（旧版本可能未配置音频），按默认开启处理')
  }
  $state = [pscustomobject]@{
    version = 1
    route = $devRoute
    rebar = [bool]$rebar
    pcieMode = $pcie
    displayWanted = [bool]$displayWanted
    displayProfile = $profile
    audio = [bool]$audio
    phase = 'finish-done'
    devId = [string]$dev.DevId
    bootTime = ''
    switchedAtBootTime = ''
    previousRoute = ''
    updatedAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    lastLog = ''
  }
  $res.Ok = $true
  $res.State = $state
  $res.Errors = @()
  $res.Notes = @($notes)
  $res.Source = ('ESP ' + $esp.Root + ' + 显示注册表 + 设备/任务状态')
  return $res
}

function Backup-UpgradeStateFile {
  param([string]$SourcePath, [string]$Label = 'old')
  Ensure-Dir $script:BackupDir
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $safeLabel = if ($Label -match '^[a-z0-9-]+$') { $Label } else { 'state' }
  $dest = Join-Path $script:BackupDir ('unlock-state-' + $stamp + '-' + $safeLabel + '.json')
  $n = 1
  while (Test-Path -LiteralPath $dest) {
    $dest = Join-Path $script:BackupDir ('unlock-state-' + $stamp + '-' + $safeLabel + '-' + $n + '.json')
    $n++
  }
  Copy-Item -LiteralPath $SourcePath -Destination $dest -Force -ErrorAction Stop
  $srcHash = (Get-FileHash -LiteralPath $SourcePath -Algorithm SHA256).Hash
  $dstHash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
  if ($srcHash -ne $dstHash) { throw '备份文件哈希不一致' }
  return $dest
}

function Save-UpgradeStateFile {
  param([string]$Path, [hashtable]$State)
  $dir = Split-Path -Parent $Path
  Ensure-Dir $dir
  $tmp = $Path + '.tmp'
  $json = ($State | ConvertTo-Json -Depth 6)
  [IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
  Move-Item -LiteralPath $tmp -Destination $Path -Force -ErrorAction Stop
}

function New-UpgradePreState {
  param($OldState, $Settings)
  $names = @($OldState.PSObject.Properties | ForEach-Object { [string]$_.Name })
  $devId = if ($names -contains 'devId') { [string]$OldState.devId } else { '' }
  $bootTime = if ($names -contains 'bootTime') { [string]$OldState.bootTime } else { '' }
  $switched = if ($names -contains 'switchedAtBootTime') { [string]$OldState.switchedAtBootTime } else { '' }
  $prevRoute = if ($names -contains 'previousRoute') { [string]$OldState.previousRoute } else { '' }
  $lastLog = if ($names -contains 'lastLog') { [string]$OldState.lastLog } else { '' }
  return @{
    version = 1
    route = [string]$Settings.Route
    rebar = [bool]$Settings.Rebar
    pcieMode = [string]$Settings.PcieMode
    displayWanted = [bool]$Settings.DisplayWanted
    displayProfile = [string]$Settings.DisplayProfile
    audio = [bool]$Settings.Audio
    phase = 'deploying'
    devId = $devId
    bootTime = $bootTime
    switchedAtBootTime = $switched
    previousRoute = $prevRoute
    updatedAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    lastLog = $lastLog
  }
}

function Get-UpgradeMainArgs {
  param($Settings)
  $choice = '2'
  if ([string]$Settings.PcieMode -eq 'gen3') {
    if ($Settings.Rebar) { $choice = '1' } else { $choice = '2' }
  } else {
    if ($Settings.Rebar) { $choice = '3' } else { $choice = '4' }
  }
  $displayArg = if ($Settings.DisplayWanted) { 'yes' } else { 'no' }
  $audioArg = if ($Settings.Audio) { 'yes' } else { 'no' }
  return @{
    Route = [string]$Settings.Route
    Choice = $choice
    Display = $displayArg
    Audio = $audioArg
  }
}

function Invoke-UpgradeMainScript {
  param([string]$MainScript, [hashtable]$ArgMap)
  $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { throw ('找不到 Windows PowerShell: ' + $psExe) }
  if (Test-Path -LiteralPath $script:RcFile -PathType Leaf) {
    try { Remove-Item -LiteralPath $script:RcFile -Force -ErrorAction Stop }
    catch { throw ('无法清理上次退出码文件: ' + $_.Exception.Message) }
  }
  # 用独立进程继承当前控制台：主脚本的交互确认和输出直接留在同一窗口，
  # 输出不会被本函数/调用方当成返回值捕获。
  $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $MainScript + '" -Route ' + $ArgMap.Route + ' -Choice ' + $ArgMap.Choice + ' -Display ' + $ArgMap.Display + ' -Audio ' + $ArgMap.Audio
  $p = $null
  try {
    $p = Start-Process -FilePath $psExe -ArgumentList $argLine -NoNewWindow -Wait -PassThru -WorkingDirectory $script:Here -ErrorAction Stop
  } catch { throw ('启动主脚本进程失败: ' + $_.Exception.Message) }
  if ($null -eq $p) { throw '主脚本进程没有启动' }
  return [int]$p.ExitCode
}

function Read-UpgradeMainRc {
  param([string]$Path)
  $res = @{ Ok = $false; Code = -1; State = ''; Raw = '' }
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $res }
  try {
    $raw = [string](Get-Content -LiteralPath $Path -Raw -ErrorAction Stop)
    $res.Raw = $raw.Trim()
    $m = [regex]::Match($res.Raw, 'exit=(\d+)')
    if ($m.Success) { $res.Code = [int]$m.Groups[1].Value }
    $m2 = [regex]::Match($res.Raw, 'state=([^\s]+)')
    if ($m2.Success) { $res.State = $m2.Groups[1].Value }
    $res.Ok = $m.Success
  } catch { }
  return $res
}

function Test-UpgradeStatePreserved {
  param($Settings, $State)
  $diffs = New-Object System.Collections.ArrayList
  if ([string]$State.route -ne [string]$Settings.Route) { [void]$diffs.Add('route: ' + [string]$Settings.Route + ' → ' + [string]$State.route) }
  if ([bool]$State.rebar -ne [bool]$Settings.Rebar) { [void]$diffs.Add('rebar: ' + [string]$Settings.Rebar + ' → ' + [string]$State.rebar) }
  if ([string]$State.pcieMode -ne [string]$Settings.PcieMode) { [void]$diffs.Add('pcieMode: ' + [string]$Settings.PcieMode + ' → ' + [string]$State.pcieMode) }
  if ([bool]$State.displayWanted -ne [bool]$Settings.DisplayWanted) { [void]$diffs.Add('displayWanted: ' + [string]$Settings.DisplayWanted + ' → ' + [string]$State.displayWanted) }
  if ($Settings.DisplayWanted -and ([string]$State.displayProfile -ne [string]$Settings.DisplayProfile)) {
    [void]$diffs.Add('displayProfile: ' + [string]$Settings.DisplayProfile + ' → ' + [string]$State.displayProfile)
  }
  if ([bool]$State.audio -ne [bool]$Settings.Audio) { [void]$diffs.Add('audio: ' + [string]$Settings.Audio + ' → ' + [string]$State.audio) }
  return @{ Ok = ($diffs.Count -eq 0); Diffs = @($diffs) }
}

function Restore-PreviousPackageState {
  param([bool]$Existed, [byte[]]$Bytes)
  try {
    if ($Existed) {
      $tmp = $script:StateFile + '.restore.tmp'
      [IO.File]::WriteAllBytes($tmp, $Bytes)
      Move-Item -LiteralPath $tmp -Destination $script:StateFile -Force -ErrorAction Stop
    } else {
      if (Test-Path -LiteralPath $script:StateFile -PathType Leaf) { Remove-Item -LiteralPath $script:StateFile -Force -ErrorAction Stop }
    }
    return $true
  } catch { return $false }
}

function Show-UpgradeSuccess {
  param($Settings, [string]$BackupPath, $NewState)
  Say ''
  Say ('=' * 66) 'DarkGray'
  Say '  √ 升级部署完成：旧设置已保留，NVIDIA 显示驱动未卸载' 'Green'
  Say ('-' * 66) 'DarkGray'
  Say ('  旧设置: ' + (Get-UpgradeSettingsShort $Settings)) 'Gray'
  Say ('  新包 state: ' + $script:StateFile + '（phase=' + [string]$NewState.phase + '）') 'Gray'
  Say ('  旧设置备份: ' + $BackupPath) 'Gray'
  if ($NewState.lastLog) { Say ('  部署日志: ' + [string]$NewState.lastLog) 'Gray' }
  Say ('-' * 66) 'DarkGray'
  Write-Host '  ★ 接下来你需要做' -ForegroundColor Black -BackgroundColor Yellow
  Say '    1. 完全关机再开机（不是重启；最好断电 10 秒）' 'White'
  Say '    2. 再双击 一键解锁40HX.bat → 自动收尾（按旧设置写入 PCIe / 显示 / 音频）' 'White'
  Say '    3. 再完全关机再开机，双击 解锁状态检查.bat 确认结果' 'White'
  Say '    4. 收尾完成并重新开机后，再把显示器接回 40HX（按原 J1/J5 接法）' 'White'
  Say '    注意：第 1-3 步期间显示器保持接核显或备用输出（不要接 40HX）' 'Yellow'
  Say ('=' * 66) 'DarkGray'
  Say ''
}

function Invoke-Upgrade {
  param([string]$OldDirArg = '')
  Say ''
  Say ('=' * 66) 'Cyan'
  Say '           40HX 保留设置的覆盖升级' 'Cyan'
  Say ('=' * 66) 'Cyan'
  Say '  同路线升级：保留路线、ReBAR、Gen3/Gen2、显示输出（含 DP++）、音频。' 'Gray'
  Say '  不卸载 NVIDIA 显示驱动，也不卸载 EFI/服务/注册表后重装。' 'Gray'
  Say '  完成后：完全关机再开机 → 再运行 一键解锁40HX.bat 自动收尾。' 'Gray'
  Say '  [注意] 部署阶段会还原旧显示设置，40HX 不保证有画面。' 'Yellow'
  Say '         开始前请把显示器接到核显或备用输出（不要接 40HX）；收尾完成并重新开机后再接回。' 'Yellow'
  Say '  换路线（官方 ↔ 原生）不能用本工具：请先 维护工具\一键卸载.cmd → 完全关机 → 重装。' 'Yellow'

  if (-not (Test-Path -LiteralPath $script:MainScript -PathType Leaf)) {
    FailMsg ('找不到主脚本：' + $script:MainScript + '；请完整解压新包。')
    return 2
  }
  $instPath = Join-Path $script:Here 'payload\gen3\40HXInstaller.exe'
  $efiPath = Join-Path $script:Here 'payload\gen3\files\40HXUNLK.EFI'
  if (-not (Test-Path -LiteralPath $instPath -PathType Leaf) -or -not (Test-Path -LiteralPath $efiPath -PathType Leaf)) {
    FailMsg '新包不完整：缺少 payload\gen3\40HXInstaller.exe 或 payload\gen3\files\40HXUNLK.EFI；请重新解压完整包。'
    return 2
  }

  $usingAuto = $false
  $autoNotes = @()
  $auto = $null
  $sel = Select-UpgradeOldState -ExplicitDir $OldDirArg
  if (-not $sel.Ok) {
    if ($sel.Canceled) {
      Say ''
      Say '已取消，什么都没做。' 'Yellow'
      return 0
    }
    if ($sel.NoState) {
      $auto = Get-UpgradeSettingsFromSystem
      if ($auto.Ok) {
        $usingAuto = $true
        $autoNotes = @($auto.Notes)
        $sel = @{ Ok = $true; Path = ''; Source = 'auto'; Canceled = $false; Error = '' }
      } else {
        WarnMsg '未能从当前系统自动识别旧设置：'
        foreach ($e in @($auto.Errors)) { Say ('  × ' + [string]$e) 'Red' }
        Say '  仍可提供旧包目录继续迁移；输入 q 取消。' 'Yellow'
        $sel = Prompt-UpgradeOldStatePath
        if (-not $sel.Ok) {
          if ($sel.Canceled) {
            Say ''
            Say '已取消，什么都没做。' 'Yellow'
            return 0
          }
          FailMsg ('无法定位旧 state：' + [string]$sel.Error)
          return 2
        }
      }
    } else {
      FailMsg ('无法定位旧 state：' + [string]$sel.Error)
      return 2
    }
  }
  $rd = $null
  if ($usingAuto) {
    Say ''
    Say '旧 state 来源: 当前系统自动识别（未找到旧包 state；只读探测当前已部署状态，不修改系统）' 'Cyan'
    $rd = @{ Ok = $true; State = $auto.State; Error = '' }
  } else {
    Say ''
    Say ('旧 state 来源: ' + [string]$sel.Path) 'Cyan'
    if (-not [string]::IsNullOrWhiteSpace($OldDirArg) -and [string]$sel.Source -eq 'current') {
      InfoMsg '当前包已有 state，优先使用它（忽略 -OldDir）'
    }
    $rd = Read-UpgradeStateFile $sel.Path
    if (-not $rd.Ok) {
      FailMsg ('旧 state 读取失败（' + [string]$sel.Path + '）：' + $rd.Error)
      return 2
    }
  }
  $val = ConvertTo-UpgradeSettings $rd.State
  if (-not $val.Ok) {
    FailMsg ($(if ($usingAuto) { '自动识别的设置' } else { '旧 state 字段' }) + '校验失败，未做任何改动：')
    foreach ($e in @($val.Errors)) { Say ('  × ' + [string]$e) 'Red' }
    return 2
  }
  $st = $val.Settings
  if ($st.DisplayWanted -and [string]$st.DisplayProfile -in @('standard', 'v20')) {
    $liveProf = Get-UpgradeDisplayProfileFromRegistry
    if ($liveProf.Ok -and $liveProf.Known -and [string]$liveProf.Profile -eq 'rtx2070') {
      $oldProfile = [string]$st.DisplayProfile
      $st.DisplayProfile = 'rtx2070'
      WarnMsg ('旧 state 的 displayProfile=' + $oldProfile + ' 指旧版 profile；当前类键检测到随包零售 RTX 2070 Option ROM，升级按 rtx2070 保留。')
    }
  }
  foreach ($n in @($val.Notes)) { WarnMsg ([string]$n) }
  foreach ($n in @($autoNotes)) { WarnMsg ([string]$n) }

  $dev = Get-UpgradeDeviceState
  Say ''
  Say ('当前设备: ' + (Get-UpgradeDeviceText $dev)) 'Gray'
  $chk = Test-UpgradeDeviceForRoute -Route ([string]$st.Route) -Dev $dev
  if (-not $chk.Ok) {
    FailMsg '设备/路线未就绪，升级已中止（未做任何改动）：'
    foreach ($e in @($chk.Errors)) { Say ('  × ' + [string]$e) 'Red' }
    Say '  同路线升级只覆盖本包 EFI/策略并保留旧设置；跨路线或驱动未就绪请先在旧包完成对应流程，或改用 维护工具\一键卸载.cmd → 完全关机 → 重装。' 'Yellow'
    return 2
  }

  Say ''
  Say '---- 旧设置摘要 ----' 'Cyan'
  Say ('  解锁路线: ' + (Get-UpgradeRouteLabel ([string]$st.Route))) 'White'
  Say ('  显存窗口 ReBAR: ' + $(if ($st.Rebar) { '开启' } else { '关闭' })) 'White'
  Say ('  PCIe 模式: ' + (Get-UpgradePcieLabel ([string]$st.PcieMode))) 'White'
  Say ('  显示输出: ' + (Get-UpgradeDisplayLabel $st)) 'White'
  Say ('  音频输出: ' + $(if ($st.Audio) { '开启' } else { '关闭' })) 'White'
  if ($usingAuto) {
    Say '  旧设置来源: 当前系统自动识别（未使用旧包 state）' 'Gray'
    if ($auto -and $auto.Source) { Say ('  探测内容: ' + [string]$auto.Source) 'Gray' }
  } else {
    Say ('  旧包阶段: ' + (Get-UpgradePhaseLabel ([string]$st.Phase))) 'Gray'
  }
  Say ''
  Say '说明：本工具只把旧设置写入新包 state，然后由 一键解锁40HX.ps1 按同一路线重新部署（覆盖本包 EFI/策略）；' 'Gray'
  Say '      不会卸载 NVIDIA 显示驱动，不会调用 一键卸载，不会直接改注册表；主脚本在需要时仍会再提示一次确认。' 'Gray'
  Say '      升级后仍需：完全关机再开机 → 运行 一键解锁40HX.bat 自动收尾（显示/音频/PCIe 按旧设置写入）。' 'Gray'
  Say '  [注意] 确认显示器已接核显或备用输出（不要接 40HX）；收尾完成并重新开机后再接回。' 'Yellow'
  Say ''
  Write-Host '  >> 输入 UPGRADE 后回车开始升级        直接回车或其它 = 取消，不做任何改动' -ForegroundColor Black -BackgroundColor Yellow
  $confirm = $null
  try { $confirm = Read-Host '  >' } catch { $confirm = '' }
  if ($null -eq $confirm) { $confirm = '' }
  if (([string]$confirm).Trim() -ne 'UPGRADE') {
    Say ''
    Say '已取消，什么都没改。' 'Yellow'
    return 0
  }

  if (-not $usingAuto -and -not [string]::IsNullOrWhiteSpace([string]$sel.Path)) {
    $oldRoot = Split-Path -Parent (Split-Path -Parent ([string]$sel.Path))
    $oldV19 = Join-Path $oldRoot '显示覆盖-V19.rom'
    $newV19 = Join-Path $script:Here '显示覆盖-V19.rom'
    if ((Test-Path -LiteralPath $oldV19 -PathType Leaf) -and -not (Test-Path -LiteralPath $newV19 -PathType Leaf)) {
      try {
        $v19Bytes = [IO.File]::ReadAllBytes($oldV19)
        $knownV19Up = @()
        $txtUp = Get-Content -LiteralPath $script:DisplayMigrationScript -Raw -Encoding UTF8 -ErrorAction Stop
        $mUp = [regex]::Match($txtUp, '(?s)\$knownV19\s*=\s*@\((.*?)\)')
        if ($mUp.Success) { $knownV19Up = @([regex]::Matches($mUp.Groups[1].Value, '[0-9a-fA-F]{64}') | ForEach-Object { $_.Value.ToLowerInvariant() }) }
        $v19Hash = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($v19Bytes)) -replace '-', '').ToLowerInvariant()
        if ($v19Bytes.Length -eq 327168 -and ($knownV19Up -contains $v19Hash)) {
          Copy-Item -LiteralPath $oldV19 -Destination $newV19 -Force -ErrorAction Stop
          InfoMsg ('已从旧包迁移 显示覆盖-V19.rom（' + $v19Hash.Substring(0, 12) + '…）')
        }
      } catch { WarnMsg ('迁移旧包 显示覆盖-V19.rom 失败：' + $_.Exception.Message) }
    }
  }

  $priorExisted = Test-Path -LiteralPath $script:StateFile -PathType Leaf
  $priorBytes = $null
  if ($priorExisted) {
    try { $priorBytes = [IO.File]::ReadAllBytes($script:StateFile) }
    catch { FailMsg ('读取当前包 state 失败：' + $_.Exception.Message); return 1 }
  }
  $backupOld = ''
  try {
    if ($usingAuto) {
      Ensure-Dir $script:BackupDir
      $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
      $dest = Join-Path $script:BackupDir ('unlock-state-' + $stamp + '-auto-detected.json')
      $n = 1
      while (Test-Path -LiteralPath $dest) {
        $dest = Join-Path $script:BackupDir ('unlock-state-' + $stamp + '-auto-detected-' + $n + '.json')
        $n++
      }
      $autoBk = New-UpgradePreState -OldState $rd.State -Settings $st
      $autoBk.phase = 'finish-done'
      $autoBk.updatedAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
      Save-UpgradeStateFile -Path $dest -State $autoBk
      $backupOld = $dest
    } else {
      $backupOld = Backup-UpgradeStateFile -SourcePath ([string]$sel.Path) -Label 'old'
      if ($priorExisted -and ([IO.Path]::GetFullPath([string]$sel.Path) -ne [IO.Path]::GetFullPath($script:StateFile))) {
        [void](Backup-UpgradeStateFile -SourcePath $script:StateFile -Label 'current-package')
      }
    }
  } catch {
    FailMsg ('备份旧设置失败（未改动任何设置）：' + $_.Exception.Message)
    return 1
  }
  Say ''
  Say ('旧设置已备份: ' + $backupOld) 'Gray'

  $pre = New-UpgradePreState -OldState $rd.State -Settings $st
  try { Save-UpgradeStateFile -Path $script:StateFile -State $pre }
  catch { FailMsg ('写入新包 state 失败（未开始部署）：' + $_.Exception.Message); return 1 }
  $preRd = Read-UpgradeStateFile $script:StateFile
  if (-not $preRd.Ok -or [string]$preRd.State.phase -ne 'deploying') {
    FailMsg '写入新包 state 后回读失败（未开始部署）；请检查包目录是否可写。'
    return 1
  }

  $argMap = Get-UpgradeMainArgs -Settings $st
  Say ''
  Say ('开始调用主脚本：-Route ' + $argMap.Route + ' -Choice ' + $argMap.Choice + ' -Display ' + $argMap.Display + ' -Audio ' + $argMap.Audio) 'Cyan'
  $mainExit = -1
  try { $mainExit = Invoke-UpgradeMainScript -MainScript $script:MainScript -ArgMap $argMap }
  catch { FailMsg ('无法启动主脚本：' + $_.Exception.Message); return 1 }

  $rc = Read-UpgradeMainRc -Path $script:RcFile
  $newRd = Read-UpgradeStateFile $script:StateFile
  $newState = if ($newRd.Ok) { $newRd.State } else { $null }

  if ($rc.Ok -and [string]$rc.State -eq 'user-abort') {
    $restored = Restore-PreviousPackageState -Existed $priorExisted -Bytes $priorBytes
    Say ''
    Say '已在主脚本确认处取消；没有改动 EFI/驱动/硬件。' 'Yellow'
    if ($restored) { Say '新包 state 已恢复到运行本工具前的内容。' 'Gray' }
    else { WarnMsg '新包 state 未能恢复；下次运行 一键解锁40HX.bat 会按旧设置重新部署。' }
    return 0
  }

  if ($mainExit -eq 0 -and $rc.Ok -and [string]$rc.State -eq 'deploy-done' -and $newRd.Ok -and [string]$newState.phase -eq 'deployed') {
    $pres = Test-UpgradeStatePreserved -Settings $st -State $newState
    if (-not $pres.Ok) {
      FailMsg '升级部署返回成功，但新 state 的保留设置与旧设置不一致：'
      foreach ($d in @($pres.Diffs)) { Say ('  × ' + [string]$d) 'Red' }
      return 1
    }
    Show-UpgradeSuccess -Settings $st -BackupPath $backupOld -NewState $newState
    return 0
  }

  $stateNote = if ($rc.Ok) { '，state=' + [string]$rc.State } else { '，未读到退出码文件' }
  FailMsg ('升级部署未完成（主脚本 exit=' + [string]$mainExit + $stateNote + '）。')
  if ($newRd.Ok) {
    Say ('  当前新包 state phase=' + [string]$newState.phase + '；若已部分部署，请按上方主脚本红色 × 项处理后重新运行本工具或 一键解锁40HX.bat。') 'Yellow'
  }
  if ($newRd.Ok -and $newState.lastLog) { Say ('  日志: ' + [string]$newState.lastLog) 'Gray' }
  return 1
}

if (-not (Test-Admin)) {
  FailMsg '需要管理员权限。请双击 维护工具\升级解锁脚本.cmd（会弹 UAC）。'
  exit 2
}

$rc = Invoke-Upgrade -OldDirArg $OldDir
exit $rc
