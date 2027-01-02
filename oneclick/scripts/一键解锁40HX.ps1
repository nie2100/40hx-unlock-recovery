#Requires -Version 5.1
# =============================================================================
# 一键解锁40HX.ps1 —— CMP 40HX 双路线流程引擎
#
# 入口 .bat：一键解锁40HX.bat（只负责提权/参数透传），调用本脚本时带 -PickRoute。
#   · 首次部署在终端选路线（原生 1F0B 魔改驱动 / 官方驱动 DEVID）；已有部署从状态文件自动沿用路线（换路线先 一键卸载）
#   · 终端选择：↑↓ 移动、空格 勾选/选择、Enter 下一步、Esc 退出/返回上一步；也可直接传 -Route native|official
#   · 固定算力+光追+开核；可切换 PCIe（Gen3 新机制 / Gen2 兼容特殊模式）、ReBAR、显示输出、J1 无源转接头；音频默认开启
#   共同：算力 + RT/光追（DX12 Feature Level 12_2）+ 开核 SM（仅非缺陷）+ 7-Gate 显示探针
#
# 流程（首次部署 → 完全关机再开机 → 再次运行同一入口自动收尾）：
#   · 首次部署：写 v3.2.1 EFI、音频 AUDIO.CFG=1 与 DEVID（或原生）策略；Gen3 新机制不再写 RMPcieLinkSpeed/登录任务，
#     Gen2 兼容特殊模式保留 GEN2.CFG + Gen2Win Rebind 重训。只询问一次“是否启用显示输出”，答案记入 state\unlock-state.json；部署阶段不写 DISPLAY.CFG、不关 GSP。
#   · 官方路线部署（40HX 仍是 1F0B；含 -AllowRouteSwitch 切到官方路线）：EFI/PCIe/DEVID 写入并校验后、关机之前，用 pnputil 自动卸载本机
#     NVIDIA 显示驱动包（不重启，完全关机后生效）；客户不需要下载 DDU，冷启动后直接装官方驱动。原生路线不自动卸。
#   · 自动收尾：Gen3 新机制只清理旧任务/0x5/GEN2.CFG（无新任务；自动升速依赖随包零售 RTX 2070 显示 profile）；
#     Gen2 兼容特殊模式写 GEN2.CFG=1 + Gen2 登录任务 + Gen2Win Rebind 重训任务；若首次选了显示，收尾写入随包零售 RTX 2070 Option ROM + 16 个显示 RM 键 + DISPLAY.CFG + 关 GSP
#     （原生 -display-enable / 官方 -display-enable-swap）；旧版 V19/V20（standard/dpplus/v20）保留用于回退与旧 state 兼容。显示输出以首次选择为准，收尾不再询问。
#   · 原生路线：检测 1F0B 魔改驱动就绪；官方路线：检测 1F06/1F07 官方驱动就绪（状态码 28 只提示装驱动）。
#   · 已收尾再运行：只读确认，不再改 EFI/驱动/显示；修 PCIe 用 维护工具\恢复GEN2或GEN3.cmd。
#     Gen3 新机制遇到蓝屏/掉卡可切 Gen2 兼容特殊模式：维护工具\切换PCIe模式为GEN2.cmd（在正常 Windows 里运行）。
#     重做/关闭显示用 维护工具\重新启用或补做显示输出.cmd / 维护工具\关闭显示输出.cmd。
#   · 旧 ReBAR 链支持已移除；老用户先 维护工具\一键卸载.cmd，完全关机后重装新包。
#   · 升级到新包并保留设置：用 维护工具\升级解锁脚本.cmd（同路线覆盖部署，不卸载 NVIDIA 显示驱动；冷启动后再次运行入口收尾）。
#   -Choice 3（无 Route 时）= 只修 PCIe（维护工具\恢复GEN2或GEN3.cmd 调用）；有 Route 时是内部 4 选项 3（Gen2 兼容+ReBAR，高级）。undo/uninstall 保留（维护用）。
#   高级维护（入口 .bat 不提供）：-CleanResidue 允许非交互自动禁用残留第三方项；
#   -AllowRouteSwitch 允许 ps1 强制跨路线（每次切换后仍必须完全关机）；
#   -SkipDriverRemoval 跳过官方路线部署末尾的 NVIDIA 显示驱动自动卸载（测试/手动清理用）。
# 说明：包内只带 40HXInstaller.exe；上游 40HXCheck/40HXUninstaller 已由本包入口替代。
# =============================================================================
[CmdletBinding()]
param(
  [ValidateSet('1','2','3','4','5','menu','check','undo','uninstall')][string]$Choice = 'menu',
  [ValidateSet('auto','native','official')][string]$Route = 'auto',
  [ValidateSet('ask','yes','no')][string]$Display = 'ask',
  [ValidateSet('auto','yes','no')][string]$Audio = 'auto',
  [string]$MainDir = '',
  [switch]$Force,
  [switch]$DryRun,
  [switch]$Yes,
  [switch]$CleanResidue,
  [switch]$AllowRouteSwitch,
  [switch]$SkipDriverRemoval,
  [switch]$PickRoute,
  [int]$MainTimeoutSec = 1800
)

$ErrorActionPreference = 'Continue'

