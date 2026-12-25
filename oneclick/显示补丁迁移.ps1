#Requires -Version 5.1
# =============================================================================
# 显示补丁迁移.ps1 —— 把 V17/V19 显示覆盖迁移到当前活动的 40HX 显示类键
#   · 用于 DEVID 换 ID（1F0B -> 1F07/1F06）或官方驱动重装后，显示类键被重建的情况
#   · 只接受 40HX 设备（ASUS SUBSYS_88041043，或 HardwareID 含 CC_0302），不会误改真正的 RTX 2070/2060 SUPER
#   · 不内置 VBIOS：由你提供自己的 V17/V19 文件（327168 字节，55 AA 开头）
#   · 先 reg export 备份当前类键，再写 vbios + 16 个 RM 键，逐项读回校验
#   · 需要管理员；写完必须完全关机再开机。J1 DP 需要在开机时插着显示器（不支持热插拔）。
# 原理与 V17/V19 来源：cat3399/cmp40hx-display-unlock（MIT）
# =============================================================================
param(
  [string]$VbiosPath = '',
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$script:Here = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$logDir = Join-Path $script:Here 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
$script:Log = Join-Path $logDir ('显示补丁迁移-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c; Add-Content -LiteralPath $script:Log -Value $m -Encoding UTF8 }
function Fail([string]$m) { Say ('[失败] ' + $m) 'Red'; throw $m }

function Get-Sha256Hex([byte[]]$b) {
  $h = [Security.Cryptography.SHA256]::Create()
  try { return [BitConverter]::ToString($h.ComputeHash($b)).Replace('-', '').ToLowerInvariant() } finally { $h.Dispose() }
}

try {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $pr = New-Object Security.Principal.WindowsPrincipal($id)
  if (-not $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Say '[失败] 需要管理员权限。请双击 显示补丁迁移.cmd（会弹 UAC）。' 'Red'
    exit 1
  }

  Say '============================================================'
  Say ' 40HX 显示补丁迁移（V17/V19 VBIOS + 16 个 RM 键）'
  Say '============================================================'
  if ($DryRun) { Say '模式：DryRun（只检查，不写注册表/不备份）' 'Yellow' }

  if ([string]::IsNullOrWhiteSpace($VbiosPath)) {
    $VbiosPath = Read-Host '请输入 V17/V19 的 VBIOS 文件完整路径（可直接把文件拖进本窗口后回车）'
  }
  $VbiosPath = ([string]$VbiosPath).Trim().Trim('"').Trim("'")
  if ([string]::IsNullOrWhiteSpace($VbiosPath)) { Fail '没有提供 VBIOS 文件路径' }
  if (-not (Test-Path -LiteralPath $VbiosPath -PathType Leaf)) { Fail ('找不到 VBIOS 文件: ' + $VbiosPath) }
  $vbiosFull = (Resolve-Path -LiteralPath $VbiosPath).Path
  $bytes = [IO.File]::ReadAllBytes($vbiosFull)
  if ($bytes.Length -ne 327168) { Fail ('VBIOS 大小不对：' + $bytes.Length + ' 字节；本工具只接受 ASUS CMP 40HX 的 327168 字节 ROM（V17/V19）') }
  if ($bytes[0] -ne 0x55 -or $bytes[1] -ne 0xAA) { Fail 'VBIOS 不是 55 AA 开头的有效 ROM' }
  $vbiosSha = Get-Sha256Hex $bytes
  Say ('VBIOS: ' + $vbiosFull) 'Gray'
  Say ('大小: ' + $bytes.Length + ' 字节，SHA256: ' + $vbiosSha) 'Gray'
  if ($vbiosSha -ne 'b295b4acd7bfca82d3da5f86e55f896d4733e609009b1d0aa371d856c5355aec' -and $vbiosSha -ne '268a61824e6c010df3e2b44a669ad86ab2c4a440528f002fbd57c3d8e3efd916') {
    Say '[注意] 不是已知的 V19 / V17 参考哈希；继续前请确认这是你自己的 40HX 显示补丁 ROM。' 'Yellow'
  }

  # 只选当前在位的 40HX 显示设备。DEVID 换 ID 后官方驱动会把它枚举为 1F07/1F06 的 Display 设备；
  # SUBSYS_88041043 或 CC_0302 用于避免误伤机器上的真正 RTX 2070/2060 SUPER。
  $all = @(Get-PnpDevice -PresentOnly -ErrorAction Stop | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_(1F0B|1F06|1F07)' })
  $targets = New-Object System.Collections.ArrayList
  foreach ($d in $all) {
    $hw = ''
    try { $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction SilentlyContinue).Data) -join ',' } catch { }
    if ($d.InstanceId -match 'SUBSYS_88041043' -or $hw -match 'CC_0302') { [void]$targets.Add($d) }
  }
  if ($targets.Count -eq 0) {
    $ids = (@($all | ForEach-Object { $_.InstanceId }) -join '; ')
    Fail ('没有找到在位的 40HX（SUBSYS_88041043 / CC_0302）设备。当前 NVIDIA 设备: ' + $(if ($ids) { $ids } else { '无' }) + '；如果刚换完 ID 还没装官方驱动，请先装驱动，设备正常后再迁移。')
  }

  $dwords = [ordered]@{
    'AdapterType'                          = 1
    'EnableMsHybrid'                       = 0
    'EnableGpuFirmware'                    = 0
    'RmDisableGspLoad'                     = 1
    'RmDpuHdcpOffload'                     = 0
    'RmDisableHdcp22'                      = 1
    'RMHdcpOffload'                        = 0
    'RMDisableDispNotifyCfgCmd'            = 1
    'RMEnableIMP'                          = 0
    'RmDisableDisplayMux'                  = 17
    'RMDisableOptimalPowerForPadlinkPll'   = 1
    'RMDisableDispClkDisablement'          = 1
    'RmDispLowPowerFeatures'               = 0
    'RmDispInitLatencyDispclkOptimization' = 0
    'RMI2cValidatedPortMask'               = 0x3FF
    'RMI2cRevalidateDdcPortWAR'            = 1
  }
  $danger = @('RmDisableGsp', 'RmDisableDisplay', 'EdidLock', 'DevicesConnected')

  $done = 0
  $seenKeys = @{}
  foreach ($gpu in $targets) {
    $instNoPci = $gpu.InstanceId -replace '^PCI\\', ''
    $enumKey = 'HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\' + $instNoPci
    $drvRel = ''
    try { $drvRel = [string](Get-ItemProperty -LiteralPath $enumKey -Name 'Driver' -ErrorAction Stop).Driver } catch { }
    if ([string]::IsNullOrWhiteSpace($drvRel)) {
      $pc = $null
      try { $pc = (Get-PnpDeviceProperty -InstanceId $gpu.InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue).Data } catch { }
      Fail ('设备 ' + $gpu.InstanceId + ' 还没有绑定显示驱动（状态码 ' + $(if ($null -ne $pc) { $pc } else { '未知' }) + '）。请先安装官方 NVIDIA 驱动，设备正常后再迁移。')
    }
    $psKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\' + $drvRel
    if (-not (Test-Path -LiteralPath $psKey)) { Fail ('找不到设备驱动类键: ' + $psKey) }
    if ($seenKeys.ContainsKey($psKey.ToLowerInvariant())) { continue }
    $seenKeys[$psKey.ToLowerInvariant()] = $true
    $mid = ''
    try { $mid = [string](Get-ItemProperty -LiteralPath $psKey -Name 'MatchingDeviceId' -ErrorAction Stop).MatchingDeviceId } catch { }
    $devId = if ($gpu.InstanceId -match 'DEV_([0-9A-Fa-f]{4})') { $Matches[1].ToUpperInvariant() } else { '?' }
    Say ''
    Say ('目标设备: ' + $gpu.InstanceId) 'Cyan'
    Say ('设备 ID: ' + $devId + '    类键: ' + $drvRel + '    MatchingDeviceId: ' + $mid) 'Gray'
    if ($mid -notmatch '(?i)ven_10de&dev_(1f0b|1f06|1f07)') { Fail ('类键 MatchingDeviceId 不是 40HX/换 ID 设备: ' + $mid) }

    if ($DryRun) {
      Say 'DryRun: 将备份该键并写入上面的 vbios 与 16 个 RM 键；未执行。' 'Yellow'
      $done++
      continue
    }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backup = Join-Path $script:Here ('backup-display-' + $devId + '-' + $stamp + '.reg')
    $regKey = 'HKLM\SYSTEM\CurrentControlSet\Control\Class\' + $drvRel
    & reg.exe export $regKey $backup /y | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $backup) -or (Get-Item -LiteralPath $backup).Length -le 0) { Fail ('备份注册表失败: ' + $backup) }
    Say ('已备份: ' + $backup) 'Gray'

    Set-ItemProperty -LiteralPath $psKey -Name 'vbios' -Value ([byte[]]$bytes) -Type Binary
    foreach ($kv in $dwords.GetEnumerator()) {
      Set-ItemProperty -LiteralPath $psKey -Name $kv.Key -Value ([uint32]$kv.Value) -Type DWord
    }
    foreach ($name in $danger) {
      Remove-ItemProperty -LiteralPath $psKey -Name $name -ErrorAction SilentlyContinue
    }

    $rb = (Get-ItemProperty -LiteralPath $psKey -Name 'vbios' -ErrorAction Stop).vbios
    if ($null -eq $rb -or $rb.Length -ne 327168) { Fail 'vbios 读回长度不对' }
    $rbSha = Get-Sha256Hex ([byte[]]$rb)
    if ($rbSha -ne $vbiosSha) { Fail ('vbios 读回 SHA 不一致: ' + $rbSha) }
    foreach ($kv in $dwords.GetEnumerator()) {
      $got = (Get-ItemProperty -LiteralPath $psKey -Name $kv.Key -ErrorAction Stop).($kv.Key)
      if ([uint32]$got -ne [uint32]$kv.Value) { Fail ('RM 键读回不一致: ' + $kv.Key + ' = ' + $got) }
    }
    $left = @($danger | Where-Object { $null -ne (Get-ItemProperty -LiteralPath $psKey -Name $_ -ErrorAction SilentlyContinue) })
    if ($left.Count -gt 0) { Fail ('危险键未删除干净: ' + ($left -join ',')) }
    Say ('[OK] 已写入 vbios（SHA ' + $rbSha + '）并校验 16 个 RM 键：' + $drvRel) 'Green'
    $done++
  }

  Say ''
  if ($DryRun) {
    Say ('DryRun 完成：识别到 ' + $done + ' 个目标类键；没有写注册表。') 'Yellow'
    exit 0
  }
  if ($done -eq 0) { Fail '没有写入任何类键' }
  Say ('完成：已迁移 ' + $done + ' 个 40HX 显示类键。') 'Green'
  Say '必须【完全关机】再开机（不是“重启”），Windows 才会用新 VBIOS/注册表重新初始化显示。' 'Yellow'
  Say 'J1 DP（原生 DisplayPort）在当前 V19 + 7-Gate 方案下需要开机时就插着显示器，不支持热插拔；J5 DVI→HDMI 可作备用。' 'Yellow'
  Say '如果以后更新/重装官方驱动导致显示类键重建，需要重新运行本工具迁移。' 'Gray'
  Say ('本次日志: ' + $script:Log) 'Gray'
  exit 0
} catch {
  Say ('[错误] ' + $_.Exception.Message) 'Red'
  if ($script:Log) { Say ('日志: ' + $script:Log) 'Gray' }
  exit 1
}