$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
# 清除包内可执行/脚本的下载标记（Zone.Identifier），避免 Windows 在每次启动时反复弹“已保护你的电脑”
try { Get-ChildItem -LiteralPath $script:Here -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.exe','.ps1','.bat','.cmd','.dll') } | Unblock-File -ErrorAction SilentlyContinue } catch { }
$script:Gen3Dir = Join-Path $script:Here 'payload\gen3'
$script:InstallerSrc = Join-Path $script:Gen3Dir '40HXInstaller.exe'
$script:EfiSrc = Join-Path $script:Gen3Dir 'files\40HXUNLK.EFI'
$script:CustomEfi = $script:EfiSrc
$script:EfiArg = '"' + $script:EfiSrc + '"'
$script:StableDir = Join-Path $env:ProgramData 'CMP40HXGen3\app'
$script:StableInstaller = Join-Path $script:StableDir '40HXInstaller.exe'
$script:StableEfi = Join-Path $script:StableDir '40HXUNLK.EFI'
$script:TaskName = '40HX PCIe Gen3 Bring-up'
$script:MainDesc = '40HX Unlock'
$script:NoCodeDesc = 'Windows (No 40HX)'
$script:LegacyReBarDescs = @('40HX Unlock + ReBAR', '40HX REBAR TEST')
$script:LogDir = Join-Path $script:Here 'logs'
$script:RcFile = Join-Path $script:Here '一键解锁40HX-上次退出码.txt'
$script:BkDir = Join-Path $script:Here 'backup-EFI'
$script:BootChainMarker = Join-Path $script:BkDir 'boot-chain-patch.json'
$script:StateDir = Join-Path $script:Here 'state'
$script:StateFile = Join-Path $script:StateDir 'unlock-state.json'
$script:UninstalledMarker = Join-Path $script:StateDir 'uninstalled.marker'
$script:ResidueBackupDir = Join-Path $script:Here 'backup-residue'
$script:ActiveRoute = 'auto'
$script:UnlockState = $null
$script:SwitchedAtBootForSave = ''
$script:PrevRouteForSave = ''
$script:DisplayWanted = $false
$script:DisplayProfile = 'rtx2070'
$script:AudioWanted = $true
$script:PcieMode = 'gen3'
$script:LogPath = ''
$script:LogReady = $false
$script:Ran = New-Object System.Collections.ArrayList
$script:UninstallAborted = $false
$script:AutoRemoveDriver = $false
$script:DriverRemovalFailed = $false
$script:DriverRemovalPending = $false
$script:DriverRemovalNoop = $false
$script:ReBarForceUsed = $false
$script:ReBarForceReason = ''
$script:FwGuid = '{8be4df61-93ca-11d2-aa0d-00e098032b8c}'
$script:FwTypeLoaded = $false
$script:Expected = @{
  Installer   = '05fbad710982b0d22c809aa2b02384b1d64cc1362ec6e8bd4f96a68adeb84bdb'
  Efi         = '89165a832916118e43758329003d4b18975b46ed537c983f7bb74a278e88779b'
  CustomEfi   = '89165a832916118e43758329003d4b18975b46ed537c983f7bb74a278e88779b'
}
$script:Gen2InstallerUsed = ''

try {
  if (-not (Test-Path -LiteralPath $script:LogDir)) { New-Item -ItemType Directory -Force -Path $script:LogDir | Out-Null }
  $script:LogPath = Join-Path $script:LogDir ('Gen3-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
  [IO.File]::WriteAllText($script:LogPath, '', [Text.Encoding]::UTF8)
  $script:LogReady = $true
  try {
    Get-ChildItem -LiteralPath $script:LogDir -Filter 'Gen3-*.log' -File -ErrorAction SilentlyContinue |
      Sort-Object LastWriteTime -Descending | Select-Object -Skip 10 |
      Remove-Item -Force -ErrorAction SilentlyContinue
  } catch { }
} catch { $script:LogReady = $false }

function Ln { param([string]$T = '', [string]$Color = 'Gray') Write-Host $T -ForegroundColor $Color }
function Append-Log { param([string]$T) if ($script:LogReady) { try { Add-Content -LiteralPath $script:LogPath -Value $T -Encoding UTF8 -ErrorAction SilentlyContinue } catch { } } }
function Say {
  param([string]$T = '', [string]$Color = 'Gray')
  Write-Host $T -ForegroundColor $Color
  Append-Log $T
}
function Info { param([string]$T) Say ('  - ' + $T) }
function Ok   { param([string]$T) Say ('√ ' + $T) 'Green' }
function Wr   { param([string]$T) Say ('! ' + $T) 'Yellow' }
function Bad  { param([string]$T) Say ('× ' + $T) 'Red' }
function Write-ActionBand {
  param([string]$Text, [switch]$Danger)
  if ($Danger) { Write-Host ('  ' + $Text + '  ') -ForegroundColor White -BackgroundColor DarkRed }
  else { Write-Host ('  ' + $Text + '  ') -ForegroundColor Black -BackgroundColor Yellow }
}
function Write-StepLines {
  param([string[]]$Auto = @(), [string[]]$You = @())
  foreach ($t in $Auto) {
    Write-Host '  [自动]' -ForegroundColor Green -NoNewline
    Write-Host ('  ' + $t) -ForegroundColor Gray
  }
  foreach ($t in $You) {
    Write-Host '  [你做]' -ForegroundColor Yellow -NoNewline
    Write-Host ('  ' + $t) -ForegroundColor White
  }
}
function Add-Ran { param([string]$T) [void]$script:Ran.Add($T) }
function Ensure-Dir { param([string]$P) if (-not (Test-Path -LiteralPath $P)) { New-Item -ItemType Directory -Force -Path $P | Out-Null } }
function Get-Stamp { return (Get-Date -Format 'yyyyMMdd-HHmmss') }

function Set-Rc {
  param([int]$Code, [string]$Note = '')
  try {
    ('exit=' + $Code + $(if ($Note) { '  state=' + $Note } else { '' }) + '  time=' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) |
      Out-File -Encoding ascii -FilePath $script:RcFile -ErrorAction Stop
  } catch { Write-Host ('[注意] 退出码文件写不进去: ' + $_.Exception.Message) -ForegroundColor Yellow }
}

function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Get-FileSha256 {
  param([string]$Path)
  if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' }
  try { return ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()) } catch { return '' }
}

function Test-Hash {
  param([string]$Path, [string]$Expected)
  if (-not $Expected) { return $false }
  return ((Get-FileSha256 $Path) -eq $Expected.ToLowerInvariant())
}

function Get-BestInstaller {
  if (Test-Hash $script:InstallerSrc $script:Expected.Installer) { return $script:InstallerSrc }
  if (Test-Hash $script:StableInstaller $script:Expected.Installer) { return $script:StableInstaller }
  return ''
}

# ---------------------------------------------------------------------------
# v3 工具调用：GUI 子系统没有控制台输出，官方把最近一次结果写到
# %TEMP%\40HX_installer.log。每次调用前后把这份日志收进本次 run 日志。
# ---------------------------------------------------------------------------
function Invoke-Vendor {
  param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [Parameter(Mandatory = $true)][string[]]$Arguments,
    [int]$TimeoutSec = 600,
    [string]$Tag = 'v3'
  )
  $res = @{ Code = -1; Log = ''; TimedOut = $false; StartFailed = $false }
  if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) {
    Bad ('找不到 v3 工具: ' + $Exe)
    return $res
  }
  $vlog = Join-Path $env:TEMP '40HX_installer.log'
  try { Remove-Item -LiteralPath $vlog -Force -ErrorAction SilentlyContinue } catch { }
  Info ('调用 [' + $Tag + ']: ' + (Split-Path -Leaf $Exe) + ' ' + ($Arguments -join ' '))
  if ($DryRun -and $Tag -ne 'status') {
    Info '[DryRun] 只打印，不执行'
    $res.Code = 0
    return $res
  }
  try {
    $p = Start-Process -FilePath $Exe -ArgumentList (@('-elevated') + $Arguments) -PassThru -WindowStyle Hidden `
      -WorkingDirectory (Split-Path -Parent $Exe) -ErrorAction Stop
  } catch {
    $res.StartFailed = $true
    Bad ('启动失败 [' + $Tag + ']: ' + $_.Exception.Message)
    return $res
  }
  $exited = $false
  try { $exited = $p.WaitForExit($TimeoutSec * 1000) } catch { }
  if (-not $exited) {
    try { $p.Kill() } catch { }
    try { & taskkill /T /F /PID $p.Id 2>&1 | Out-Null } catch { }
    Bad ('v3 工具超时（' + $TimeoutSec + ' 秒）→ 已终止 [' + $Tag + ']')
    $res.TimedOut = $true
    $res.Code = 124
    return $res
  }
  try { $res.Code = [int]$p.ExitCode } catch { $res.Code = -1 }
  Start-Sleep -Milliseconds 250
  if (Test-Path -LiteralPath $vlog) {
    try { $res.Log = (Get-Content -LiteralPath $vlog -Raw -Encoding UTF8 -ErrorAction Stop) } catch { $res.Log = '' }
    if ($res.Log) {
      Append-Log ('---- ' + $Tag + ' vendor log ----')
      Append-Log ($res.Log.TrimEnd())
      Append-Log ('---- end ' + $Tag + ' ----')
    }
  }
  return $res
}

function Get-VendorStatus {
  $st = @{
    Available = $false; Raw = ''; GpuDetected = $null; SecureBoot = $null
    Reg = ''; TaskRegistered = $null; PcieTarget = -1; PcieCur = -1; PcieMax = -1; LinkWidth = -1
    Bar1 = -1; Dp4a = -1.0; Wmma = -1.0; Unlocked = $null; Error = ''
  }
  $exe = Get-BestInstaller
  if (-not $exe) { $st.Error = 'v3 安装器缺失或哈希不符'; return $st }
  $r = Invoke-Vendor -Exe $exe -Arguments @('-status', '-lang', 'en') -TimeoutSec 180 -Tag 'status'
  if ($r.Code -ne 0) { $st.Error = 'v3 status 退出码 ' + $r.Code; if ($r.Log) { $st.Raw = $r.Log }; return $st }
  if (-not $r.Log) { $st.Error = 'v3 status 没有写出日志 (exit=' + $r.Code + ')'; return $st }
  $t = $r.Log
  $st.Raw = $t
  $st.Available = $true

  $m = [regex]::Match($t, '(?im)^\s*GPU 40HX detected:\s*(true|false)\s*$')
  if ($m.Success) { $st.GpuDetected = ($m.Groups[1].Value -eq 'true') }
  $m = [regex]::Match($t, '(?im)^\s*Secure Boot:\s*(true|false)\s*$')
  if ($m.Success) { $st.SecureBoot = ($m.Groups[1].Value -eq 'true') }
  $m = [regex]::Match($t, '(?im)^\s*RMPcieLinkSpeed:\s*(.+?)\s*$')
  if ($m.Success) { $st.Reg = $m.Groups[1].Value.Trim() }
  $m = [regex]::Match($t, '(?im)^\s*(?:Gen3 task|PCIe task) \(40HX PCIe Gen3 Bring-up\):\s*registered=(true|false)')
  if ($m.Success) { $st.TaskRegistered = ($m.Groups[1].Value -eq 'true') }
  $m = [regex]::Match($t, '(?im)^\s*PCIe logon target \(0 = unavailable\):\s*(\d+)')
  if ($m.Success) { $st.PcieTarget = [int]$m.Groups[1].Value }
  $m = [regex]::Match($t, '(?im)^\s*GPU\s+\S+:\s+PCIe Gen(\d+) x(\d+) \(max Gen(\d+)\)')
  if ($m.Success) {
    $st.PcieCur = [int]$m.Groups[1].Value
    $st.LinkWidth = [int]$m.Groups[2].Value
    $st.PcieMax = [int]$m.Groups[3].Value
  }
  $m = [regex]::Match($t, '(?im)^\s*GPU\s+\S+:.*?BAR1\s+(\d+)\s+MiB')
  if ($m.Success) { $st.Bar1 = [int]$m.Groups[1].Value }
  $m = [regex]::Match($t, '(?im)^\s*GPU\s+\S+:.*?dp4a=([0-9.]+)\s+TOPS')
  if ($m.Success) { $st.Dp4a = [double]$m.Groups[1].Value }
  $m = [regex]::Match($t, '(?im)^\s*GPU\s+\S+:.*?WMMA_FP16=([0-9.]+)\s+TFLOPS')
  if ($m.Success) { $st.Wmma = [double]$m.Groups[1].Value }
  $m = [regex]::Match($t, '(?im)^\s*GPU\s+\S+:.*?unlocked=(true|false)')
  if ($m.Success) { $st.Unlocked = ($m.Groups[1].Value -eq 'true') }
  return $st
}

# ---------------------------------------------------------------------------
# 只读系统读数
# ---------------------------------------------------------------------------
function Get-SmiState {
  $s = @{ Present = $false; Name = ''; Driver = ''; PcieCur = -1; PcieMax = -1; WidthCur = -1; WidthMax = -1; Bar1 = -1 }
  $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
  if (-not (Test-Path -LiteralPath $smi)) { return $s }
  $s.Present = $true
  try {
    $line = (& $smi --query-gpu=name,driver_version,pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max --format=csv,noheader 2>$null | Select-Object -First 1)
    if ($line) {
      $a = @($line -split ',' | ForEach-Object { $_.Trim() })
      if ($a.Count -ge 6) {
        $s.Name = $a[0]; $s.Driver = $a[1]
        if ($a[2] -match '^\d+$') { $s.PcieCur = [int]$a[2] }
        if ($a[3] -match '^\d+$') { $s.PcieMax = [int]$a[3] }
        if ($a[4] -match '^\d+$') { $s.WidthCur = [int]$a[4] }
        if ($a[5] -match '^\d+$') { $s.WidthMax = [int]$a[5] }
      }
    }
  } catch { }
  try {
    $q = (& $smi -q 2>$null | Out-String)
    $m = [regex]::Match($q, '(?s)BAR1 Memory Usage.*?Total\s*:\s*(\d+)\s*MiB')
    if ($m.Success) { $s.Bar1 = [int]$m.Groups[1].Value }
  } catch { }
  return $s
}

function Get-40HXDevices {
  # 定位真正的 40HX：有原生 1F0B 时只认原生；否则先认 ASUS SUBSYS_88041043，
  # 最后才按 CC_0302（3D 控制器）回退。避免同机真 RTX 2070/2060 SUPER 被当成换 ID 后的 40HX。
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

function Get-40HXClassKeys {
  $out = @()
  $classBase = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class'
  $driverKeys = @{}
  foreach ($d in @(Get-40HXDevices)) {
    try {
      $instNoPci = $d.InstanceId -replace '^PCI\\', ''
      $enum = 'HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\' + $instNoPci
      $rel = [string](Get-ItemProperty -LiteralPath $enum -Name 'Driver' -ErrorAction Stop).Driver
      if ($rel) { $driverKeys[$rel.ToLowerInvariant()] = $rel }
    } catch { }
  }
  foreach ($rel in $driverKeys.Values) {
    try {
      $regPath = $classBase + '\' + $rel
      if (-not (Test-Path -LiteralPath $regPath)) { continue }
      $p = Get-ItemProperty -LiteralPath $regPath -ErrorAction Stop
      $out += [pscustomobject]@{
        Name = (($rel -split '\\')[-1]); Path = $regPath
        Desc = [string]$p.DriverDesc
        RMPcieLinkSpeed = $p.RMPcieLinkSpeed
      }
    } catch { }
  }
  return $out
}

function Get-NvidiaDisplayPackages {
  # 返回 @{ Ok; Source; Packages; Error }。优先用 pnputil 的结构化 CSV（列名固定、不受系统语言影响），
  # 枚举失败时退回 WMI 当前绑定的显示驱动包。
  $res = @{ Ok = $false; Source = ''; Packages = @(); Error = '' }
  $rows = @()
  $csvOk = $false
  try {
    $lines = @(& pnputil.exe /enum-drivers /class Display /format csv 2>$null)
    $code = $LASTEXITCODE
    if ($code -eq 0 -and @($lines).Count -gt 0) {
      $rows = @($lines | Where-Object { $_ -and ([string]$_).Trim() } | ConvertFrom-Csv)
      if (@($rows).Count -gt 0 -and (@($rows)[0].PSObject.Properties.Name -contains 'DriverName')) { $csvOk = $true }
      else { $res.Error = 'pnputil CSV 没有 DriverName 列（可能不支持 /format csv）' }
    } else {
      $res.Error = 'pnputil /enum-drivers exit=' + $code
    }
  } catch { $res.Error = $_.Exception.Message }

  if ($csvOk) {
    $res.Ok = $true
    $res.Source = 'pnputil'
    $res.Error = ''
    $nvRows = @($rows | Where-Object {
      ([string]$_.ClassName -eq 'Display') -and ([string]$_.ProviderName -match '(?i)NVIDIA')
    })
    $res.Packages = @($nvRows | Where-Object { ([string]$_.DriverName -match '^oem\d+\.inf$') } | ForEach-Object {
      [pscustomobject]@{
        DriverName = [string]$_.DriverName
        OriginalName = [string]$_.OriginalName
        ProviderName = [string]$_.ProviderName
        DriverVersion = [string]$_.DriverVersion
      }
    } | Sort-Object DriverName -Unique)
    if ($nvRows.Count -gt 0 -and @($res.Packages).Count -eq 0) {
      $res.Ok = $false
      $res.Error = '发现 NVIDIA 显示驱动包但名称不是 oemNN.inf，拒绝自动卸载（可用 DDU 兜底）'
    }
    return $res
  }

  try {
    $bound = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop | Where-Object {
      ([string]$_.DeviceClass -eq 'DISPLAY') -and ([string]$_.DriverProviderName -match '(?i)NVIDIA')
    })
    $res.Ok = $true
    $res.Source = 'wmi'
    $res.Error = ''
    $res.Packages = @($bound | Where-Object { ([string]$_.InfName -match '^oem\d+\.inf$') } | ForEach-Object {
      [pscustomobject]@{
        DriverName = [string]$_.InfName
        OriginalName = ''
        ProviderName = [string]$_.DriverProviderName
        DriverVersion = [string]$_.DriverVersion
      }
    } | Sort-Object DriverName -Unique)
    if ($bound.Count -gt 0 -and @($res.Packages).Count -eq 0) {
      $res.Ok = $false
      $res.Error = 'WMI 列出了 NVIDIA 显示驱动但 InfName 不是 oemNN.inf，拒绝自动卸载（可用 DDU 兜底）'
    }
    return $res
  } catch {
    $res.Ok = $false
    if ($res.Error) { $res.Error = $res.Error + '；WMI 回退也失败: ' + $_.Exception.Message }
    else { $res.Error = 'WMI 枚举失败: ' + $_.Exception.Message }
    return $res
  }
}

function Remove-NvidiaDisplayPackage {
  param([string]$Inf)
  if ($Inf -notmatch '^oem\d+\.inf$') { return @{ Code = -2; Output = ('拒绝非法驱动包名: ' + $Inf) } }
  $out = ''
  $code = -1
  try {
    $out = (& pnputil.exe /delete-driver $Inf /uninstall /force 2>&1 | Out-String)
    $code = [int]$LASTEXITCODE
  } catch {
    $out = $_.Exception.Message
    $code = -1
  }
  return @{ Code = $code; Output = $out }
}

function Invoke-NvidiaDriverRemoval {
  param([switch]$WhatIfOnly)
  $script:DriverRemovalPending = $false
  $script:DriverRemovalNoop = $false
  $g = Get-NvidiaDisplayPackages
  if (-not $g.Ok) {
    Bad ('无法枚举 NVIDIA 显示驱动包（' + [string]$g.Error + '）→ 未自动卸载；可用 DDU 兜底')
    return $false
  }
  if ($g.Source -eq 'wmi') {
    Wr 'pnputil 结构化枚举不可用，已退回 WMI（只识别当前绑定的 NVIDIA 显示驱动包，旧版本残留可能清不到）。'
  }
  $pkgs = @($g.Packages)
  if ($pkgs.Count -eq 0) {
    $script:DriverRemovalNoop = $true
    Ok '没有发现 NVIDIA 显示驱动包（无需自动卸载）'
    return $true
  }
  foreach ($p in $pkgs) {
    Info ('发现 NVIDIA 显示驱动包: ' + $p.DriverName + ' / ' + $(if ($p.OriginalName) { $p.OriginalName } else { '未知原名' }) + ' / ' + $p.DriverVersion)
  }
  if ($WhatIfOnly) {
    Info '[DryRun] 将用 pnputil 卸载以上 NVIDIA 显示驱动包（不重启）'
    return $true
  }
  if ($g.Source -eq 'wmi') { $script:DriverRemovalPending = $true }
  $ok = $true
  foreach ($p in $pkgs) {
    $r = Remove-NvidiaDisplayPackage $p.DriverName
    $code = [int]$r.Code
    Append-Log ('---- 自动卸载 NVIDIA 显示驱动: ' + $p.DriverName + ' (exit=' + $code + ') ----')
    if ($r.Output) { Append-Log (([string]$r.Output).TrimEnd()) }
    if ($code -eq 0 -or $code -eq 3010) {
      Ok ('已卸载 NVIDIA 显示驱动包 ' + $p.DriverName)
    } else {
      Bad ('卸载 NVIDIA 显示驱动包失败 ' + $p.DriverName + '（exit=' + $code + '）')
      $ok = $false
    }
  }
  if ($ok) {
    $left = Get-NvidiaDisplayPackages
    if (-not $left.Ok) {
      $script:DriverRemovalPending = $true
      Wr ('卸载后无法重新枚举 NVIDIA 显示驱动包（' + [string]$left.Error + '）；按“已提交卸载、下次开机生效”继续；若下次开机驱动仍在，请用 DDU 兜底。')
    } elseif (@($left.Packages).Count -gt 0) {
      $script:DriverRemovalPending = $true
      Wr ('卸载后仍列出 NVIDIA 显示驱动包（可能需下次开机完成）: ' + ((@($left.Packages) | ForEach-Object { $_.DriverName }) -join ', '))
      Wr '将按“已提交卸载、完全关机后生效”继续；若下次开机仍能看到 40HX 的 NVIDIA 驱动，请用 DDU 兜底后再装官方驱动。'
    } elseif ($g.Source -eq 'wmi' -or $left.Source -eq 'wmi') {
      $script:DriverRemovalPending = $true
      Ok 'WMI 枚举到的 NVIDIA 显示驱动包已卸载（完全关机后生效；旧版本残留可能需 DDU 再确认）'
    } else {
      Ok 'NVIDIA 显示驱动包已全部卸载（完全关机后生效）'
    }
  } else {
    Bad 'NVIDIA 显示驱动自动卸载未全部成功；可用 DDU 兜底清理后再继续。'
  }
  return $ok
}

function Test-AutoDriverRemoval {
  param($H, [string]$Route, [switch]$Skip)
  if ($Skip) { return $false }
  if ($Route -ne 'official') { return $false }
  if (-not $H) { return $false }
  if ([bool]$H.IsSwapped) { return $false }
  if ([string]$H.DevId -ne '1F0B') { return $false }
  return $true
}

function Get-LegacyDisplayWarnings {
  $out = @()
  try {
    foreach ($k in @(Get-40HXClassKeys)) {
      try {
        $p = Get-ItemProperty -LiteralPath $k.Path -ErrorAction Stop
        if ($null -ne $p.CMP40HXDisplayBackupV1) { continue }
        $blockers = @()
        foreach ($n in @('vbios','RmDisableGsp','RmDisableDisplay','EdidLock')) {
          if ($null -ne $p.$n) { $blockers += $n }
        }
        if ($blockers.Count -gt 0) {
          $out += [pscustomobject]@{ Name = $k.Name; Path = $k.Path; Blockers = ($blockers -join ', ') }
        }
      } catch { }
    }
  } catch { }
  return $out
}

function Get-DisplayManagedSlots {
  # 不能用 Get-ChildItem 枚举类键：受保护的 Properties 子键会抛“不允许所请求的注册表访问权”，
  # -ErrorAction Stop 让整个枚举失败、备份永远检测不到。改用 .NET 逐个打开 4 位槽位，跳过不可读的子键。
  $out = @()
  $rel = 'SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
  $base = $null
  try {
    $base = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($rel)
    if ($null -eq $base) { return $out }
    foreach ($name in @($base.GetSubKeyNames())) {
      if ($name -notmatch '^\d{4}$') { continue }
      $slot = $null
      try {
        $slot = $base.OpenSubKey($name)
        if ($null -ne $slot -and $null -ne $slot.GetValue('CMP40HXDisplayBackupV1')) { $out += $name }
      } catch { }
      finally { if ($null -ne $slot) { $slot.Close() } }
    }
  } catch { }
  finally { if ($null -ne $base) { $base.Close() } }
  return $out
}

function Get-RegState {
  $r = @{ RMPcie = '' }
  try {
    $keys = @(Get-40HXClassKeys)
    foreach ($k in $keys) {
      if ($null -ne $k.RMPcieLinkSpeed) {
        $r.RMPcie = '0x' + ('{0:X}' -f [int]$k.RMPcieLinkSpeed)
        break
      }
    }
  } catch { }
  return $r
}

function Get-PcieTargetMode {
  param($H)
  $st = $script:UnlockState
  if (-not $st) { try { $st = Read-UnlockState } catch { $st = $null } }
  if ($st -and [string]$st.pcieMode -in @('gen2','gen3')) { return [string]$st.pcieMode }
  $t = -1
  if ($H.Status -and $H.Status.PcieTarget -gt 0) { $t = [int]$H.Status.PcieTarget }
  if ($H.TaskAction -match '(?i)-gen2-only') {
    if ($t -lt 0) { $t = 2 } elseif ($t -ne 2) { return 'unknown' }
  } elseif ($H.TaskAction -match '(?i)-gen3\b') {
    if ($t -lt 0) { $t = 3 } elseif ($t -ne 3) { return 'unknown' }
  }
  if ($t -eq 2) { return 'gen2' }
  if ($t -eq 3) { return 'gen3' }
  return 'unknown'
}

function Test-PciePolicy {
  param($H, [string]$Mode)
  if ($Mode -eq 'gen3') {
    if ($H.RMPcie -match '(?i)0x5') { return $false }
    if ($H.Gen2On -eq $true) { return $false }
    if ($H.TaskRegistered -eq $true) { return $false }
    return $true
  }
  if ($Mode -ne 'gen2') { return $false }
  if ($H.RMPcie -match '(?i)0x5') { return $false }
  if ($H.Gen2On -ne $true) { return $false }
  if (-not $H.TaskRegistered) { return $false }
  if ($H.TaskState -eq 'Disabled') { return $false }
  if ($H.TaskAction -and $H.TaskAction -notmatch '(?i)-gen2-only') { return $false }
  return $true
}

function Get-PnpState {
  $s = @{ Found = $false; Code = ''; InstanceId = ''; FriendlyName = ''; Count = 0; Ambiguous = $false }
  try {
    $devs = @(Get-40HXDevices)
    $s.Count = $devs.Count
    $s.Ambiguous = ($devs.Count -gt 1)
    $dev = $devs | Select-Object -First 1
    if ($dev) {
      $s.Found = $true; $s.InstanceId = $dev.InstanceId; $s.FriendlyName = [string]$dev.FriendlyName
      $pc = (Get-PnpDeviceProperty -InstanceId $dev.InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue).Data
      $s.Code = if ($null -eq $pc) { '0' } else { [string]$pc }
    }
  } catch { }
  return $s
}

function Get-Above4G {
  $r = @{ State = 'unknown'; Summary = ''; Source = 'none' }
  try {
    $devp = $null
    $pnp = @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop | Where-Object { $_.DeviceID -match 'DEV_(1F0B|1F06|1F07)' })
    $devp = @($pnp | Where-Object { $_.DeviceID -match 'DEV_1F0B' }) | Select-Object -First 1
    if (-not $devp) { $devp = @($pnp | Where-Object { $_.DeviceID -match 'SUBSYS_88041043' }) | Select-Object -First 1 }
    if (-not $devp) { $devp = @($pnp | Where-Object { (($_.HardwareID -join ',') -match '(?i)CC_0302') }) | Select-Object -First 1 }
    $ranges = @()
    if ($devp) {
      $ranges = @(Get-CimAssociatedInstance -InputObject $devp -ResultClassName CIM_MemoryMappedIO -ErrorAction SilentlyContinue | ForEach-Object { [pscustomobject]@{ S = [uint64]$_.StartingAddress; E = [uint64]$_.EndingAddress } } | Sort-Object S -Unique)
    }
    if ($ranges.Count -gt 0) {
      $r.Source = 'device'
    } else {
      try {
        $up = @(Get-CimInstance -ClassName CIM_MemoryMappedIO -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ S = [uint64]$_.StartingAddress; E = [uint64]$_.EndingAddress } } | Where-Object { $_.S -ge 0x100000000 } | Sort-Object S -Unique)
        if ($up.Count -gt 0) { $ranges = $up; $r.Source = 'system' }
      } catch { }
    }
    if ($ranges.Count -gt 0) {
      $show = @($ranges | Select-Object -First 4)
      $summary = (($show | ForEach-Object { '0x' + $_.S.ToString('X') + '(+' + [int](($_.E - $_.S + 1) / 1MB) + 'MB)' }) -join ' ')
      if ($ranges.Count -gt $show.Count) { $summary = $summary + ' ...共' + $ranges.Count + '段' }
      $r.Summary = $summary
      if (@($ranges | Where-Object { $_.S -ge 0x100000000 }).Count -gt 0) { $r.State = 'yes' } else { $r.State = 'no' }
    }
  } catch { }
  return $r
}

# ---------------------------------------------------------------------------
# 固件启动项（只用来清理老 Gen2 ReBAR 启动项 + 保证 40HX Unlock 排第一）
# ---------------------------------------------------------------------------
function Initialize-FwAccess {
  if (-not (Test-Admin)) { return $false }
  if ($script:FwTypeLoaded) {
    try { return ([FwVarGen3]::EnablePrivilege() -eq 'ok') } catch { return $false }
  }
  $signature = @'
using System;
using System.Runtime.InteropServices;
public class FwVarGen3 {
  [StructLayout(LayoutKind.Sequential)] public struct LUID { public uint LowPart; public int HighPart; }
  [StructLayout(LayoutKind.Sequential)] public struct TP { public uint Count; public LUID Luid; public uint Attributes; }
  [DllImport("advapi32.dll", SetLastError=true)] public static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr tok);
  [DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern bool LookupPrivilegeValue(string host, string name, out LUID luid);
  [DllImport("advapi32.dll", SetLastError=true)] public static extern bool AdjustTokenPrivileges(IntPtr tok, bool dis, ref TP nw, uint len, IntPtr prev, IntPtr ret);
  [DllImport("kernel32.dll")] public static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern uint GetFirmwareEnvironmentVariableW(string name, string guid, byte[] buf, uint size);
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern bool SetFirmwareEnvironmentVariableW(string name, string guid, byte[] buf, uint size);
  public static string EnablePrivilege() {
    IntPtr tok;
    if (!OpenProcessToken(GetCurrentProcess(), 0x28, out tok)) { return "OpenProcessToken failed " + Marshal.GetLastWin32Error(); }
    LUID luid;
    if (!LookupPrivilegeValue(null, "SeSystemEnvironmentPrivilege", out luid)) { return "LookupPrivilegeValue failed " + Marshal.GetLastWin32Error(); }
    TP tp = new TP(); tp.Count = 1; tp.Luid = luid; tp.Attributes = 0x2;
    if (!AdjustTokenPrivileges(tok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero)) { return "AdjustTokenPrivileges failed " + Marshal.GetLastWin32Error(); }
    if (Marshal.GetLastWin32Error() == 1300) { return "AdjustTokenPrivileges not granted (1300)"; }
    return "ok";
  }
}
'@
  try { Add-Type -TypeDefinition $signature -ErrorAction Stop | Out-Null } catch { return $false }
  $script:FwTypeLoaded = $true
  try { return ([FwVarGen3]::EnablePrivilege() -eq 'ok') } catch { return $false }
}

function Re-EnableFwPriv {
  if (-not $script:FwTypeLoaded) { return }
  try { $null = [FwVarGen3]::EnablePrivilege() } catch { }
}

function Read-FwVar {
  param([string]$Name)
  $buf = New-Object byte[] 8192
  $len = [FwVarGen3]::GetFirmwareEnvironmentVariableW($Name, $script:FwGuid, $buf, [uint32]$buf.Length)
  if ($len -le 0) { return $null }
  if ($len -gt $buf.Length) {
    $buf = New-Object byte[] ([int]$len)
    $len = [FwVarGen3]::GetFirmwareEnvironmentVariableW($Name, $script:FwGuid, $buf, [uint32]$buf.Length)
    if ($len -le 0 -or $len -gt $buf.Length) { return $null }
  }
  $out = New-Object byte[] ([int]$len)
  [Array]::Copy($buf, $out, $len)
  return $out
}
function Write-FwVar {
  param([string]$Name, [byte[]]$Data)
  return [FwVarGen3]::SetFirmwareEnvironmentVariableW($Name, $script:FwGuid, $Data, [uint32]$Data.Length)
}
function Remove-FwVar {
  param([string]$Name)
  return [FwVarGen3]::SetFirmwareEnvironmentVariableW($Name, $script:FwGuid, (New-Object byte[] 0), [uint32]0)
}

function ConvertFrom-BootEntry {
  param([byte[]]$Bytes)
  if (-not $Bytes -or $Bytes.Length -lt 8) { return $null }
  $attrs = [BitConverter]::ToUInt32($Bytes, 0)
  $pathLen = [int][BitConverter]::ToUInt16($Bytes, 4)
  $idx = 6
  $chars = New-Object System.Collections.ArrayList
  while (($idx + 1) -lt $Bytes.Length -and -not ($Bytes[$idx] -eq 0 -and $Bytes[$idx + 1] -eq 0)) {
    [void]$chars.Add([char][BitConverter]::ToUInt16($Bytes, $idx)); $idx += 2
  }
  $idx += 2
  if (($idx + $pathLen) -gt $Bytes.Length) { return $null }
  $pathList = New-Object byte[] $pathLen
  [Array]::Copy($Bytes, $idx, $pathList, 0, $pathLen)
  $optLen = $Bytes.Length - ($idx + $pathLen)
  $optional = New-Object byte[] 0
  if ($optLen -gt 0) {
    $optional = New-Object byte[] $optLen
    [Array]::Copy($Bytes, $idx + $pathLen, $optional, 0, $optLen)
  }
  $node = $null
  if ($pathList.Length -ge 4 -and $pathList[0] -eq 0x04 -and $pathList[1] -eq 0x01) {
    $nodeLen = [int]$pathList[2] + 256 * [int]$pathList[3]
    if ($nodeLen -ge 4 -and $nodeLen -le $pathList.Length) {
      $node = New-Object byte[] $nodeLen
      [Array]::Copy($pathList, 0, $node, 0, $nodeLen)
    }
  }
  return [pscustomobject]@{ Attributes = $attrs; PathLength = $pathLen; Description = (-join $chars.ToArray()); PathList = $pathList; DeviceNode = $node; OptionalData = $optional; Raw = $Bytes }
}

function Get-AllBootEntries {
  $list = @()
  for ($i = 0; $i -le 255; $i++) {
    $name = 'Boot{0:X4}' -f $i
    $raw = Read-FwVar $name
    if ($raw -and $raw.Length -gt 6) {
      $parsed = ConvertFrom-BootEntry $raw
      if ($parsed) { $list += [pscustomobject]@{ Name = $name; Index = $i; Entry = $parsed } }
    }
  }
  return $list
}

function Get-EntryPath {
  param($Entry)
  if (-not $Entry -or -not $Entry.PathList) { return '' }
  $pl = $Entry.PathList; $i = 0
  if ($Entry.DeviceNode) { $i = $Entry.DeviceNode.Length }
  $parts = New-Object System.Collections.ArrayList
  while (($i + 3) -lt $pl.Length) {
    $tp = $pl[$i]; $st = $pl[$i + 1]; $ln = [int][BitConverter]::ToUInt16($pl, $i + 2)
    if ($ln -lt 4 -or ($i + $ln) -gt $pl.Length) { break }
    if ($tp -eq 4 -and $st -eq 4) {
      $sb = New-Object System.Text.StringBuilder
      for ($k = $i + 4; ($k + 1) -lt ($i + $ln); $k += 2) { [void]$sb.Append([char][BitConverter]::ToUInt16($pl, $k)) }
      $s = $sb.ToString().TrimEnd([char]0)
      if ($s) { [void]$parts.Add($s) }
    }
    $i += $ln
  }
  if ($parts.Count -eq 0) { return '' }
  return (($parts | ForEach-Object { $_.Trim('\') }) -join '\')
}

function New-HardDriveNode {
  param($EspPartition)
  if (-not $EspPartition) { return $null }
  $sectorSize = [uint64]512
  try {
    $disk = Get-Disk -Number $EspPartition.DiskNumber -ErrorAction Stop
    if ($disk -and $disk.LogicalSectorSize -gt 0) { $sectorSize = [uint64]$disk.LogicalSectorSize }
  } catch { }
  $startLba = [uint64]($EspPartition.Offset / $sectorSize)
  $sizeLba = [uint64]($EspPartition.Size / $sectorSize)
  $node = New-Object System.Collections.Generic.List[byte]
  $node.Add(0x04); $node.Add(0x01)
  $node.Add(0x2A); $node.Add(0x00)
  $node.AddRange([BitConverter]::GetBytes([uint32]$EspPartition.PartitionNumber))
  $node.AddRange([BitConverter]::GetBytes([uint64]$startLba))
  $node.AddRange([BitConverter]::GetBytes([uint64]$sizeLba))
  $node.AddRange(([Guid]$EspPartition.Guid).ToByteArray())
  $node.Add(0x02); $node.Add(0x02)
  return $node.ToArray()
}

function New-BootEntryBytes {
  param([byte[]]$DeviceNode, [string]$Description, [string]$EfiPath, [uint32]$Attributes = 1, [byte[]]$OptionalData = $null)
  if (-not $DeviceNode) { return $null }
  $pathUtf16 = [Text.Encoding]::Unicode.GetBytes($EfiPath)
  $fpLen = 4 + $pathUtf16.Length + 2
  $pathList = New-Object System.Collections.Generic.List[byte]
  $pathList.AddRange($DeviceNode)
  $pathList.Add(0x04); $pathList.Add(0x04)
  $pathList.Add([byte]($fpLen -band 0xFF)); $pathList.Add([byte](($fpLen -shr 8) -band 0xFF))
  $pathList.AddRange($pathUtf16); $pathList.Add(0); $pathList.Add(0)
  $pathList.Add(0x7F); $pathList.Add(0xFF); $pathList.Add(0x04); $pathList.Add(0x00)
  $descBytes = [Text.Encoding]::Unicode.GetBytes($Description)
  $out = New-Object System.Collections.Generic.List[byte]
  $out.AddRange([BitConverter]::GetBytes([uint32]($Attributes -bor 1)))
  $out.AddRange([BitConverter]::GetBytes([uint16]$pathList.Count))
  $out.AddRange($descBytes); $out.Add(0); $out.Add(0)
  $out.AddRange($pathList.ToArray())
  if ($OptionalData -and $OptionalData.Length -gt 0) { $out.AddRange($OptionalData) }
  return $out.ToArray()
}

function Get-FreeBootSlot {
  param($Entries)
  $used = @($Entries | ForEach-Object { $_.Index })
  foreach ($range in @((4..255), (0..3))) {
    foreach ($i in $range) {
      if ($used -contains $i) { continue }
      $raw = Read-FwVar ('Boot{0:X4}' -f $i)
      if (-not $raw) { return $i }
    }
  }
  return -1
}

function Get-EspBootDeviceNode {
  $part = $null
  try { $part = Get-HealthEspPartition } catch { }
  if (-not $part -and $script:HealthEspPart) { $part = $script:HealthEspPart }
  if ($part) {
    try {
      $node = New-HardDriveNode -EspPartition $part
      if ($node -and $node.Length -eq 42) { return ([byte[]]$node) }
    } catch { }
  }
  $entries = @(Get-AllBootEntries)
  $cands = @($entries | Where-Object { $_.Entry.DeviceNode -and ((Get-EntryPath $_.Entry) -match '(?i)BOOTMGFW\.EFI$') })
  if ($cands.Count -eq 0) { $cands = @($entries | Where-Object { $_.Entry.DeviceNode }) }
  if ($cands.Count -eq 0) { return $null }
  Info '无法从当前 ESP 分区构造设备路径，改用现有启动项的设备节点'
  return ([byte[]]$cands[0].Entry.DeviceNode)
}

function Get-WindowsBootManagerFirmwareEntry {
  param($Entries, $Order)
  $cands = @($Entries | Where-Object {
    if (-not $_.Entry.DeviceNode) { return $false }
    if ($_.Entry.Description -eq $script:NoCodeDesc) { return $false }
    return ((Get-EntryPath $_.Entry) -match '(?i)BOOTMGFW\.EFI$')
  })
  if ($cands.Count -eq 0) { return $null }
  foreach ($idx in @($Order)) {
    $hit = @($cands | Where-Object { [int]$_.Index -eq [int]$idx } | Select-Object -First 1)
    if ($hit.Count -gt 0) { return $hit[0] }
  }
  return $cands[0]
}

function Backup-BootChainState {
  param([string]$Tag = 'bootchain')
  try {
    $dir = Join-Path $script:BkDir ('BootChain-' + (Get-Stamp) + '-' + $Tag)
    Ensure-Dir $dir
    $bo = Read-FwVar 'BootOrder'
    if (-not $bo -or $bo.Length -lt 2) { throw '读不到 BootOrder' }
    [IO.File]::WriteAllBytes((Join-Path $dir 'BootOrder.before.bin'), $bo)
    $bn = Read-FwVar 'BootNext'
    if ($bn) { [IO.File]::WriteAllBytes((Join-Path $dir 'BootNext.before.bin'), $bn) }
    $n = 0
    foreach ($e in @(Get-AllBootEntries)) {
      $raw = Read-FwVar $e.Name
      if ($raw) { [IO.File]::WriteAllBytes((Join-Path $dir ($e.Name + '.before.bin')), $raw); $n++ }
    }
    try { & bcdedit.exe /export (Join-Path $dir 'bcd.bcd') 2>&1 | Out-Null } catch { }
    Info ('启动链原状态已备份: ' + $dir + '（' + $n + ' 个 Boot####）')
    return $dir
  } catch {
    Wr ('备份启动链失败: ' + $_.Exception.Message)
    return $null
  }
}

function Set-BcdBootmgrPath {
  param([string]$Path)
  try {
    & bcdedit.exe /set '{bootmgr}' path $Path 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Wr ('bcdedit 设置 {bootmgr} path=' + $Path + ' 失败（exit=' + $LASTEXITCODE + '）'); return $false }
    return $true
  } catch { Wr ('bcdedit 设置 {bootmgr} path=' + $Path + ' 异常: ' + $_.Exception.Message); return $false }
}

function Read-BootChainPatchMarker {
  if (-not (Test-Path -LiteralPath $script:BootChainMarker -PathType Leaf)) {
    return [pscustomobject]@{ Version = 1; Patched = @() }
  }
  try {
    $raw = Get-Content -LiteralPath $script:BootChainMarker -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) { return [pscustomobject]@{ Version = 1; Patched = @() } }
    $m = $raw | ConvertFrom-Json -ErrorAction Stop
    $list = @()
    if ($m -and $m.Patched) { $list = @($m.Patched) }
    return [pscustomobject]@{ Version = 1; Patched = $list }
  } catch {
    Wr ('读取启动链修补记录失败: ' + $_.Exception.Message)
    return $null
  }
}

function Save-BootChainPatchMarker {
  param($Marker)
  try {
    Ensure-Dir (Split-Path -Parent $script:BootChainMarker)
    $obj = [pscustomobject]@{ Version = 1; Patched = @($Marker.Patched) }
    $json = $obj | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($script:BootChainMarker, $json, (New-Object System.Text.UTF8Encoding($false)))
    return $true
  } catch {
    Wr ('写入启动链修补记录失败: ' + $_.Exception.Message)
    return $false
  }
}

function Get-BootChainRecordedPath {
  param($Marker, [string]$Name)
  if ($Marker -and $Marker.Patched) {
    foreach ($r in @($Marker.Patched)) {
      if ([string]$r.Name -eq $Name -and $r.OriginalPath) { return [string]$r.OriginalPath }
    }
  }
  return '\EFI\MICROSOFT\BOOT\BOOTMGFW.EFI'
}

function Repair-BootChain {
  param([string]$Tag = 'deploy')
  $f = Get-FirmwareState
  if (-not $f.Available) { Bad ('无法读取固件启动项: ' + $f.Error); return $false }
  $entries = @($f.Entries)
  $order = @($f.Order)
  if ($order.Count -eq 0) { Bad '读不到 BootOrder，无法建立启动链'; return $false }
  $win = Get-WindowsBootManagerFirmwareEntry -Entries $entries -Order $order
  if (-not $win) { Bad '找不到 Windows Boot Manager 固件启动项，无法建立启动链'; return $false }
  if ($DryRun) {
    Info '[DryRun] 将创建/复用 40HX 直启项、保持 Windows Boot Manager 原路径并调整 BootOrder'
    return $true
  }
  $espNode = Get-EspBootDeviceNode
  if (-not $espNode) { Bad '无法得到 ESP 设备路径节点；未改写启动项'; return $false }
  $bk = Backup-BootChainState $Tag
  if (-not $bk) { Bad '启动链备份失败 → 拒绝改写启动项'; return $false }

  $winPath = Get-EntryPath $win.Entry
  $direct = @($entries | Where-Object { $_.Entry.Description -eq $script:MainDesc -and ((Get-EntryPath $_.Entry) -match '(?i)^EFI\\40HX\\40HXUNLK\.EFI$') } | Select-Object -First 1)
  if ($direct.Count -eq 0) {
    $slot = Get-FreeBootSlot $entries
    if ($slot -lt 0) { Bad '没有空闲 Boot#### 槽位，无法创建 40HX 启动项'; return $false }
    $name = 'Boot{0:X4}' -f $slot
    $bytes = [byte[]](New-BootEntryBytes -DeviceNode $espNode -Description $script:MainDesc -EfiPath '\EFI\40HX\40HXUNLK.EFI' -Attributes ([uint32]$win.Entry.Attributes))
    if (-not $bytes) { Bad '构造 40HX 启动项失败'; return $false }
    Re-EnableFwPriv
    if (-not (Write-FwVar $name $bytes)) { Bad ('写入固件启动项 ' + $name + ' 失败'); return $false }
    $rb = Read-FwVar $name
    if (-not $rb -or ([Convert]::ToBase64String($rb) -ne [Convert]::ToBase64String($bytes))) { Bad ('固件启动项 ' + $name + ' 回读不一致'); return $false }
    Info ('已创建固件启动项 ' + $name + '（40HX 直启）')
    $entries = @(Get-AllBootEntries)
    $direct = @($entries | Where-Object { $_.Entry.Description -eq $script:MainDesc -and ((Get-EntryPath $_.Entry) -match '(?i)^EFI\\40HX\\40HXUNLK\.EFI$') } | Select-Object -First 1)
    if ($direct.Count -eq 0) { Bad '创建后仍找不到 40HX 固件启动项'; return $false }
  }
  $directIndex = [int]$direct[0].Index

  $fallbackPath = if ($winPath) { if ($winPath.StartsWith('\')) { $winPath } else { '\' + $winPath } } else { '\EFI\MICROSOFT\BOOT\BOOTMGFW.EFI' }
  Info ($win.Name + '（' + $win.Entry.Description + '）保持 Windows 原路径，用作不跑码回退')

  # 默认自动跑码由固件设备启动项（\EFI\Boot\bootx64.efi=40HX）或 40HX 直启项负责；
  # Windows Boot Manager 与 BCD {bootmgr} 保留原路径，文件级回退才会真正不跑码。
  if (-not (Set-BcdBootmgrPath $fallbackPath)) { Bad ('bcdedit 恢复 {bootmgr} path 到 Windows 失败（' + $fallbackPath + '）'); return $false }

  $newOrder = @([int]$directIndex, [int]$win.Index)
  foreach ($idx in $order) {
    if ($newOrder -notcontains [int]$idx) { $newOrder += [int]$idx }
  }
  $newOrder = @($newOrder | Select-Object -Unique)
  if (-not (Write-BootOrderIndices -Indices $newOrder -BackupDir $null)) { Bad '写入 BootOrder 失败'; return $false }
  $rbOrder = @(Get-BootOrderIndices)
  if ((Format-BootOrderIndices $rbOrder) -ne (Format-BootOrderIndices $newOrder)) { Bad ('BootOrder 回读不符: ' + (Format-BootOrderIndices $rbOrder)); return $false }

  Ok ('启动链已修复: BootOrder=' + (Format-BootOrderIndices $rbOrder) + '；' + ('Boot{0:X4}' -f $directIndex) + '（40HX 直启），' + $win.Name + '（Windows Boot Manager 原路径回退）')
  return $true
}

function Remove-SelfBootChain {
  param([string]$Tag = 'uninstall')
  $f = Get-FirmwareState
  if (-not $f.Available) { Wr ('无法读取固件启动项，跳过自写启动链清理: ' + $f.Error); return $false }
  $entries = @($f.Entries)
  $order = @($f.Order)
  $direct = @($entries | Where-Object { $_.Entry.Description -eq $script:MainDesc -and ((Get-EntryPath $_.Entry) -match '(?i)^EFI\\40HX\\40HXUNLK\.EFI$') })
  $patchedWin = @($entries | Where-Object {
    if ($script:LegacyReBarDescs -contains $_.Entry.Description) { return $false }
    if ($_.Entry.Description -eq $script:MainDesc) { return $false }
    return (((Get-EntryPath $_.Entry) -match '(?i)^EFI\\40HX\\40HXUNLK\.EFI$'))
  })
  $noCode = @($entries | Where-Object { $_.Entry.Description -eq $script:NoCodeDesc })
  if ($direct.Count -eq 0 -and $patchedWin.Count -eq 0 -and $noCode.Count -eq 0) {
    if ($DryRun) { Info '[DryRun] 自写启动链已清空；将恢复 BCD {bootmgr} path 到 Windows'; return $true }
    if (-not (Set-BcdBootmgrPath '\EFI\Microsoft\Boot\bootmgfw.efi')) { Bad '恢复 BCD {bootmgr} path 到 Windows 失败'; return $false }
    Info '自写启动链已清空（无需删除固件项）'
    return $true
  }
  if ($DryRun) { Info ('[DryRun] 将恢复 ' + $patchedWin.Count + ' 个被改指 40HX 的 Windows 项、删除 ' + (@($direct).Count + @($noCode).Count) + ' 个自写固件项并调整 BootOrder'); return $true }
  $bk = Backup-BootChainState $Tag
  if (-not $bk) { Bad '启动链备份失败 → 拒绝清理'; return $false }
  $marker = Read-BootChainPatchMarker

  foreach ($w in $patchedWin) {
    $origPath = Get-BootChainRecordedPath $marker $w.Name
    $node = $w.Entry.DeviceNode
    if (-not $node) { $node = Get-EspBootDeviceNode }
    $wbytes = [byte[]](New-BootEntryBytes -DeviceNode $node -Description $w.Entry.Description -EfiPath $origPath -Attributes ([uint32]$w.Entry.Attributes) -OptionalData ([byte[]]$w.Entry.OptionalData))
    if (-not $wbytes) { Bad ('构造恢复启动项失败: ' + $w.Name); return $false }
    Re-EnableFwPriv
    if (-not (Write-FwVar $w.Name $wbytes)) { Bad ('恢复 ' + $w.Name + ' 路径失败'); return $false }
    $rb = Read-FwVar $w.Name
    if (-not $rb -or ([Convert]::ToBase64String($rb) -ne [Convert]::ToBase64String($wbytes))) { Bad ('恢复 ' + $w.Name + ' 路径后回读不一致'); return $false }
    Info ('已恢复 ' + $w.Name + '（' + $w.Entry.Description + '）固件路径到 ' + $origPath)
  }

  $removeEntries = @()
  $removeEntries += @($direct)
  $removeEntries += @($noCode)
  $delOk = $true
  if ($removeEntries.Count -gt 0) {
    if ($order.Count -eq 0) { Bad '读不到 BootOrder，拒绝删除启动项'; return $false }
    $removeIdx = @($removeEntries | ForEach-Object { [int]$_.Index })
    $newOrder = @($order | Where-Object { $removeIdx -notcontains [int]$_ })
    if ($newOrder.Count -eq 0) { Bad '清理后 BootOrder 为空，拒绝删除启动项'; return $false }
    if (-not (Write-BootOrderIndices -Indices $newOrder -BackupDir $null)) { Bad '清理后写入 BootOrder 失败（尚未删除 Boot####）'; return $false }
    $rbOrder = @(Get-BootOrderIndices)
    if ((Format-BootOrderIndices $rbOrder) -ne (Format-BootOrderIndices $newOrder)) { Bad ('清理后 BootOrder 回读不符: ' + (Format-BootOrderIndices $rbOrder)); return $false }
    foreach ($r in $removeEntries) {
      if (-not (Remove-FwVar $r.Name)) { Bad ('删除固件启动项 ' + $r.Name + ' 失败'); $delOk = $false }
      else { Info ('已删除自写固件启动项 ' + $r.Name + '（' + $r.Entry.Description + '）') }
    }
  }
  if (-not (Set-BcdBootmgrPath '\EFI\Microsoft\Boot\bootmgfw.efi')) { Bad '清理后恢复 BCD {bootmgr} path 到 Windows 失败'; return $false }
  if (-not $delOk) { Bad 'BootOrder 已安全更新，但部分 Boot#### 未删除；请重试卸载'; return $false }
  Ok '自写启动链已清理（40HX 直启项/旧不跑码备用项已删、旧版改指的 Windows 启动项已恢复原路径）'
  return $true
}

function Get-BootOrderIndices {
  $raw = Read-FwVar 'BootOrder'
  $list = @()
  if (-not $raw) { return $list }
  for ($i = 0; ($i + 1) -lt $raw.Length; $i += 2) { $list += [int][BitConverter]::ToUInt16($raw, $i) }
  return $list
}
function Format-BootOrderIndices { param([int[]]$Indices) return (($Indices | ForEach-Object { '{0:X4}' -f $_ }) -join ',') }

function Write-BootOrderIndices {
  param([int[]]$Indices, [string]$BackupDir)
  Re-EnableFwPriv
  $cur = Read-FwVar 'BootOrder'
  if (-not $cur -or $cur.Length -lt 2) { Wr '读不到当前 BootOrder → 拒绝改写'; return $false }
  if (@($Indices).Count -eq 0) { Wr '新 BootOrder 为空 → 拒绝写入'; return $false }
  if ($BackupDir) {
    try {
      Ensure-Dir $BackupDir
      $bp = Join-Path $BackupDir ('BootOrder.before-Gen3-' + (Get-Stamp) + '.bin')
      [IO.File]::WriteAllBytes($bp, $cur)
      Info ('BootOrder 原顺序已备份: ' + $bp)
    } catch { Wr ('BootOrder 备份失败（' + $_.Exception.Message + '）→ 拒绝改写'); return $false }
  }
  $bytes = New-Object System.Collections.Generic.List[byte]
  foreach ($idx in $Indices) { $bytes.AddRange([BitConverter]::GetBytes([uint16]$idx)) }
  return (Write-FwVar 'BootOrder' $bytes.ToArray())
}

function Get-FirmwareState {
  $f = @{ Available = $false; Entries = @(); Order = @(); OldReBar = @(); Main = $null; MainViaBootmgrPath = $false; FirstIndex = -1; FirstDesc = ''; FirstPath = ''; Error = '' }
  if (-not (Test-Admin)) { $f.Error = '需要管理员权限'; return $f }
  if (-not (Initialize-FwAccess)) { $f.Error = '无法获得固件变量访问权限（安全软件/UEFI 保护？）'; return $f }
  Re-EnableFwPriv
  $f.Order = @(Get-BootOrderIndices)
  $f.Entries = @(Get-AllBootEntries)
  $f.Available = $true
  $f.OldReBar = @($f.Entries | Where-Object { $script:LegacyReBarDescs -contains $_.Entry.Description })
  $mains = @($f.Entries | Where-Object { $_.Entry.Description -eq $script:MainDesc })
  if ($mains.Count -gt 0) {
    $pick = $mains | Where-Object { (Get-EntryPath $_.Entry) -match '40HXUNLK\.EFI' } | Select-Object -First 1
    if (-not $pick) { $pick = $mains | Select-Object -First 1 }
    $f.Main = $pick
  }
  if (@($f.Order).Count -gt 0) {
    $f.FirstIndex = [int]$f.Order[0]
    $first = @($f.Entries | Where-Object { $_.Index -eq $f.FirstIndex }) | Select-Object -First 1
    if ($first) {
      $f.FirstDesc = [string]$first.Entry.Description
      $f.FirstPath = Get-EntryPath $first.Entry
      # 某些 BIOS 不认自定义启动项，实际通过 Windows Boot Manager 的固件启动项路径指向 40HX EFI。
      # 实测该 workaround 会把固件 Boot#### 路径改成 40HXUNLK.EFI；若第一项已经是该路径（且不是同名独立项），
      # 就把它视为当前主启动链，即使还存在另一个未生效的 40HX Unlock 项。
      if (($first.Entry.Description -ne $script:MainDesc) -and ($f.FirstPath -match '(?i)40HXUNLK\.EFI')) {
        $f.Main = $first
        $f.MainViaBootmgrPath = $true
      }
    }
  }
  return $f
}

function Remove-LegacyReBarEntries {
  $f = Get-FirmwareState
  if (-not $f.Available) { Wr ('清理旧 ReBAR 启动项跳过: ' + $f.Error); return $false }
  $old = @($f.OldReBar)
  if ($old.Count -eq 0) { Info '没有旧 Gen2 ReBAR 启动项需要清理'; return $true }
  Info ('发现旧 Gen2 ReBAR 启动项: ' + (($old | ForEach-Object { $_.Name + ' ' + $_.Entry.Description }) -join '; '))
  $oldIdx = @($old | ForEach-Object { [int]$_.Index })
  $newOrder = @($f.Order | Where-Object { $oldIdx -notcontains [int]$_ })
  if (-not $DryRun) {
    try {
      Ensure-Dir $script:BkDir
      $stamp = Get-Stamp
      $bo = Read-FwVar 'BootOrder'
      if (-not $bo) { throw '读不到 BootOrder' }
      [IO.File]::WriteAllBytes((Join-Path $script:BkDir ('BootOrder.before-legacy-rebar-' + $stamp + '.bin')), $bo)
      foreach ($e in $old) {
        $b = Read-FwVar ([string]$e.Name)
        if (-not $b) { throw ('读不到 ' + [string]$e.Name) }
        [IO.File]::WriteAllBytes((Join-Path $script:BkDir ('Fw-' + [string]$e.Name + '-before-legacy-rebar-' + $stamp + '.bin')), $b)
      }
    } catch { Wr ('备份旧 ReBAR 启动项失败: ' + $_.Exception.Message); return $false }
  }
  if ($newOrder.Count -ne @($f.Order).Count) {
    if ($DryRun) { Info ('[DryRun] BootOrder: ' + (Format-BootOrderIndices $f.Order) + ' -> ' + (Format-BootOrderIndices $newOrder)) }
    elseif (-not (Write-BootOrderIndices -Indices $newOrder -BackupDir $script:BkDir)) {
      Bad 'BootOrder 更新失败 → 不删旧 ReBAR 启动项（避免留下失效引用）'
      return $false
    } else { Ok ('BootOrder 已移除旧 ReBAR 槽位: ' + (Format-BootOrderIndices $newOrder)) }
  }
  $allOk = $true
  foreach ($e in $old) {
    if ($DryRun) { Info ('[DryRun] 将删除启动项 ' + $e.Name + ' (' + $e.Entry.Description + ')') }
    elseif (Remove-FwVar $e.Name) { Ok ('已删除旧 Gen2 ReBAR 启动项 ' + $e.Name + ' (' + $e.Entry.Description + ')') }
    else { Wr ('删除旧启动项 ' + $e.Name + ' 失败（可能被安全软件拦）'); $allOk = $false }
  }
  return $allOk
}

function Ensure-MainEntryFirst {
  $f = Get-FirmwareState
  if (-not $f.Available) { Wr ('无法核对 40HX Unlock 启动项: ' + $f.Error); return $false }
  if (-not $f.Main) {
    Bad '没有找到 40HX Unlock 固件启动项（v3 安装器应该创建它）'
    return $false
  }
  $path = Get-EntryPath $f.Main.Entry
  if ($path -notmatch '40HXUNLK\.EFI') { Wr ('40HX Unlock 启动项路径不是 40HXUNLK.EFI: ' + $path) }
  if ($f.MainViaBootmgrPath) {
    Ok ('启动链正常: BootOrder 第一项 ' + $f.Main.Name + '（' + $f.Main.Entry.Description + '）→ ' + $path + '（Windows Boot Manager 路径方式；另保留 40HX 直启兜底）')
    return $true
  }
  if (@($f.Order).Count -eq 0) { Wr '读不到 BootOrder（无法把 40HX Unlock 设为第一）'; return $false }
  if ([int]$f.Order[0] -eq [int]$f.Main.Index) {
    Ok ('BootOrder 第一位已经是 ' + $f.Main.Name + ' 40HX Unlock → ' + $path)
    return $true
  }
  $newOrder = @([int]$f.Main.Index) + @($f.Order | Where-Object { [int]$_ -ne [int]$f.Main.Index })
  if ($DryRun) { Info ('[DryRun] BootOrder: ' + (Format-BootOrderIndices $f.Order) + ' -> ' + (Format-BootOrderIndices $newOrder)); return $true }
  if (Write-BootOrderIndices -Indices $newOrder -BackupDir $script:BkDir) {
    $rb = Get-BootOrderIndices
    if ((Format-BootOrderIndices $rb) -eq (Format-BootOrderIndices $newOrder)) {
      Ok ('BootOrder 现在 = ' + (Format-BootOrderIndices $rb) + '（40HX Unlock 已排第一）')
      return $true
    }
    Bad ('BootOrder 回读不符: ' + (Format-BootOrderIndices $rb))
    return $false
  }
  Bad 'BootOrder 写入失败'
  return $false
}

# ---------------------------------------------------------------------------
# 安装前准备：稳定的工具副本、快速启动
# ---------------------------------------------------------------------------
function Install-StableTools {
  if ($DryRun) { Info ('[DryRun] 将把 v3 工具复制到 ' + $script:StableDir); return $true }
  try {
    Ensure-Dir $script:StableDir
    # 2026-12-22 修复：只改目录 ACL，子文件通过继承获得权限。
    # 绝不能带 /T —— icacls 会把文件自己的 ACL 处理成无法访问（实测）。
    try {
      $ic = & icacls.exe $script:StableDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /C /Q 2>&1 | Out-String
      if ($LASTEXITCODE -eq 0) { Ok ('已收紧目录权限（仅目录，子文件继承）: ' + $script:StableDir) }
      else { Wr ('收紧 ' + $script:StableDir + ' 权限失败（不影响使用）: ' + $ic.Trim()) }
    } catch { Wr ('收紧目录权限失败（不影响使用）: ' + $_.Exception.Message) }
    $pairs = @(
      @($script:InstallerSrc, $script:StableInstaller, $script:Expected.Installer, '40HXInstaller.exe'),
      @($script:EfiSrc, $script:StableEfi, $script:Expected.Efi, '40HXUNLK.EFI'),
      @($script:EfiSrc, (Join-Path $script:StableDir ('files\' + '40HXUNLK.EFI')), $script:Expected.Efi, 'files\40HXUNLK.EFI')
    )
    foreach ($p in $pairs) {
      $src = $p[0]; $dst = $p[1]; $want = $p[2]; $name = $p[3]
      if (-not (Test-Path -LiteralPath $src)) { Bad ('缺少 v3 载荷: ' + $src); return $false }
      $sh = Get-FileSha256 $src
      if ($sh -ne $want) { Bad ($name + ' 哈希不符: ' + $sh + ' != ' + $want); return $false }
      if ((Test-Path -LiteralPath $dst) -and ((Get-FileSha256 $dst) -eq $want)) {
        Info ($name + ' 已在 ' + $script:StableDir + '（哈希一致，跳过复制）')
        continue
      }
      $parent = Split-Path -Parent $dst
      if (-not (Test-Path -LiteralPath $parent)) { Ensure-Dir $parent }
      Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop
      if ((Get-FileSha256 $dst) -ne $want) { Bad ('复制后回读哈希不符: ' + $dst); return $false }
      Ok ('已复制 ' + $name + ' → ' + $dst)
    }
    return $true
  } catch {
    Bad ('复制 v3 工具失败: ' + $_.Exception.Message)
    return $false
  }
}

function Ensure-FastStartupOff {
  if ($DryRun) { Info '[DryRun] 将关闭快速启动 (HiberbootEnabled=0)'; return $true }
  try {
    $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
    $v = (Get-ItemProperty -Path $k -Name 'HiberbootEnabled' -ErrorAction SilentlyContinue).HiberbootEnabled
    if ($v -eq 1) {
      New-ItemProperty -Path $k -Name 'HiberbootEnabled' -PropertyType DWord -Value 0 -Force -ErrorAction Stop | Out-Null
      $after = (Get-ItemProperty -Path $k -Name 'HiberbootEnabled' -ErrorAction SilentlyContinue).HiberbootEnabled
      if ($after -eq 0) { Ok '快速启动已关闭（HiberbootEnabled 1 -> 0）' }
      else { Wr ('关闭快速启动失败，回读=' + [string]$after) }
    } else { Info '快速启动本来就是关的（HiberbootEnabled=0）' }
  } catch { Wr ('处理快速启动失败: ' + $_.Exception.Message) }
  return $true
}

function Remove-LegacyTasks {
  if ($DryRun) { Info '[DryRun] 将清理旧的 Gen2/ReBAR 计划任务'; return $true }
  $removed = 0
  $allOk = $true
  $bk = Join-Path $script:ResidueBackupDir ('legacy-tasks-' + (Get-Stamp))
  try {
    $tasks = @(Get-ScheduledTask -ErrorAction Stop)
    foreach ($t in $tasks) {
      if ([string]$t.TaskName -eq $script:TaskName) { continue }
      $acts = ((@($t.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ')
      $hit = ([string]$t.TaskName -match '^CMP40HX Gen2|^40HX PCIe Gen2|^REBAR Verify|^REBAR Soak') -or
             ($acts -match 'RunPostBind|retrain-inpout|CMP40HXGen2')
      if ($hit) {
        $backupOk = $true
        try {
          Ensure-Dir $bk
          $safe = ([string]$t.TaskPath + [string]$t.TaskName) -replace '[\\/:*?"<>|]', '_'
          $xml = Export-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction Stop
          [IO.File]::WriteAllText((Join-Path $bk ($safe + '.xml')), $xml, [Text.Encoding]::UTF8)
        } catch { Wr ('备份旧计划任务失败，保持原样不删除: ' + $t.TaskName + ' — ' + $_.Exception.Message); $backupOk = $false; $allOk = $false }
        if ($backupOk) {
          try {
            Unregister-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Confirm:$false -ErrorAction Stop
            Ok ('已删除旧计划任务: ' + $t.TaskName)
            $removed++
          } catch { Wr ('删旧计划任务失败: ' + $t.TaskName + ' — ' + $_.Exception.Message); $allOk = $false }
        }
      }
    }
  } catch { Wr ('枚举计划任务失败: ' + $_.Exception.Message); $allOk = $false }
  if ($removed -eq 0 -and $allOk) { Info '没有发现需要清理的旧 Gen2/ReBAR 任务' }
  return $allOk
}

function Get-SystemDiskInfo {
  $info = @{ Style = 'Unknown'; Number = -1; Name = '' }
  $sys = $env:SystemDrive
  if ($sys) { $sys = $sys.TrimEnd(':') }
  try {
    $part = Get-Partition -DriveLetter $sys -ErrorAction Stop | Select-Object -First 1
    if ($part) {
      $disk = Get-Disk -Number $part.DiskNumber -ErrorAction Stop
      if ($disk) {
        if ($disk.PartitionStyle) { $info.Style = [string]$disk.PartitionStyle }
        $info.Number = [int]$disk.Number
        $info.Name = [string]$disk.FriendlyName
        return $info
      }
    }
  } catch { }
  try {
    $p = Get-CimInstance -Namespace 'root\Microsoft\Windows\Storage' -ClassName MSFT_Partition -ErrorAction Stop | Where-Object { [string]$_.DriveLetter -eq $sys } | Select-Object -First 1
    if ($p) {
      $d = Get-CimInstance -Namespace 'root\Microsoft\Windows\Storage' -ClassName MSFT_Disk -ErrorAction Stop | Where-Object { [int]$_.Number -eq [int]$p.DiskNumber } | Select-Object -First 1
      if ($d) {
        $st = [string]$d.PartitionStyle
        if ($st -eq '1') { $st = 'MBR' } elseif ($st -eq '2') { $st = 'GPT' } elseif ($st -eq '0') { $st = 'Unknown' }
        if ($st) { $info.Style = $st }
        $info.Number = [int]$d.Number
        $info.Name = [string]$d.FriendlyName
        return $info
      }
    }
  } catch { }
  try {
    $d = Get-Disk -ErrorAction Stop | Where-Object { $_.IsBoot } | Select-Object -First 1
    if ($d) {
      if ($d.PartitionStyle) { $info.Style = [string]$d.PartitionStyle }
      $info.Number = [int]$d.Number
      $info.Name = [string]$d.FriendlyName
    }
  } catch { }
  return $info
}

# ---------------------------------------------------------------------------
# ESP 只读核对（体检用）：两条引导 EFI 必须都等于包内 v3.2.1
# ---------------------------------------------------------------------------
$script:HealthEspRoot = $null
$script:HealthEspPart = $null
$script:HealthEspPreMounted = $false
$script:HealthEspLeak = $false
function Get-HealthEspPartition {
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
function Get-HealthEspGuid {
  param([string]$Letter)
  $o = (mountvol $Letter /L 2>&1 | Out-String)
  $m = [regex]::Match($o, '(?i)Volume\{([0-9a-f-]{36})\}')
  if ($m.Success) { return $m.Groups[1].Value.ToLower() }
  return ''
}
function Remove-HealthEspLetter {
  param([string]$Letter)
  if (-not $Letter) { return $true }
  $null = (mountvol ($Letter) /D 2>&1)
  $code = $LASTEXITCODE
  $still = Test-Path (($Letter.TrimEnd('\')) + '\')
  return ((-not $still) -and ($code -eq 0))
}
function Mount-HealthEspRead {
  if ($script:HealthEspRoot -and (Test-Path ($script:HealthEspRoot + '\EFI'))) { return $script:HealthEspRoot }
  $script:HealthEspRoot = $null; $script:HealthEspPreMounted = $false
  if (-not $script:HealthEspPart) { $script:HealthEspPart = Get-HealthEspPartition }
  if (-not $script:HealthEspPart) { return $null }
  $wantGuid = ([string]$script:HealthEspPart.Guid).Trim('{', '}').ToLower()
  if (-not $wantGuid) { return $null }
  $letters = @('Y','X','W','V','U','T','S','R','Q','P','O','N','M','L','K')
  foreach ($dl in $letters) {
    if ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft'))) {
      $gotGuid = Get-HealthEspGuid ($dl + ':')
      if ($gotGuid -eq $wantGuid) { $script:HealthEspRoot = $dl + ':'; $script:HealthEspPreMounted = $true; return $script:HealthEspRoot }
    }
  }
  foreach ($dl in $letters) {
    if (Test-Path ($dl + ':\')) { continue }
    $null = (mountvol ($dl + ':') /S 2>&1)
    if (-not ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft')))) {
      if (Test-Path ($dl + ':\')) {
        if (-not (Remove-HealthEspLetter ($dl + ':'))) { $script:HealthEspLeak = $true }
      }
      continue
    }
    $gotGuid = Get-HealthEspGuid ($dl + ':')
    if ($gotGuid -ne $wantGuid) {
      if (-not (Remove-HealthEspLetter ($dl + ':'))) { $script:HealthEspLeak = $true }
      continue
    }
    $script:HealthEspRoot = $dl + ':'; $script:HealthEspPreMounted = $false
    return $script:HealthEspRoot
  }
  return $null
}
function Dismount-HealthEspRead {
  if (-not $script:HealthEspRoot) { return $true }
  $ok = $true
  if (-not $script:HealthEspPreMounted) {
    if (-not (Remove-HealthEspLetter $script:HealthEspRoot)) { $ok = $false; $script:HealthEspLeak = $true }
  }
  $script:HealthEspRoot = $null; $script:HealthEspPreMounted = $false
  return $ok
}
function Get-HealthEspFileHash {
  param([string]$EspRoot, [string]$Rel)
  try {
    $p = Join-Path $EspRoot $Rel.TrimStart('\')
    if (Test-Path -LiteralPath $p) { return ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower()) }
  } catch { }
  return ''
}

# ---------------------------------------------------------------------------
# 体检
# ---------------------------------------------------------------------------
function Get-Health {
  $H = [ordered]@{}
  $H.Admin = Test-Admin
  $H.FwType = if ($env:firmware_type) { [string]$env:firmware_type } else { 'unknown' }
  $H.BootTime = ''
  try { $H.BootTime = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime.ToString('o') } catch { }
  $H.SystemDisk = Get-SystemDiskInfo
  $H.DiskStyle = [string]$H.SystemDisk.Style
  $H.DiskLabel = if ($H.SystemDisk.Number -ge 0) { '（磁盘 ' + $H.SystemDisk.Number + $(if ($H.SystemDisk.Name) { '：' + $H.SystemDisk.Name } else { '' }) + '）' } else { '' }
  $H.Blockers = New-Object System.Collections.ArrayList
  $H.Warnings = New-Object System.Collections.ArrayList
  if (-not $H.BootTime) { [void]$H.Warnings.Add('读不到系统启动标识（LastBootUpTime）→ 部署/收尾/卸载后的冷启动门禁无法判断，请按流程完全关机再开机') }
  $H.InstallerOk = (Test-Hash $script:InstallerSrc $script:Expected.Installer)
  $H.MbrToolOk = (Test-Path -LiteralPath (Join-Path $script:Here '维护工具\MBR转GPT.cmd') -PathType Leaf)
  $H.Status = Get-VendorStatus
  $H.Smi = Get-SmiState
  $H.Pnp = Get-PnpState
  $H.Above4G = Get-Above4G
  $H.Reg = Get-RegState
  $H.Fw = Get-FirmwareState
  $H.BitLocker = 'unknown'
  try {
    $bl = Get-BitLockerVolume -MountPoint ($env:SystemDrive + '\') -ErrorAction Stop
    if ($bl -and $bl.ProtectionStatus) { $H.BitLocker = [string]$bl.ProtectionStatus }
  } catch { }

  $H.GpuDetected = $false
  if ($H.Status.GpuDetected -eq $true -or $H.Pnp.Found) { $H.GpuDetected = $true }
  $H.GpuName = if ($H.Pnp.Found -and $H.Pnp.FriendlyName) { $H.Pnp.FriendlyName } elseif ($H.Smi.Name) { $H.Smi.Name } elseif ($H.Pnp.Found) { 'CMP 40HX' } else { '' }
  $H.DriverMissing = ($H.GpuDetected -and -not ($H.Smi.Present -and $H.Smi.Name) -and -not (($H.Status.PcieMax -ge 1) -or ($H.Status.Unlocked -eq $true)))
  $H.RMPcie = if ($H.Status.Reg) { [string]$H.Status.Reg } elseif ($H.Reg.RMPcie) { $H.Reg.RMPcie } else { 'absent' }
  $H.TaskRegistered = if ($null -ne $H.Status.TaskRegistered) { [bool]$H.Status.TaskRegistered } else { $false }
  if ($null -eq $H.Status.TaskRegistered) {
    try { $H.TaskRegistered = [bool](Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue) } catch { }
  }
  $H.TaskAction = ''
  $H.TaskState = ''
  try {
    $taskObj0 = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($taskObj0) {
      $H.TaskState = [string]$taskObj0.State
      $H.TaskAction = ((@($taskObj0.Actions) | ForEach-Object { ([string]$_.Execute + ' ' + [string]$_.Arguments) }) -join ' ')
    }
  } catch { }
  $H.Bar1 = if ($H.Status.Bar1 -ge 0) { [int]$H.Status.Bar1 } elseif ($H.Smi.Bar1 -ge 0) { [int]$H.Smi.Bar1 } else { -1 }
  $H.PcieCur = if ($H.Status.PcieCur -ge 0) { [int]$H.Status.PcieCur } elseif ($H.Smi.PcieCur -ge 0) { [int]$H.Smi.PcieCur } else { -1 }
  $H.PcieMax = if ($H.Status.PcieMax -ge 0) { [int]$H.Status.PcieMax } elseif ($H.Smi.PcieMax -ge 0) { [int]$H.Smi.PcieMax } else { -1 }
  $H.LinkWidth = if ($H.Status.LinkWidth -ge 0) { [int]$H.Status.LinkWidth } elseif ($H.Smi.WidthCur -ge 0) { [int]$H.Smi.WidthCur } else { -1 }
  $H.WidthMax = if ($H.Smi.WidthMax -ge 0) { [int]$H.Smi.WidthMax } else { -1 }
  $H.Unlocked = $H.Status.Unlocked
  $H.Dp4a = $H.Status.Dp4a
  $H.Wmma = $H.Status.Wmma
  $H.SecureBoot = $null
  if ($null -ne $H.Status.SecureBoot) { $H.SecureBoot = [bool]$H.Status.SecureBoot }
  else {
    try {
      $sb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction Stop).UEFISecureBootEnabled
      if ($null -ne $sb) { $H.SecureBoot = ([int]$sb -eq 1) }
    } catch { }
  }
  $H.DevOk = [bool]$H.Pnp.Found
  $H.DevCode = [string]$H.Pnp.Code
  $H.DevId = ''
  if ($H.Pnp.Found -and $H.Pnp.InstanceId -match 'DEV_([0-9A-Fa-f]{4})') { $H.DevId = $Matches[1].ToUpperInvariant() }
  $H.IsSwapped = ($H.DevId -in @('1F06','1F07'))
  if ($H.Pnp.Ambiguous) { [void]$H.Warnings.Add('检测到 ' + $H.Pnp.Count + ' 个 40HX 候选设备：为避免改错卡，本次不会自动部署/收尾；请只保留一张 40HX') }
  $H.CustomEfiOk = (Test-Hash $script:CustomEfi $script:Expected.CustomEfi)
  $H.EspChecked = $false; $H.EspA = ''; $H.EspB = ''; $H.EspM = ''; $H.DisplayCfg = ''; $H.DisplayOn = $false
  $H.DevidCfg = ''; $H.DevidOn = $false; $H.RebarCfg = ''; $H.RebarOn = $false
  $H.Gen2Cfg = ''; $H.Gen2On = $false; $H.AudioCfg = ''; $H.AudioOn = $false
  $H.DisplayManaged = $false; $H.DisplayManagedSlots = @()
  $H.LegacyDisplay = @()
  $H.OldChainFiles = @()
  $H.EspUnknownFiles = @()
  $H.EspBad = New-Object System.Collections.ArrayList
  $H.EspError = ''
  try { $H.LegacyDisplay = @(Get-LegacyDisplayWarnings) } catch { $H.LegacyDisplay = @() }
  try { $H.DisplayManagedSlots = @(Get-DisplayManagedSlots); $H.DisplayManaged = ($H.DisplayManagedSlots.Count -gt 0) } catch { }

  if (-not $H.Admin) { [void]$H.Warnings.Add('非管理员：读不到固件启动项/BootOrder 与 ESP EFI 校验，也不能执行安装') }
  if ($H.FwType -notmatch '(?i)UEFI') { [void]$H.Blockers.Add('固件不是 UEFI 模式（当前 ' + $H.FwType + '）：解锁 EFI 只能在 UEFI+GPT 下运行') }
  if ($H.DiskStyle -eq 'MBR') {
    [void]$H.Blockers.Add('系统盘是 MBR' + $H.DiskLabel + '：本方案要求 GPT + UEFI → 先用 维护工具\MBR转GPT.cmd 转 GPT；先备份/暂停 BitLocker，转换后重启进 BIOS 关闭 CSM/改 UEFI，否则可能无法启动')
    if (-not $H.MbrToolOk) { [void]$H.Blockers.Add('维护工具\MBR转GPT.cmd 缺失 → 重新解压完整包；不要直接安装') }
  } elseif ($H.DiskStyle -ne 'GPT') {
    [void]$H.Warnings.Add('读不到系统盘分区样式（需要管理员 / Storage 接口）；请自行确认是 GPT。若为 MBR，先用 维护工具\MBR转GPT.cmd 转换（见 README）')
  }
  if ($H.SecureBoot -eq $true) { [void]$H.Blockers.Add('Secure Boot 开着：v3 解锁 EFI 未签名，固件会拒绝执行 → 进 BIOS 关 Secure Boot') }
  if ($H.BitLocker -match '(?i)^(on|1)$') { [void]$H.Blockers.Add('BitLocker 开着：写 ESP/启动项可能触发恢复密钥 → 先暂停或关闭 BitLocker') }
  if (-not $H.GpuDetected) { [void]$H.Blockers.Add('没检测到 CMP 40HX（DEV_1F0B/1F06/1F07）：请确认卡在位（官方驱动模式需先安装官方 NVIDIA 驱动）') }
  if (-not $H.InstallerOk) { [void]$H.Blockers.Add('包内 payload\gen3\40HXInstaller.exe 缺失或哈希不符 → 重新解压完整包') }
  if (-not $H.CustomEfiOk) { [void]$H.Blockers.Add('包内 payload\gen3\files\40HXUNLK.EFI 缺失或哈希不符 → 重新解压完整包') }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    if ($H.DevCode -eq '28') { [void]$H.Warnings.Add('设备管理器状态码 = 28（还没有匹配驱动）：' + $(if ($H.IsSwapped) { 'DEVID 模式请安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）' } else { '请装回 1F0B 驱动' })) }
    else { [void]$H.Warnings.Add('设备管理器状态码 = ' + $H.DevCode + '（43 = 驱动没起来；设备管理器「禁用设备→启用设备」，再【完全关机】再开机）') }
  }
  if ($H.Fw.Available -and @($H.Fw.OldReBar).Count -gt 0) { [void]$H.Warnings.Add('发现旧 Gen2 ReBAR 启动项（' + @($H.Fw.OldReBar).Count + ' 个）→ 部署/收尾/卸载时会清理') }
  if ($H.Fw.Available -and $H.Fw.Main -and @($H.Fw.Order).Count -gt 0 -and [int]$H.Fw.Order[0] -ne [int]$H.Fw.Main.Index) {
    [void]$H.Warnings.Add('当前第一启动项不是 40HX Unlock（' + $H.Fw.FirstDesc + '）→ 安装后脚本会把它排第一；若失败请进 BIOS 手动设置')
  }
  if (-not $H.Status.Available) { [void]$H.Warnings.Add('读不到官方 v3 状态（' + $H.Status.Error + '），下面部分数据来自 nvidia-smi/注册表') }
  if ($H.Admin) {
    try {
      $esp = Mount-HealthEspRead
      if ($esp) {
        $H.EspChecked = $true
        $H.EspA = Get-HealthEspFileHash $esp '\EFI\40HX\40HXUNLK.EFI'
        $H.EspB = Get-HealthEspFileHash $esp '\EFI\Boot\bootx64.efi'
        $H.EspM = Get-HealthEspFileHash $esp '\EFI\Microsoft\Boot\bootmgfw.efi'
        $dsp = Join-Path $esp '\EFI\40HX\DISPLAY.CFG'
        if (Test-Path -LiteralPath $dsp) {
          try {
            $H.DisplayCfg = [IO.File]::ReadAllText($dsp).Trim()
            $H.DisplayOn = ($H.DisplayCfg -ne '' -and $H.DisplayCfg -notmatch '(?i)CMP40HX_DISPLAY_V1=0')
          } catch { }
        }
        $dvc = Join-Path $esp '\EFI\40HX\DEVID.CFG'
        if (Test-Path -LiteralPath $dvc) {
          try {
            $H.DevidCfg = [IO.File]::ReadAllText($dvc).Trim()
            $H.DevidOn = ($H.DevidCfg -match '(?i)CMP40HX_DEVID_SWAP_V1\s*=\s*1')
          } catch { }
        }
        $rbc = Join-Path $esp '\EFI\40HX\REBAR.CFG'
        if (Test-Path -LiteralPath $rbc) {
          try {
            $H.RebarCfg = [IO.File]::ReadAllText($rbc).Trim()
            $H.RebarOn = ($H.RebarCfg -match '(?i)CMP40HX_REBAR_V1\s*=\s*1')
          } catch { }
        }
        $g2c = Join-Path $esp '\EFI\40HX\GEN2.CFG'
        if (Test-Path -LiteralPath $g2c) {
          try {
            $H.Gen2Cfg = [IO.File]::ReadAllText($g2c).Trim()
            $H.Gen2On = ($H.Gen2Cfg -match '(?i)CMP40HX_GEN2_V1\s*=\s*1')
          } catch { }
        }
        $auc = Join-Path $esp '\EFI\40HX\AUDIO.CFG'
        if (Test-Path -LiteralPath $auc) {
          try {
            $H.AudioCfg = [IO.File]::ReadAllText($auc).Trim()
            $H.AudioOn = ($H.AudioCfg -match '(?i)CMP40HX_AUDIO_V1\s*=\s*1')
          } catch { }
        }
        # 旧 ReBAR 引导链会留下 bootwin1.efi；\EFI\40HX 下的未知文件也只提示，不静默删除。
        try {
          foreach ($oc in @('\EFI\Microsoft\Boot\bootwin1.efi', '\EFI\40HX\bootwin1.efi')) {
            if (Test-Path -LiteralPath (Join-Path $esp $oc) -PathType Leaf) { $H.OldChainFiles += $oc }
          }
        } catch { }
        try {
          $hxDir = Join-Path $esp '\EFI\40HX'
          if (Test-Path -LiteralPath $hxDir -PathType Container) {
            foreach ($xf in @(Get-ChildItem -LiteralPath $hxDir -File -ErrorAction SilentlyContinue)) {
              if ($xf.Name -notin @('40HXUNLK.EFI','DISPLAY.CFG','DEVID.CFG','REBAR.CFG')) { $H.EspUnknownFiles += $xf.Name }
            }
          }
        } catch { }
        $custom = $script:Expected.CustomEfi
        $oldEfi = @(
          'ae14253106c704a6f467ed147aafd52da20021b42defdab4f10704c90362f055',
          'eb73d5ddcbb48e4f0b9f9e72e8f1f4269864340378491848dea2d16bc6b2652b',
          '43fd27228f94fc9df801730d9c917971c0555f442c88df6aa86025c09695c89f',
          'e80d4e9fdc3426c2bbf8ca14e3b1193f261f81a65b3b3709940d8bd2221bada5',
          '21db64564bf37adc84205a3d9ef870187893c6a73030942af1561c439f56c4d8',
          '1e9ca43fab3d5ce851e8fcd09dc9be63282fbf3ce3828c3dbcdcbb21cf7ce1c7',
          '3706bb46a61a55dc4c737604dd31f4ea93faf45425ace5da2f6f4e6bdf9201c7',
          'db28d8035b21dd6560201bdc2df42fa44fada2d8e590296c8a60d6639821f44f'
        )
        $hasOurEfi = ($H.EspA -ne '') -or ($H.EspB -eq $custom) -or ($oldEfi -contains $H.EspB)
        if ($hasOurEfi) {
          if ($H.EspA -ne $custom) { [void]$H.EspBad.Add($(if ($H.EspA) { '\EFI\40HX\40HXUNLK.EFI=' + $H.EspA.Substring(0,12) + '…' } else { '\EFI\40HX\40HXUNLK.EFI 缺失' })) }
          if ($H.EspB -ne $custom) { [void]$H.EspBad.Add($(if ($H.EspB) { '\EFI\Boot\bootx64.efi=' + $H.EspB.Substring(0,12) + '…' } else { '\EFI\Boot\bootx64.efi 缺失' })) }
        } elseif ($H.EspB -and $H.EspM -and ($H.EspB -ne $H.EspM)) {
          [void]$H.EspBad.Add('\EFI\Boot\bootx64.efi=' + $H.EspB.Substring(0,12) + '…（与 Windows Boot Manager 的 bootmgfw.efi 不一致）')
        }
      } else { $H.EspError = 'ESP 挂载失败' }
    } catch { $H.EspError = $_.Exception.Message }
    finally { [void](Dismount-HealthEspRead) }
  } else { $H.EspError = '' }
  if ($script:HealthEspLeak) { [void]$H.Warnings.Add('体检临时挂载的 ESP 盘符未能卸载（mountvol）→ 请手动卸载该盘符或重启；体检只读未改 ESP 文件') }
  if ($H.EspBad.Count -gt 0) { [void]$H.Warnings.Add('ESP 上的解锁 EFI 与包内 v3.2.1 不一致（' + ($H.EspBad -join '，') + '）：可能是旧版/第三方解锁工具占用了引导（也可能是 Windows Boot Manager 组件不一致）→ 用 一键解锁40HX.bat 重新部署本包覆盖两条路径；只跑「恢复GEN2或GEN3」会因 EFI 校验不一致而失败') }
  return $H
}

# ---------------------------------------------------------------------------
# 残留体检（只检查会影响解锁的启动/自动运行位置，不扫描全盘）
# 分级：auto=已知自研旧项，安装时自动清理；confirm=第三方活动项，确认后只禁用；
#       block=旧显示键/旧引导链/自定义 BCD，必须人工处理；info=只提示
# ---------------------------------------------------------------------------
function Test-ResidueTextMatch {
  param([string]$Text, [switch]$Loose)
  if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
  if ($Loose) {
    return ($Text -match '(?i)(40HX|CMP40HX|CMP 40HX|Gen3|ReBAR|WinRing0|inpoutx64|unlock|nvpatch|OhGodAnETH)')
  }
  return ($Text -match '(?i)(40HX|CMP40HX|CMP 40HX|Gen3.?ReBAR|ReBAR.?Gen3|WinRing0|inpoutx64|nvpatch|OhGodAnETH)')
}

function Get-ResidueStartupDirs {
  $out = @()
  foreach ($kind in @('Startup','CommonStartup')) {
    try {
      $p = [Environment]::GetFolderPath($kind)
      if ($p) { $out += $p }
    } catch { }
  }
  return @($out | Sort-Object -Unique)
}

function Get-BcdResidue {
  $r = @{ OldChain = $false; OtherPaths = @(); Error = '' }
  try {
    $lines = @(& bcdedit.exe /enum all 2>$null)
  } catch {
    $r.Error = $_.Exception.Message
    return $r
  }
  if ($LASTEXITCODE -ne 0) {
    $r.Error = 'bcdedit 返回 ' + $LASTEXITCODE
    return $r
  }
  $txt = ($lines -join "`n")
  if ($txt -match '(?i)Windows Direct|bootwin1') { $r.OldChain = $true }
  $paths = New-Object System.Collections.ArrayList
  foreach ($l in $lines) {
    foreach ($m in [regex]::Matches([string]$l, '(?i)(\\EFI\\[^\s"''<>]+\.efi)')) {
      $p = $m.Groups[1].Value
      if ($p -match '(?i)40HX|CMP40HX|ReBAR|Gen3|unlock') {
        if ($p -notmatch '(?i)40HXUNLK\.EFI') {
          if ($paths -notcontains $p) { [void]$paths.Add($p) }
        }
      }
    }
  }
  $r.OtherPaths = @($paths)
  return $r
}

function Get-ResidueScan {
  param($H)
  $items = New-Object System.Collections.ArrayList
  $errLevel = if ($H.Admin) { 'block' } else { 'info' }
  $add = {
    param([string]$Kind, [string]$Level, [string]$Name, [string]$Detail, $Ref)
    [void]$items.Add([pscustomobject]@{ Kind = $Kind; Level = $Level; Name = $Name; Detail = $Detail; Ref = $Ref })
  }

  if (-not $H.Admin) {
    & $add 'scan' 'info' '非管理员检查不完整' '固件启动项/ESP 引导文件需要管理员才能读；请双击入口或解锁状态检查.bat（会自动提权）再确认' $null
  } else {
    if (-not $H.EspChecked) { & $add 'scan' 'info' 'ESP 检查不完整' '读不到 ESP，无法核对旧 EFI/旧引导链文件' $null }
    if (-not $H.Fw.Available) { & $add 'scan' 'info' '固件启动项检查不完整' ('读不到固件启动项: ' + [string]$H.Fw.Error) $null }
  }

  foreach ($ld in @($H.LegacyDisplay)) {
    & $add 'display' 'block' ([string]$ld.Name) ('旧版显示键（没有 v3.2.1 显示备份）: ' + [string]$ld.Blockers) $ld
  }
  foreach ($of in @($H.OldChainFiles)) {
    & $add 'oldchain' 'block' ([string]$of) 'ESP 上有旧 ReBAR 引导链文件；新包不自动回滚引导链' $null
  }
  foreach ($marker in @((Join-Path $script:StateDir 'rebar-chain.applied'), (Join-Path $script:Here 'rebar-chain.applied'))) {
    if (Test-Path -LiteralPath $marker -PathType Leaf) {
      & $add 'oldchain' 'block' $marker '旧包的 ReBAR 链状态标记仍在' $null
    }
  }
  if (@($H.EspBad).Count -gt 0) {
    & $add 'efi' 'auto' 'ESP EFI 与包内 v3.2.1 不一致' ('安装时会覆盖两条 EFI 路径：' + (@($H.EspBad) -join '，')) $null
  }
  foreach ($uf in @($H.EspUnknownFiles)) {
    if ($uf -match '(?i)bootwin1|chain|rebar|gen3') {
      & $add 'oldchain' 'block' ('\EFI\40HX\' + [string]$uf) 'ESP 40HX 目录中有引导相关未知文件' $null
    } else {
      & $add 'efi' 'info' ('\EFI\40HX\' + [string]$uf) 'ESP 40HX 目录中的未知文件（不会自动删除）' $null
    }
  }

  if ($H.Fw -and $H.Fw.Available) {
    $order = @($H.Fw.Order | ForEach-Object { [int]$_ })
    $mainIdx = -1
    if ($H.Fw.Main) { $mainIdx = [int]$H.Fw.Main.Index }
    $oldIdx = @($H.Fw.OldReBar | ForEach-Object { [int]$_.Index })
    foreach ($e in @($H.Fw.Entries)) {
      $idx = [int]$e.Index
      $desc = [string]$e.Entry.Description
      if ($idx -eq $mainIdx) { continue }
      if ($oldIdx -contains $idx) {
        & $add 'fw' 'auto' ([string]$e.Name) ('旧自研 Gen2 ReBAR 启动项：' + $desc + '（部署/收尾/卸载时自动清理并备份）') $e
        continue
      }
      $path = ''
      try { $path = [string](Get-EntryPath $e.Entry) } catch { }
      # 自写启动链的正常条目：40HX 直启项（含安装器自建项与脚本直启项）、不跑码备用项，
      # 以及被改指到 40HX EFI 的 Windows Boot Manager，不按第三方残留告警。
      if ($desc -eq $script:NoCodeDesc) { continue }
      if (($path -match '(?i)40HXUNLK\.EFI$') -and (($desc -eq $script:MainDesc) -or ($desc -match '(?i)^Windows Boot Manager'))) { continue }
      if (Test-ResidueTextMatch ($desc + ' ' + $path) -Loose) {
        if ($order -contains $idx) {
          & $add 'fw' 'confirm' ([string]$e.Name) ('可疑固件启动项：' + $desc + ' → ' + $path + '（确认后只从启动顺序移除，不删除变量）') $e
        } else {
          & $add 'fw' 'info' ([string]$e.Name) ('固件启动项不在 BootOrder 中：' + $desc + ' → ' + $path) $e
        }
      }
    }
  }

  try {
    $tasks = @(Get-ScheduledTask -ErrorAction Stop)
    foreach ($t in $tasks) {
      $tn = [string]$t.TaskName
      $tp = [string]$t.TaskPath
      if ($tn -eq $script:TaskName) { continue }
      $acts = ((@($t.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ')
      $isKnown = ($tn -match '^CMP40HX Gen2|^40HX PCIe Gen2|^REBAR Verify|^REBAR Soak') -or
                 ($acts -match 'RunPostBind|retrain-inpout|CMP40HXGen2')
      if ($isKnown) {
        & $add 'task' 'auto' ($tp + $tn) '旧自研计划任务（部署/收尾/卸载时自动清理并备份）' $t
        continue
      }
      if ($acts -match [regex]::Escape($script:StableInstaller) -or $acts -match [regex]::Escape($script:InstallerSrc)) { continue }
      if ([string]$t.State -eq 'Disabled') { continue }
      if ($tp -like '\Microsoft\Windows\*' -and $tn -notmatch '(?i)40HX|CMP40HX|WinRing0|inpoutx64|nvpatch') { continue }
      if (Test-ResidueTextMatch ($tn + ' ' + $acts) -Loose) {
        & $add 'task' 'confirm' ($tp + $tn) ('可能影响解锁的计划任务；动作: ' + $acts) $t
      }
    }
  } catch {
    & $add 'scan' $errLevel '计划任务枚举失败' ('无法检查计划任务残留: ' + $_.Exception.Message) $null
  }

  $svcSeen = New-Object System.Collections.ArrayList
  try {
    $services = @(Get-CimInstance Win32_Service -ErrorAction Stop)
    foreach ($s in $services) {
      $sn = [string]$s.Name
      $sd = [string]$s.DisplayName
      $sp = [string]$s.PathName
      if ($sp -match [regex]::Escape($script:StableDir) -or $sp -match [regex]::Escape($script:InstallerSrc)) { continue }
      if ([string]$s.StartMode -eq 'Disabled') { continue }
      if (Test-ResidueTextMatch ($sn + ' ' + $sd + ' ' + $sp)) {
        [void]$svcSeen.Add($sn)
        & $add 'service' 'confirm' $sn ('服务 ' + $sd + '；' + $sp + '（确认后停止并禁用，不删除）') $s
      }
    }
  } catch {
    & $add 'scan' $errLevel '服务枚举失败' ('无法检查服务残留: ' + $_.Exception.Message) $null
  }

  try {
    $drivers = @(Get-CimInstance Win32_SystemDriver -ErrorAction Stop)
    foreach ($d in $drivers) {
      $dn = [string]$d.Name
      $dd = [string]$d.DisplayName
      $dp = [string]$d.PathName
      if ($svcSeen -contains $dn) { continue }
      if ($dp -match [regex]::Escape($script:StableDir) -or $dp -match [regex]::Escape($script:InstallerSrc)) { continue }
      if ([string]$d.StartMode -eq 'Disabled') { continue }
      if (Test-ResidueTextMatch ($dn + ' ' + $dd + ' ' + $dp)) {
        if ([string]$d.StartMode -in @('Boot','System')) {
          & $add 'driver' 'block' $dn ('内核驱动 ' + $dd + '；' + $dp + '；StartMode=' + [string]$d.StartMode + '（引导/系统级驱动不能由脚本禁用）') $d
        } else {
          & $add 'driver' 'confirm' $dn ('内核驱动 ' + $dd + '；' + $dp + '；StartMode=' + [string]$d.StartMode + '（确认后停止并禁用，不删除）') $d
        }
      }
    }
  } catch {
    & $add 'scan' $errLevel '内核驱动枚举失败' ('无法检查驱动残留: ' + $_.Exception.Message) $null
  }

  $runKeys = @(
    @{ Hive = 'HKCU'; Key = 'Software\Microsoft\Windows\CurrentVersion\Run' },
    @{ Hive = 'HKCU'; Key = 'Software\Microsoft\Windows\CurrentVersion\RunOnce' },
    @{ Hive = 'HKLM'; Key = 'Software\Microsoft\Windows\CurrentVersion\Run' },
    @{ Hive = 'HKLM'; Key = 'Software\Microsoft\Windows\CurrentVersion\RunOnce' },
    @{ Hive = 'HKLM'; Key = 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run' },
    @{ Hive = 'HKLM'; Key = 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce' },
    @{ Hive = 'HKCU'; Key = 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run' },
    @{ Hive = 'HKCU'; Key = 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce' }
  )
  foreach ($rk in $runKeys) {
    $full = $rk.Hive + ':\' + $rk.Key
    if (-not (Test-Path -LiteralPath $full)) { continue }
    try {
      $props = Get-ItemProperty -LiteralPath $full -ErrorAction Stop
      foreach ($p in @($props.PSObject.Properties)) {
        if ($p.Name -like 'PS*') { continue }
        if ($p.Name -like '40HXdisabled_*') { continue }
        $val = [string]$p.Value
        if (Test-ResidueTextMatch ($p.Name + ' ' + $val) -Loose) {
          & $add 'run' 'confirm' ($full + ' :: ' + $p.Name) ('开机启动项: ' + $val + '（确认后改名禁用，不删除）') ([pscustomobject]@{ Hive = $rk.Hive; Key = $rk.Key; Full = $full; Name = $p.Name; Data = $val })
        }
      }
    } catch {
      & $add 'scan' $errLevel ('读取启动项失败: ' + $full) ('无法检查 Run/RunOnce 残留: ' + $_.Exception.Message) $null
    }
  }

  foreach ($sd in @(Get-ResidueStartupDirs)) {
    if (-not (Test-Path -LiteralPath $sd -PathType Container)) { continue }
    try {
      foreach ($sf in @(Get-ChildItem -LiteralPath $sd -File -ErrorAction Stop)) {
        if ([string]$sf.Name -like '*.40HXdisabled') { continue }
        if (Test-ResidueTextMatch ([string]$sf.Name) -Loose) {
          $nf = Join-Path $sd ($sf.Name + '.40HXdisabled')
          & $add 'startup' 'confirm' ([string]$sf.FullName) ('启动文件夹中的可疑快捷方式/脚本；确认后改名禁用（' + $nf + '）') ([pscustomobject]@{ Full = [string]$sf.FullName; NewFull = $nf; Name = [string]$sf.Name })
        }
      }
    } catch {
      & $add 'scan' $errLevel ('启动文件夹枚举失败: ' + $sd) ('无法检查启动文件夹残留: ' + $_.Exception.Message) $null
    }
  }

  $bcd = Get-BcdResidue
  if ($bcd.Error) {
    & $add 'scan' $errLevel 'BCD 读取失败' ('无法检查旧引导链/自定义 BCD: ' + [string]$bcd.Error) $null
  }
  if ($bcd.OldChain) {
    & $add 'bcd' 'block' 'Windows Direct / bootwin1' 'BCD 中仍有旧 ReBAR 链备用引导（Windows Direct / bootwin1）；新包不自动改 BCD' $bcd
  }
  foreach ($bp in @($bcd.OtherPaths)) {
    & $add 'bcd' 'block' ([string]$bp) 'BCD 中有可疑自定义 EFI 引导路径；需要先停用/卸载对应工具或手动修复引导' $bcd
  }

  $blockCount = @($items | Where-Object { $_.Level -eq 'block' }).Count
  $confirmCount = @($items | Where-Object { $_.Level -eq 'confirm' }).Count
  $autoCount = @($items | Where-Object { $_.Level -eq 'auto' }).Count
  return [pscustomobject]@{
    Items = @($items)
    Block = $blockCount
    Confirm = $confirmCount
    Auto = $autoCount
    BcdError = [string]$bcd.Error
  }
}

function Show-ResidueScan {
  param($Scan)
  Ln ''
  Ln '---- 残留体检（只查会影响解锁的启动/自动运行位置，不扫描全盘）----' 'Cyan'
  if ($null -eq $Scan -or @($Scan.Items).Count -eq 0) {
    Info '未发现会影响解锁的旧残留（只放在硬盘上的旧脚本不会自动运行，不需要清理）'
  } else {
    $labels = @{ block = '阻止'; confirm = '待确认'; auto = '自动清理'; info = '提示' }
    $colors = @{ block = 'Red'; confirm = 'Yellow'; auto = 'Green'; info = 'Gray' }
    foreach ($lv in @('block','confirm','auto','info')) {
      foreach ($it in @($Scan.Items | Where-Object { $_.Level -eq $lv })) {
        Ln ('  [' + $labels[$lv] + '] ' + $it.Kind + ' ' + $it.Name) $colors[$lv]
        Ln ('      ' + $it.Detail) 'Gray'
      }
    }
  }
  if ($Scan -and $Scan.Block -gt 0) { Ln '  红色项必须按说明先处理；本次不会自动清理旧显示键/旧引导链/自定义 BCD。' 'Red' }
  if ($Scan -and $Scan.Confirm -gt 0) { Ln '  黄色项是可能冲突的第三方活动项：部署/收尾前会询问是否禁用（只禁用、可恢复，不删除）。' 'Yellow' }
  if ($Scan -and $Scan.BcdError) { Wr ('读取 BCD 失败，无法完成旧引导链检查: ' + $Scan.BcdError) }
  Ln '  只检查固件启动项、BCD、计划任务、服务/内核驱动、Run/RunOnce、启动文件夹、ESP 引导文件、旧显示键。' 'Gray'
}

function Get-ResidueRunNewName {
  param([string]$Name)
  $n = '40HXdisabled_' + $Name
  if ($n.Length -gt 240) { $n = $n.Substring(0, 240) }
  return $n
}

function Invoke-ResidueCleanup {
  param([object[]]$Items)
  $stamp = Get-Stamp
  $dir = Join-Path $script:ResidueBackupDir ('residue-' + $stamp)
  try { Ensure-Dir $dir } catch { Bad ('无法创建残留备份目录: ' + $_.Exception.Message); return [pscustomobject]@{ Ok = $false; Dir = $dir } }
  $taskXmlDir = Join-Path $dir 'tasks'
  $records = New-Object System.Collections.ArrayList
  $fwItems = @($Items | Where-Object { $_.Kind -eq 'fw' })

  foreach ($it in $Items) {
    switch ($it.Kind) {
      'task' {
        $t = $it.Ref
        $xmlFile = ''
        try {
          Ensure-Dir $taskXmlDir
          $safe = ([string]$t.TaskPath + [string]$t.TaskName) -replace '[\\/:*?"<>|]', '_'
          $xmlFile = Join-Path $taskXmlDir ($safe + '.xml')
          $xml = Export-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction Stop
          [IO.File]::WriteAllText($xmlFile, $xml, [Text.Encoding]::UTF8)
        } catch { $xmlFile = '' }
        [void]$records.Add([pscustomobject]@{ Kind = 'task'; Name = [string]$t.TaskName; TaskPath = [string]$t.TaskPath; State = [string]$t.State; XmlFile = $xmlFile })
      }
      'service' {
        [void]$records.Add([pscustomobject]@{ Kind = 'service'; Name = [string]$it.Ref.Name; DisplayName = [string]$it.Ref.DisplayName; StartMode = [string]$it.Ref.StartMode; State = [string]$it.Ref.State })
      }
      'driver' {
        [void]$records.Add([pscustomobject]@{ Kind = 'driver'; Name = [string]$it.Ref.Name; DisplayName = [string]$it.Ref.DisplayName; StartMode = [string]$it.Ref.StartMode; State = [string]$it.Ref.State })
      }
      'run' {
        [void]$records.Add([pscustomobject]@{ Kind = 'run'; Full = [string]$it.Ref.Full; Name = [string]$it.Ref.Name; NewName = (Get-ResidueRunNewName ([string]$it.Ref.Name)); Data = [string]$it.Ref.Data })
      }
      'startup' {
        [void]$records.Add([pscustomobject]@{ Kind = 'startup'; Full = [string]$it.Ref.Full; NewFull = [string]$it.Ref.NewFull; Name = [string]$it.Ref.Name })
      }
      'fw' {
        [void]$records.Add([pscustomobject]@{ Kind = 'fw'; Name = [string]$it.Ref.Name; Description = [string]$it.Ref.Entry.Description; Index = [int]$it.Ref.Index; BootVar = ('Fw-' + [string]$it.Ref.Name + '.bin') })
      }
    }
  }

  if ($fwItems.Count -gt 0) {
    try {
      $bo = Read-FwVar 'BootOrder'
      if (-not $bo) { throw '读不到 BootOrder' }
      [IO.File]::WriteAllBytes((Join-Path $dir 'BootOrder.before.bin'), $bo)
      foreach ($it in $fwItems) {
        $b = Read-FwVar ([string]$it.Ref.Name)
        if (-not $b) { throw ('读不到 ' + [string]$it.Ref.Name) }
        [IO.File]::WriteAllBytes((Join-Path $dir ('Fw-' + [string]$it.Ref.Name + '.bin')), $b)
      }
    } catch {
      Bad ('备份固件启动项失败，不能安全禁用: ' + $_.Exception.Message)
      return [pscustomobject]@{ Ok = $false; Dir = $dir }
    }
  }

  try {
    $json = ConvertTo-Json -InputObject @($records) -Depth 6
    [IO.File]::WriteAllText((Join-Path $dir 'restore.json'), $json, [Text.Encoding]::UTF8)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('40HX 一键包：禁用可疑残留项前的备份与恢复说明')
    [void]$sb.AppendLine('时间: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    [void]$sb.AppendLine('以下项只是被禁用/改名/从启动顺序移除，没有删除。需要恢复时以管理员 PowerShell 执行对应命令：')
    [void]$sb.AppendLine('')
    foreach ($rec in $records) {
      switch ($rec.Kind) {
        'task' { [void]$sb.AppendLine('计划任务: ' + $rec.TaskPath + $rec.Name + '（原状态 ' + $rec.State + '）'); [void]$sb.AppendLine('  Enable-ScheduledTask -TaskName "' + $rec.Name + '" -TaskPath "' + $rec.TaskPath + '"'); if ($rec.XmlFile) { [void]$sb.AppendLine('  备份 XML: ' + $rec.XmlFile) } }
        'service' { [void]$sb.AppendLine('服务: ' + $rec.Name + '（原 ' + $rec.StartMode + ' / ' + $rec.State + '）'); $st = if ($rec.StartMode -eq 'Auto') { 'Automatic' } else { $rec.StartMode }; [void]$sb.AppendLine('  Set-Service -Name "' + $rec.Name + '" -StartupType ' + $st + '; Start-Service -Name "' + $rec.Name + '"'); }
        'driver' { [void]$sb.AppendLine('内核驱动: ' + $rec.Name + '（原 ' + $rec.StartMode + ' / ' + $rec.State + '）'); $map = @{ 'Boot' = 'boot'; 'System' = 'system'; 'Auto' = 'auto'; 'Manual' = 'demand'; 'Disabled' = 'disabled' }; [void]$sb.AppendLine('  sc.exe config "' + $rec.Name + '" start= ' + $map[[string]$rec.StartMode] + '; sc.exe start "' + $rec.Name + '"'); }
        'run' { [void]$sb.AppendLine('开机启动项: ' + $rec.Full + ' :: ' + $rec.Name + ' → ' + $rec.NewName); [void]$sb.AppendLine('  Rename-ItemProperty -LiteralPath "' + $rec.Full + '" -Name "' + $rec.NewName + '" -NewName "' + $rec.Name + '"'); }
        'startup' { [void]$sb.AppendLine('启动文件夹: ' + $rec.Full + ' → ' + $rec.NewFull); [void]$sb.AppendLine('  Rename-Item -LiteralPath "' + $rec.NewFull + '" -NewName "' + $rec.Name + '"'); }
        'fw' { [void]$sb.AppendLine('固件启动项: ' + $rec.Name + '（' + $rec.Description + '）已从 BootOrder 移除；原 BootOrder 见 BootOrder.before.bin，变量备份见 ' + $rec.BootVar); [void]$sb.AppendLine('  重新启用：进 BIOS 选择该项，或用旧包/手动方式写回 BootOrder；脚本不会自动改回。') }
      }
      [void]$sb.AppendLine('')
    }
    [void]$sb.AppendLine('如果无法恢复，先在 BIOS 里选回 Windows Boot Manager 再启动。')
    [IO.File]::WriteAllText((Join-Path $dir '恢复说明.txt'), $sb.ToString(), [Text.Encoding]::UTF8)
  } catch {
    Bad ('无法写残留备份记录，不能安全禁用: ' + $_.Exception.Message)
    return [pscustomobject]@{ Ok = $false; Dir = $dir }
  }

  $ok = $true
  foreach ($it in $Items) {
    switch ($it.Kind) {
      'task' {
        $t = $it.Ref
        try {
          $cur = Get-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction Stop
          if ([string]$cur.State -ne 'Disabled') { Disable-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction Stop | Out-Null }
          $after = Get-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction Stop
          if ([string]$after.State -ne 'Disabled') { throw '禁用后任务状态不是 Disabled' }
          Ok ('已禁用计划任务: ' + $t.TaskPath + $t.TaskName + '（备份: ' + $dir + '）')
        } catch { Bad ('禁用计划任务失败: ' + $t.TaskPath + $t.TaskName + ' — ' + $_.Exception.Message); $ok = $false }
      }
      'service' {
        $s = $it.Ref
        try {
          if ([string]$s.State -eq 'Running') { Stop-Service -Name $s.Name -Force -ErrorAction Stop }
          Set-Service -Name $s.Name -StartupType Disabled -ErrorAction Stop
          $chk = Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object { $_.Name -eq $s.Name } | Select-Object -First 1
          if (-not $chk -or [string]$chk.StartMode -ne 'Disabled') { throw '服务启动类型未变为 Disabled' }
          if ([string]$chk.State -eq 'Running') { throw '服务仍在运行' }
          Ok ('已停止并禁用服务: ' + $s.Name + '（备份: ' + $dir + '）')
        } catch { Bad ('禁用服务失败: ' + $s.Name + ' — ' + $_.Exception.Message); $ok = $false }
      }
      'driver' {
        $d = $it.Ref
        try {
          if ([string]$d.StartMode -in @('Boot','System')) { throw 'Boot/System 级驱动由脚本禁用不安全' }
          & sc.exe config $d.Name start= disabled | Out-Null
          if ($LASTEXITCODE -ne 0) { throw ('sc.exe config 失败，exit=' + $LASTEXITCODE) }
          if ([string]$d.State -eq 'Running') {
            & sc.exe stop $d.Name | Out-Null
            $stopCode = $LASTEXITCODE
            Start-Sleep -Milliseconds 800
            if ($stopCode -ne 0) { Wr ('停止驱动 ' + $d.Name + ' 返回 ' + $stopCode + '；已禁用，下次启动不加载') }
          }
          $chk = Get-CimInstance Win32_SystemDriver -ErrorAction Stop | Where-Object { $_.Name -eq $d.Name } | Select-Object -First 1
          if (-not $chk -or [string]$chk.StartMode -ne 'Disabled') { throw '驱动启动类型未变为 Disabled' }
          if ([string]$chk.State -eq 'Running') { throw '驱动仍在运行（可能被其他进程占用）' }
          Ok ('已停止并禁用内核驱动: ' + $d.Name + '（备份: ' + $dir + '）')
        } catch { Bad ('禁用内核驱动失败: ' + $d.Name + ' — ' + $_.Exception.Message); $ok = $false }
      }
      'run' {
        $ref = $it.Ref
        $newName = Get-ResidueRunNewName ([string]$ref.Name)
        try {
          $props = Get-ItemProperty -LiteralPath $ref.Full -ErrorAction Stop
          if (@($props.PSObject.Properties.Name) -contains $newName) { throw ('禁用名已存在: ' + $newName) }
          Rename-ItemProperty -LiteralPath $ref.Full -Name $ref.Name -NewName $newName -ErrorAction Stop
          $after = Get-ItemProperty -LiteralPath $ref.Full -ErrorAction Stop
          if (-not (@($after.PSObject.Properties.Name) -contains $newName)) { throw '改名后找不到禁用项' }
          if (@($after.PSObject.Properties.Name) -contains $ref.Name) { throw '原启动项名称仍存在' }
          Ok ('已禁用开机启动项: ' + $ref.Full + ' :: ' + $ref.Name + '（备份: ' + $dir + '）')
        } catch { Bad ('禁用开机启动项失败: ' + $ref.Full + ' :: ' + $ref.Name + ' — ' + $_.Exception.Message); $ok = $false }
      }
      'startup' {
        $ref = $it.Ref
        try {
          $newName = [System.IO.Path]::GetFileName([string]$ref.NewFull)
          Rename-Item -LiteralPath $ref.Full -NewName $newName -ErrorAction Stop
          if (Test-Path -LiteralPath $ref.Full) { throw '原启动文件夹项仍存在' }
          if (-not (Test-Path -LiteralPath $ref.NewFull)) { throw '改名后找不到禁用项' }
          Ok ('已禁用启动文件夹项: ' + $ref.Full + '（备份: ' + $dir + '）')
        } catch { Bad ('禁用启动文件夹项失败: ' + $ref.Full + ' — ' + $_.Exception.Message); $ok = $false }
      }
    }
  }
  if ($fwItems.Count -gt 0) {
    try {
      $f = Get-FirmwareState
      if (-not $f.Available) { throw ('读不到固件启动项: ' + $f.Error) }
      $removeIdx = @($fwItems | ForEach-Object { [int]$_.Ref.Index })
      $newOrder = @($f.Order | Where-Object { $removeIdx -notcontains [int]$_ })
      if ($newOrder.Count -eq 0) { throw '移除后启动顺序为空' }
      if ($newOrder.Count -ne @($f.Order).Count) {
        if (-not (Write-BootOrderIndices -Indices ([int[]]$newOrder) -BackupDir $script:BkDir)) { throw '写 BootOrder 失败' }
      }
      $chk = Get-FirmwareState
      $still = @($chk.Order | Where-Object { $removeIdx -contains [int]$_ })
      if ($still.Count -gt 0) { throw 'BootOrder 仍包含要禁用的项' }
      Ok ('已从启动顺序移除可疑固件启动项: ' + (($fwItems | ForEach-Object { [string]$_.Ref.Name }) -join ', ') + '（变量未删除，备份: ' + $dir + '）')
    } catch { Bad ('禁用可疑固件启动项失败: ' + $_.Exception.Message); $ok = $false }
  }
  if ($ok) { Ok ('残留项处理完成；备份与恢复说明: ' + $dir) }
  return [pscustomobject]@{ Ok = $ok; Dir = $dir }
}

function Resolve-ResidueScan {
  param($Scan, [switch]$BlockOnly)
  if ($null -eq $Scan) { return [pscustomobject]@{ Ok = $true; Rc = 0; Code = 'ok' } }
  $block = @($Scan.Items | Where-Object { $_.Level -eq 'block' })
  if ($block.Count -gt 0) {
    Bad ('残留体检发现 ' + $block.Count + ' 项必须人工处理，本次未继续修改系统。')
    foreach ($it in $block) { Bad ('  [' + $it.Kind + '] ' + $it.Name + '：' + $it.Detail) }
    if (@($block | Where-Object { $_.Kind -eq 'display' }).Count -gt 0) {
      Ln '  旧显示键：显示器接核显/备用输出 → DDU 卸载并重装当前路线驱动 → 再运行本入口或 维护工具\重新启用或补做显示输出.cmd。'
    }
    if (@($block | Where-Object { $_.Kind -in @('oldchain','bcd') }).Count -gt 0) {
      Ln '  旧 ReBAR 链/自定义引导：新包不自动回滚，请用旧包回滚脚本或手动修复引导；完全关机后再试。'
    }
    if (@($block | Where-Object { $_.Kind -eq 'driver' }).Count -gt 0) {
      Ln '  Boot/System 级驱动：不能用脚本禁用，请先卸载使用它的工具或手动处理。'
    }
    return [pscustomobject]@{ Ok = $false; Rc = 1; Code = 'residue-blocked' }
  }
  if ($BlockOnly) { return [pscustomobject]@{ Ok = $true; Rc = 0; Code = 'ok' } }
  $confirm = @($Scan.Items | Where-Object { $_.Level -eq 'confirm' })
  if ($confirm.Count -eq 0) { return [pscustomobject]@{ Ok = $true; Rc = 0; Code = 'ok' } }
  if ($DryRun) {
    Info ('[DryRun] 发现 ' + $confirm.Count + ' 个冲突候选；实际运行会要求确认后禁用它们，不会删除')
    return [pscustomobject]@{ Ok = $true; Rc = 0; Code = 'ok' }
  }
  if ($Yes -and -not $CleanResidue) {
    Bad ('非交互模式发现 ' + $confirm.Count + ' 个可能冲突的自动运行项，未自动禁用。请在交互窗口运行并确认，或高级维护时显式加 -CleanResidue。')
    return [pscustomobject]@{ Ok = $false; Rc = 2; Code = 'residue-needs-confirm' }
  }
  if (-not $CleanResidue) {
    Ln ''
    Ln ('---- 需要你确认：发现 ' + $confirm.Count + ' 个可能影响解锁的第三方自动运行项 ----') 'Yellow'
    foreach ($it in $confirm) {
      Ln ('  - [' + $it.Kind + '] ' + $it.Name)
      Ln ('      ' + $it.Detail) 'Gray'
    }
    Ln '  处理方式：只禁用，不删除；会备份到 backup-residue\ 并写恢复说明。'
    Ln '  如果这些是你还要用的工具，请先自行退出/卸载它们；脚本不能保证它们与解锁共存。'
    $ans = Read-Host '  禁用这些项并继续？输入 y 继续，其它任意键停止'
    if ([string]$ans.Trim().ToLowerInvariant() -ne 'y') {
      Ln '  已停止，没有禁用任何项，也没有继续安装。' 'Yellow'
      return [pscustomobject]@{ Ok = $false; Rc = 1; Code = 'residue-conflict' }
    }
  }
  $clean = Invoke-ResidueCleanup $confirm
  if (-not $clean.Ok) {
    Bad '部分残留项禁用失败；为避免冲突，本次没有继续部署/收尾。'
    return [pscustomobject]@{ Ok = $false; Rc = 1; Code = 'residue-clean-failed' }
  }
  return [pscustomobject]@{ Ok = $true; Rc = 0; Code = 'ok' }
}

function Show-Health {
  param($H)
  Ln ''
  Ln '==== 体检（只读）====' 'Cyan'
  Ln ('  管理员: ' + $(if ($H.Admin) { '[OK] 是' } else { '[注意] 否（只读体检可跑，安装请用 一键解锁40HX.bat（首次部署在终端里选路线））' }))
  Ln ('  固件: ' + $(if ($H.FwType -match '(?i)UEFI') { '[OK] UEFI' } else { '[注意] ' + $H.FwType + '（本方案要求 UEFI）' }))
  Ln ('  系统盘: ' + $(if ($H.DiskStyle -eq 'GPT') { '[OK] GPT' + $H.DiskLabel } elseif ($H.DiskStyle -eq 'MBR') { '[失败] MBR' + $H.DiskLabel + ' → 必须先转 GPT（见下方指引）' } else { '[注意] 读不到分区样式' }))
  Ln ('  Secure Boot: ' + $(if ($H.SecureBoot -eq $true) { '[失败] 开着（必须先关）' } elseif ($H.SecureBoot -eq $false) { '[OK] 关着' } else { '[注意] 读不到' }))
  Ln ('  BitLocker: ' + $(if ($H.BitLocker -match '(?i)^(on|1)$') { '[失败] 开着（先暂停/关闭）' } elseif ($H.BitLocker -eq 'unknown') { '[注意] 读不到' } else { '[OK] ' + $H.BitLocker }))
  Ln ('  40HX 设备: ' + $(if ($H.GpuDetected) { '[OK] ' + $H.GpuName + $(if ($H.DevCode -and $H.DevCode -ne '0') { '，设备状态码 ' + $H.DevCode } else { '' }) } else { '[失败] 没检测到' }))
  if ($H.EspChecked) {
    $espBothOk = (($H.EspA -eq $script:Expected.CustomEfi) -and ($H.EspB -eq $script:Expected.CustomEfi))
    $aTxt = if ($H.EspA) { $H.EspA.Substring(0,12) + '…' } else { '缺失' }
    $bTxt = if ($H.EspB) { $H.EspB.Substring(0,12) + '…' } else { '缺失' }
    if ($espBothOk) { Ln ('  ESP EFI: [OK] 40HXUNLK.EFI=' + $aTxt + '  bootx64.efi=' + $bTxt + '（都是包内 v3.2.1）') }
    elseif ($H.EspBad.Count -gt 0) { Ln ('  ESP EFI: [注意] 40HXUNLK.EFI=' + $aTxt + '  bootx64.efi=' + $bTxt + ' —— 与包内 v3.2.1 不一致或被改写') 'Yellow' }
    elseif (-not $H.EspA -and -not $H.EspB) { Ln '  ESP EFI: 尚未安装' }
    elseif (-not $H.EspA) { Ln '  ESP EFI: 尚未安装（bootx64.efi 当前是 Windows 原件）' }
    else { Ln ('  ESP EFI: 40HXUNLK.EFI=' + $aTxt + '  bootx64.efi=' + $bTxt) }
  } elseif ($H.EspError) { Ln ('  ESP EFI: [注意] 读不到（' + $H.EspError + '）') 'Yellow' }
  if ($H.EspChecked) {
    if ($H.DisplayOn) { Ln ('  显示输出策略: [注意] 已启用（DISPLAY.CFG=' + $H.DisplayCfg + '）→ 重新部署会先 -display-disable，收尾按首次选择重新启用') 'Yellow' }
    else { Ln '  显示输出策略: 未启用（首次部署时选择启用后，收尾会自动写入）' }
  }
  if ($H.DisplayManaged -and -not $H.DisplayOn) {
    Ln ('  显示备份: [注意] 检测到 CMP40HXDisplayBackupV1（槽 ' + ($H.DisplayManagedSlots -join ', ') + '），但 DISPLAY.CFG 未启用；标准安装会先 -display-disable') 'Yellow'
  }
  if (@($H.LegacyDisplay).Count -gt 0) {
    $ldTxt = (@($H.LegacyDisplay) | ForEach-Object { $_.Name + '（' + $_.Blockers + '）' }) -join '; '
    Ln ('  旧版显示配置: [注意] ' + $ldTxt + ' → v3.2.1 不能覆盖；启用显示前先用 DDU 重装当前 NVIDIA 驱动，再次运行 一键解锁40HX.bat 自动收尾') 'Yellow'
  }
  if ($H.IsSwapped) { Ln ('  DEVID: [OK] 已换 ID ' + $H.DevId + '（官方驱动模式）' + $(if ($H.DevCode -eq '0' -or -not $H.DevCode) { '' } else { '，等待安装官方驱动（状态码 ' + $H.DevCode + '）' })) } else { Ln '  DEVID: 原生 1F0B（未换 ID）' }
  if ($H.Smi.Present -and $H.Smi.Name) {
    Ln ('  GPU: ' + $H.Smi.Name + '  驱动 ' + $H.Smi.Driver)
    Ln ('  PCIe: 当前 Gen' + $H.PcieCur + ' x' + $H.LinkWidth + ' / 最大 Gen' + $H.PcieMax + $(if ($H.WidthMax -gt 0) { ' x' + $H.WidthMax } else { '' }))
  } elseif ($H.DriverMissing) {
    Ln '  GPU: [注意] NVIDIA 驱动没起来（nvidia-smi 找不到卡；设备状态码仍可能是 0，可能绑的是系统基本显示驱动）' 'Yellow'
  } elseif ($H.PcieMax -ge 0) {
    Ln ('  PCIe: 当前 Gen' + $H.PcieCur + ' x' + $H.LinkWidth + ' / 最大 Gen' + $H.PcieMax)
  }
  $pcieModeH = Get-PcieTargetMode $H
  if ($pcieModeH -eq 'gen2') {
    $taskTgtTxt = if ($H.TaskAction -match '(?i)-gen2-only') { 'Gen2-only' } else { '目标读不到' }
    Ln ('  PCIe: Gen2 兼容特殊模式（GEN2.CFG=' + $(if ($H.Gen2On) { '1' } else { '0/缺失' }) + '，登录任务' + $(if ($H.TaskRegistered) { '[OK] 已注册' } else { '[注意] 未注册' }) + '（' + $taskTgtTxt + '））   RMPcieLinkSpeed: ' + $H.RMPcie)
  } elseif ($pcieModeH -eq 'gen3') {
    $legacyTxt = if ($H.TaskRegistered) { '检测到旧登录任务（' + $H.TaskAction + '）' } else { '无登录任务' }
    $regTxt = if ($H.RMPcie) { [string]$H.RMPcie } else { '读不到' }
    Ln ('  PCIe: Gen3 新机制（EFI 解锁能力；' + $legacyTxt + '；RMPcieLinkSpeed=' + $regTxt + '；自动升速依赖随包零售 RTX 2070 显示 profile' + $(if ($H.DisplayOn) { '，当前已启用显示' } else { '，当前未启用显示' }) + '）')
    if ($H.TaskRegistered -or ($H.RMPcie -match '(?i)0x5')) { Ln '    注意：仍有旧 PCIe 策略残留（登录任务/0x5），运行 维护工具\恢复GEN2或GEN3.cmd 清理。' 'Yellow' }
    if (-not $H.DisplayOn) { Ln '    提示：未启用显示输出时，Gen3 需登录后手动请求（维护工具\切换PCIe模式为GEN3.cmd）。' 'Yellow' }
  } else {
    Ln ('  PCIe 旧登录任务: ' + $(if ($H.TaskRegistered) { '已注册' } else { '未注册' }) + '   RMPcieLinkSpeed: ' + $H.RMPcie + '   GEN2.CFG: ' + $(if ($H.Gen2On) { '1' } else { '0/缺失' }))
  }
  Ln ('  音频输出: ' + $(if ($H.AudioOn) { '[OK] 已开启（AUDIO.CFG=1）' } else { '[注意] 未开启' }))
  if ($H.Status.Available) {
    $uTxt = if ($H.Unlocked -eq $true) { '[OK] unlocked=true' } elseif ($H.Unlocked -eq $false) { if ($H.DriverMissing) { '[注意] unlocked=false（NVIDIA 驱动没起来，SS0 读不到真实值；首次部署可继续，驱动就绪后再确认并收尾）' } else { '[注意] unlocked=false' } } else { '读不到' }
    Ln ('  算力解锁: ' + $uTxt + $(if ($H.Dp4a -ge 0) { '   dp4a=' + $H.Dp4a + ' TOPS / WMMA=' + $H.Wmma + ' TFLOPS' } else { '' }))
    Ln ('  BAR1: ' + $(if ($H.Bar1 -gt 0) { $H.Bar1.ToString() + ' MiB' } else { '读不到' }) + $(if ($H.Bar1 -eq 8192) { '  [OK] ReBAR 已开' } elseif ($H.Bar1 -eq 64) { '  （ReBAR 未开）' } else { '' }))
  } else {
    Ln ('  官方状态: [注意] 读不到（' + $H.Status.Error + '）')
    if ($H.Bar1 -gt 0) { Ln ('  BAR1: ' + $H.Bar1 + ' MiB') }
  }
  $aboveSrc = if ($H.Above4G.Source -eq 'device') { '（40HX 设备窗口）' } elseif ($H.Above4G.Source -eq 'system') { '（全系统 4G 以上窗口）' } else { '' }
  Ln ('  Above 4G 证据: ' + $(if ($H.Above4G.State -eq 'yes') { '[OK] ' + $H.Above4G.Summary + $aboveSrc } elseif ($H.Above4G.State -eq 'no') { '[注意] 只看到 4G 以下窗口: ' + $H.Above4G.Summary + $aboveSrc } else { '[注意] 读不到' }))
  if ($H.Fw.Available) {
    if ($H.Fw.MainViaBootmgrPath) { Ln ('  启动链: [OK] BootOrder 第一项 ' + $H.Fw.Main.Name + '（' + $H.Fw.Main.Entry.Description + '）→ ' + (Get-EntryPath $H.Fw.Main.Entry) + '（Windows Boot Manager 路径方式）') }
    elseif ($H.Fw.Main) { Ln ('  40HX Unlock 启动项: ' + $H.Fw.Main.Name + ' → ' + (Get-EntryPath $H.Fw.Main.Entry)) }
    else { Ln '  40HX Unlock 启动项: [注意] 没有（首次安装会创建）' }
    if (@($H.Fw.Order).Count -gt 0) { Ln ('  BootOrder: ' + (Format-BootOrderIndices $H.Fw.Order) + '；第一项: ' + $H.Fw.FirstDesc) }
    if (@($H.Fw.OldReBar).Count -gt 0) { Ln ('  旧 Gen2 ReBAR 启动项: ' + ((@($H.Fw.OldReBar) | ForEach-Object { $_.Name }) -join ', ')) }
  } elseif ($H.Admin) {
    Ln ('  固件启动项: [注意] ' + $H.Fw.Error)
  }
  foreach ($b in $H.Blockers) { Ln ('  [阻塞] ' + $b) 'Red' }
  foreach ($w in $H.Warnings) { Ln ('  [注意] ' + $w) 'Yellow' }
  if ($H.DiskStyle -eq 'MBR') {
    Ln ''
    Ln '  ---- MBR 系统盘：先转 GPT（本方案硬门槛）----' 'Yellow'
    Ln '  1) 先备份重要数据；暂停/关闭 BitLocker（记下恢复密钥）——改引导可能索要恢复密钥。' 'Yellow'
    Ln '  2) 运行 维护工具\MBR转GPT.cmd（封装微软 mbr2gpt）：先预检 + /validate；校验不过不改盘。不要直接在磁盘管理里强删分区。' 'Yellow'
    Ln '  3) 若系统盘 >3 个分区、C: 剩余空间不足或 BitLocker 开着，预检会拒绝；先按提示处理，别强行转换。' 'Yellow'
    Ln '  4) 转换完成后重启进 BIOS：关闭 CSM/Legacy，引导模式改 UEFI，Secure Boot 保持关闭；否则可能起不来。' 'Yellow'
    Ln '  5) 回到 Windows 后重跑 一键解锁40HX.bat；体检会确认系统盘已 GPT。' 'Yellow'
  }
}

function Get-Verdict {
  param($H)
  $ok = $true
  $parts = New-Object System.Collections.ArrayList
  $rebarOn = ($H.Bar1 -eq 8192)
  if (-not $H.DevOk) { $ok = $false; [void]$parts.Add('未检测到 40HX 设备') }
  if ($H.DriverMissing) { $ok = $false; [void]$parts.Add('NVIDIA 驱动没起来（SS0/PCIe 读不到不能当 EFI 没跑）') }
  if ($H.Unlocked -eq $true) { [void]$parts.Add('算力 已解锁') } elseif ($H.Unlocked -eq $false) { $ok = $false; if ($H.DriverMissing) { [void]$parts.Add('算力 未确认（驱动没起来）') } else { [void]$parts.Add('算力 未解锁') } } else { $ok = $false; [void]$parts.Add('算力 读不到') }
  $pcieMode = Get-PcieTargetMode $H
  $needGen = if ($pcieMode -eq 'gen3') { 3 } else { 2 }
  if ($H.PcieMax -ge $needGen) { [void]$parts.Add('PCIe 最大 Gen' + $H.PcieMax + $(if ($H.LinkWidth -gt 0) { ' x' + $H.LinkWidth } else { '' })) } elseif ($H.PcieMax -ge 1) { $ok = $false; [void]$parts.Add('PCIe 最大 Gen' + $H.PcieMax + '（未到 Gen' + $needGen + '）') } else { $ok = $false; [void]$parts.Add('PCIe 速率读不到') }
  if ($rebarOn) { [void]$parts.Add('ReBAR 8 GiB 已开') } elseif ($H.Bar1 -eq 64) { [void]$parts.Add('ReBAR 未开（BAR1 64 MiB，可选功能）') } elseif ($H.Bar1 -gt 0) { [void]$parts.Add('BAR1 ' + $H.Bar1 + ' MiB') } else { [void]$parts.Add('BAR1 读不到') }
  if ($pcieMode -eq 'unknown') { $ok = $false; [void]$parts.Add('PCIe 模式读不到（未部署或任务动作/0x5 不一致）') }
  elseif (Test-PciePolicy $H $pcieMode) { [void]$parts.Add('PCIe ' + $(if ($pcieMode -eq 'gen2') { 'Gen2 兼容模式就绪' } else { 'Gen3 新机制就绪（无登录任务/无 0x5）' })) }
  else { $ok = $false; [void]$parts.Add('PCIe ' + $(if ($pcieMode -eq 'gen2') { 'Gen2 兼容模式不完整（GEN2.CFG/任务/0x5）' } else { 'Gen3 新机制有旧策略残留（GEN2.CFG/0x5）' })) }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') { $ok = $false; [void]$parts.Add('设备状态码 ' + $H.DevCode) }
  if ($H.EspBad.Count -gt 0) { $ok = $false; [void]$parts.Add('ESP EFI 与包内 v3.2.1 不一致') }
  if (@($H.Blockers).Count -gt 0) { $ok = $false; [void]$parts.Add('体检阻塞 ' + @($H.Blockers).Count + ' 项') }
  $sum = ($parts -join ' ／ ')
  if ($ok) {
    $linkTxt = 'PCIe 最大 Gen' + $H.PcieMax + $(if ($H.LinkWidth -gt 0) { ' x' + $H.LinkWidth } else { '' })
    if ($rebarOn) { $head = '全绿 -- 算力满血 + ' + $linkTxt + ' + ReBAR 8 GiB' }
    else { $head = '全绿 -- 算力满血 + ' + $linkTxt + '（ReBAR 未开，属可选功能）' }
  } else { $head = if (@($H.Blockers).Count -gt 0) { '存在体检阻塞项（按上面红字处理）' } else { '存在异常或未测全（按上面体检里的红字/黄字处理）' } }
  return @{ Ok = $ok; Text = ($head + '  [' + $sum + ']') }
}
function Show-Verdict {
  param($H)
  $v = Get-Verdict $H
  Ln ''
  Ln '==== 结论 ====' 'Cyan'
  if ($v.Ok) { Ln ('  ' + $v.Text) 'Green' } else { Ln ('  ' + $v.Text) 'Yellow' }
}
function Show-SetupHints {
  param($H)
  $must = New-Object System.Collections.ArrayList
  $nice = New-Object System.Collections.ArrayList
  if ($H.SecureBoot -eq $true) { [void]$must.Add('Secure Boot = 开着 → v3 解锁 EFI 未签名，固件不会执行：BIOS 里 Security → Secure Boot = Disabled') }
  if ($H.BitLocker -match '(?i)^(on|1)$') { [void]$must.Add('BitLocker = 开着 → 先在 Windows 里暂停/关闭 BitLocker，避免改启动项后索要恢复密钥') }
  if ($H.FwType -notmatch '(?i)UEFI') { [void]$must.Add('固件不是 UEFI 模式 → BIOS 里关 CSM，系统盘必须是 GPT') }
  if ($H.DiskStyle -eq 'MBR') { [void]$must.Add('系统盘是 MBR' + $H.DiskLabel + ' → 先用 维护工具\MBR转GPT.cmd 转 GPT（先备份/暂停 BitLocker；转换后重启进 BIOS 关闭 CSM/改 UEFI；否则可能无法启动）') }
  elseif ($H.DiskStyle -ne 'GPT') { [void]$nice.Add('读不到系统盘分区样式 → 请自行确认是 GPT；MBR 必须先转 GPT') }
  if (-not $H.GpuDetected) { [void]$must.Add('没检测到 CMP 40HX → 插紧/换槽；无驱动时设备管理器也可能显示状态码 28，先确认设备在位') }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    if ($H.DevCode -eq '28') { [void]$nice.Add('设备状态码 = 28（还没有匹配驱动）' + $(if ($H.IsSwapped) { ' → 官方模式：装好官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）后再次运行 一键解锁40HX.bat；如果已安装旧驱动，请先用 DDU 清理' } else { ' → 首次部署可以继续；冷启动后安装 1F0B 魔改驱动，再运行 一键解锁40HX.bat，PCIe 策略和显示会在收尾时配置' })) }
    else { [void]$must.Add('设备状态码 = ' + $H.DevCode + '（43 = 驱动没起来）→ 设备管理器里「禁用设备→启用设备」，再【完全关机】再开机') }
  }
  if ($H.DriverMissing -and $H.DevCode -ne '28') { [void]$nice.Add('nvidia-smi 看不到显卡（NVIDIA 驱动没起来）→ 首次部署可以继续；冷启动后安装与当前设备 ID 匹配的驱动（原生 1F0B 用 1F0B 魔改驱动；官方模式装官方驱动），再运行本入口完成 PCIe/显示收尾；驱动没起来时 unlocked=false/PCIe 读不到不能当 EFI 没跑的证据') }
  if ($H.EspBad.Count -gt 0) { [void]$must.Add('ESP 上的解锁 EFI 与包内 v3.2.1 不一致（' + ($H.EspBad -join '，') + '）→ 用一键解锁40HX.bat重新部署本包覆盖两条路径；只跑「恢复GEN2或GEN3」会因 EFI 校验不一致而失败；混用过旧包/第三方解锁工具的先停用并清理') }
  if ($H.IsSwapped) { [void]$nice.Add('当前是官方驱动 + DEVID 模式（' + $H.DevId + '）；需要解锁 DP、DVI 输出口的，再次运行 一键解锁40HX.bat 自动收尾（会关闭 GSP）') }
  elseif ($H.GpuDetected) { [void]$nice.Add('想改用官方驱动（不再用魔改驱动）：先运行 维护工具\一键卸载.cmd → 完全关机 → 再双击 一键解锁40HX.bat 并选官方驱动路线；先把显示器接核显/备用输出，换 ID 后安装官方驱动（40HX 仍为 1F0B 时，官方路线部署末尾会自动卸载旧显示驱动）') }
  if ($H.GpuDetected) { [void]$nice.Add('需要 DP、DVI 显示输出：首次部署时选择启用显示，装好当前模式对应驱动后再次运行 一键解锁40HX.bat 自动收尾；已收尾后要补开/重做显示，运行 维护工具\重新启用或补做显示输出.cmd（会关闭 GSP）') }
  if ($H.Above4G.State -eq 'no') { [void]$nice.Add('Above 4G Decoding 无证据 → 想开 ReBAR 就先在 BIOS 打开 Above 4G memory/Crypto Currency mining（必要时关 CSM）') }
  if ($H.Above4G.State -eq 'unknown') { [void]$nice.Add('Above 4G Decoding 读不到 → 首次部署默认不勾选 ReBAR（更稳）；想强制开启可在勾选菜单里勾上 ReBAR（体检不满足会要求输入 FORCE），或先确认 BIOS 已开 Above 4G') }
  if ($H.Above4G.State -eq 'yes' -and $H.Bar1 -ne 8192) { [void]$nice.Add('（只在想开 ReBAR 8 GiB 时需要）BIOS 里除了 Above 4G Decoding，还要打开 Re-Size BAR Support（微星 Z370-A PRO 实测：只开 Above 4G 时 64 位 MMIO 窗口只有约 2 GiB，放不下 8 GiB BAR1，EFI 会回滚）；只想用算力+PCIe 可以忽略这条') }
  if ($H.Fw.MainViaBootmgrPath) { [void]$nice.Add('当前 BootOrder 第一项（Windows Boot Manager）的固件启动项路径指向 40HX EFI（BIOS 不认自定义启动项的 workaround）；Windows 更新/BCD 重置后需重新设置该路径') }
  else { [void]$nice.Add('装完第一次开机必须看到 40HX 跑码界面；没看到就检查：启动顺序里 40HX Unlock 第一、CSM 关、Fast Boot 关') }
  [void]$nice.Add('新版 PCIe：Gen3 新机制无登录任务/无 0x5，自动升速依赖随包零售 RTX 2070 显示 profile；Gen2 兼容特殊模式（GEN2.CFG + Gen2 登录任务 + Gen2Win Rebind 重训）在收尾阶段配置')
  if ($must.Count -eq 0 -and $nice.Count -eq 0) { return }
  Ln ''
  Ln '---- 设置项体检（[必改] 先处理；[建议] 可按提示处理）----' 'Cyan'
  foreach ($m in $must) { Ln ('  [必改] ' + $m) 'Red' }
  foreach ($n in $nice) { Ln ('  [建议] ' + $n) 'Yellow' }
  Ln '  → [必改] 处理后重跑本入口；[建议] 可按提示继续'
}

function Test-InstallOption {
  param([string]$Pick)
  return ($Pick -in @('1','2','4','5'))
}
function Test-RebarOption {
  param([string]$Pick)
  return ($Pick -in @('1','2'))
}
function Test-DevidOption {
  param([string]$Pick)
  return ($Pick -in @('2','5'))
}
function Test-NativeOption {
  param([string]$Pick)
  return ($Pick -in @('1','4'))
}

function Get-Advice {
  param($H)
  if (-not $H.Admin) { return @{ Recommended = 'r'; Why = '当前不是管理员：先体检可以，安装请双击 一键解锁40HX.bat 自动提权。' } }
  if ($H.DiskStyle -eq 'MBR') { return @{ Recommended = 'r'; Why = '系统盘是 MBR' + $H.DiskLabel + ' → 先用 维护工具\MBR转GPT.cmd 转 GPT（先备份/暂停 BitLocker；转换后重启进 BIOS 关闭 CSM/改 UEFI），再回来重跑本入口。' } }
  if ($H.DiskStyle -ne 'GPT') { return @{ Recommended = 'r'; Why = '读不到系统盘分区样式 → 请先确认是 GPT；如果是 MBR，先跑 维护工具\MBR转GPT.cmd（见 README/排查指引）。' } }
  if ($H.IsSwapped -and $H.DevOk -and $H.DevCode -eq '28') {
    return @{ Recommended = 'r'; Why = 'DEVID 已换 ID（' + $H.DevId + '）但还没有匹配驱动 → 安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）；已换 ID 后官方路线不会自动卸载现有显示驱动，旧驱动残留请先用 DDU 清理；装好后再次运行 一键解锁40HX.bat 自动收尾。' }
  }
  if ($H.IsSwapped -and $H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    return @{ Recommended = 'r'; Why = '设备状态码 = ' + $H.DevCode + ' → 先修设备/驱动；装好官方驱动后再次运行 一键解锁40HX.bat 自动收尾。' }
  }
  if ($H.IsSwapped -and -not $H.DriverMissing -and $H.EspBad.Count -eq 0) {
    return @{ Recommended = '3'; Why = 'DEVID 已换 ID（' + $H.DevId + '，官方驱动）：运行 维护工具\恢复GEN2或GEN3.cmd 按当前模式清理/修复 Windows 侧 PCIe（Gen3 新机制或 Gen2 兼容特殊模式），不重装 EFI/驱动；若当前是 Gen3 且遇到 0x40/蓝屏，启动时选原 Windows Boot Manager（不跑码；不要选 UEFI 设备项或 40HX Unlock）、进系统后运行 维护工具\切换PCIe模式为GEN2.cmd。' }
  }
  if ($H.DevOk -and $H.DevCode -eq '28' -and -not $H.IsSwapped) {
    return @{ Recommended = 'r'; Why = '设备状态码 = 28（还没有匹配驱动）：首次部署可以继续；冷启动后安装 1F0B 魔改驱动，再次运行 一键解锁40HX.bat 完成 PCIe/显示收尾。' }
  }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    return @{ Recommended = 'r'; Why = '设备管理器状态码 = ' + $H.DevCode + '（43 = 驱动没起来）→ 先按上面提示修好（设备管理器禁用→启用设备 / 完全关机再开机）再装。' }
  }
  if ($H.DriverMissing) {
    return @{ Recommended = 'r'; Why = 'nvidia-smi 看不到显卡（NVIDIA 驱动没起来）→ 首次部署可以先进行；冷启动后安装与当前设备 ID 匹配的驱动（原生 1F0B 用 1F0B 魔改驱动，官方模式装官方驱动），再运行 一键解锁40HX.bat 完成 PCIe/显示收尾；驱动没起来时 unlocked=false/PCIe 读不到不能当 EFI 没跑的证据。' }
  }
  if ($H.Blockers.Count -gt 0) {
    return @{ Recommended = 'r'; Why = '体检有阻塞项（见上面红字）→ 先处理干净再装；最常见是 Secure Boot 没关。' }
  }
  if ($H.EspBad.Count -gt 0) {
    $m = if ($H.IsSwapped) { if ($H.Bar1 -eq 8192) { '2' } else { '5' } } else { if ($H.Bar1 -eq 8192) { '1' } else { '4' } }
    return @{ Recommended = $m; Why = 'ESP 上的解锁 EFI 与包内 v3.2.1 不一致（' + ($H.EspBad -join '，') + '）→ 用一键解锁40HX.bat重新部署覆盖两条 EFI 路径；只跑 恢复GEN2或GEN3 会因 EFI 校验不一致而失败。' }
  }
  if ($H.Bar1 -eq 8192) {
    return @{ Recommended = '1'; Why = '本机 ReBAR 现在就开着（BAR1=8192 MiB）→ 首次部署会默认勾上 ReBAR；不需要可取消勾选。' }
  }
  if ($H.Above4G.State -eq 'yes') {
    return @{ Recommended = '1'; Why = '有 Above 4G 证据（4G 以上有 MMIO 窗口）→ 首次部署会默认勾上 ReBAR；Gen3 若遇蓝屏/掉卡请取消勾选 Gen3（改用 Gen2）。' }
  }
  if ($H.Above4G.State -eq 'no') {
    return @{ Recommended = '4'; Why = '没看到 4G 以上窗口（Above 4G Decoding 很可能没开）→ 首次部署默认不勾选 ReBAR；要用 ReBAR 先到 BIOS 打开 Above 4G Decoding，再在勾选菜单里勾上（会要求输入 FORCE）。' }
  }
  return @{ Recommended = '4'; Why = 'Above 4G 读不到（未知）+ 没发现阻塞项 → 首次部署默认不勾选 ReBAR（更稳）；想强制开启可先确认 BIOS 已开 Above 4G，再在勾选菜单里勾上。' }
}
# ---------------------------------------------------------------------------
# 安装 / 修复 / 撤销 / 卸载
# ---------------------------------------------------------------------------
function Invoke-Install {
  param($H, [string]$Pick)
  if ($H.DiskStyle -eq 'MBR') {
    Bad ('系统盘是 MBR' + $H.DiskLabel + '：本方案要求 GPT + UEFI，不能直接安装（-Force 也不会绕过）→ 先用 维护工具\MBR转GPT.cmd 转 GPT')
    return $false
  }
  if (-not (Test-Hash $script:CustomEfi $script:Expected.CustomEfi)) {
    Bad 'payload\gen3\files\40HXUNLK.EFI 缺失或哈希不符 → 不能安装（-Force 也不会绕过）'
    return $false
  }
  if ($H.Blockers.Count -gt 0 -and -not $Force) {
    Bad '体检有阻塞项，未开始安装'
    foreach ($b in $H.Blockers) { Bad ('  ' + $b) }
    return $false
  }
  if ($DryRun) {
    Info ('[DryRun] 将执行 40HXInstaller.exe -y -lang zh -efi '+ $script:EfiArg + '（上游新机制：不写 PCIe 策略/登录任务；' + $(if ($script:PcieMode -eq 'gen2') { 'Gen2 兼容特殊模式留到收尾阶段配置' } else { 'Gen3 走 EFI 解锁 + 随包零售 RTX 2070 显示 profile 自动升速' }) + '）' + $(if (Test-RebarOption $Pick) { '，然后 -rebar -lang zh -efi ' + $script:EfiArg } else { '，然后 -norebar -lang zh -efi ' + $script:EfiArg }) + $(if (Test-DevidOption $Pick) { '，然后 -devid-swap -lang zh -efi ' + $script:EfiArg } else { '，然后 -nodevid-swap -lang zh -efi ' + $script:EfiArg }) + $(if ($script:AudioWanted) { '，然后 -audio -lang zh -efi ' + $script:EfiArg } else { '，然后 -noaudio -lang zh -efi ' + $script:EfiArg }))
    if ($H.DisplayOn -or $H.DisplayManaged) { Info '[DryRun] 显示输出已启用或检测到上游显示备份：实际执行时会先调用 -display-disable，再写入 DEVID 策略' }
    Info ('[DryRun] 将把工具复制到 ' + $script:StableDir + '，并清理旧 Gen2 ReBAR 启动项/任务')
    return $true
  }
  # 先清理/备份旧自研残留；清理失败必须在任何 EFI/DEVID 写入之前停止。
  $legacyClean = Remove-LegacyReBarEntries
  if (-not $legacyClean) { Bad '旧 Gen2 ReBAR 启动项清理/备份失败 → 未开始安装（未改 EFI/DEVID）'; return $false }
  $taskClean = Remove-LegacyTasks
  if (-not $taskClean) { Bad '旧 Gen2 任务清理/备份失败 → 未开始安装（未改 EFI/DEVID）'; return $false }
  if (-not (Invoke-Gen2CompatScript 'Remove')) { Bad '旧 Gen2 兼容重训任务/组件清理失败 → 未开始安装（未改 EFI/DEVID）'; return $false }
  if (-not (Install-StableTools)) { return $false }
  Info '安装不检查/不改 GSP；首次部署会询问是否启用显示输出，收尾按该选择启用（启用时会按上游要求关 GSP）'
  [void](Ensure-FastStartupOff)

  $inst = $script:StableInstaller
  $r = Invoke-Vendor -Exe $inst -Arguments @('-y', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec $MainTimeoutSec -Tag '安装'
  if ($r.StartFailed -and (Test-Path -LiteralPath $script:InstallerSrc)) {
    Wr '稳定副本无法启动（Access is denied？）→ 改用包内 payload\gen3\40HXInstaller.exe 重试'
    $inst = $script:InstallerSrc
    $r = Invoke-Vendor -Exe $inst -Arguments @('-y', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec $MainTimeoutSec -Tag '安装(源包)'
  }
  $pcieLabel = if ($script:PcieMode -eq 'gen2') { 'Gen2-only' } else { 'Gen3' }
  if ($r.Code -ne 0) {
    Bad ('v3 安装器失败（exit=' + $r.Code + '）')
    if ($script:PcieMode -eq 'gen2') {
      $off = Invoke-Vendor -Exe $inst -Arguments @('-gen3-disable', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 300 -Tag '撤销Gen3策略'
      if ($off.Code -eq 0) { Wr '安装失败后已移除 Gen3 任务和 RMPcieLinkSpeed=0x5，避免下次登录强上 Gen3' }
      else { Wr ('安装失败后撤销 Gen3 策略也失败（exit=' + $off.Code + '）→ 请立即运行 维护工具\切换PCIe模式为GEN2.cmd 或上游 -gen3-disable') }
    }
    return $false
  }
  Ok 'v3.2.1 安装器已完成 EFI 基础部署（PCIe 新机制；Gen2 兼容模式留到收尾）'
  if (Test-RebarOption $Pick) {
    $rr = Invoke-Vendor -Exe $inst -Arguments @('-rebar', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'ReBAR'
    if ($rr.Code -ne 0) { Bad ('启用 ReBAR 失败（exit=' + $rr.Code + '）'); return $false }
    Ok '已启用 v3 ReBAR（REBAR.CFG 策略）'
  } else {
    $rr = Invoke-Vendor -Exe $inst -Arguments @('-norebar', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag '关闭ReBAR'
    if ($rr.Code -ne 0) { Bad ('关闭 ReBAR 失败（exit=' + $rr.Code + '）；无法确认 ReBAR 已关，未完成'); return $false }
    Ok '已关闭 ReBAR（BAR1 保持原生 64 MiB）'
  }
  if ($script:PcieMode -eq 'gen3') {
    $g2off = Invoke-Vendor -Exe $inst -Arguments @('-gen2-disable', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 300 -Tag '清理Gen2兼容'
    if ($g2off.Code -ne 0) { Bad ('清理 Gen2 兼容策略失败（exit=' + $g2off.Code + '）；无法确认已回到 Gen3 新机制'); return $false }
    Ok '已清理 Gen2 兼容模式（GEN2.CFG/登录任务）；本次采用 Gen3 新机制'
  }

  $entryOk = Repair-BootChain -Tag 'deploy'
  if (-not $entryOk) { Bad '自写启动链修复失败（见上面）' }
  if ($entryOk) { $entryOk = Ensure-MainEntryFirst }
  # 成功装完后，顺手清掉旧版本留在 C:\ProgramData\CMP40HXGen3 根目录的副本
  # （新版稳定副本在 ...\app；根目录里的旧文件可能是上次失败留下的）
  try {
    $legacyRoot = Split-Path -Parent $script:StableDir
    if ($legacyRoot) {
      foreach ($oldName in @('40HXInstaller.exe', '40HXCheck.exe', '40HXUninstaller.exe', '40HXUNLK.EFI', 'files')) {
        $oldPath = Join-Path $legacyRoot $oldName
        if (Test-Path -LiteralPath $oldPath) {
          Remove-Item -LiteralPath $oldPath -Recurse -Force -ErrorAction SilentlyContinue
        }
      }
    }
  } catch { }
  if (-not $entryOk) { Bad '没能确认 40HX Unlock 启动项/引导顺序（见上面）' }
  if (-not $entryOk) { return $false }
  if ($H.DisplayOn -or $H.DisplayManaged) {
    Info '检测到显示输出已启用或上游显示备份；v3.2.1 写入 DEVID 策略前必须先还原显示设置（-display-disable）'
    $dd = Invoke-Vendor -Exe $inst -Arguments @('-display-disable', '-lang', 'zh', '-silent') -TimeoutSec 300 -Tag '还原显示设置'
    if ($dd.Code -ne 0) { Bad ('还原显示设置失败（exit=' + $dd.Code + '）；请先用 维护工具\关闭显示输出.cmd（-display-disable）处理显示设置，再切换 ID'); return $false }
    Ok '显示设置已还原（-display-disable 已完成）；装好驱动后再次运行本入口，收尾会按首次选择重新启用显示'
  }
  if (Test-DevidOption $Pick) {
    $rd = Invoke-Vendor -Exe $inst -Arguments @('-devid-swap', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'DEVID'
    if ($rd.Code -ne 0) { Bad ('启用 DEVID 换 ID 失败（exit=' + $rd.Code + '）'); return $false }
    Ok 'DEVID 换 ID 已启用（DEVID.CFG=1；36 SM → 1F07 RTX 2070 / 34 SM → 1F06 RTX 2060 SUPER）'
  } else {
    $rd = Invoke-Vendor -Exe $inst -Arguments @('-nodevid-swap', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag '关闭DEVID'
    if ($rd.Code -ne 0) { Bad ('关闭 DEVID 换 ID 失败（exit=' + $rd.Code + '）；原生 1F0B 模式未完成'); return $false }
    Ok 'DEVID 换 ID 已关闭（DEVID.CFG=0；保持/回到原生 1F0B）'
  }
  if (-not (Invoke-AudioApply)) { return $false }
  $finalChainOk = Repair-BootChain -Tag 'deploy-post'
  if (-not $finalChainOk) { Bad '部署末尾启动链回读/修复失败（见上面）'; return $false }
  if (-not (Ensure-MainEntryFirst)) { Bad '部署末尾启动链核对失败'; return $false }
  if ($script:PcieMode -eq 'gen2') {
    Info 'Gen2 兼容特殊模式：在冷启动前写回 GEN2.CFG、Gen2 登录任务和 Gen2Win Rebind 重训任务'
    if (-not (Set-Gen2CompatPolicy)) { Bad '部署末尾写入 Gen2 兼容策略失败；本次未完成，修正后重新部署'; return $false }
  }
  $modeLabel = if (Test-DevidOption $Pick) { '官方驱动 DEVID 换 ID' } else { '原生 1F0B' }
  Add-Ran ('算力 + ' + $(if (Test-RebarOption $Pick) { 'ReBAR 8 GiB' } else { '不启用 ReBAR' }) + ' + ' + $modeLabel + ' + 音频' + $(if ($script:AudioWanted) { '开启' } else { '关闭' }) + '（PCIe ' + $pcieLabel + ' 策略待收尾）')
  return $true
}

function Invoke-Gen2CompatScript {
  param([ValidateSet('Install','Remove')][string]$Action)
  $compat = Join-Path $script:ScriptDir 'Gen2兼容任务.ps1'
  if (-not (Test-Path -LiteralPath $compat -PathType Leaf)) { Wr ('缺少 Gen2 兼容任务脚本: ' + $compat); return $false }
  $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $compat -Action $Action 2>&1
  $rc = $LASTEXITCODE
  if ($out) { $out | ForEach-Object { Ln ([string]$_) 'Gray' } }
  if ($rc -ne 0) { Wr ('Gen2 兼容任务 ' + $Action + ' 失败（exit=' + $rc + '）'); return $false }
  return $true
}

function Set-Gen2CompatPolicy {
  # 写入 GEN2.CFG、Gen2 登录任务和 Gen2Win Rebind 重训任务，并核对策略无 0x5。
  # 部署末尾与收尾修复共用；冷启动前必须有 GEN2.CFG，避免 Gen2 用户先按 Gen3 路径启动一次。
  $inst = $script:StableInstaller
  if (-not (Test-Path -LiteralPath $inst -PathType Leaf)) { $inst = $script:InstallerSrc }
  $r = Invoke-Vendor -Exe $inst -Arguments @('-gen2-enable', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'Gen2兼容策略'
  if ($r.StartFailed -and (Test-Path -LiteralPath $script:InstallerSrc)) {
    Wr '稳定副本无法启动 → 改用包内 40HXInstaller.exe 重试'
    $inst = $script:InstallerSrc
    $r = Invoke-Vendor -Exe $inst -Arguments @('-gen2-enable', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'Gen2兼容策略(源包)'
  }
  $script:Gen2InstallerUsed = $inst
  if ($r.Code -ne 0) { Bad ('启用 Gen2 兼容策略失败（exit=' + $r.Code + '）'); return $false }
  $regNow = (Get-RegState).RMPcie
  if ($regNow -match '(?i)0x5') { Bad ('RMPcieLinkSpeed 当前为 ' + $regNow + '（Gen2 兼容模式必须清除 0x5）'); return $false }
  $taskActNow = ''
  $taskNow = $false
  try {
    $taskObj = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($taskObj) { $taskNow = $true; $taskActNow = ((@($taskObj.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ') }
  } catch { }
  if (-not $taskNow) { Bad 'Gen2 登录任务仍未注册'; return $false }
  if ($taskActNow -notmatch '(?i)-gen2-only') { Bad ('PCIe 登录任务动作不是 Gen2-only: ' + $taskActNow); return $false }
  Ok 'GEN2.CFG=1 + Gen2 登录任务已就绪（无 0x5）'
  if (-not (Invoke-Gen2CompatScript 'Install')) { Bad 'Gen2 兼容重训任务安装失败'; return $false }
  $bind = $null
  try { $bind = Get-ScheduledTask -TaskName 'Gen2Win Rebind' -ErrorAction SilentlyContinue } catch { }
  if (-not $bind) { Bad 'Gen2Win Rebind 重训任务未注册'; return $false }
  Ok 'Gen2 兼容重训任务已安装并确认（Gen2Win Rebind，登录后约 30 秒运行）'
  return $true
}

function Invoke-NvapiPcieTrain {
  param([ValidateSet('gen2','gen3')][string]$Mode)
  $nv = Join-Path $script:ScriptDir 'NVAPI-PCIe训练.ps1'
  if (-not (Test-Path -LiteralPath $nv -PathType Leaf)) { Wr ('缺少 NVAPI 训练脚本: ' + $nv); return -1 }
  $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { Wr ('找不到 Windows PowerShell: ' + $psExe); return -1 }
  $global:LASTEXITCODE = -1
  $out = & $psExe -NoProfile -ExecutionPolicy Bypass -File $nv -Mode $Mode 2>&1
  $rc = $global:LASTEXITCODE
  if ($out) { $out | ForEach-Object { Ln ([string]$_) 'Gray' } }
  return $rc
}

function Invoke-RepairPcie {
  param($H, [string]$Mode = 'gen3')
  if ($Mode -notin @('gen2','gen3')) { Bad ('未知 PCIe 模式: ' + $Mode); return $false }
  $label = if ($Mode -eq 'gen2') { 'Gen2 兼容模式' } else { 'Gen3 新机制' }
  if ($H.DiskStyle -eq 'MBR') {
    Bad ('系统盘是 MBR' + $H.DiskLabel + '：本方案要求 GPT + UEFI，不能只修 Windows 侧 PCIe（-Force 也不会绕过）→ 先用 维护工具\MBR转GPT.cmd 转 GPT')
    return $false
  }
  if (-not (Test-Hash $script:CustomEfi $script:Expected.CustomEfi)) {
    Bad 'payload\gen3\files\40HXUNLK.EFI 缺失或哈希不符 → 不能修复（-Force 也不会绕过）'
    return $false
  }
  if ($H.Blockers.Count -gt 0 -and -not $Force) {
    Bad '体检有阻塞项，未开始修复'
    foreach ($b in $H.Blockers) { Bad ('  ' + $b) }
    return $false
  }
  if (-not $H.Fw.Available) { Bad ('无法读取固件启动项，不能只修 PCIe: ' + $H.Fw.Error); return $false }
  if (-not $H.Fw.Main) {
    Bad '没有 40HX Unlock 启动项：PCIe 解锁必须先由 v3 EFI 执行，请先运行 一键解锁40HX.bat 重新部署 v3.2.1'
    return $false
  }
  if ($DryRun) {
    if ($Mode -eq 'gen2') { Info ('[DryRun] 将执行 40HXInstaller.exe -gen2-enable -lang zh -efi ' + $script:EfiArg + '（写 GEN2.CFG=1 + Gen2 登录任务），并安装 Gen2Win Rebind 重训任务') }
    else { Info ('[DryRun] 将执行 -gen3-disable / -gen2-disable 清理旧 PCIe 策略（任务/0x5/GEN2.CFG），并移除 Gen2Win Rebind 重训任务；不写新任务') }
    return $true
  }
  if (-not (Install-StableTools)) { return $false }
  $inst = $script:StableInstaller
  if ($Mode -eq 'gen2') {
    if (-not (Set-Gen2CompatPolicy)) { return $false }
    if ($script:Gen2InstallerUsed) { $inst = $script:Gen2InstallerUsed }
    $r2 = Invoke-Vendor -Exe $inst -Arguments @('-gen2-only', '-silent', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 300 -Tag '立即Gen2'
    if ($r2.Code -eq 0) {
      Ok '本次开机已请求 Gen2（只请求到 Gen2，不请求 Gen3）'
    } else {
      Wr ('本次开机暂时没请求到 Gen2（exit=' + $r2.Code + '）；下次冷启动/登录后任务会重试；不要改用 -gen3 重试')
      $nvRc = Invoke-NvapiPcieTrain -Mode $Mode
      if ($nvRc -eq 0) {
        Ok '安装器请求未成功，已由 NVAPI 先进入 P8 补训：Gen2 请求成功（不改策略/任务）'
      } elseif ($nvRc -eq 5) {
        Ok '安装器请求未成功，但链路已是 Gen2（NVAPI 只读确认，无需补训；不改策略/任务）'
      } elseif ($nvRc -eq 3) {
        Wr 'PCIe 请求已暂停：先彻底断电，再按 排查指引.md 清除暂停记录后重试；本次未再发速率请求'
      } elseif ($nvRc -eq 4) {
        Wr '另一个 PCIe 训练/操作正在运行，本次未重复请求；等它结束后看状态检查结果'
      } else {
        Wr ('NVAPI P8 补训也未成功（exit=' + $nvRc + '）；保留上面的提示，登录任务仍会按原方式重试')
      }
    }
    Add-Ran '只修复 PCIe（Gen2 兼容模式）的 Windows 侧设置'
    return $true
  }
  $cleanups = @(
    @('-gen3-disable', '清理旧Gen3策略'),
    @('-gen2-disable', '清理Gen2兼容')
  )
  foreach ($cu in $cleanups) {
    $flag = $cu[0]; $tag = $cu[1]
    $c = Invoke-Vendor -Exe $inst -Arguments @($flag, '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 300 -Tag $tag
    if ($c.StartFailed -and (Test-Path -LiteralPath $script:InstallerSrc)) {
      $inst = $script:InstallerSrc
      $c = Invoke-Vendor -Exe $inst -Arguments @($flag, '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 300 -Tag ($tag + '(源包)')
    }
    if ($c.Code -ne 0) { Bad ($tag + ' 失败（exit=' + $c.Code + '）'); return $false }
  }
  if (-not (Invoke-Gen2CompatScript 'Remove')) { Bad '移除 Gen2 兼容重训任务失败'; return $false }
  Ok 'PCIe Gen3 新机制已就绪：无登录任务、无 RMPcieLinkSpeed=0x5、无 GEN2.CFG'
  if (-not $H.DisplayOn -and -not $script:DisplayWanted) {
    Wr '自动 Gen3 依赖随包零售 RTX 2070 显示 profile（当前未启用显示输出）：EFI 仍解锁 Gen3 能力；需要 Gen3 时请启用显示或登录后手动请求'
  }
  Add-Ran '只修复 PCIe（Gen3 新机制）的 Windows 侧设置'
  return $true
}

function Invoke-UndoReBar {
  param($H)
  if (-not $H.Admin) { Bad '撤销 ReBAR 需要管理员权限'; return $false }
  if ($DryRun) { Info ('[DryRun] 将执行 40HXInstaller.exe -norebar -lang zh -efi ' + $script:EfiArg + '，并清理旧 Gen2 ReBAR 启动项'); return $true }
  if (-not (Remove-LegacyReBarEntries)) { Bad '旧 Gen2 ReBAR 启动项清理/备份失败 → 未执行撤销（未改 ReBAR）'; return $false }
  if (-not (Remove-LegacyTasks)) { Bad '旧 Gen2 任务清理/备份失败 → 未执行撤销（未改 ReBAR）'; return $false }
  $ok = $true
  $inst = Get-BestInstaller
  if ($inst) {
    $r = Invoke-Vendor -Exe $inst -Arguments @('-norebar', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag '撤销ReBAR'
    if ($r.Code -ne 0) { Bad ('v3 -norebar 失败（exit=' + $r.Code + '）；无法确认 ReBAR 已撤销'); $ok = $false }
    else { Ok '已关闭 v3 ReBAR（REBAR.CFG / BCD 策略已清除）' }
  } else { Wr '找不到有效的 v3 安装器，跳过关 ReBAR 策略'; $ok = $false }
  Add-Ran '撤销 ReBAR（算力和 PCIe 保留）'
  return $ok
}

function Invoke-Uninstall {
  param($H)
  if (-not $H.Admin) { Bad '卸载需要管理员权限'; return $false }
  if (-not $Yes -and -not $DryRun) {
    Ln ''
    Ln '卸载会移除：' 'White'
    Ln '  · 解锁 EFI、固件启动项' 'Gray'
    Ln '  · 算力 / PCIe 设置、ReBAR 策略、旧 Gen2 任务和驱动' 'Gray'
    Ln '  · 旧 Gen2 ReBAR 启动项（备份后清理）' 'Gray'
    Ln '  · 官方驱动 + DEVID 模式的 DEVID.CFG（下次开机回到 1F0B，需重装 1F0B 驱动）' 'Gray'
    Ln '  · 已启用的显示输出（安装器会尝试恢复）' 'Gray'
    Ln '卸载后必须完全关机再开机（不是重启）。' 'Yellow'
    Write-ActionBand '>> 确认卸载：输入 YES 后回车        其它任意键 = 取消'
    $ans = Read-Host '  >'
    if ($ans -ne 'YES') { Ln '已取消，什么都没改。' 'Yellow'; $script:UninstallAborted = $true; return $false }
  }
  if ($DryRun) { Info '[DryRun] 将调用 40HXInstaller.exe -uninstall -y -lang zh 并清理旧 Gen2 任务'; return $true }
  if (-not (Remove-SelfBootChain -Tag 'uninstall-pre')) {
    Bad '未能先清理/恢复自写启动项（避免删掉 EFI 后启动项仍指向它）→ 未执行卸载'
    return $false
  }
  if (-not (Remove-LegacyReBarEntries)) { Bad '旧 Gen2 ReBAR 启动项清理/备份失败 → 未执行卸载'; return $false }
  if (-not (Remove-LegacyTasks)) { Bad '旧 Gen2 任务清理/备份失败 → 未执行卸载'; return $false }
  $unOk = $true
  if (-not (Invoke-Gen2CompatScript 'Remove')) { Wr '旧 Gen2 兼容重训任务/组件清理失败'; $unOk = $false }
  $u = Get-BestInstaller
  if ($u) {
    $r = Invoke-Vendor -Exe $u -Arguments @('-uninstall', '-y', '-lang', 'zh') -TimeoutSec 1200 -Tag '卸载'
    if ($r.Code -ne 0) { Wr ('v3 安装器内置卸载返回 ' + $r.Code + '；下面继续清理已知遗留'); $unOk = $false } else { Ok 'v3 安装器内置卸载已完成' }
  } else { Wr '找不到有效的 40HXInstaller.exe，无法执行内置卸载'; $unOk = $false }
  $legacyOk2 = Remove-LegacyReBarEntries
  $unOk = $unOk -and $legacyOk2
  $selfCleanOk = Remove-SelfBootChain -Tag 'uninstall-post'
  $unOk = $unOk -and $selfCleanOk
  try {
    $stillTask = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($stillTask) {
      try {
        Unregister-ScheduledTask -TaskName $stillTask.TaskName -TaskPath $stillTask.TaskPath -Confirm:$false -ErrorAction Stop
        Ok ('已补删残留的 PCIe 登录任务: ' + $script:TaskName)
      } catch { Wr ('卸载后 PCIe 登录任务仍在，且删除失败: ' + $_.Exception.Message); $unOk = $false }
    }
  } catch { }
  $fwAfter = Get-FirmwareState
  if ($fwAfter.Available -and $fwAfter.Main) {
    Wr ('卸载后仍存在 40HX Unlock 固件启动项 ' + $fwAfter.Main.Name + ' —— 建议再跑一次一键卸载，或进 BIOS 手动删除')
    $unOk = $false
  }
  if ($fwAfter.Available) {
    $remaining40 = @($fwAfter.Entries | Where-Object { (Get-EntryPath $_.Entry) -match '(?i)^EFI\\40HX\\40HXUNLK\.EFI$' })
    if ($remaining40.Count -gt 0) {
      Wr ('卸载后仍有指向 40HX EFI 的固件启动项: ' + (($remaining40 | ForEach-Object { $_.Name + '（' + $_.Entry.Description + '）' }) -join '、') + ' —— 建议再跑一次一键卸载，或进 BIOS 手动删除')
      $unOk = $false
    }
  }
  if ($unOk) {
    try {
      if (Test-Path -LiteralPath $script:StableDir) {
        Remove-Item -LiteralPath $script:StableDir -Recurse -Force -ErrorAction Stop
        Ok ('已删除稳定工具副本目录: ' + $script:StableDir)
      }
    } catch { Wr ('删除稳定工具副本目录失败: ' + $_.Exception.Message) }
    $markerOk = $true
    try {
      Ensure-Dir $script:StateDir
      [IO.File]::WriteAllText($script:UninstalledMarker, [string]$H.BootTime, (New-Object System.Text.UTF8Encoding($false)))
      Ok '已写入卸载完成标记（完全关机再开机后才能重新部署）'
    } catch { Wr ('写入卸载完成标记失败: ' + $_.Exception.Message); $markerOk = $false; $unOk = $false }
    if ($markerOk) {
      $stateGone = $true
      try {
        if (Test-Path -LiteralPath $script:StateFile) {
          Remove-Item -LiteralPath $script:StateFile -Force -ErrorAction Stop
          Ok '已删除本包状态记录（state\unlock-state.json）'
        }
      } catch { Wr ('删除本包状态记录失败: ' + $_.Exception.Message); $stateGone = $false; $unOk = $false }
    }
  }
  Add-Ran '卸载解锁 + 清理 Gen2 遗留'
  return $unOk
}

# ---------------------------------------------------------------------------
# 菜单与下一步
# ---------------------------------------------------------------------------
function Get-RouteLabel {
  param([string]$R)
  if ($R -eq 'native') { return '原生 DEVID / 装魔改驱动' }
  if ($R -eq 'official') { return '改 DEVID / 官方驱动' }
  return '未指定路线'
}

function Get-RouteEntryFile {
  param([string]$R)
  if ($R -in @('native', 'official')) { return '一键解锁40HX.bat' }
  return ''
}

function Read-UnlockState {
  $p = $script:StateFile
  if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
  try {
    $raw = Get-Content -LiteralPath $p -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    return ($raw | ConvertFrom-Json)
  } catch {
    Wr ('读取状态文件失败（按未部署处理，将重新部署/询问）: ' + $_.Exception.Message)
    return $null
  }
}

function Save-UnlockState {
  param([hashtable]$State)
  try {
    Ensure-Dir $script:StateDir
    $tmp = $script:StateFile + '.tmp'
    $json = ($State | ConvertTo-Json -Depth 6)
    [IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $script:StateFile -Force
    return $true
  } catch {
    Wr ('写状态文件失败（本次会按失败退出，避免下次误判）: ' + $_.Exception.Message)
    return $false
  }
}

function Save-DeployState {
  param([string]$R, [bool]$Rebar, [bool]$Want, [string]$Phase, $H, [string]$SwitchedAtBoot = '', [string]$PrevRoute = '', [string]$Profile = 'rtx2070', [bool]$Audio = $false)
  return (Save-UnlockState @{
    version = 1
    route = $R
    rebar = $Rebar
    pcieMode = $script:PcieMode
    displayWanted = $Want
    displayProfile = $Profile
    audio = $Audio
    phase = $Phase
    devId = [string]$H.DevId
    bootTime = [string]$H.BootTime
    switchedAtBootTime = $SwitchedAtBoot
    previousRoute = $PrevRoute
    updatedAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    lastLog = $script:LogPath
  })
}

function Test-EspDeployed {
  param($H)
  return (($H.EspA -eq $script:Expected.CustomEfi) -and ($H.EspB -eq $script:Expected.CustomEfi))
}

function Test-NativeDriverReady {
  param($H)
  if (-not ($H.DevOk -and $H.DevId -eq '1F0B')) { return $false }
  if ($H.DriverMissing) { return $false }
  if ($H.DevCode -and $H.DevCode -ne '0') { return $false }
  return $true
}

function Test-OfficialDriverReady {
  param($H)
  if (-not ($H.DevOk -and $H.IsSwapped)) { return $false }
  if ($H.DriverMissing) { return $false }
  if ($H.DevCode -and $H.DevCode -ne '0') { return $false }
  $name = ''
  if ($H.Pnp -and $H.Pnp.FriendlyName) { $name = [string]$H.Pnp.FriendlyName }
  if ($name -and $name -notmatch '(?i)(RTX\s*2070|RTX\s*2060\s*SUPER)') { return $false }
  return $true
}

function Get-RoutePhase {
  param($H, [string]$R, $State)
  if (-not (Test-EspDeployed $H)) { return 'deploy' }
  if (-not $State) { return 'deploy' }
  if ([string]$State.route -ne $R) { return 'deploy' }
  $stPhase = [string]$State.phase
  if ($stPhase -notin @('deployed','finish-done')) { return 'deploy' }
  $routeDeployed = if ($R -eq 'official') { [bool]$H.DevidOn } else { -not [bool]$H.DevidOn }
  if (-not $routeDeployed) { return 'deploy' }
  # 部署后尚未重启：即使 native 的 1F0B 驱动当时就绪，也必须先完成一次开机让新 EFI/策略生效。
  if ($stPhase -eq 'deployed' -and [string]$State.bootTime -and [string]$H.BootTime -and ([string]$State.bootTime -eq [string]$H.BootTime)) { return 'wait-coldboot' }
  if ($R -eq 'official') {
    if (-not $H.IsSwapped) { return 'wait-coldboot' }
    if ($H.DevCode -eq '28') { return 'wait-driver' }
    if (-not (Test-OfficialDriverReady $H)) { return 'wait-driver' }
  } else {
    if ($H.IsSwapped) { return 'wait-coldboot' }
    if (-not (Test-NativeDriverReady $H)) { return 'wait-driver' }
  }
  if ($stPhase -eq 'finish-done') {
    if ([string]$State.bootTime -and [string]$H.BootTime -and ([string]$State.bootTime -eq [string]$H.BootTime)) { return 'wait-coldboot' }
    return 'done'
  }
  return 'finish'
}

function Test-RouteSwitchGuard {
  param($H, [string]$R, $State, [bool]$Allow)
  $res = [pscustomobject]@{ Block = $false; Code = ''; IsSwitch = $false; PrevRoute = ''; PrevPhase = ''; EspRoute = ''; Msg = '' }
  $espRoute = ''
  if (Test-EspDeployed $H) { if ($H.DevidOn) { $espRoute = 'official' } else { $espRoute = 'native' } }
  $res.EspRoute = $espRoute
  if (-not $State) {
    $hasMarker = Test-Path -LiteralPath $script:UninstalledMarker
    $markerBoot = ''
    if ($hasMarker) {
      try { $markerBoot = [string]([IO.File]::ReadAllText($script:UninstalledMarker)).Trim() } catch { }
      if ($markerBoot -and $H.BootTime -and ([string]$markerBoot -eq [string]$H.BootTime)) {
        $res.Block = $true
        $res.Code = 'uninstall-coldboot'
        $res.Msg = '检测到刚完成卸载，但还没有完全关机重启；为避免同一次启动内连续改引导，请【完全关机】再开机后重新双击当前入口。'
        return $res
      }
      if ($espRoute -and $espRoute -eq $R) {
        $res.Msg = '检测到卸载完成标记；本次按当前入口重新部署。'
      }
    }
    if ($espRoute -and $espRoute -ne $R) {
      if ($Allow) {
        $res.Msg = '高级维护 -AllowRouteSwitch：ESP 上已有本包 EFI（按 DEVID.CFG 判断是「' + (Get-RouteLabel $espRoute) + '」），状态记录缺失；本次会按当前入口重新部署覆盖。'
      } elseif ($hasMarker) {
        $res.Msg = '检测到卸载完成标记；ESP 上仍有旧路线残留（' + (Get-RouteLabel $espRoute) + '），本次会按当前入口重新部署覆盖。'
      } else {
        $res.Block = $true
        $res.Code = 'switch-blocked'
        $res.Msg = 'ESP 上已有本包 EFI（按 DEVID.CFG 判断是「' + (Get-RouteLabel $espRoute) + '」），但状态记录缺失且没有卸载完成标记；为避免直接重写另一条路线，已阻止。请先运行 维护工具\一键卸载.cmd，再【完全关机】后开机，然后重新双击当前入口。'
      }
    }
    return $res
  }
  $prevRoute = [string]$State.route
  $prevPhase = [string]$State.phase
  $res.PrevRoute = $prevRoute
  $res.PrevPhase = $prevPhase
  $phaseTxt = if ($prevPhase) { 'phase=' + $prevPhase } else { 'phase 未记录' }
  if (-not $prevRoute) {
    if ($espRoute -and $espRoute -ne $R -and -not $Allow) {
      $res.Block = $true
      $res.Code = 'switch-blocked'
      $res.Msg = '状态记录缺少路线，且 ESP 上是「' + (Get-RouteLabel $espRoute) + '」；为避免误切换，已阻止。请先运行 维护工具\一键卸载.cmd，再【完全关机】后开机，然后重新双击当前入口。'
    } else {
      $res.Msg = '状态记录缺少路线；本次会按当前入口重新部署。'
    }
    return $res
  }
  if ($prevRoute -eq $R) {
    if ($prevRoute -eq $R -and $prevPhase -eq 'deploying') {
      $res.Msg = '上次部署状态仍是 ' + $phaseTxt + '；本次会在同一路线重新部署并覆盖。'
    } elseif ($prevRoute -eq $R -and $espRoute -and $espRoute -ne $R) {
      $res.Msg = '状态记录为「' + (Get-RouteLabel $prevRoute) + '」，但 ESP 上的 DEVID 策略是「' + (Get-RouteLabel $espRoute) + '」；本次会按当前入口重新部署。'
    }
    return $res
  }
  $res.IsSwitch = $true
  if ([string]$State.switchedAtBootTime -and $H.BootTime -and ([string]$State.switchedAtBootTime -eq [string]$H.BootTime)) {
    $res.Block = $true
    $res.Code = 'switch-same-boot'
    $res.Msg = '检测到本启动内已经切换过一次路线（上次是「' + (Get-RouteLabel $prevRoute) + '」，' + $phaseTxt + '）；一次开机内不要连续切换，请【完全关机】再开机后按提示处理。'
    return $res
  }
  if (-not $Allow) {
    $res.Block = $true
    $res.Code = 'switch-blocked'
    $res.Msg = '检测到本机当前按「' + (Get-RouteLabel $prevRoute) + '」部署（' + $phaseTxt + '），要切到「' + (Get-RouteLabel $R) + '」，已阻止自动切换。请先运行 维护工具\一键卸载.cmd，再【完全关机】后开机，然后重新双击当前入口。'
    return $res
  }
  $res.Msg = '高级维护 -AllowRouteSwitch：将把「' + (Get-RouteLabel $prevRoute) + '」（' + $phaseTxt + '）重写为「' + (Get-RouteLabel $R) + '」；旧路线未完成步骤不会保留。'
  return $res
}

function Test-DeployPostCheck {
  param([string]$R, [bool]$RebarWant)
  $ok = $true
  $h2 = Get-Health
  if (-not $h2.EspChecked -or $h2.EspError) { Bad ('安装后验证失败：读不到 ESP（' + $h2.EspError + '）'); return $false }
  if (@($h2.EspBad).Count -gt 0) { Bad ('安装后验证失败：ESP EFI 仍不一致：' + (@($h2.EspBad) -join '，')); $ok = $false }
  if ($R -eq 'official' -and -not $h2.DevidOn) { Bad '安装后验证失败：DEVID.CFG 未启用'; $ok = $false }
  if ($R -eq 'native' -and $h2.DevidOn) { Bad '安装后验证失败：DEVID.CFG 仍启用（应为原生）'; $ok = $false }
  if ($RebarWant -and -not $h2.RebarOn) { Bad '安装后验证失败：REBAR.CFG 未启用'; $ok = $false }
  if (-not $RebarWant -and $h2.RebarOn) { Bad '安装后验证失败：REBAR.CFG 仍启用（应关闭）'; $ok = $false }
  if (-not $h2.Fw.Available) {
    Bad ('安装后验证失败：读不到固件启动项（' + $h2.Fw.Error + '）')
    $ok = $false
  } else {
    if (-not $h2.Fw.Main) {
      Bad '安装后验证失败：没有找到 40HX Unlock 启动项'
      $ok = $false
    } elseif (-not $h2.Fw.MainViaBootmgrPath -and @($h2.Fw.Order).Count -gt 0 -and [int]$h2.Fw.Order[0] -ne [int]$h2.Fw.Main.Index) {
      Bad ('安装后验证失败：40HX Unlock 不是第一启动项（当前 ' + $h2.Fw.FirstDesc + '）')
      $ok = $false
    }
    $wbmCheck = Get-WindowsBootManagerFirmwareEntry -Entries $h2.Fw.Entries -Order $h2.Fw.Order
    if (-not $wbmCheck) { Bad '安装后验证失败：缺少 Windows Boot Manager 文件级回退启动项'; $ok = $false }
    elseif (@($h2.Fw.Order) -notcontains [int]$wbmCheck.Index) { Bad '安装后验证失败：Windows Boot Manager 回退启动项不在 BootOrder 中'; $ok = $false }
    if (@($h2.Fw.OldReBar).Count -gt 0) { Bad '安装后验证失败：旧 Gen2 ReBAR 启动项仍在'; $ok = $false }
  }
  $scan2 = Get-ResidueScan $h2
  $leftBlock = @($scan2.Items | Where-Object { $_.Level -eq 'block' })
  $leftConfirm = @($scan2.Items | Where-Object { $_.Level -eq 'confirm' })
  $leftAuto = @($scan2.Items | Where-Object { $_.Level -eq 'auto' -and $_.Kind -in @('task','fw') })
  if ($leftBlock.Count -gt 0) { Bad ('安装后验证失败：仍有 ' + $leftBlock.Count + ' 个阻止项（旧显示键/旧链/BCD 等）'); $ok = $false }
  if ($leftConfirm.Count -gt 0) {
    Bad ('安装后验证失败：仍检测到 ' + $leftConfirm.Count + ' 个第三方自动运行项（可能被其他程序重新创建）：' + ((@($leftConfirm | ForEach-Object { '[' + $_.Kind + '] ' + $_.Name })) -join '；'))
    $ok = $false
  }
  if ($leftAuto.Count -gt 0) { Bad ('安装后验证失败：旧自研任务/启动项仍未清干净（' + $leftAuto.Count + ' 项）'); $ok = $false }
  if ($ok) { Ok '安装后验证通过：ESP EFI、DEVID/ReBAR 与启动顺序均符合预期；音频/显示/PCIe 兼容模式留到驱动就绪后的收尾阶段' }
  return $ok
}

function Convert-RouteChoiceToPick {
  param([string]$R, [string]$C)
  $rebar = ($C -in @('1','3'))
  if ($R -eq 'native') {
    if ($rebar) { return '1' } else { return '4' }
  } elseif ($R -eq 'official') {
    if ($rebar) { return '2' } else { return '5' }
  }
  return ''
}

function Get-DisplayProfileLabel {
  param([string]$Profile)
  if ($Profile -eq 'dpplus') { return '旧版 V19 J1 DP++（被动转接头）' }
  if ($Profile -eq 'v20') { return '旧版 V20 J1 DP++（被动转接头）' }
  if ($Profile -eq 'standard') { return '旧版 V19（回退）' }
  if ($Profile -eq 'rtx2070') { return '随包零售 RTX 2070 profile' }
  return '旧版 V19（state 未记录）'
}

function Get-ExplicitDisplayProfile {
  # 显式 -Choice 部署路径不做显示器探测；同路线且启用显示时沿用旧 state 的 DP++ profile。
  param([string]$Route, [string]$DisplayArg, $State)
  if ($DisplayArg -ne 'yes') { return 'rtx2070' }
  if ($State -and [string]$State.route -eq $Route -and [string]$State.displayProfile -in @('standard','dpplus','v20','rtx2070')) { return [string]$State.displayProfile }
  if ($State -and [string]$State.route -eq $Route -and $State.displayWanted -eq $true) { return 'standard' }
  return 'rtx2070'
}

function Get-MonitorAdapterPnpId {
  # 从 WMI 显示器实例名向上找父设备，返回其显示卡 PCI PnP ID。
  # WMI 实例名通常比 PnP 实例名多一个 _0 后缀。
  param([string]$MonitorInstance)
  $tries = @(($MonitorInstance -replace '_\d+$', ''), $MonitorInstance)
  foreach ($start in $tries) {
    $cur = [string]$start
    for ($i = 0; $i -lt 6; $i++) {
      if ($cur -match '^PCI\\VEN_') { return $cur }
      try {
        $p = Get-PnpDeviceProperty -InstanceId $cur -KeyName 'DEVPKEY_Device_Parent' -ErrorAction Stop
      } catch { break }
      if (-not $p -or -not $p.Data) { break }
      $cur = [string]$p.Data
    }
  }
  return ''
}

function Get-HostDisplayLink {
  # 只读当前活动显示器经什么接口连接（WMI 的 VideoOutputTechnology）。
  # 只统计“非 40HX 自身”的显示器（主板核显或亮机卡上的显示器）；40HX 上已点亮的显示器不计入，
  # 因为首次部署前显示器应在核显/亮机卡上，而 40HX 的 HDMI/DP 链路会混入判断。
  # DP(10) 是外部 DP；eDP(11) 视为内屏/嵌入式，不当作 DP 输出。
  $link = @{ Detected = $false; Types = @(); Label = '未检测到'; IsDpOnly = $false; Error = ''; Source = 'none'; Note = '' }
  try {
    $conns = @(Get-CimInstance -Namespace 'root\wmi' -ClassName 'WmiMonitorConnectionParams' -ErrorAction Stop)
  } catch { $link.Error = $_.Exception.Message; return $link }
  if ($conns.Count -eq 0) { return $link }
  $active = @{}
  try {
    foreach ($m in @(Get-CimInstance -Namespace 'root\wmi' -ClassName 'WmiMonitorID' -ErrorAction Stop)) {
      $active[[string]$m.InstanceName] = [bool]$m.Active
    }
  } catch { $link.Note = '活动状态读取失败（WmiMonitorID），按全部连接统计' }
  $hxIds = @()
  try {
    foreach ($d in @(Get-40HXDevices)) {
      if ($d -and $d.InstanceId) { $hxIds += ([string]$d.InstanceId).ToUpperInvariant() }
    }
  } catch { }
  $entries = @()
  foreach ($c in $conns) {
    $id = [string]$c.InstanceName
    if ($active.Count -gt 0 -and $active.ContainsKey($id) -and -not $active[$id]) { continue }
    if ($null -eq $c.VideoOutputTechnology) { continue }
    $v = [int64]$c.VideoOutputTechnology
    $name = switch ($v) {
      0 { 'VGA' }
      1 { 'S-Video' }
      2 { 'Composite' }
      3 { 'Component' }
      4 { 'DVI' }
      5 { 'HDMI' }
      6 { 'LVDS/eDP' }
      8 { 'D-Jpn' }
      9 { 'SDI' }
      10 { 'DP' }
      11 { 'eDP(embedded)' }
      12 { 'UDI' }
      13 { 'UDI(embedded)' }
      14 { 'SDTV dongle' }
      15 { 'Miracast' }
      16 { 'Indirect' }
      2147483648 { 'Internal' }
      -2147483648 { 'Internal' }
      default { '未知(' + $v + ')' }
    }
    $adapter = ''
    try { $adapter = [string](Get-MonitorAdapterPnpId $id) } catch { }
    $entries += @{ Name = $name; Adapter = $adapter }
  }
  if ($entries.Count -eq 0) { return $link }
  $selected = $entries
  $filtered = 0
  if ($hxIds.Count -gt 0) {
    $nonHx = @($entries | Where-Object { -not $_.Adapter -or (([string]$_.Adapter).ToUpperInvariant() -notin $hxIds) })
    if ($nonHx.Count -gt 0) {
      $selected = $nonHx
      $filtered = $entries.Count - $nonHx.Count
    }
  }
  $types = @()
  foreach ($e in $selected) {
    if ($types -notcontains $e.Name) { $types += $e.Name }
  }
  if ($types.Count -eq 0) { return $link }
  $link.Detected = $true
  $link.Types = $types
  $link.Label = ($types -join ' + ')
  $link.IsDpOnly = (@($types | Where-Object { $_ -ne 'DP' }).Count -eq 0)
  $unmapped = @($selected | Where-Object { -not $_.Adapter }).Count
  if ($filtered -gt 0 -and $unmapped -eq 0) { $link.Source = 'non-40hx' }
  elseif ($filtered -gt 0) { $link.Source = 'partial' }
  else { $link.Source = 'all' }
  return $link
}

function Get-J1DisplayProfile {
  # 返回 'rtx2070'（默认零售 profile，原生支持 J1 DP++）或 'dpplus'（旧版 V19 J1 DP++ 回退）。
  # 只有当前主板链路不是 DP 时才问用户一次。
  # 原理：DP++ 被动转接头让 DP 口以 HDMI 信号工作，Windows 通常把它报告为 HDMI/DVI，
  # 因此“报告 DP”可按随包零售 RTX 2070 profile 处理；但驱动也可能误报，保留切换脚本纠正。
  param($Link)
  $scopeText = if ($Link -and [string]$Link.Source -eq 'non-40hx') { '（仅统计非 40HX 显示器）' }
    elseif ($Link -and [string]$Link.Source -eq 'partial') { '（有显示器无法识别所属显示卡，按全部活动链路初判）' }
    else { '' }
  if ($Link -and $Link.Note) { Say ('  ' + $Link.Note) 'Gray' }
  if ($Link -and $Link.IsDpOnly) {
    Say ('  检测到当前显示链路为 ' + $Link.Label + $scopeText + '：按随包零售 RTX 2070 profile 处理（DP 直连 / 有源转换器 / J5）') 'Gray'
    Say '  如果之后 40HX 接显示器无画面，运行 维护工具\切换DP接口有源或无源模式.cmd 切到旧版 J1 DP++ 或重新写入零售 profile。' 'Gray'
    return 'rtx2070'
  }
  $why = if ($Link -and $Link.Detected) {
    $hasDp = (@($Link.Types | Where-Object { $_ -eq 'DP' }).Count -gt 0)
    'Windows 报告当前显示链路为 ' + $Link.Label + $(if ($hasDp) { '（不是全部为 DP）' } else { '（不是 DP）' })
  } else { '没检测到当前活动显示器接口（可能未接显示器）' + $(if ($Link -and $Link.Error) { '：' + [string]$Link.Error } else { '' }) }
  Ln ''
  Say ($why + '。物理上可能是显示卡/主板的 HDMI 直连，也可能是 DP 口经无源 DP→HDMI 转接头；Windows 分不清，需确认一次：') 'White'
  if ($scopeText) { Ln ('  ' + $scopeText) 'Gray' }
  Ln '  之后把显示器接到 40HX 的 J1 时，用哪种显示 profile？' 'White'
  Ln '    1 = 旧版 V19 J1 DP++（仅回退/兼容；不自动 Gen3）' 'Gray'
  Ln '    2 = 随包零售 RTX 2070 profile（推荐；原生 J1 DP++ / J5 / 自动 Gen3；默认）' 'Gray'
  for ($try = 1; $try -le 3; $try++) {
    $ans = Read-Host '  输入 1 或 2（直接回车 = 2 随包零售 RTX 2070 profile）'
    if ([string]::IsNullOrWhiteSpace($ans)) { return 'rtx2070' }
    $a = $ans.Trim()
    if ($a -eq '1') { return 'dpplus' }
    if ($a -eq '2') { return 'rtx2070' }
    Wr ('只认 1 或 2（收到: ' + $ans + '）')
  }
  Info '连续 3 次未选择：按随包零售 RTX 2070 profile 处理；如之后无画面可用 维护工具\切换DP接口有源或无源模式.cmd 切换'
  return 'rtx2070'
}

function Test-UnlockTuiAvailable {
  try {
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
    return $true
  } catch { return $false }
}

function Read-UnlockKey {
  try {
    $keyInfo = [Console]::ReadKey($true)
    if ($null -eq $keyInfo) { return $null }
    return [string]$keyInfo.Key
  } catch { return $null }
}

$script:TuiFrameScreen = ''
$script:TuiFrameRows = 0
$script:TuiFrameWidth = 0
$script:TuiFrameHeight = 0

function Get-UnlockTuiConsoleSize {
  try {
    if ([Console]::IsOutputRedirected) { return $null }
    $w = [int][Console]::WindowWidth
    $h = [int][Console]::WindowHeight
    if ($w -lt 1 -or $h -lt 1) { return $null }
    return @{ Width = $w; Height = $h }
  } catch { return $null }
}

function Set-UnlockTuiCursorHome {
  try { [Console]::SetCursorPosition(0, 0); return $true } catch { return $false }
}

function Get-UnlockTuiCursorLeft {
  try { return [int][Console]::CursorLeft } catch { return -1 }
}

function Write-UnlockTuiLine {
  param([string]$Text, [string]$Color, [int]$FillWidth)
  Write-Host $Text -NoNewline -ForegroundColor $Color
  $left = Get-UnlockTuiCursorLeft
  $pad = if ($left -ge 0) { $FillWidth - $left } else { $FillWidth - $Text.Length }
  if ($pad -gt 0) { Write-Host (' ' * $pad) -NoNewline -ForegroundColor $Color }
  Write-Host ''
}

function Show-UnlockTuiFrame {
  param([string]$ScreenKey, [object[]]$Lines = @())
  $size = Get-UnlockTuiConsoleSize
  if (-not $size) {
    foreach ($line in @($Lines)) {
      $text = if ($null -ne $line.Text) { [string]$line.Text } else { '' }
      $color = if ($line.Color) { [string]$line.Color } else { 'Gray' }
      Write-Host $text -ForegroundColor $color
    }
    return
  }

  $width = [int]$size.Width
  $height = [int]$size.Height
  $maxWidth = [Math]::Max(1, $width - 1)
  $visibleRows = [Math]::Max(1, $height - 1)
  $needClear = ($script:TuiFrameScreen -ne $ScreenKey) -or ($script:TuiFrameWidth -ne $width) -or ($script:TuiFrameHeight -ne $height)
  if ($needClear) {
    # 仅在进入界面或窗口尺寸变化时清屏；按键重绘在位覆盖，避免闪烁
    try { Clear-Host } catch { }
    [void](Set-UnlockTuiCursorHome)
    $script:TuiFrameScreen = $ScreenKey
    $script:TuiFrameWidth = $width
    $script:TuiFrameHeight = $height
    $script:TuiFrameRows = 0
  } elseif (-not (Set-UnlockTuiCursorHome)) {
    try { Clear-Host } catch { }
    [void](Set-UnlockTuiCursorHome)
    $script:TuiFrameRows = 0
  }

  $frameLines = @($Lines)
  if ($frameLines.Count -gt $visibleRows) {
    $frameLines = @($frameLines[0..($visibleRows - 1)])
  }
  foreach ($line in $frameLines) {
    $text = if ($null -ne $line.Text) { [string]$line.Text } else { '' }
    $color = if ($line.Color) { [string]$line.Color } else { 'Gray' }
    Write-UnlockTuiLine -Text $text -Color $color -FillWidth $maxWidth
  }
  for ($row = $frameLines.Count; $row -lt $script:TuiFrameRows; $row++) {
    Write-UnlockTuiLine -Text '' -Color 'Gray' -FillWidth $maxWidth
  }
  $script:TuiFrameRows = $frameLines.Count
}

function Get-UnlockRouteChoices {
  return @(
    @{
      Key = 'native'
      Title = '1F0B 魔改驱动（原生）'
      Desc = @(
        '保持 1F0B，不换显卡型号。',
        '需要本机已装或准备好 1F0B 魔改驱动。'
      )
    },
    @{
      Key = 'official'
      Title = '官方驱动（DEVID 换 ID）'
      Desc = @(
        '改为 1F07/1F06；冷启动后装官方 NVIDIA 驱动。',
        '首次部署若是 1F0B：自动卸载本机 NVIDIA 显示驱动（不重启）。'
      )
    }
  )
}

function Show-RouteChoiceTuiScreen {
  param($Routes, [int]$Focus, [int]$Selected, [string]$Notice = '')
  $lines = @(
    @{ Text = ''; Color = 'Gray' },
    @{ Text = '40HX 一键解锁 · 首次部署'; Color = 'Cyan' },
    @{ Text = ''; Color = 'Gray' },
    @{ Text = '选择解锁路线（先用空格选中，再按 Enter）'; Color = 'White' },
    @{ Text = ''; Color = 'Gray' }
  )
  for ($i = 0; $i -lt $Routes.Count; $i++) {
    $route = $Routes[$i]
    $mark = if ($Selected -eq $i) { '(x)' } else { '( )' }
    $prefix = if ($Focus -eq $i) { '>' } else { ' ' }
    $titleColor = if ($Focus -eq $i) { 'Cyan' } elseif ($Selected -eq $i) { 'Green' } else { 'White' }
    $lines += @{ Text = ('  ' + $prefix + ' ' + $mark + ' ' + [string]($route.Title)); Color = $titleColor }
    foreach ($line in @($route.Desc)) {
      $lines += @{ Text = ('        ' + [string]$line); Color = 'DarkGray' }
    }
    $lines += @{ Text = ''; Color = 'Gray' }
  }
  $lines += @{ Text = '↑↓ 移动   空格 选择路线   Enter 下一步   Esc 退出'; Color = 'Yellow' }
  if ($Notice) { $lines += @{ Text = ('  ' + $Notice); Color = 'Yellow' } }
  Show-UnlockTuiFrame -ScreenKey 'route' -Lines $lines
}

function Read-RouteChoiceTui {
  $routes = @(Get-UnlockRouteChoices)
  $script:TuiFrameScreen = ''
  $focus = 0
  $selected = -1
  $notice = ''
  while ($true) {
    Show-RouteChoiceTuiScreen -Routes $routes -Focus $focus -Selected $selected -Notice $notice
    $key = Read-UnlockKey
    if ($null -eq $key) { return $null }
    $notice = ''
    switch ($key) {
      'UpArrow' { $focus = ($focus - 1 + $routes.Count) % $routes.Count }
      'DownArrow' { $focus = ($focus + 1) % $routes.Count }
      'Spacebar' { $selected = $focus }
      'Enter' {
        if ($selected -ge 0) { return [string]($routes[$selected].Key) }
        $notice = '请先按空格选择一条路线'
      }
      'Escape' { return $null }
      default { }
    }
  }
}

function Get-UnlockTuiDetectionLines {
  param($Link, [bool]$DisplaySelected)
  $scope = ''
  if ($Link -and [string]$Link.Source -eq 'non-40hx') { $scope = '（仅统计非 40HX 显示器）' }
  elseif ($Link -and [string]$Link.Source -eq 'partial') { $scope = '（部分显示器无法识别显示卡）' }
  $lines = @()
  if ($Link -and $Link.IsDpOnly) {
    $lines += ('检测：当前显示链路为 DP' + $scope)
    $lines += '自动按随包零售 RTX 2070 profile；J1 无源转接头项无需勾选。'
    return $lines
  }
  if ($Link -and $Link.Detected) {
    $hasDp = @($Link.Types | Where-Object { $_ -eq 'DP' }).Count -gt 0
    $notText = if ($hasDp) { '（非全部 DP）' } else { '（不是 DP）' }
    $lines += ('检测：Windows 报告 ' + [string]$Link.Label + $scope + $notText)
  } elseif ($Link -and $Link.Error) {
    $lines += '检测：显示接口读取失败，无法判断当前链路。'
  } else {
    $lines += '检测：没读到当前活动显示器接口。'
  }
  if ($DisplaySelected) {
    $lines += '默认使用随包零售 RTX 2070 profile（已原生支持 J1 无源 DP→HDMI）；下一项仅在需要旧版 V19 J1 DP++ 回退时勾选。'
  } else {
    $lines += '勾选“显示输出”后可选择 J1 接法。'
  }
  return $lines
}

function Get-UnlockTuiSummary {
  param($State, $Link)
  $isDp = [bool]($Link -and $Link.IsDpOnly)
  $pcie = if ($State.Gen3) { 'Gen3（新机制）' } else { 'Gen2 兼容（特殊模式）' }
  $rebar = if ($State.Rebar) { '开启' } else { '关闭' }
  $display = '关闭'
  if ($State.Display) {
    if ($isDp -or -not $State.DpPlus) { $display = '开启（随包零售 RTX 2070 profile）' } else { $display = '开启（旧版 V19 J1 DP++/被动转接头）' }
  }
  return ('已选：' + $pcie + ' · 显存窗口（ReBAR）' + $rebar + ' · 显示输出' + $display)
}

function Show-UnlockOptionsTuiScreen {
  param([string]$RouteTitle, [bool]$RecommendRebar, [string]$AutoRebarWhy, $State, $Link, [int]$Focus)
  $isDp = [bool]($Link -and $Link.IsDpOnly)
  $canDp = [bool]$State.Display -and -not $isDp
  $lines = @(
    @{ Text = ''; Color = 'Gray' },
    @{ Text = ('40HX 一键解锁 · 首次部署（' + $RouteTitle + '）'); Color = 'Cyan' },
    @{ Text = '第 1/2 步 · 勾选要解锁的项目'; Color = 'White' },
    @{ Text = ''; Color = 'Gray' },
    @{ Text = '  [x] 算力 + 光追 + 开核 SM（固定；EFI 一体解锁，不能取消）'; Color = 'Green' },
    @{ Text = ('  体检建议：ReBAR ' + $(if ($RecommendRebar) { '开启' } else { '关闭' }) + ' — ' + $AutoRebarWhy); Color = 'DarkGray' },
    @{ Text = ''; Color = 'Gray' }
  )
  $marks = @(' ', ' ', ' ', ' ')
  $colors = @('White', 'White', 'White', 'White')
  if ($Focus -ge 0 -and $Focus -lt 4) {
    $marks[$Focus] = '>'
    $colors[$Focus] = 'Cyan'
  }
  if (-not $canDp) { $colors[3] = 'DarkGray' }
  $lines += @{ Text = ('  ' + $marks[0] + ' [' + $(if ($State.Gen3) { 'x' } else { ' ' }) + '] PCIe 高速 Gen3（新机制；自动升速需启用显示输出）'); Color = $colors[0] }
  $lines += @{ Text = ('  ' + $marks[1] + ' [' + $(if ($State.Rebar) { 'x' } else { ' ' }) + '] 显存窗口 ReBAR 8 GiB'); Color = $colors[1] }
  $lines += @{ Text = ('  ' + $marks[2] + ' [' + $(if ($State.Display) { 'x' } else { ' ' }) + '] 显示输出 DP / DVI（收尾时启用；会关闭 GSP）'); Color = $colors[2] }
  foreach ($line in @(Get-UnlockTuiDetectionLines -Link $Link -DisplaySelected ([bool]$State.Display))) {
    $lines += @{ Text = ('    ' + [string]$line); Color = 'DarkGray' }
  }
  $dpMark = if ($canDp -and $Focus -eq 3) { '>' } else { ' ' }
  $lines += @{ Text = ('  ' + $dpMark + ' [' + $(if ($canDp -and $State.DpPlus) { 'x' } else { ' ' }) + '] 旧版 V19 J1 DP++（仅回退；默认零售 profile 已原生支持无源转接头）'); Color = $colors[3] }
  if (-not $State.Gen3) {
    $lines += @{ Text = '    不勾选 = Gen2 兼容特殊模式（开机预埋 + Windows 重训；较慢）。'; Color = 'DarkGray' }
  } elseif (-not $State.Display) {
    $lines += @{ Text = '    提示：新版自动 Gen3 依赖显示输出（随包零售 RTX 2070 profile）；不勾显示时 EFI 仍解锁能力，登录后可手动请求 Gen3。'; Color = 'Yellow' }
  }
  $lines += @{ Text = ''; Color = 'Gray' }
  $lines += @{ Text = ('  ' + (Get-UnlockTuiSummary -State $State -Link $Link)); Color = 'White' }
  $lines += @{ Text = ''; Color = 'Gray' }
  $lines += @{ Text = '↑↓ 移动   空格 勾选   Enter 下一步   Esc 退出'; Color = 'Yellow' }
  Show-UnlockTuiFrame -ScreenKey 'menu' -Lines $lines
}

function Show-UnlockConfirmTuiScreen {
  param([string]$RouteTitle, [string]$Summary, [int]$Focus)
  $lines = @(
    @{ Text = ''; Color = 'Gray' },
    @{ Text = ('40HX 一键解锁 · 首次部署（' + $RouteTitle + '）'); Color = 'Cyan' },
    @{ Text = '第 2/2 步 · 确认开始'; Color = 'White' },
    @{ Text = ''; Color = 'Gray' },
    @{ Text = ('  ' + $Summary); Color = 'White' },
    @{ Text = '  确认后将写入 EFI/DEVID/ReBAR 基础配置；随后按提示冷启动、装驱动，再次运行入口完成收尾（音频/显示/PCIe 兼容模式）。'; Color = 'DarkGray' },
    @{ Text = ''; Color = 'Gray' },
    @{ Text = ('  ' + $(if ($Focus -eq 0) { '>' } else { ' ' }) + ' 开始解锁'); Color = $(if ($Focus -eq 0) { 'Cyan' } else { 'White' }) },
    @{ Text = ('  ' + $(if ($Focus -eq 1) { '>' } else { ' ' }) + ' 返回上一步'); Color = $(if ($Focus -eq 1) { 'Cyan' } else { 'White' }) },
    @{ Text = ''; Color = 'Gray' },
    @{ Text = '↑↓ 选择   Enter/空格 确认   Esc 返回上一步'; Color = 'Yellow' }
  )
  Show-UnlockTuiFrame -ScreenKey 'menu' -Lines $lines
}

function Read-UnlockChoiceTui {
  param([string]$RouteTitle, [bool]$InitialGen3, [bool]$InitialRebar, [string]$AutoRebarWhy, $Link)
  $state = @{ Gen3 = [bool]$InitialGen3; Rebar = [bool]$InitialRebar; Display = $false; DpPlus = $false }
  $focus = 0
  $script:TuiFrameScreen = ''
  while ($true) {
    $isDp = [bool]($Link -and $Link.IsDpOnly)
    $canDp = [bool]$state.Display -and -not $isDp
    if ($focus -eq 3 -and -not $canDp) { $focus = 2 }
    Show-UnlockOptionsTuiScreen -RouteTitle $RouteTitle -RecommendRebar $InitialRebar -AutoRebarWhy $AutoRebarWhy -State $state -Link $Link -Focus $focus
    $key = Read-UnlockKey
    if ($null -eq $key) { return $null }
    $enabled = @($true, $true, $true, $canDp)
    switch ($key) {
      'UpArrow' {
        for ($n = 1; $n -le 4; $n++) {
          $i = ($focus - $n + 8) % 4
          if ($enabled[$i]) { $focus = $i; break }
        }
      }
      'DownArrow' {
        for ($n = 1; $n -le 4; $n++) {
          $i = ($focus + $n) % 4
          if ($enabled[$i]) { $focus = $i; break }
        }
      }
      'Spacebar' {
        switch ($focus) {
          0 { $state.Gen3 = -not $state.Gen3 }
          1 { $state.Rebar = -not $state.Rebar }
          2 {
            $state.Display = -not $state.Display
            if (-not $state.Display) { $state.DpPlus = $false }
          }
          3 { if ($canDp) { $state.DpPlus = -not $state.DpPlus } }
        }
      }
      'Enter' {
        $confirmFocus = 0
        :confirmLoop while ($true) {
          $summary = Get-UnlockTuiSummary -State $state -Link $Link
          Show-UnlockConfirmTuiScreen -RouteTitle $RouteTitle -Summary $summary -Focus $confirmFocus
          $key2 = Read-UnlockKey
          if ($null -eq $key2) { return $null }
          switch ($key2) {
            'UpArrow' { $confirmFocus = ($confirmFocus - 1 + 2) % 2 }
            'DownArrow' { $confirmFocus = ($confirmFocus + 1) % 2 }
            'LeftArrow' { $confirmFocus = 1 }
            'RightArrow' { $confirmFocus = 0 }
            'Escape' { break confirmLoop }
            'Enter' {
              if ($confirmFocus -eq 0) {
                $displayProfile = 'rtx2070'
                if ($state.Display -and -not $isDp -and $state.DpPlus) { $displayProfile = 'dpplus' }
                return @{ Gen3 = [bool]$state.Gen3; Rebar = [bool]$state.Rebar; Display = [bool]$state.Display; Profile = $displayProfile }
              }
              break confirmLoop
            }
            'Spacebar' {
              if ($confirmFocus -eq 0) {
                $displayProfile = 'rtx2070'
                if ($state.Display -and -not $isDp -and $state.DpPlus) { $displayProfile = 'dpplus' }
                return @{ Gen3 = [bool]$state.Gen3; Rebar = [bool]$state.Rebar; Display = [bool]$state.Display; Profile = $displayProfile }
              }
              break confirmLoop
            }
            default { }
          }
        }
      }
      'Escape' { return $null }
      default { }
    }
  }
}

function Resolve-UnlockRouteSelection {
  $state = Read-UnlockState
  if ($state -and ([string]$state.route -in @('native', 'official'))) {
    return @{ Route = [string]$state.route; FromState = $true; Canceled = $false; Error = '' }
  }
  if (-not (Test-UnlockTuiAvailable)) {
    return @{ Route = ''; FromState = $false; Canceled = $false; Error = '当前不是交互式控制台，无法选择解锁路线；请直接运行 ps1 并显式传 -Route native 或 official' }
  }
  $picked = Read-RouteChoiceTui
  if (-not $picked) { return @{ Route = ''; FromState = $false; Canceled = $true; Error = '' } }
  return @{ Route = $picked; FromState = $false; Canceled = $false; Error = '' }
}

function Invoke-DisplayEnable {
  param($H)
  $ds = Join-Path $script:ScriptDir '显示补丁迁移.ps1'
  if (-not (Test-Path -LiteralPath $ds -PathType Leaf)) { Bad '缺少 scripts\显示补丁迁移.ps1，无法启用显示输出'; return $false }
  $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ds)
  if ($DryRun) {
    $a += '-DryRun'
  } elseif ($Yes) {
    if ($script:DisplayProfile -in @('standard','dpplus','v20')) {
      $rom = Join-Path $script:Here '显示覆盖-V19.rom'
      if (Test-Path -LiteralPath $rom -PathType Leaf) { $a += @('-VbiosPath', $rom) }
    }
    $a += '-NoPrompt'
  }
  $a += @('-Profile', [string]$script:DisplayProfile)
  Info ('调用显示输出收尾: ' + $ds)
  & $psExe @a
  $code = [int]$LASTEXITCODE
  if ($code -ne 0) { Bad ('显示输出收尾失败（exit=' + $code + '）；修正后再次运行本入口会自动重试收尾'); return $false }
  Ok ('显示输出收尾完成（' + (Get-DisplayProfileLabel $script:DisplayProfile) + ' + DISPLAY.CFG + 关闭 GSP）')
  return $true
}

function Invoke-AudioApply {
  $flag = if ($script:AudioWanted) { '-audio' } else { '-noaudio' }
  if ($DryRun) {
    Info ('[DryRun] 将执行 40HXInstaller.exe ' + $flag + ' -lang zh -efi ' + $script:EfiArg + '（写入/清除 AUDIO.CFG 音频输出策略）')
    return $true
  }
  $inst = $script:InstallerSrc
  if (-not (Test-Path -LiteralPath $inst -PathType Leaf)) { $inst = $script:StableInstaller }
  $r = Invoke-Vendor -Exe $inst -Arguments @($flag, '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 300 -Tag '音频输出'
  if ($r.Code -ne 0) {
    Bad ('音频输出设置失败（exit=' + $r.Code + '）；修正后再次运行本入口会自动重试')
    return $false
  }
  if ($script:AudioWanted) {
    Ok '音频输出已启用（AUDIO.CFG=1；下次通过 40HX Unlock 启动后生效，HDMI/DP 出声还需要显示输出开启）'
  } else {
    Ok '音频输出未启用（AUDIO.CFG=0）'
  }
  return $true
}

function Invoke-RouteFinish {
  param($H, [string]$R)
  Ln ''
  Ln ('== 自动收尾：' + (Get-RouteLabel $R) + ' ==') 'Cyan'
  Ln ''
  $pcieLabel = if ($script:PcieMode -eq 'gen2') { 'Gen2 兼容模式' } else { 'Gen3 新机制' }
  Ln ('---- 收尾 1/3：PCIe ' + $pcieLabel + ' ----') 'Cyan'
  if (-not (Invoke-RepairPcie $H $script:PcieMode)) { return $false }
  Ln ''
  Ln '---- 收尾 2/3：音频输出 ----' 'Cyan'
  if (-not (Invoke-AudioApply)) { return $false }
  $want = ($script:UnlockState -and [string]$script:UnlockState.route -eq $R -and $script:UnlockState.displayWanted -eq $true)
  Ln ''
  Ln '---- 收尾 3/3：显示输出 ----' 'Cyan'
  if ($want) {
    $script:DisplayWanted = $true
    return (Invoke-DisplayEnable $H)
  }
  $script:DisplayWanted = $false
  Info '首次部署时选择了不启用显示输出：本次只修 PCIe，不写 DISPLAY.CFG、不关 GSP'
  Info '以后需要 DP/DVI 输出，运行 维护工具\重新启用或补做显示输出.cmd（会关闭 GSP）并完全关机再开机'
  return $true
}

function Show-RouteStatus {
  param([string]$R, [string]$Phase, $H, $State)
  Ln ''
  Ln ('当前路线：' + (Get-RouteLabel $R)) 'Cyan'
  if ($Phase -ne 'done' -and $State -and $State.displayWanted -eq $true) {
    Ln ('显示输出：启用（' + (Get-DisplayProfileLabel ([string]$State.displayProfile)) + '）') 'Gray'
  }
  if ($Phase -eq 'wait-coldboot') {
    if ($State -and [string]$State.phase -eq 'finish-done') {
      Ln '收尾已完成，但还没冷启动生效：请【完全关机】再开机（不是重启），然后再次运行本入口。'
      Ln '下一次启动后音频/显示/PCIe 兼容模式等更改生效；再运行会进入只读确认。'
    } else {
      Ln '部署已完成，但还没冷启动生效：请【完全关机】再开机（不是重启），然后再次运行本入口。'
      if ($R -eq 'official') { Ln '冷启动后 40HX 会变成 1F06/1F07；安装官方 NVIDIA 驱动后再次运行本入口。' }
      else { Ln '冷启动后安装/确认 1F0B 魔改驱动。' }
    }
  } elseif ($Phase -eq 'wait-driver') {
    if ($R -eq 'official') {
      Ln ('官方驱动还没就绪（当前设备 ' + $H.DevId + '，状态码 ' + $H.DevCode + '，设备名 ' + $H.GpuName + '）。')
      Ln '设备名应为 NVIDIA GeForce RTX 2070 / RTX 2060 SUPER、状态码 0、nvidia-smi 能看到卡；请安装官方 NVIDIA 驱动；装好后再次运行本入口。'
      Ln '状态码 28 = 还没有匹配驱动，属正常中间状态，不是 EFI 失败。'
    } else {
      Ln ('1F0B 魔改驱动还没就绪（当前设备 ' + $H.DevId + '，状态码 ' + $H.DevCode + '）。')
      Ln '请安装/确认 1F0B 魔改驱动后再次运行本入口。'
    }
  } elseif ($Phase -eq 'done') {
    Ln '本入口已完成过收尾（状态文件记录）；本次只读确认，不再改 EFI/驱动/显示。'
    $stateProfile = if ($State -and $State.displayWanted -eq $true) { '（' + (Get-DisplayProfileLabel ([string]$State.displayProfile)) + '）' } else { '' }
    Ln ('显示选择: ' + $(if ($State -and $State.displayWanted -eq $true) { '启用' + $stateProfile } else { '未启用' }) + '；DISPLAY.CFG: ' + $(if ($H.DisplayOn) { '已启用' } else { '未启用' }))
    Ln '需要重做显示：运行 维护工具\重新启用或补做显示输出.cmd（会关闭 GSP）；关闭显示：维护工具\关闭显示输出.cmd；只修 PCIe：维护工具\恢复GEN2或GEN3.cmd。'
    Ln '要改变 ReBAR 设置或重新部署：先运行 维护工具\一键卸载.cmd，完全关机后再运行 一键解锁40HX.bat。'
  }
  Ln ''
}

function Show-UnlockResultPanel {
  param(
    [string]$Headline,
    [string]$Outcome = 'ok',
    [object[]]$Tasks = @(),
    [string[]]$UserActions = @(),
    [switch]$ClearScreen,
    [string]$LogPath = ''
  )
  if ($ClearScreen) {
    try { if (-not [Console]::IsOutputRedirected) { Clear-Host } } catch { }
  }
  $icon = switch ($Outcome) { 'ok' { '√' } 'warn' { '!' } 'fail' { '×' } default { '√' } }
  $color = switch ($Outcome) { 'ok' { 'Green' } 'warn' { 'Yellow' } 'fail' { 'Red' } default { 'Green' } }
  Say ''
  Say ('=' * 66) 'DarkGray'
  Say ('  ' + $icon + ' ' + $Headline) $color
  if (@($Tasks).Count -gt 0) {
    Say ('-' * 66) 'DarkGray'
    foreach ($task in @($Tasks)) {
      $status = [string]$task.Status
      $tIcon = switch ($status) { 'ok' { '√' } 'warn' { '!' } 'fail' { '×' } 'info' { '·' } default { '√' } }
      $tColor = switch ($status) { 'ok' { 'Green' } 'warn' { 'Yellow' } 'fail' { 'Red' } 'info' { 'Gray' } default { 'White' } }
      Say ('  ' + $tIcon + ' ' + [string]$task.Text) $tColor
      if ($task.Detail) { Say ('      ' + [string]$task.Detail) 'DarkGray' }
    }
  }
  if (@($UserActions).Count -gt 0) {
    Say ('-' * 66) 'DarkGray'
    Write-Host '  ★ 接下来你需要做' -ForegroundColor Black -BackgroundColor Yellow
    Append-Log '  ★ 接下来你需要做'
    for ($n = 0; $n -lt @($UserActions).Count; $n++) {
      Say ('    ' + ($n + 1) + '. ' + [string]$UserActions[$n]) 'White'
    }
  }
  if ($LogPath) { Say ('  日志：' + $LogPath) 'DarkGray' }
  Say ('=' * 66) 'DarkGray'
  Say ''
}

function Show-UnlockDeployResult {
  param([string]$Route, $H, [bool]$RebarSelected)
  $tasks = @()
  $warn = $false
  $tasks += @{ Status = 'ok'; Text = '写引导 + 算力 + 光追 + 开核' }
  $pcie = if ($script:PcieMode -eq 'gen2') { 'Gen2 兼容特殊模式' } else { 'Gen3 新机制（自动升速依赖随包零售 RTX 2070 显示 profile）' }
  $tasks += @{ Status = 'info'; Text = ('PCIe：' + $pcie + '（收尾时配置）') }
  if ($RebarSelected) { $tasks += @{ Status = 'ok'; Text = '显存窗口 ReBAR 8 GiB' } }
  if ($Route -eq 'official') {
    $tasks += @{ Status = 'ok'; Text = '官方驱动 DEVID 换 ID' }
  } elseif ($H -and $H.IsSwapped) {
    $tasks += @{ Status = 'ok'; Text = '关闭 DEVID，回到原生 1F0B' }
  } else {
    $tasks += @{ Status = 'ok'; Text = '原生 1F0B 保持' }
  }
  if ($script:AutoRemoveDriver) {
    if ($script:DriverRemovalFailed) {
      $warn = $true
      $tasks += @{ Status = 'warn'; Text = '旧 NVIDIA 显示驱动未完全卸载'; Detail = '可继续流程；开机后若仍显示旧驱动，先用 DDU 清理再装官方驱动。' }
    } elseif ($script:DriverRemovalPending) {
      $warn = $true
      $tasks += @{ Status = 'warn'; Text = '旧 NVIDIA 显示驱动卸载已提交'; Detail = '可能需下次开机完成；开机后仍能看到 40HX 驱动时用 DDU 兜底。' }
    } elseif (-not $script:DriverRemovalNoop) {
      $tasks += @{ Status = 'ok'; Text = '已自动卸载本机 NVIDIA 显示驱动（不需要 DDU）' }
    }
  }
  if ($script:ReBarForceUsed) {
    $warn = $true
    $tasks += @{ Status = 'warn'; Text = 'ReBAR 已按 FORCE 继续'; Detail = ('前提未完全确认：' + [string]$script:ReBarForceReason) }
  }
  $displayLabel = Get-DisplayProfileLabel $script:DisplayProfile
  $finishNote = '（收尾时应用音频默认开启/PCIe 兼容模式' + $(if ($script:DisplayWanted) { ' + 启用显示：' + $displayLabel } else { '' }) + '）'
  $actions = @()
  $actions += '完全关机再开机（不是重启；最好断电 10 秒）'
  if ($Route -eq 'official') {
    if ($script:DriverRemovalFailed -or $script:DriverRemovalPending) {
      $actions += '冷启动后先用 DDU 清理旧 NVIDIA 驱动，再装官方 NVIDIA 驱动'
    } else {
      $actions += '冷启动后安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）'
    }
  } elseif ($H -and $H.IsSwapped) {
    $actions += '冷启动后确认设备回到 1F0B，并装好 1F0B 魔改驱动'
  } else {
    $actions += '冷启动后安装/确认 1F0B 魔改驱动'
  }
  $actions += ('再次双击 一键解锁40HX.bat → 自动收尾' + $finishNote)
  $outcome = if ($warn) { 'warn' } else { 'ok' }
  $headline = if ($warn) { '首次部署完成（有注意项）' } else { '首次部署完成' }
  Show-UnlockResultPanel -Headline $headline -Outcome $outcome -Tasks $tasks -UserActions $actions -ClearScreen -LogPath $script:LogPath
}

function Show-UnlockFinishResult {
  param([string]$Route)
  $tasks = @()
  $pcie = if ($script:PcieMode -eq 'gen2') { 'Gen2 兼容特殊模式' } else { 'Gen3 新机制' }
  $tasks += @{ Status = 'ok'; Text = ('PCIe 处理：' + $pcie) }
  $tasks += @{ Status = 'ok'; Text = ('音频输出：' + $(if ($script:AudioWanted) { '开启（默认）' } else { '关闭' })) }
  if ($script:DisplayWanted) {
    $displayLabel = Get-DisplayProfileLabel $script:DisplayProfile
    $tasks += @{ Status = 'ok'; Text = ('显示输出启用：' + $displayLabel + '（GSP 已关闭）') }
  }
  $tasks += @{ Status = 'ok'; Text = '收尾状态已保存' }
  $actions = @(
    '完全关机再开机（不是重启）',
    '登录后等待约 15 秒',
    '双击 解锁状态检查.bat 确认结果'
  )
  Show-UnlockResultPanel -Headline '自动收尾完成' -Outcome 'ok' -Tasks $tasks -UserActions $actions -ClearScreen -LogPath $script:LogPath
}

function Show-RouteNextSteps {
  param([string]$R, [string]$Stage, $H)
  Ln ''
  Ln '==== 下一步 ====' 'Cyan'
  if ($Stage -eq 'deploy') {
    Ln '  1. 必须【完全关机】再开机（不是重启）；最好拔电 10 秒。'
    if ($R -eq 'native') {
      Ln '  2. 安装/确认 1F0B 魔改驱动；进入 Windows 等待约 15 秒后，再次双击本入口。'
    } else {
      Ln '  2. 冷启动后 40HX 变 1F06/1F07、状态码 28 属正常；直接安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）。'
      if ($script:DriverRemovalFailed) {
        Ln '     [注意] 自动卸载尚未全部成功：如旧驱动仍在，请先用 DDU 清理后再装官方驱动。'
      } elseif (-not $DryRun -and $script:AutoRemoveDriver) {
        if ($script:DriverRemovalPending) {
          Ln '     NVIDIA 显示驱动卸载已提交，可能需下次开机完成；若开机后仍能看到 40HX 的驱动，请用 DDU 兜底。'
        } elseif (-not $script:DriverRemovalNoop) {
          Ln '     脚本已在本机自动卸载 NVIDIA 显示驱动（不重启），不需要 DDU。'
        }
      }
      Ln '  3. 官方驱动装好（状态码 0、设备名正常）后，再次双击本入口。'
    }
    Ln '  再次运行本入口会自动收尾（音频默认开 + 按首次选择启用显示 + PCIe 兼容模式）；不需要另外找收尾脚本。'
    $dpNote = if ($script:DisplayProfile -eq 'rtx2070') { '' } else { '；' + (Get-DisplayProfileLabel $script:DisplayProfile) }
    Ln ('  首次显示输出选择：' + $(if ($script:DisplayWanted) { '启用（收尾时生效；启用时会关闭 GSP）' + $dpNote } else { '不启用' }))
    Ln '  回滚/卸载：维护工具\一键卸载.cmd；只修 PCIe：维护工具\恢复GEN2或GEN3.cmd'
  } elseif ($Stage -eq 'finish') {
    Ln '  1. 必须【完全关机】再开机（不是重启）；登录后等待约 15 秒。'
    Ln '  2. 双击 解锁状态检查.bat 确认结果。'
    if ($script:DisplayWanted) { Ln ('  3. 显示输出已启用（' + (Get-DisplayProfileLabel $script:DisplayProfile) + '，会关闭 GSP）；需要关闭运行 维护工具\关闭显示输出.cmd。') }
    else { Ln '  3. 显示输出未启用；以后需要 DP/DVI 输出时运行 维护工具\重新启用或补做显示输出.cmd。' }
    Ln '  ReBAR 只在首次部署时写入，本次收尾不改 ReBAR。'
  }
  Ln ('  本次日志: ' + $script:LogPath)
}

function Write-RouteNextFile {
  param([string]$R, [string]$Stage, $H)
  try {
    $p = Join-Path $script:Here '下一步-重启后看这里.txt'
    $lines = @()
    if ($Stage -eq 'deploy') {
      $lines += ('CMP 40HX 首次部署完成 —— ' + (Get-RouteLabel $R) + '（' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '）')
      $lines += ''
      $lines += '★ 必须【完全关机】再开机（不是重启）：算力解锁和 DEVID 在开机 EFI 阶段生效；音频/显示/PCIe 兼容模式在收尾后生效。'
      $lines += '做法：开始菜单→关机，最好拔电 10 秒再开机。'
      $lines += ''
      if ($R -eq 'official') {
        $lines += '1. 开机后 40HX 变 1F06/1F07、状态码 28 属正常；直接安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）。'
        if ($script:DriverRemovalFailed) { $lines += '   [注意] 自动卸载尚未全部成功：如旧驱动仍在，请先用 DDU 清理后再装官方驱动。' }
        elseif ($script:AutoRemoveDriver) {
          if ($script:DriverRemovalPending) { $lines += '   （驱动卸载已提交，可能需下次开机完成；若开机后仍能看到 40HX 的驱动，请用 DDU 兜底）' }
          elseif (-not $script:DriverRemovalNoop) { $lines += '   （部署末尾已自动卸载本机 NVIDIA 显示驱动，不重启；不需要 DDU）' }
        }
        $lines += '2. 官方驱动装好（状态码 0、设备名正常）后，再次双击本入口：会自动收尾（音频默认开 + 按首次选择启用显示 + PCIe 兼容模式）。'
      } else {
        $lines += '1. 冷启动后安装/确认 1F0B 魔改驱动。'
        $lines += '2. 进入 Windows 等待约 15 秒后，再次双击本入口：会自动收尾（音频默认开 + 按首次选择启用显示 + PCIe 兼容模式）。'
      }
      $dpNoteFile = if ($script:DisplayProfile -eq 'rtx2070') { '' } else { '；' + (Get-DisplayProfileLabel $script:DisplayProfile) }
      $lines += ('3. 首次显示输出选择：' + $(if ($script:DisplayWanted) { '启用（收尾时写入，启用时会关闭 GSP）' + $dpNoteFile } else { '不启用' }))
      $lines += '4. 回滚/卸载：维护工具\一键卸载.cmd；只修 PCIe：维护工具\恢复GEN2或GEN3.cmd'
    } else {
      $lines += ('CMP 40HX 自动收尾完成 —— ' + (Get-RouteLabel $R) + '（' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '）')
      $lines += ''
      $lines += '★ 必须【完全关机】再开机（不是重启）；登录后等待约 15 秒。'
      $lines += '然后双击 解锁状态检查.bat 确认结果。'
      $finishProfile = '；' + (Get-DisplayProfileLabel $script:DisplayProfile)
      $lines += ('显示输出：' + $(if ($script:DisplayWanted) { '已启用（会关闭 GSP）' + $finishProfile + '；关闭显示用 维护工具\关闭显示输出.cmd' } else { '未启用；需要时运行 维护工具\重新启用或补做显示输出.cmd' }))
      $lines += 'ReBAR 只在首次部署时写入，本次收尾未改 ReBAR。'
    }
    $lines += ('本次日志：' + $script:LogPath)
    $lines += ''
    [IO.File]::WriteAllLines($p, $lines, (New-Object System.Text.UTF8Encoding($true)))
  } catch { Wr ('写 下一步-重启后看这里.txt 失败: ' + $_.Exception.Message) }
}

function Show-NextSteps {
  param([string]$Pick, $H, [string]$Mode = '')
  Ln ''
  Ln '==== 下一步 ====' 'Cyan'
  if ($Pick -eq '3' -and $Mode -eq 'gen2') {
    Ln '  1. 若刚才没有立即请求到 Gen2，完全关机再开机一次'
    Ln '  2. 登录后等待约 15 秒，再双击 解锁状态检查.bat'
  } elseif ($Pick -eq '3' -and $Mode -eq 'gen3') {
    Ln '  1. 若刚才没有立即请求到 Gen3，完全关机再开机一次'
    Ln '  2. 登录后等待约 15 秒，再双击 解锁状态检查.bat'
  } else {
    Ln '  登录后等待约 15 秒，再双击 解锁状态检查.bat'
  }
}
function Write-NextStepsFile {
  param([string]$Pick, [string]$Text, $H)
  try {
    $p = Join-Path $script:Here '下一步-重启后看这里.txt'
    $lines = @(
      ('CMP 40HX 维护操作完成 —— 下一步（' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '）'),
      '',
      '★ 本次没有改部署路线/EFI（只修 PCIe 或维护操作）。',
      '登录后等待约 15 秒，双击 解锁状态检查.bat。',
      '',
      ('本次结果：' + $Text),
      ('本次日志：' + $script:LogPath),
      ''
    )
    [IO.File]::WriteAllLines($p, $lines, (New-Object System.Text.UTF8Encoding($true)))
  } catch { Wr ('写 下一步-重启后看这里.txt 失败: ' + $_.Exception.Message) }
}
# =============================================================================
# 主流程
# =============================================================================
Set-Rc 999 'RUNNING'
Ln '============================================================' 'Cyan'
Ln ' 一键解锁 40HX（算力 + PCIe + ReBAR）—— v3.2.1 引擎' 'Cyan'
Ln '============================================================' 'Cyan'
Info ('本包目录: ' + $script:Here)
Info ('v3 工具目录: ' + $script:Gen3Dir)
if ($MainDir) { Info ('MainDir 参数: ' + $MainDir + '（v3 模式不依赖旧主线安装器）') }
Info ('本次日志: ' + $script:LogPath)

if ($Choice -eq 'check') {
  $H = Get-Health
  Show-Health $H
  Show-SetupHints $H
  Show-Verdict $H
  Show-ResidueScan (Get-ResidueScan $H)
  Ln ''
  if ($H.Admin) {
    $adv = Get-Advice $H
    Ln ('★ 建议: ' + $adv.Why) 'Cyan'
  } else {
    Ln '★ 下一步: 双击 一键解锁40HX.bat（会自动提权）进行安装/修复。' 'Cyan'
  }
  Ln '  （体检只读，不碰硬件；本入口只做状态检查）'
  Set-Rc 0 'check-only'
  exit 0
}

if (-not (Test-Admin)) {
  Bad '必须管理员运行（双击 一键解锁40HX.bat 会自动提权）'
  Set-Rc 2 'not-admin'
  exit 2
}

$H = Get-Health
Show-Health $H
Show-SetupHints $H
Show-Verdict $H
$residueScan = Get-ResidueScan $H
Show-ResidueScan $residueScan
if ($PickRoute -and $Route -eq 'auto' -and $Choice -in @('1','2','3','4','5','menu')) {
  $routePick = Resolve-UnlockRouteSelection
  if ($routePick.Error) {
    Bad $routePick.Error
    Set-Rc 2 'need-route'
    exit 2
  }
  if ($routePick.Canceled) {
    Ln ''
    Ln '已停下，什么都没改。' 'Yellow'
    Set-Rc 0 'user-abort'
    exit 0
  }
  $Route = [string]$routePick.Route
  if ($routePick.FromState) {
    Info ('检测到已部署路线：' + (Get-RouteLabel $Route) + '；本次自动沿用（要换路线请先运行 一键卸载）')
  } else {
    Info ('解锁路线：' + (Get-RouteLabel $Route))
  }
}
if ($Route -eq 'auto') {
  if ($Choice -in @('1','2','4','5','menu')) {
    Bad '请使用 一键解锁40HX.bat（会自动选择或沿用路线），或直接传 -Route native / official'
    Set-Rc 2 'need-route'
    exit 2
  }
}

if ($Route -ne 'auto') {
  $script:ActiveRoute = $Route
  $script:UnlockState = Read-UnlockState
  if ($script:UnlockState -and [string]$script:UnlockState.pcieMode -in @('gen2','gen3')) { $script:PcieMode = [string]$script:UnlockState.pcieMode }
  Ln ''
  Ln ('==== 入口：' + (Get-RouteLabel $Route) + ' ====') 'Cyan'
  if (-not $H.EspChecked -or $H.EspError) {
    Bad ('读不到 ESP，无法判断当前部署阶段（' + $H.EspError + '）；为避免误重装，本次不执行。确认管理员权限/ESP 挂载后重试。')
    Set-Rc 1 'esp-unreadable'
    exit 1
  }
  if ($H.Pnp.Ambiguous) {
    Bad ('检测到 ' + $H.Pnp.Count + ' 个 40HX 候选设备；为避免改错设备，本次不执行。请只保留一张 40HX，或确认设备匹配（SUBSYS_88041043 / CC_0302）后重试。')
    Set-Rc 1 'device-ambiguous'
    exit 1
  }
  $switchGuard = Test-RouteSwitchGuard $H $Route $script:UnlockState ([bool]$AllowRouteSwitch)
  $script:SwitchedAtBootForSave = ''
  $script:PrevRouteForSave = ''
  if ($switchGuard.IsSwitch -and $AllowRouteSwitch) {
    $script:SwitchedAtBootForSave = [string]$H.BootTime
    $script:PrevRouteForSave = [string]$switchGuard.PrevRoute
  } elseif ($script:UnlockState -and [string]$script:UnlockState.switchedAtBootTime -and $H.BootTime -and ([string]$script:UnlockState.switchedAtBootTime -eq [string]$H.BootTime)) {
    # 同路线重试/重部署时保留本次启动内的切换记录，防止随后再跨路线绕过 switch-same-boot。
    $script:SwitchedAtBootForSave = [string]$script:UnlockState.switchedAtBootTime
    $script:PrevRouteForSave = [string]$script:UnlockState.previousRoute
  }
  if ($switchGuard.Block) {
    Bad $switchGuard.Msg
    Ln '  跨路线不会自动重写：一次开机只走一条路线。请先运行 维护工具\一键卸载.cmd，再【完全关机】后开机，然后重新双击当前入口。' 'Yellow'
    Ln '  （高级维护才可使用 ps1 的 -AllowRouteSwitch；入口 .bat 不提供这个开关。）' 'Gray'
    Set-Rc 1 $switchGuard.Code
    exit 1
  }
  $phase = Get-RoutePhase $H $Route $script:UnlockState
  if ($phase -eq 'finish') {
    $rz = Resolve-ResidueScan $residueScan
    if (-not $rz.Ok) {
      Set-Rc $rz.Rc $rz.Code
      exit $rz.Rc
    }
    $autoClean = @($residueScan.Items | Where-Object { $_.Level -eq 'auto' -and $_.Kind -in @('task','fw') })
    if ($autoClean.Count -gt 0) {
      $autoOk = Remove-LegacyReBarEntries
      if ($autoOk) { $autoOk = Remove-LegacyTasks }
      if (-not $autoOk) {
        Bad '收尾前清理旧自研任务/启动项失败；本次未继续收尾。请先查看上面的失败行，必要时运行 维护工具\一键卸载.cmd 后完全关机重装。'
        Set-Rc 1 'residue-clean-failed'
        exit 1
      }
      if (-not $DryRun) { Info '收尾前已清理旧自研任务/启动项' }
    }
    $script:DisplayWanted = $false
    $script:DisplayProfile = 'rtx2070'
    if ($script:UnlockState -and [string]$script:UnlockState.route -eq $Route -and $script:UnlockState.displayWanted -eq $true) {
      $script:DisplayWanted = $true
      if ([string]$script:UnlockState.displayProfile -in @('standard','dpplus','v20','rtx2070')) { $script:DisplayProfile = [string]$script:UnlockState.displayProfile }
      elseif ([string]::IsNullOrWhiteSpace([string]$script:UnlockState.displayProfile)) { $script:DisplayProfile = 'standard' }
    }
    $script:AudioWanted = $true
    if ($script:UnlockState -and [string]$script:UnlockState.route -eq $Route -and $script:UnlockState.audio -eq $false) { $script:AudioWanted = $false }
    if ($Audio -eq 'yes') { $script:AudioWanted = $true } elseif ($Audio -eq 'no') { $script:AudioWanted = $false }
    if (-not (Invoke-RouteFinish $H $Route)) {
      Set-Rc 1 'finish-failed'
      exit 1
    }
    if (-not $DryRun) {
      $saved = Save-UnlockState @{
        version = 1
        route = $Route
        rebar = [bool]$H.RebarOn
        pcieMode = $script:PcieMode
        displayWanted = [bool]$script:DisplayWanted
        displayEnabled = [bool]$script:DisplayWanted
        displayProfile = [string]$script:DisplayProfile
        audio = [bool]$script:AudioWanted
        phase = 'finish-done'
        devId = $H.DevId
        bootTime = [string]$H.BootTime
        switchedAtBootTime = if ($script:UnlockState) { [string]$script:UnlockState.switchedAtBootTime } else { '' }
        previousRoute = if ($script:UnlockState) { [string]$script:UnlockState.previousRoute } else { '' }
        updatedAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
        lastLog = $script:LogPath
      }
      if (-not $saved) {
        Write-RouteNextFile $Route 'finish' $H
        Show-RouteNextSteps $Route 'finish' $H
        Bad '收尾动作已完成，但状态文件写入失败；请按“下一步”完全关机再开机，并确认包目录可写后重跑本入口。'
        Set-Rc 1 'state-write-failed'
        exit 1
      }
      Write-RouteNextFile $Route 'finish' $H
    }
    if ($DryRun) {
      Show-RouteNextSteps $Route 'finish' $H
      Ln ''
      Ln ('日志: ' + $script:LogPath) 'Cyan'
    } else {
      Show-UnlockFinishResult -Route $Route
    }
    Set-Rc 0 'finish-done'
    exit 0
  }
  if ($phase -in @('wait-coldboot','wait-driver','done')) {
    Show-RouteStatus $Route $phase $H $script:UnlockState
    Set-Rc 0 ('route-' + $phase)
    exit 0
  }

  if ($Choice -notin @('1','2','3','4','menu')) {
    Bad ('本入口的高级参数只接受 -Choice 1-4（1 = Gen3 新机制+ReBAR，2 = Gen3 新机制，3 = Gen2 兼容+ReBAR，4 = Gen2 兼容），收到: ' + $Choice)
    Set-Rc 2 'bad-choice'
    exit 2
  }
  if ($switchGuard.Msg) { Wr $switchGuard.Msg }
  if ($switchGuard.IsSwitch -and $AllowRouteSwitch) {
    Ln '  切换后需按新路线安装匹配驱动；显示器先接核显/备用输出。' 'Yellow'
  }
  $rz = Resolve-ResidueScan $residueScan -BlockOnly
  if (-not $rz.Ok) {
    Set-Rc $rz.Rc $rz.Code
    exit $rz.Rc
  }
  Ln ''
  $routeTitle = if ($Route -eq 'official') { '改用官方驱动' } else { '1F0B 魔改驱动' }
  $script:AutoRemoveDriver = [bool](Test-AutoDriverRemoval $H $Route -Skip:$SkipDriverRemoval)
  $rebarRecommend = if ($H.Bar1 -eq 8192 -or $H.Above4G.State -eq 'yes') { '1' } else { '2' }
  $routeChoiceNo = ''
  $autoRebar = ($rebarRecommend -eq '1')
  $autoRebarWhy = if ($autoRebar) {
    if ($H.Above4G.State -eq 'yes') { '系统已开启 Above 4G' }
    elseif ($H.Bar1 -eq 8192) { '当前已启用 8 GB 显存窗口' }
    else { '按推荐开启' }
  } else { '未检测到 Above 4G 窗口' }
  $displayPreset = $false
  $tuiConfirmed = $false
  if ($Choice -eq 'menu') {
    if ($Yes) { $routeChoiceNo = $rebarRecommend }
    else {
      $selGen3 = $true
      $selRebar = $autoRebar
      $selDisplay = $false
      $useTui = ($Display -eq 'ask') -and (Test-UnlockTuiAvailable)
      if ($useTui) {
        $tuiLink = Get-HostDisplayLink
        $tuiResult = Read-UnlockChoiceTui -RouteTitle $routeTitle -InitialGen3 $true -InitialRebar $autoRebar -AutoRebarWhy $autoRebarWhy -Link $tuiLink
        if (-not $tuiResult) {
          Ln ''
          Ln '已停下，什么都没改。' 'Yellow'
          Set-Rc 0 'user-abort'
          exit 0
        }
        $selGen3 = [bool]$tuiResult.Gen3
        $selRebar = [bool]$tuiResult.Rebar
        $selDisplay = [bool]$tuiResult.Display
        if ($selGen3) { if ($selRebar) { $routeChoiceNo = '1' } else { $routeChoiceNo = '2' } }
        else { if ($selRebar) { $routeChoiceNo = '3' } else { $routeChoiceNo = '4' } }
        $script:DisplayWanted = $selDisplay
        $displayPreset = $true
        if ($selDisplay) {
          $script:DisplayProfile = if ([string]$tuiResult.Profile -eq 'dpplus') { 'dpplus' } else { 'rtx2070' }
          $tuiScope = if ($tuiLink -and [string]$tuiLink.Source -eq 'non-40hx') { '（仅统计非 40HX 显示器）' }
            elseif ($tuiLink -and [string]$tuiLink.Source -eq 'partial') { '（部分显示器无法识别所属显示卡）' }
            else { '' }
          if ($tuiLink -and $tuiLink.Note) { Info $tuiLink.Note }
          if ($tuiLink -and -not $tuiLink.Detected -and $tuiLink.Error) { Info ('显示接口检测失败：' + [string]$tuiLink.Error) }
          Info ('显示链路初判：' + $(if ($tuiLink -and $tuiLink.Detected) { [string]$tuiLink.Label } else { '未检测到' }) + $tuiScope + ' → 显示 profile：' + (Get-DisplayProfileLabel $script:DisplayProfile))
        } else {
          $script:DisplayProfile = 'rtx2070'
        }
        $tuiConfirmed = $true
      } else {
      Ln ('40HX 一键解锁 · 首次部署（' + $routeTitle + '）') 'Cyan'
      Ln ''
      Ln '第 1/2 步 · 勾选要解锁的项目' 'White'
      Ln ''
      Ln '  [x] 算力 + 光追 + 开核 SM（固定；EFI 一体解锁，不能取消）' 'Green'
      Ln ('  显存窗口（ReBAR）建议：' + $(if ($autoRebar) { '开启' } else { '关闭' }) + ' — ' + $autoRebarWhy) 'Gray'
      Ln ''
      Ln '  输入编号切换勾选（可一次输入多个，用空格隔开）；直接回车 = 按当前勾选开始'
      $menuOk = $false
      for ($tryR = 1; $tryR -le 20; $tryR++) {
        Write-Host ('  [1] PCIe 高速 Gen3 ' + $(if ($selGen3) { '[x]' } else { '[ ]' })) -ForegroundColor White
        Write-Host ('      [2] 显存窗口 ReBAR 8 GiB ' + $(if ($selRebar) { '[x]' } else { '[ ]' })) -ForegroundColor White
        Write-Host ('      [3] 显示输出 DP / DVI ' + $(if ($selDisplay) { '[x]' } else { '[ ]' })) -ForegroundColor White
        $ansR = Read-Host '  切换编号 / 直接回车开始'
        $aR = if ($null -eq $ansR) { '' } else { $ansR.Trim() }
        if ([string]::IsNullOrWhiteSpace($aR)) { $menuOk = $true; break }
        $toks = @($aR -split '[\s,，、]+' | Where-Object { $_ })
        $bad = @($toks | Where-Object { $_ -notin @('1','2','3') }).Count -gt 0
        if ($bad) { Wr ('只认 1（PCIe Gen3）/ 2（ReBAR）/ 3（显示输出），整行未生效，收到: ' + $ansR); continue }
        foreach ($tk in $toks) {
          if ($tk -eq '1') { $selGen3 = -not $selGen3 }
          elseif ($tk -eq '2') { $selRebar = -not $selRebar }
          else { $selDisplay = -not $selDisplay }
        }
      }
      if (-not $menuOk) { Bad '连续 20 次输入不认识 → 什么都没改'; Set-Rc 2 'bad-menu-choice'; exit 2 }
      if ($selGen3) { if ($selRebar) { $routeChoiceNo = '1' } else { $routeChoiceNo = '2' } }
      else { if ($selRebar) { $routeChoiceNo = '3' } else { $routeChoiceNo = '4' } }
      $script:DisplayWanted = $selDisplay
      $displayPreset = $true
      if ($selDisplay -and $Display -ne 'no') {
        $hostLink = Get-HostDisplayLink
        $script:DisplayProfile = Get-J1DisplayProfile $hostLink
        Info ('显示 profile：' + (Get-DisplayProfileLabel $script:DisplayProfile))
      }
      }
    }
  } else {
    $routeChoiceNo = $Choice
    $script:DisplayProfile = Get-ExplicitDisplayProfile $Route $Display $script:UnlockState
  }
  $script:PcieMode = if ($routeChoiceNo -in @('3','4')) { 'gen2' } else { 'gen3' }
  if ($Audio -eq 'no') { $script:AudioWanted = $false }
  elseif ($Audio -eq 'yes') { $script:AudioWanted = $true }
  else { $script:AudioWanted = -not ($script:UnlockState -and $script:UnlockState.audio -eq $false) }
  $pick = Convert-RouteChoiceToPick $Route $routeChoiceNo
  if (-not $pick) { Bad ('无法识别选项: ' + $routeChoiceNo); Set-Rc 2 'bad-choice'; exit 2 }
  $Choice = $pick
  if (-not $tuiConfirmed) {
    Ln ''
    Ln ('第 2/2 步 · 确认开始（' + $routeTitle + '）') 'White'
    $selSummary = '已选：' + $(if ($script:PcieMode -eq 'gen2') { 'Gen2 兼容（特殊模式）' } else { 'Gen3（新机制）' }) + ' · 显存窗口（ReBAR）' + $(if (Test-RebarOption $Choice) { '开启' } else { '关闭' })
    $selSummary += ' · 音频输出' + $(if ($script:AudioWanted) { '开启（默认）' } else { '关闭' })
    if ($displayPreset) {
      $shownDisplay = $script:DisplayWanted
      if ($Display -eq 'yes') { $shownDisplay = $true }
      elseif ($Display -eq 'no') { $shownDisplay = $false }
      $profileNote = '（' + (Get-DisplayProfileLabel $script:DisplayProfile) + '）'
      $selSummary += ' · 显示输出' + $(if ($shownDisplay) { '开启' + $profileNote } else { '关闭' })
    }
    Ln $selSummary 'Gray'
  }
}

if ($Choice -eq 'undo') {
  Ln ''
  Ln '== 撤销 ReBAR（算力和 PCIe 不动）==' 'Cyan'
  if (Invoke-UndoReBar $H) {
    Ln ''
    Ln 'ReBAR 撤销完成。完全关机再开机后，BAR1 应回到 64 MiB（算力/PCIe 不受影响）。' 'Green'
    Set-Rc 0 'undo-done'
    exit 0
  }
  Ln ''
  Ln '撤销未能全部完成（见上方红色 × / 黄色 ! 项）' 'Red'
  Set-Rc 1 'undo-partial'
  exit 1
}

if ($Choice -eq 'uninstall') {
  Ln ''
  Ln '== 卸载 40HX 解锁 ==' 'Cyan'
  if (Invoke-Uninstall $H) {
    Ln ''
    Ln '卸载完成。完全关机再开机；如需恢复原始状态，请按上面提示检查。' 'Green'
    Set-Rc 0 'uninstall'
    exit 0
  }
  if ($script:UninstallAborted) { Set-Rc 0 'user-abort'; exit 0 }
  Ln ''
  Ln '卸载未全部完成（见上面提示）' 'Red'
  Set-Rc 1 'uninstall-partial'
  exit 1
}

  Ln ''
  Ln '接下来会自动做' 'Cyan'
  if (Test-DevidOption $Choice) {
    if ($H.IsSwapped) {
      Write-StepLines -Auto @('重写开机引导（EFI/DEVID/ReBAR；不换显卡型号）', '本次不卸载现有 NVIDIA 显卡驱动') -You @('确认官方 NVIDIA 驱动正常（有问题先装好）', '再运行一次本入口 → 完成收尾')
    } elseif ($script:AutoRemoveDriver) {
      Write-StepLines -Auto @('写好开机引导（EFI/DEVID/ReBAR）', '卸载本机全部 NVIDIA 显卡驱动（不用重启）') -You @('完全关机再开机 → 显卡显示为 RTX 2070 / 2060 SUPER', '安装官方 NVIDIA 驱动（621.01 或更新）', '再运行一次本入口 → 完成收尾')
    } else {
      Write-StepLines -Auto @('写好开机引导（EFI/DEVID/ReBAR）', '本次不卸载现有 NVIDIA 显卡驱动') -You @('完全关机再开机 → 显卡显示为 RTX 2070 / 2060 SUPER', '安装/确认官方 NVIDIA 驱动（621.01 或更新）', '再运行一次本入口 → 完成收尾')
    }
  } elseif ((Test-NativeOption $Choice) -and $H.IsSwapped) {
    Write-StepLines -Auto @('写好开机引导（EFI/DEVID/ReBAR），关闭官方驱动型号切换') -You @('完全关机再开机 → 显卡回到 1F0B', '安装 1F0B 魔改驱动', '再运行一次本入口 → 完成收尾')
  } else {
    Write-StepLines -Auto @('写好开机引导（EFI/DEVID/ReBAR）') -You @('完全关机再开机', '安装/确认 1F0B 魔改驱动正常', '再运行一次本入口 → 完成收尾')
  }
  Ln ''
  Ln '[注意] 开始前请确认' 'Yellow'
  if (Test-DevidOption $Choice) {
    Ln '  · 显示器接核显或备用接口（不要接 40HX）' 'White'
    if ($H.IsSwapped) {
      Ln '  · 官方驱动正常、只想修传输速度 → 可改用 维护工具\恢复GEN2或GEN3.cmd' 'White'
      Ln '  · 显卡显示异常或未识别 → 先装好官方驱动（旧驱动残留用 DDU）' 'White'
    } else {
      Ln '  · 官方 NVIDIA 驱动已下载好' 'White'
      if ($script:AutoRemoveDriver) { Ln '  · 同意卸载本机全部 NVIDIA 显卡驱动' 'White' }
      Ln '  · 本机没有真正的 RTX 2070 / 2060 SUPER（会误认型号）' 'White'
    }
  } else {
    Ln '  · 显示器接核显或备用接口（不要接 40HX）' 'White'
    Ln '  · 1F0B 魔改驱动已准备好，或冷启动后再装' 'White'
    if ($H.IsSwapped) { Ln '  · 有明确理由要切回 1F0B（切回通常没有收益）' 'White' }
  }

  if (Test-RebarOption $Choice) {
    Ln ''
    Ln 'ReBAR 说明（实验功能）' 'Yellow'
    if ($H.Above4G.State -eq 'yes') {
      Ln '  [OK] 系统检测：Above 4G 已开启' 'Green'
    } elseif ($H.Above4G.State -eq 'no') {
      Ln '  [注意] 系统检测：未检测到 4G 以上窗口' 'Yellow'
      Ln '         要用 ReBAR 请进 BIOS 打开 Above 4G Decoding；没把握可退出，在勾选菜单里取消 ReBAR 后重装' 'Yellow'
    } else {
      Ln '  [注意] 系统检测：读不到 4G 以上窗口' 'Yellow'
      Ln '         没把握可退出，在勾选菜单里取消 ReBAR 后重装；有把握可在 BIOS 确认 Above 4G Decoding 后继续（会要求输入 FORCE）' 'Yellow'
    }
    Ln '  · 要用 ReBAR，BIOS 里还需要打开 Re-Size BAR Support；不满足会自动恢复，系统照常启动'
    Ln '  · 首次冷启动后，看显存窗口是否从 64 MB 变成 8 GB'
    Ln '  · 想取消：一键卸载后重装（维护命令见排查指引）'
    # 28 = 没有匹配驱动（刚卸完驱动等预期中间状态），不是设备/驱动故障，不按 ReBAR 风险处理。
    $rebarRisk = ($H.Above4G.State -ne 'yes') -or ($H.DevOk -and $H.DevCode -and $H.DevCode -notin @('0','28'))
    if ($rebarRisk) {
      $riskWhy = @()
      if ($H.Above4G.State -ne 'yes') { $riskWhy += '未确认 Above 4G' }
      if ($H.DevOk -and $H.DevCode -and $H.DevCode -notin @('0','28')) { $riskWhy += ('显卡驱动异常（状态码 ' + $H.DevCode + '）') }
      $riskWhyTxt = ($riskWhy -join '；')
      if ($Force) {
        $script:ReBarForceUsed = $true
        $script:ReBarForceReason = $riskWhyTxt
        Wr ('按 -Force 继续（ReBAR 前提没完全满足：' + $riskWhyTxt + '）')
      } else {
        Wr ('ReBAR 前提没完全满足（' + $riskWhyTxt + '）——现在装带 ReBAR 的方案有风险')
        if ($Yes) { Bad '非交互模式且没给 -Force → 不自动放行，退出（要强行装请加 -Force）'; Set-Rc 2 'need-force'; exit 2 }
        Write-ActionBand '>> 仍要强制安装？输入 FORCE 后回车        其它键 = 退出' -Danger
        $ans = Read-Host '  >'
        if ($ans -ne 'FORCE') { Ln ''; Ln '已停下，什么也没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
        $script:ReBarForceUsed = $true
        $script:ReBarForceReason = $riskWhyTxt
        Wr '用户执意继续（FORCE）'
      }
    }
  }

  if (Test-DevidOption $Choice) {
    $devAutoNote = if ($script:AutoRemoveDriver) { '并接受自动卸载本机 NVIDIA 显示驱动' } else { '本次不自动卸载现有显示驱动' }
    $devRisk = (-not $H.IsSwapped) -or $script:AutoRemoveDriver
    if (-not $DryRun) {
      if ($Yes) {
        if (-not $Force) { Bad ('非交互模式部署官方路线必须显式 -Force（先确认显示器/备用输出、官方驱动已准备好，' + $devAutoNote + '）'); Set-Rc 2 'need-force'; exit 2 }
        Wr '按 -Force 继续（非交互）'
      } elseif ($devRisk) {
        Write-ActionBand '>> 确认无误：输入 DEVID 后回车        其它键 = 退出，不改任何东西'
        $ansDev = Read-Host '  >'
        if ($ansDev -ne 'DEVID') { Ln ''; Ln '已停下，什么都没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
      } else {
        Write-ActionBand '>> 确认无误：回车继续        输入 n = 取消，不改任何东西'
        $ansDev = Read-Host '  >'
        if ($ansDev -and $ansDev.Trim().ToLowerInvariant() -eq 'n') { Ln ''; Ln '已停下，什么都没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
      }
    }
  }

  if ((Test-NativeOption $Choice) -and $H.IsSwapped) {
    if (-not $DryRun) {
      if ($Yes) {
        if (-not $Force) { Bad '非交互模式从 DEVID 切回原生 1F0B 必须显式 -Force（先确认显示器/备用输出和魔改驱动已准备好）'; Set-Rc 2 'need-force'; exit 2 }
        Wr '按 -Force 继续（非交互）'
      } else {
        Write-ActionBand '>> 确认无误：输入 NATIVE 后回车        其它键 = 退出，不改任何东西'
        $ansNative = Read-Host '  >'
        if ($ansNative -ne 'NATIVE') { Ln ''; Ln '已停下，什么都没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
      }
    }
  }

if ($script:ActiveRoute -ne 'auto') {
  if ($Display -eq 'ask' -and $displayPreset) {
    # 显示输出已在第 1 步勾选里决定，不再重复询问
  }
  elseif ($Display -eq 'yes') { $script:DisplayWanted = $true }
  elseif ($Display -eq 'no') { $script:DisplayWanted = $false }
  elseif ($DryRun) { $script:DisplayWanted = $false; Info '[DryRun] 跳过显示输出询问（实际首次部署会问一次）' }
  elseif ($Yes) { $script:DisplayWanted = $false; Info '非交互模式：显示输出按不启用记录（要启用请加 -Display yes）' }
  else {
    Ln ''
    Ln '显示输出 · 要不要用 40HX 接显示器（只问一次）' 'White'
    Ln '  启用 40HX 的显示器接口（DP / DVI）？' 'White'
    Ln '  启用后，收尾时会自动设好显示输出（下次开机生效）' 'Gray'
    Ln '  部署阶段先不改显示设置，只记住这次选择' 'Gray'
    Ln ''
    Write-Host '  [y]' -ForegroundColor Green -NoNewline
    Write-Host '  启用' -ForegroundColor White -NoNewline
    Write-Host '        [n]' -ForegroundColor Green -NoNewline
    Write-Host '  不启用' -ForegroundColor White
    Ln ''
    Write-ActionBand '>> 输入 y 启用 / n 不启用        （直接回车 = n）'
    $selD = $false
    for ($tryD = 1; $tryD -le 3; $tryD++) {
      $ansD = Read-Host '  >'
      if ([string]::IsNullOrWhiteSpace($ansD)) { $selD = $false; break }
      $ad = $ansD.Trim().ToLowerInvariant()
      if ($ad -in @('y','yes')) { $selD = $true; break }
      if ($ad -in @('n','no')) { $selD = $false; break }
      Wr ('只认 y 或 n（收到: ' + $ansD + '）')
    }
    $script:DisplayWanted = $selD
  }
}

if ($script:ActiveRoute -ne 'auto' -and $script:PcieMode -eq 'gen3' -and -not $script:DisplayWanted) {
  Wr '提示：新版 PCIe 自动 Gen3 依赖显示输出（随包零售 RTX 2070 profile）；当前未勾选显示输出 → EFI 仍解锁 Gen3 能力，但自动升速不会生效，登录后可手动请求 Gen3'
}

if ($script:ActiveRoute -ne 'auto') {
  # 放在所有路线/显示确认之后：用户在前面任何一步取消都不会先禁用第三方项。
  $hardBlock = ($H.DiskStyle -eq 'MBR') -or (-not $H.InstallerOk) -or (-not $H.CustomEfiOk)
  $firmwareBad = -not $H.Fw.Available
  if ($hardBlock -or $firmwareBad -or ($H.Blockers.Count -gt 0 -and -not $Force)) {
    Bad '体检有阻塞项，未开始安装/清理'
    if ($firmwareBad) { Bad ('  读不到固件启动项（' + [string]$H.Fw.Error + '）：无法清理旧 ReBAR 启动项或核对启动顺序') }
    foreach ($b in $H.Blockers) { Bad ('  ' + $b) }
    Set-Rc 1 ('choice=' + $Choice)
    exit 1
  }
  $rz = Resolve-ResidueScan $residueScan
  if (-not $rz.Ok) {
    Set-Rc $rz.Rc $rz.Code
    exit $rz.Rc
  }
}

if ($Choice -notin @('1','2','3','4','5')) {
  Bad ('未知选择: ' + $Choice)
  Set-Rc 2 'bad-choice'
  exit 2
}

if ($Force) {
  Ln ''
  Ln '==== 强制模式 ====' 'Yellow'
  Ln '  · 本脚本会跳过体检劝退；实际安装由 v3 安装器执行。'
  Ln '  · 前提硬门槛（Secure Boot / UEFI）仍可能让安装器失败。'
  Ln '  · 系统盘 MBR 不因 -Force 放行；请先用 维护工具\MBR转GPT.cmd 转 GPT。'
}

# 先落盘 phase=deploying 再调用安装器：安装中途失败时，下次运行会重新部署而不是被当成已部署直接收尾。
if ($script:ActiveRoute -ne 'auto' -and -not $DryRun -and (Test-InstallOption $Choice)) {
  $preSaved = Save-DeployState $script:ActiveRoute (Test-RebarOption $Choice) ([bool]$script:DisplayWanted) 'deploying' $H ([string]$script:SwitchedAtBootForSave) ([string]$script:PrevRouteForSave) ([string]$script:DisplayProfile) ([bool]$script:AudioWanted)
  if (-not $preSaved) {
    Bad '无法写入部署状态（state\unlock-state.json）；为避免下次误判已部署，本次不执行安装。请确认包目录可写后重试。'
    Set-Rc 1 'state-write-failed'
    exit 1
  }
  if (Test-Path -LiteralPath $script:UninstalledMarker) {
    try { Remove-Item -LiteralPath $script:UninstalledMarker -Force -ErrorAction Stop }
    catch { Wr ('删除卸载完成标记失败（不影响本次部署，但下次请勿据此跨路线）: ' + $_.Exception.Message) }
  }
}

Ln ''
if ($script:ActiveRoute -ne 'auto') {
  Ln ('== 开始执行：' + (Get-RouteLabel $script:ActiveRoute) + '，ReBAR ' + $(if (Test-RebarOption $Choice) { '开启' } else { '关闭' }) + ' ==') 'Cyan'
} else {
  Ln ('== 开始执行：' + $(if ($script:PcieMode -eq 'gen2') { 'Gen2 兼容（特殊模式）' } else { 'Gen3（新机制）' }) + '，显存窗口（ReBAR）' + $(if (Test-RebarOption $Choice) { '开启' } else { '关闭' }) + ' ==') 'Cyan'
}
$fail = $false
if (Test-InstallOption $Choice) {
  if (-not (Invoke-Install $H $Choice)) { $fail = $true }
  elseif ($script:ActiveRoute -ne 'auto') {
    $removeOk = $true
    if (-not $DryRun) {
      if (-not (Test-DeployPostCheck $script:ActiveRoute (Test-RebarOption $Choice))) {
        Bad '安装后验证未通过；本次按失败退出。状态保持在 deploying，下一次运行会重新部署（不会跳过验证直接收尾）。'
        Set-Rc 1 'verify-failed'
        exit 1
      }
      $saved = Save-DeployState $script:ActiveRoute (Test-RebarOption $Choice) ([bool]$script:DisplayWanted) 'deployed' $H ([string]$script:SwitchedAtBootForSave) ([string]$script:PrevRouteForSave) ([string]$script:DisplayProfile) ([bool]$script:AudioWanted)
      if (-not $saved) {
        Bad '安装已完成，但部署状态写入失败；本次按失败退出，下一次运行会重新部署（不会跳过检查直接收尾）。请确认包目录可写后重试。'
        Set-Rc 1 'state-write-failed'
        exit 1
      }
      if ($script:AutoRemoveDriver) {
        Info '部署已写入；现在自动卸载本机 NVIDIA 显示驱动（不重启）'
        $removeOk = [bool](Invoke-NvidiaDriverRemoval)
        if (-not $removeOk) {
          $script:DriverRemovalFailed = $true
          Wr '部署已完成，但 NVIDIA 显示驱动自动卸载未全部成功；可继续完全关机走流程（换 ID 后旧 1F0B 驱动不会再绑定），或先用 DDU 兜底清理。'
        }
      }
      Write-RouteNextFile $script:ActiveRoute 'deploy' $H
    } else {
      if ($script:AutoRemoveDriver) { [void](Invoke-NvidiaDriverRemoval -WhatIfOnly) }
    }
    if ($DryRun) {
      Show-RouteNextSteps $script:ActiveRoute 'deploy' $H
      Ln ''
      Ln ('日志: ' + $script:LogPath) 'Cyan'
    } else {
      Show-UnlockDeployResult -Route $script:ActiveRoute -H $H -RebarSelected (Test-RebarOption $Choice)
    }
    if (-not $removeOk) { Set-Rc 1 'driver-remove-failed'; exit 1 }
    Set-Rc 0 'deploy-done'
    exit 0
  }
  elseif (-not $DryRun) {
    $installText = '算力 + PCIe ' + $(if ($script:PcieMode -eq 'gen2') { 'Gen2 兼容特殊模式' } else { 'Gen3 新机制' }) + $(if (Test-RebarOption $Choice) { ' + ReBAR 8 GiB' } else { '（不启用 ReBAR）' }) + $(if (Test-DevidOption $Choice) { ' + 官方驱动 DEVID 换 ID（待装官方驱动）' } else { ' + 原生 1F0B' })
    Write-NextStepsFile $Choice $installText $H
  }
} elseif ($Choice -eq '3') {
  $repairMode = Get-PcieTargetMode $H
  if ($repairMode -ne 'unknown') { $script:PcieMode = $repairMode }
  if ($repairMode -eq 'unknown') { Bad '读不到当前 PCIe 模式：请先重新部署或运行 维护工具\切换PCIe模式为GEN2.cmd'; $fail = $true }
  elseif (-not (Invoke-RepairPcie $H $repairMode)) { $fail = $true }
  elseif (-not $DryRun) {
    Write-NextStepsFile '3' ('只处理 PCIe（' + $(if ($repairMode -eq 'gen2') { 'Gen2 兼容特殊模式' } else { 'Gen3 新机制' }) + '）Windows 设置（算力/ReBAR 未改）') $H
  }
}

if ($fail) {
  Ln ''
  Bad ('本次未完成；请先处理上方红色 × 项。日志：' + $script:LogPath)
  Set-Rc 1 ('choice=' + $Choice)
  exit 1
}
Ln ''
Ln ('完成。记录：' + (($script:Ran) -join '；')) 'Green'
if (-not $DryRun) { Show-NextSteps $Choice $H $script:PcieMode }
Ln ''
Ln ('日志: ' + $script:LogPath) 'Cyan'
Set-Rc 0 ('choice=' + $Choice)
exit 0
