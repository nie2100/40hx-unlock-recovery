#Requires -Version 5.1
# =============================================================================
# 一键解锁40HX.ps1 —— CMP 40HX 算力 + PCIe Gen3 + ReBAR 一键入口
#
# 2026-12-22：把老的 PCIe Gen2 方案（WinRing0x64 + inpoutx64 直接改 PCIe 寄存器、
# Gen2 PostBind 开机任务）整套替换成 CMP40HX-Windows-v3.0.0 的 Gen3 方案：
#   · v3 Rust FULL EFI：开机清掉三个 Gen3 disable fuse shadow，并继续解锁算力
#   · Windows 侧：RMPcieLinkSpeed=0x5 + 计划任务 40HX PCIe Gen3 Bring-up
#     登录后 15 秒由 nvlddmkm RM 把链路切到 Gen3 x16；不加载任何第三方内核驱动
#   · ReBAR：v3 EFI 自带实验性 8 GiB BAR1 重定位，通过 REBAR.CFG 开关
#
# 本脚本保留原来的菜单与“算力/ReBAR 是可选功能”的语义：
#   1 = 算力 + PCIe Gen3
#   2 = 算力 + PCIe Gen3 + ReBAR 8 GiB
#   3 = 只修复 PCIe Gen3 的 Windows 侧设置（需要已装 Gen3 解锁 EFI；不改 EFI/算力/ReBAR）
#   4 = 改用旧 ReBAR EFI（链式：v3 Gen3 -> 旧 ReBAR -> Windows；本机 v3 ReBAR 不生效时用）
#   5 = 单 EFI 合并 Gen3 + ReBAR（v3 Gen3 策略后、PLM 关门前后 ReBAR；先回滚旧链）
#   u = 撤销 ReBAR（选项 2/3 关 v3 策略；选项 4 回滚旧 ReBAR 链；算力/Gen3 不动）
#   uninstall = 调用 v3 卸载器并清理 Gen2 遗留
#
# 2026-12-25c：更正 J1 DP 说明——本机实测 J1 DP 支持热插拔（拔掉再插上系统可识别）；v20261225b 的“必须开机时插线”表述有误。
# 2026-12-25b：工具升级 v3.1.5，自定义 EFI 升级 v317（7-Gate + RT/+2SM + DEVID + port_tls + ReBAR hook）；
#   · 所有安装/修复命令显式传 -efi payload\gen3-custom\40HXUNLK.EFI（v3.1.5 会校验 EFI，不能省略）
#   · 选项 1/2 不再回退到 v3.0.0 官方 EFI；选项 1 不开 ReBAR、选项 2/7 用 -rebar 开内置 ReBAR
#   · 选项 6/7 = 官方 NVIDIA 驱动 + DEVID 换 ID（1F07/1F06）；先接核显/备用输出，冷启动换 ID，
#     装官方驱动后回来选 3 修 Gen3；用 V17/V19 显示覆盖的运行 显示补丁迁移.cmd
#   · 选项 4 旧 ReBAR 链仅旧 v3.0.0 EFI 使用，v317 会拒绝；选项 5 仍可手动部署 v317
#
# 注意：Gen3 必须使用 v3 的 EFI（清 Gen3 熔丝影子）；原来的 OnlyEFI 没有 Gen3 能力。
#       所以算力/ReBAR 的底层实现也由 v3 EFI 承担，但“算力解锁”和“ReBAR 8 GiB”
#       这两个功能与菜单选择保持不变。旧 Gen2 引擎留在包里仅作历史回滚参考。
# =============================================================================
[CmdletBinding()]
param(
  [ValidateSet('1','2','3','4','5','6','7','menu','force','check','undo','uninstall')][string]$Choice = 'menu',
  [string]$MainDir = '',
  [switch]$Force,
  [switch]$DryRun,
  [switch]$Yes,
  [int]$MainTimeoutSec = 1800
)

$ErrorActionPreference = 'Continue'

$script:Here = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Gen3Dir = Join-Path $script:Here 'payload\gen3'
$script:InstallerSrc = Join-Path $script:Gen3Dir '40HXInstaller.exe'
$script:CheckerSrc = Join-Path $script:Gen3Dir '40HXCheck.exe'
$script:UninstallerSrc = Join-Path $script:Gen3Dir '40HXUninstaller.exe'
$script:EfiSrc = Join-Path $script:Gen3Dir 'EFI\40HXUNLK.EFI'
$script:CustomEfi = Join-Path $script:Here 'payload\gen3-custom\40HXUNLK.EFI'
$script:EfiArg = '"' + $script:CustomEfi + '"'
$script:StableDir = Join-Path $env:ProgramData 'CMP40HXGen3\app'
$script:StableInstaller = Join-Path $script:StableDir '40HXInstaller.exe'
$script:StableChecker = Join-Path $script:StableDir '40HXCheck.exe'
$script:StableUninstaller = Join-Path $script:StableDir '40HXUninstaller.exe'
$script:StableEfi = Join-Path $script:StableDir '40HXUNLK.EFI'
$script:TaskName = '40HX PCIe Gen3 Bring-up'
$script:MainDesc = '40HX Unlock'
$script:LegacyReBarDescs = @('40HX Unlock + ReBAR', '40HX REBAR TEST')
$script:LogDir = Join-Path $script:Here 'logs'
$script:RcFile = Join-Path $script:Here '一键解锁40HX-上次退出码.txt'
$script:BkDir = Join-Path $script:Here 'backup-EFI'
$script:LogPath = ''
$script:LogReady = $false
$script:Ran = New-Object System.Collections.ArrayList
$script:UninstallAborted = $false
$script:ChainAborted = $false
$script:MergedAborted = $false
$script:FwGuid = '{8be4df61-93ca-11d2-aa0d-00e098032b8c}'
$script:FwTypeLoaded = $false
$script:Expected = @{
  Installer   = '7c60592101659e61aa369ee7c28b744a6e2c61f689dd78d1a09a21fd4aef1254'
  Checker     = '8370d6a060e5c6672156a1037e0dc83ec5ac20fe8ccdf9a2ca4734d3f3bb0d6c'
  Uninstaller = '100c51c3e998bfaa1e01fc76a1a09f1e071a9fca8819e63d870563a4b268f835'
  Efi         = '43fd27228f94fc9df801730d9c917971c0555f442c88df6aa86025c09695c89f'
  CustomEfi   = 'eb73d5ddcbb48e4f0b9f9e72e8f1f4269864340378491848dea2d16bc6b2652b'
}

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
function Ok   { param([string]$T) Say ('[OK] ' + $T) 'Green' }
function Wr   { param([string]$T) Say ('[注意] ' + $T) 'Yellow' }
function Bad  { param([string]$T) Say ('[失败] ' + $T) 'Red' }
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
function Get-BestUninstaller {
  if (Test-Hash $script:UninstallerSrc $script:Expected.Uninstaller) { return $script:UninstallerSrc }
  if (Test-Hash $script:StableUninstaller $script:Expected.Uninstaller) { return $script:StableUninstaller }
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
    $p = Start-Process -FilePath $Exe -ArgumentList $Arguments -PassThru -WindowStyle Hidden `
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
    Available = $false; Raw = ''; GpuDetected = $null; SecureBoot = $null; Gsp = ''
    Reg = ''; TaskRegistered = $null; PcieCur = -1; PcieMax = -1; LinkWidth = -1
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
  $m = [regex]::Match($t, '(?im)^\s*GSP \(EnableGpuFirmware\):\s*(.+?)\s*$')
  if ($m.Success) { $st.Gsp = $m.Groups[1].Value.Trim() }
  $m = [regex]::Match($t, '(?im)^\s*RMPcieLinkSpeed:\s*(.+?)\s*$')
  if ($m.Success) { $st.Reg = $m.Groups[1].Value.Trim() }
  $m = [regex]::Match($t, '(?im)^\s*Gen3 task \(40HX PCIe Gen3 Bring-up\):\s*registered=(true|false)')
  if ($m.Success) { $st.TaskRegistered = ($m.Groups[1].Value -eq 'true') }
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
  $s = @{ Present = $false; Name = ''; Driver = ''; PcieCur = -1; PcieMax = -1; WidthCur = -1; WidthMax = -1; Bar1 = -1; GspActual = '' }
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
    $m = [regex]::Match($q, '(?im)^\s*GSP Firmware Version\s*:\s*(.+?)\s*$')
    if ($m.Success) { $s.GspActual = $m.Groups[1].Value.Trim() }
  } catch { }
  return $s
}

function Get-40HXDevices {
  $out = @()
  try {
    foreach ($d in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue)) {
      if ($d.InstanceId -notmatch 'VEN_10DE&DEV_(1F0B|1F06|1F07)') { continue }
      if ($d.InstanceId -match 'DEV_1F0B' -or $d.InstanceId -match 'SUBSYS_88041043') { $out += $d; continue }
      $hw = @()
      try { $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction SilentlyContinue).Data) } catch { }
      if ((($hw -join ',') -match '(?i)CC_0302')) { $out += $d }
    }
  } catch { }
  return $out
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
        EnableGpuFirmware = $p.EnableGpuFirmware
        RMPcieLinkSpeed = $p.RMPcieLinkSpeed
      }
    } catch { }
  }
  return $out
}

function Get-RegState {
  $r = @{ RMPcie = ''; RMPcieValue = -1 }
  try {
    $keys = @(Get-40HXClassKeys)
    foreach ($k in $keys) {
      if ($null -ne $k.RMPcieLinkSpeed) {
        $r.RMPcieValue = [int]$k.RMPcieLinkSpeed
        $r.RMPcie = '0x' + ('{0:X}' -f [int]$k.RMPcieLinkSpeed)
        break
      }
    }
  } catch { }
  return $r
}

function Get-PnpState {
  $s = @{ Found = $false; Code = ''; InstanceId = ''; FriendlyName = '' }
  try {
    $dev = @(Get-40HXDevices) | Select-Object -First 1
    if ($dev) {
      $s.Found = $true; $s.InstanceId = $dev.InstanceId; $s.FriendlyName = [string]$dev.FriendlyName
      $pc = (Get-PnpDeviceProperty -InstanceId $dev.InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue).Data
      $s.Code = if ($null -eq $pc) { '0' } else { [string]$pc }
    }
  } catch { }
  return $s
}

function Get-Above4G {
  $r = @{ State = 'unknown'; Summary = '' }
  try {
    $devp = $null
    foreach ($p in @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop | Where-Object { $_.DeviceID -match 'DEV_(1F0B|1F06|1F07)' })) {
      if ($p.DeviceID -match 'DEV_1F0B' -or $p.DeviceID -match 'SUBSYS_88041043') { $devp = $p; break }
      $hw = @($p.HardwareID)
      if ((($hw -join ',') -match '(?i)CC_0302')) { $devp = $p; break }
    }
    if ($devp) {
      $ranges = @(Get-CimAssociatedInstance -InputObject $devp -ResultClassName CIM_MemoryMappedIO -ErrorAction SilentlyContinue)
      $uniq = @($ranges | ForEach-Object { [pscustomobject]@{ S = [uint64]$_.StartingAddress; E = [uint64]$_.EndingAddress } } | Sort-Object S -Unique)
      if ($uniq.Count -gt 0) {
        $r.Summary = (($uniq | ForEach-Object { '0x' + $_.S.ToString('X') + '(+' + [int](($_.E - $_.S + 1) / 1MB) + 'MB)' }) -join ' ')
        if (@($uniq | Where-Object { $_.S -ge 0x100000000 }).Count -gt 0) { $r.State = 'yes' } else { $r.State = 'no' }
      }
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
  $node = $null
  if ($pathList.Length -ge 4 -and $pathList[0] -eq 0x04 -and $pathList[1] -eq 0x01) {
    $nodeLen = [int]$pathList[2] + 256 * [int]$pathList[3]
    if ($nodeLen -ge 4 -and $nodeLen -le $pathList.Length) {
      $node = New-Object byte[] $nodeLen
      [Array]::Copy($pathList, 0, $node, 0, $nodeLen)
    }
  }
  return [pscustomobject]@{ Attributes = $attrs; PathLength = $pathLen; Description = (-join $chars.ToArray()); PathList = $pathList; DeviceNode = $node }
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
      # 某些 BIOS 不认自定义启动项，实际通过 Windows Boot Manager 的 BCD path 指向 40HX EFI。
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
  if ($newOrder.Count -ne @($f.Order).Count) {
    if ($DryRun) { Info ('[DryRun] BootOrder: ' + (Format-BootOrderIndices $f.Order) + ' -> ' + (Format-BootOrderIndices $newOrder)) }
    elseif (-not (Write-BootOrderIndices -Indices $newOrder -BackupDir $script:BkDir)) {
      Bad 'BootOrder 更新失败 → 不删旧 ReBAR 启动项（避免留下失效引用）'
      return $false
    } else { Ok ('BootOrder 已移除旧 ReBAR 槽位: ' + (Format-BootOrderIndices $newOrder)) }
  }
  foreach ($e in $old) {
    if ($DryRun) { Info ('[DryRun] 将删除启动项 ' + $e.Name + ' (' + $e.Entry.Description + ')') }
    elseif (Remove-FwVar $e.Name) { Ok ('已删除旧 Gen2 ReBAR 启动项 ' + $e.Name + ' (' + $e.Entry.Description + ')') }
    else { Wr ('删除旧启动项 ' + $e.Name + ' 失败（可能被安全软件拦）') }
  }
  return $true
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
    Ok ('启动链正常: BootOrder 第一项 ' + $f.Main.Name + '（' + $f.Main.Entry.Description + '）→ ' + $path + '（Windows Boot Manager 路径方式；不需要单独的 40HX Unlock 项）')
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
# 安装前准备：稳定的工具副本、GSP、快速启动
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
      @($script:CheckerSrc, $script:StableChecker, $script:Expected.Checker, '40HXCheck.exe'),
      @($script:UninstallerSrc, $script:StableUninstaller, $script:Expected.Uninstaller, '40HXUninstaller.exe'),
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
  try {
    $tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
    foreach ($t in $tasks) {
      if ([string]$t.TaskName -eq $script:TaskName) { continue }
      $acts = ((@($t.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ')
      $hit = ([string]$t.TaskName -match '^CMP40HX Gen2|^40HX PCIe Gen2|^REBAR Verify|^REBAR Soak') -or
             ($acts -match 'RunPostBind|retrain-inpout|CMP40HXGen2')
      if ($hit) {
        try {
          Unregister-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Confirm:$false -ErrorAction Stop
          Ok ('已删除旧计划任务: ' + $t.TaskName)
          $removed++
        } catch { Wr ('删旧计划任务失败: ' + $t.TaskName + ' — ' + $_.Exception.Message) }
      }
    }
  } catch { Wr ('枚举计划任务失败: ' + $_.Exception.Message) }
  if ($removed -eq 0) { Info '没有发现需要清理的旧 Gen2/ReBAR 任务' }
  return $true
}

# ---------------------------------------------------------------------------
# 体检
# ---------------------------------------------------------------------------
function Get-Health {
  $H = [ordered]@{}
  $H.Admin = Test-Admin
  $H.FwType = if ($env:firmware_type) { [string]$env:firmware_type } else { 'unknown' }
  $H.Blockers = New-Object System.Collections.ArrayList
  $H.Warnings = New-Object System.Collections.ArrayList
  $H.InstallerOk = (Test-Hash $script:InstallerSrc $script:Expected.Installer)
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
  $H.Gsp = if ($H.Status.Gsp) { [string]$H.Status.Gsp } else { '' }
  $H.GspActual = [string]$H.Smi.GspActual
  $H.RMPcie = if ($H.Status.Reg) { [string]$H.Status.Reg } elseif ($H.Reg.RMPcie) { $H.Reg.RMPcie } else { 'absent' }
  $H.TaskRegistered = if ($null -ne $H.Status.TaskRegistered) { [bool]$H.Status.TaskRegistered } else { $false }
  if (-not $H.Status.Available) {
    try { $H.TaskRegistered = [bool](Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue) } catch { }
  }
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
  $H.CheckerOk = (Test-Hash $script:CheckerSrc $script:Expected.Checker)
  $H.UninstallerOk = (Test-Hash $script:UninstallerSrc $script:Expected.Uninstaller)
  $H.CustomEfiOk = (Test-Hash $script:CustomEfi $script:Expected.CustomEfi)

  if (-not $H.Admin) { [void]$H.Warnings.Add('非管理员：读不到固件启动项/BootOrder，也不能执行安装') }
  if ($H.FwType -notmatch '(?i)UEFI') { [void]$H.Blockers.Add('固件不是 UEFI 模式（当前 ' + $H.FwType + '）：Gen3 解锁 EFI 只能在 UEFI+GPT 下运行') }
  if ($H.SecureBoot -eq $true) { [void]$H.Blockers.Add('Secure Boot 开着：v3 解锁 EFI 未签名，固件会拒绝执行 → 进 BIOS 关 Secure Boot') }
  if ($H.BitLocker -match '(?i)^(on|1)$') { [void]$H.Blockers.Add('BitLocker 开着：写 ESP/启动项可能触发恢复密钥 → 先暂停或关闭 BitLocker') }
  if (-not $H.GpuDetected) { [void]$H.Blockers.Add('没检测到 CMP 40HX（DEV_1F0B/1F06/1F07）：请确认卡在位（官方驱动模式需先安装官方 NVIDIA 驱动）') }
  if (-not $H.InstallerOk) { [void]$H.Blockers.Add('包内 payload\gen3\40HXInstaller.exe 缺失或哈希不符 → 重新解压完整包') }
  if (-not $H.CheckerOk) { [void]$H.Warnings.Add('payload\gen3\40HXCheck.exe 缺失或哈希不符 → 图形自检不可用，可重新解压完整包') }
  if (-not $H.UninstallerOk) { [void]$H.Warnings.Add('payload\gen3\40HXUninstaller.exe 缺失或哈希不符 → 一键卸载可能失败') }
  if (-not $H.CustomEfiOk) { [void]$H.Blockers.Add('包内 payload\gen3-custom\40HXUNLK.EFI 缺失或哈希不符 → 重新解压完整包') }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    if ($H.DevCode -eq '28') { [void]$H.Warnings.Add('设备管理器状态码 = 28（还没有匹配驱动）：' + $(if ($H.IsSwapped) { 'DEVID 模式请安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）' } else { '请装回 1F0B 驱动' })) }
    else { [void]$H.Warnings.Add('设备管理器状态码 = ' + $H.DevCode + '（43 = 驱动没起来；设备管理器「禁用设备→启用设备」，再【完全关机】再开机）') }
  }
  if ($H.Fw.Available -and @($H.Fw.OldReBar).Count -gt 0) { [void]$H.Warnings.Add('发现旧 Gen2 ReBAR 启动项（' + @($H.Fw.OldReBar).Count + ' 个）→ 安装/卸载时会清理') }
  if ($H.Fw.Available -and $H.Fw.Main -and @($H.Fw.Order).Count -gt 0 -and [int]$H.Fw.Order[0] -ne [int]$H.Fw.Main.Index) {
    [void]$H.Warnings.Add('当前第一启动项不是 40HX Unlock（' + $H.Fw.FirstDesc + '）→ 安装后脚本会把它排第一；若失败请进 BIOS 手动设置')
  }
  if (-not $H.Status.Available) { [void]$H.Warnings.Add('读不到官方 v3 状态（' + $H.Status.Error + '），下面部分数据来自 nvidia-smi/注册表') }
  return $H
}

function Show-Health {
  param($H)
  Ln ''
  Ln '==== 体检（只读）====' 'Cyan'
  Ln ('  管理员: ' + $(if ($H.Admin) { '[OK] 是' } else { '[注意] 否（只读体检可跑，安装请用 一键解锁40HX.bat）' }))
  Ln ('  固件: ' + $(if ($H.FwType -match '(?i)UEFI') { '[OK] UEFI' } else { '[注意] ' + $H.FwType + '（本方案要求 UEFI）' }))
  Ln ('  Secure Boot: ' + $(if ($H.SecureBoot -eq $true) { '[失败] 开着（必须先关）' } elseif ($H.SecureBoot -eq $false) { '[OK] 关着' } else { '[注意] 读不到' }))
  Ln ('  BitLocker: ' + $(if ($H.BitLocker -match '(?i)^(on|1)$') { '[失败] 开着（先暂停/关闭）' } elseif ($H.BitLocker -eq 'unknown') { '[注意] 读不到' } else { '[OK] ' + $H.BitLocker }))
  Ln ('  40HX 设备: ' + $(if ($H.GpuDetected) { '[OK] ' + $H.GpuName + $(if ($H.DevCode -and $H.DevCode -ne '0') { '，设备状态码 ' + $H.DevCode } else { '' }) } else { '[失败] 没检测到' }))
  if ($H.IsSwapped) { Ln ('  DEVID: [OK] 已换 ID ' + $H.DevId + '（官方驱动模式）' + $(if ($H.DevCode -eq '0' -or -not $H.DevCode) { '' } else { '，等待安装官方驱动（状态码 ' + $H.DevCode + '）' })) } else { Ln '  DEVID: 原生 1F0B（未换 ID）' }
  if ($H.Smi.Present -and $H.Smi.Name) {
    Ln ('  GPU: ' + $H.Smi.Name + '  驱动 ' + $H.Smi.Driver)
    Ln ('  PCIe: 当前 Gen' + $H.PcieCur + ' x' + $H.LinkWidth + ' / 最大 Gen' + $H.PcieMax + $(if ($H.WidthMax -gt 0) { ' x' + $H.WidthMax } else { '' }))
  } elseif ($H.PcieMax -ge 0) {
    Ln ('  PCIe: 当前 Gen' + $H.PcieCur + ' x' + $H.LinkWidth + ' / 最大 Gen' + $H.PcieMax)
  }
  Ln ('  Gen3 任务: ' + $(if ($H.TaskRegistered) { '[OK] 已注册' } else { '[注意] 未注册' }) + '   RMPcieLinkSpeed: ' + $H.RMPcie)
  if ($H.Status.Available) {
    Ln ('  算力解锁: ' + $(if ($H.Unlocked -eq $true) { '[OK] unlocked=true' } elseif ($H.Unlocked -eq $false) { '[注意] unlocked=false' } else { '读不到' }) + $(if ($H.Dp4a -ge 0) { '   dp4a=' + $H.Dp4a + ' TOPS / WMMA=' + $H.Wmma + ' TFLOPS' } else { '' }))
    Ln ('  BAR1: ' + $(if ($H.Bar1 -gt 0) { $H.Bar1.ToString() + ' MiB' } else { '读不到' }) + $(if ($H.Bar1 -eq 8192) { '  [OK] ReBAR 已开' } elseif ($H.Bar1 -eq 64) { '  （ReBAR 未开）' } else { '' }))
  } else {
    Ln ('  官方状态: [注意] 读不到（' + $H.Status.Error + '）')
    if ($H.Bar1 -gt 0) { Ln ('  BAR1: ' + $H.Bar1 + ' MiB') }
  }
  Ln ('  Above 4G 证据: ' + $(if ($H.Above4G.State -eq 'yes') { '[OK] ' + $H.Above4G.Summary } elseif ($H.Above4G.State -eq 'no') { '[注意] 只看到 4G 以下窗口: ' + $H.Above4G.Summary } else { '[注意] 读不到' }))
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
}

function Get-Verdict {
  param($H)
  $ok = $true
  $parts = New-Object System.Collections.ArrayList
  $rebarOn = ($H.Bar1 -eq 8192)
  if (-not $H.DevOk) { $ok = $false; [void]$parts.Add('未检测到 40HX 设备') }
  if ($H.Unlocked -eq $true) { [void]$parts.Add('算力 已解锁') } elseif ($H.Unlocked -eq $false) { $ok = $false; [void]$parts.Add('算力 未解锁') } else { $ok = $false; [void]$parts.Add('算力 读不到') }
  if ($H.PcieMax -ge 3) { [void]$parts.Add('PCIe 最大 Gen' + $H.PcieMax + $(if ($H.LinkWidth -gt 0) { ' x' + $H.LinkWidth } else { '' })) } elseif ($H.PcieMax -ge 1) { $ok = $false; [void]$parts.Add('PCIe 最大 Gen' + $H.PcieMax + '（未到 Gen3）') } else { $ok = $false; [void]$parts.Add('PCIe 速率读不到') }
  if ($rebarOn) { [void]$parts.Add('ReBAR 8 GiB 已开') } elseif ($H.Bar1 -eq 64) { [void]$parts.Add('ReBAR 未开（BAR1 64 MiB，可选功能）') } elseif ($H.Bar1 -gt 0) { [void]$parts.Add('BAR1 ' + $H.Bar1 + ' MiB') } else { [void]$parts.Add('BAR1 读不到') }
  if ($H.TaskRegistered) { [void]$parts.Add('Gen3 任务 已注册') } else { $ok = $false; [void]$parts.Add('Gen3 任务 未注册') }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') { $ok = $false; [void]$parts.Add('设备状态码 ' + $H.DevCode) }
  $sum = ($parts -join ' ／ ')
  if ($ok) {
    $linkTxt = 'PCIe 最大 Gen' + $H.PcieMax + $(if ($H.LinkWidth -gt 0) { ' x' + $H.LinkWidth } else { '' })
    if ($rebarOn) { $head = '全绿 -- 算力满血 + ' + $linkTxt + ' + ReBAR 8 GiB' }
    else { $head = '全绿 -- 算力满血 + ' + $linkTxt + '（ReBAR 未开，属可选功能）' }
  } else { $head = '存在异常或未测全（按上面体检里的红字/黄字处理）' }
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
  if (-not $H.GpuDetected) { [void]$must.Add('没检测到 CMP 40HX → 插紧/换槽；NVIDIA 驱动没装也要先装') }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    if ($H.DevCode -eq '28') { [void]$must.Add('设备状态码 = 28（没有匹配驱动）' + $(if ($H.IsSwapped) { ' → 安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER），装好后重跑本入口选 3 修复 Gen3' } else { ' → 装回 1F0B 驱动' })) }
    else { [void]$must.Add('设备状态码 = ' + $H.DevCode + '（43 = 驱动没起来）→ 设备管理器里「禁用设备→启用设备」，再【完全关机】再开机') }
  }
  if ($H.IsSwapped) { [void]$nice.Add('当前是官方驱动 + DEVID 模式（' + $H.DevId + '）；用 V17/V19 显示覆盖的，装完官方驱动后运行 显示补丁迁移.cmd 把显示覆盖迁到新类键') }
  elseif ($H.GpuDetected) { [void]$nice.Add('想改用官方驱动（不再用魔改驱动）：重跑本入口选 6（无 ReBAR）或 7（带 ReBAR）开始 DEVID 流程；先把显示器接核显/备用输出') }
  if ($H.Above4G.State -eq 'no') { [void]$nice.Add('Above 4G Decoding 无证据 → 想开 ReBAR 就先在 BIOS 打开 Above 4G memory/Crypto Currency mining（必要时关 CSM）') }
  if ($H.Above4G.State -eq 'unknown') { [void]$nice.Add('Above 4G Decoding 读不到 → 不确定时先别选 ReBAR；选 1 更稳，想试就选 2') }
  if ($H.Above4G.State -eq 'yes' -and $H.Bar1 -ne 8192) { [void]$nice.Add('（只在想开 ReBAR 8 GiB 时需要）BIOS 里除了 Above 4G Decoding，还要打开 Re-Size BAR Support（微星 Z370-A PRO 实测：只开 Above 4G 时 64 位 MMIO 窗口只有约 2 GiB，放不下 8 GiB BAR1，EFI 会回滚）；只想用算力+Gen3 可以忽略这条') }
  if ($H.Fw.MainViaBootmgrPath) { [void]$nice.Add('当前 BootOrder 第一项（Windows Boot Manager）的固件启动项路径指向 40HX EFI（BIOS 不认自定义启动项的 workaround）；Windows 更新/BCD 重置后需重新设置该路径') }
  else { [void]$nice.Add('装完第一次开机必须看到 40HX 跑码界面；没看到就检查：启动顺序里 40HX Unlock 第一、CSM 关、Fast Boot 关') }
  [void]$nice.Add('登录 Windows 后等待约 15 秒，计划任务 40HX PCIe Gen3 Bring-up 会把链路切到 Gen3 x16')
  if ($must.Count -eq 0 -and $nice.Count -eq 0) { return }
  Ln ''
  Ln '---- 设置项体检（这些不改，装了也看不到效果）----' 'Cyan'
  foreach ($m in $must) { Ln ('  [必改] ' + $m) 'Red' }
  foreach ($n in $nice) { Ln ('  [建议] ' + $n) 'Yellow' }
  Ln '  → 改完回来重跑本入口即可（菜单里也可以按 x：先退出、什么都不改）'
}

function Get-Advice {
  param($H)
  if (-not $H.Admin) { return @{ Recommended = 'r'; Why = '当前不是管理员：先体检可以，安装请双击 一键解锁40HX.bat 自动提权。' } }
  if ($H.IsSwapped -and $H.DevOk -and $H.DevCode -eq '28') {
    return @{ Recommended = 'r'; Why = 'DEVID 已换 ID（' + $H.DevId + '）但还没有匹配驱动 → 安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）；装好后重跑本入口选 3 修复 Gen3。' }
  }
  if ($H.IsSwapped -and $H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    return @{ Recommended = 'r'; Why = '设备状态码 = ' + $H.DevCode + ' → 先修设备/驱动；装好官方驱动后重跑本入口选 3。' }
  }
  if ($H.IsSwapped) {
    return @{ Recommended = '3'; Why = 'DEVID 已换 ID（' + $H.DevId + '，官方驱动）：选 3 只刷新 Gen3 注册表/任务并请求链路；不重装 EFI/驱动。' }
  }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    return @{ Recommended = 'r'; Why = '设备管理器状态码 = ' + $H.DevCode + '（43 = 驱动没起来）→ 先按上面提示修好（设备管理器禁用→启用设备 / 完全关机再开机）再装。' }
  }
  if ($H.Blockers.Count -gt 0) {
    return @{ Recommended = 'r'; Why = '体检有阻塞项（见上面红字）→ 先处理干净再装；最常见是 Secure Boot 没关。' }
  }
  if ($H.Bar1 -eq 8192) {
    return @{ Recommended = '2'; Why = '本机 ReBAR 现在就开着（BAR1=8192 MiB）→ 选 2 保持现状；选 1 会关掉 ReBAR。' }
  }
  if ($H.Above4G.State -eq 'yes') {
    return @{ Recommended = '2'; Why = '有 Above 4G 证据（4G 以上有 MMIO 窗口）→ 推荐算力 + Gen3 + ReBAR 8 GiB 一起开（首次冷启动自证）。' }
  }
  if ($H.Above4G.State -eq 'no') {
    return @{ Recommended = '1'; Why = '没看到 4G 以上窗口（Above 4G Decoding 很可能没开）→ 先选 1（算力+Gen3）；要 ReBAR 先去 BIOS 打开 Above 4G 再选 2。' }
  }
  return @{ Recommended = '1'; Why = 'Above 4G 读不到（未知）+ 没发现阻塞项 → 保守推荐 1（算力+Gen3）；想连 ReBAR 一起试就直接选 2。' }
}

# ---------------------------------------------------------------------------
# 安装 / 修复 / 撤销 / 卸载
# ---------------------------------------------------------------------------
function Invoke-Install {
  param($H, [string]$Pick)
  if (-not (Test-Hash $script:CustomEfi $script:Expected.CustomEfi)) {
    Bad 'payload\gen3-custom\40HXUNLK.EFI 缺失或哈希不符 → 不能安装（-Force 也不会绕过）'
    return $false
  }
  if ($H.Blockers.Count -gt 0 -and -not $Force) {
    Bad '体检有阻塞项，未开始安装'
    foreach ($b in $H.Blockers) { Bad ('  ' + $b) }
    return $false
  }
  if ($DryRun) {
    Info ('[DryRun] 将执行 40HXInstaller.exe -y -lang zh -efi '+ $script:EfiArg + $(if ($Pick -in @('2','7')) { '，然后 -rebar -lang zh -efi ' + $script:EfiArg } else { '，然后 -norebar -lang zh -efi ' + $script:EfiArg }) + $(if ($Pick -in @('6','7')) { '，然后 -devid-swap -lang zh -efi ' + $script:EfiArg } else { '' }))
    Info ('[DryRun] 将把工具复制到 ' + $script:StableDir + '，并清理旧 Gen2 ReBAR 启动项/任务')
    return $true
  }
  if (-not (Install-StableTools)) { return $false }
  Info '本方案不检查/不改 GSP（GSP 体检已移出本包；GSP 开关保持驱动默认）'
  [void](Ensure-FastStartupOff)
  $legacyClean = Remove-LegacyReBarEntries

  $inst = $script:StableInstaller
  $r = Invoke-Vendor -Exe $inst -Arguments @('-y', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec $MainTimeoutSec -Tag '安装'
  if ($r.StartFailed -and (Test-Path -LiteralPath $script:InstallerSrc)) {
    Wr '稳定副本无法启动（Access is denied？）→ 改用包内 payload\gen3\40HXInstaller.exe 重试'
    $inst = $script:InstallerSrc
    $r = Invoke-Vendor -Exe $inst -Arguments @('-y', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec $MainTimeoutSec -Tag '安装(源包)'
  }
  if ($r.Code -ne 0) {
    Bad ('v3 安装器失败（exit=' + $r.Code + '）')
    return $false
  }
  Ok 'v3 安装器已完成 EFI + Gen3 策略 + 登录任务'
  if ($Pick -in @('2','7')) {
    $rr = Invoke-Vendor -Exe $inst -Arguments @('-rebar', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'ReBAR'
    if ($rr.Code -ne 0) { Bad ('启用 ReBAR 失败（exit=' + $rr.Code + '）'); return $false }
    Ok '已启用 v3 ReBAR（REBAR.CFG 策略）'
  } else {
    $rr = Invoke-Vendor -Exe $inst -Arguments @('-norebar', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag '关闭ReBAR'
    if ($rr.Code -ne 0) { Bad ('关闭 ReBAR 失败（exit=' + $rr.Code + '）；无法确认 ReBAR 已关，未完成'); return $false }
    Ok '已关闭 ReBAR（选 1/6 时保持 BAR1 原生 64 MiB）'
  }

  $st = Get-VendorStatus
  $taskNow = $st.TaskRegistered
  if ($null -eq $taskNow) { try { $taskNow = [bool](Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue) } catch { } }
  $regNow = $st.Reg
  if (-not $regNow) { $regNow = (Get-RegState).RMPcie }
  if ((-not $taskNow) -or ($regNow -notmatch '(?i)0x5')) {
    Wr 'v3 安装器没有完整落地 Gen3 策略（任务未注册或 RMPcieLinkSpeed 不是 0x5）→ 再调用 -gen3-enable 修补'
    $re = Invoke-Vendor -Exe $inst -Arguments @('-gen3-enable', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag '补Gen3策略'
    if ($re.Code -ne 0) { Wr ('-gen3-enable 返回 ' + $re.Code) }
    $st = Get-VendorStatus
    $taskNow = $st.TaskRegistered
    if ($null -eq $taskNow) { try { $taskNow = [bool](Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue) } catch { } }
    $regNow = $st.Reg
    if (-not $regNow) { $regNow = (Get-RegState).RMPcie }
  }
  if (-not $taskNow) { Bad 'Gen3 登录任务仍未注册（开机不会自动切 Gen3）'; return $false }
  Ok ('Gen3 登录任务已注册: ' + $script:TaskName)
  try {
    $taskObj = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction Stop
    if ([string]$taskObj.State -eq 'Disabled') {
      try { Enable-ScheduledTask -TaskName $script:TaskName -ErrorAction Stop | Out-Null; Ok 'Gen3 任务原本是 Disabled，已启用' }
      catch { Bad ('Gen3 任务当前是 Disabled，且启用失败: ' + $_.Exception.Message); return $false }
    }
    $taskAct = ((@($taskObj.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ')
    Info ('Gen3 任务动作: ' + $taskAct)
    $taskPathOk = ($taskAct -match [regex]::Escape($script:StableInstaller)) -or
                  ($taskAct -match [regex]::Escape($script:InstallerSrc))
    if (-not $taskPathOk) {
      Wr ('Gen3 任务动作既没有指向稳定副本 ' + $script:StableInstaller + '，也没有指向包内安装器 ' + $script:InstallerSrc + '（包目录移动后任务可能失效）')
    }
  } catch { }
  if ($regNow -match '(?i)0x5') { Ok 'RMPcieLinkSpeed=0x5 已写入' }
  else { Bad ('RMPcieLinkSpeed 当前为 ' + $regNow + '（期望 0x5）'); return $false }

  $entryOk = Ensure-MainEntryFirst
  [void](Remove-LegacyTasks)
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
  if (-not $legacyClean) { Bad '旧 Gen2 ReBAR 启动项没有清理干净（见上面）' }
  if (-not $entryOk) { Bad '没能确认 40HX Unlock 启动项/引导顺序（见上面）' }
  if (-not $legacyClean -or -not $entryOk) { return $false }
  if ($Pick -in @('6','7')) {
    $rd = Invoke-Vendor -Exe $inst -Arguments @('-devid-swap', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'DEVID'
    if ($rd.Code -ne 0) { Bad ('启用 DEVID 换 ID 失败（exit=' + $rd.Code + '）'); return $false }
    Ok 'DEVID 换 ID 已启用（DEVID.CFG=1；36 SM → 1F07 RTX 2070 / 34 SM → 1F06 RTX 2060 SUPER）'
  }
  Add-Ran ('算力 + PCIe Gen3' + $(if ($Pick -in @('2','7')) { ' + ReBAR 8 GiB' } else { '' }) + $(if ($Pick -in @('6','7')) { ' + 官方驱动 DEVID 换 ID' } else { '' }))
  return $true
}

function Invoke-RepairGen3 {
  param($H)
  if (-not (Test-Hash $script:CustomEfi $script:Expected.CustomEfi)) {
    Bad 'payload\gen3-custom\40HXUNLK.EFI 缺失或哈希不符 → 不能修复（-Force 也不会绕过）'
    return $false
  }
  if ($H.Blockers.Count -gt 0 -and -not $Force) {
    Bad '体检有阻塞项，未开始修复'
    foreach ($b in $H.Blockers) { Bad ('  ' + $b) }
    return $false
  }
  if (-not $H.Fw.Available) { Bad ('无法读取固件启动项，不能只修 Gen3: ' + $H.Fw.Error); return $false }
  if (-not $H.Fw.Main) {
    Bad '没有 40HX Unlock 启动项：Gen3 必须先由 v3 EFI 解锁，请先按当前模式重装 v317（原生选 1/2，官方驱动选 6/7）'
    return $false
  }
  if ($DryRun) {
    Info ('[DryRun] 将执行 40HXInstaller.exe -gen3-enable -lang zh -efi ' + $script:EfiArg + '，再执行 -gen3 -silent -efi ' + $script:EfiArg)
    return $true
  }
  if (-not (Install-StableTools)) { return $false }
  $inst = $script:StableInstaller
  $r = Invoke-Vendor -Exe $inst -Arguments @('-gen3-enable', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'Gen3策略'
  if ($r.StartFailed -and (Test-Path -LiteralPath $script:InstallerSrc)) {
    Wr '稳定副本无法启动 → 改用包内 40HXInstaller.exe 重试'
    $inst = $script:InstallerSrc
    $r = Invoke-Vendor -Exe $inst -Arguments @('-gen3-enable', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'Gen3策略(源包)'
  }
  if ($r.Code -ne 0) { Bad ('启用 Gen3 策略失败（exit=' + $r.Code + '）'); return $false }
  $st = Get-VendorStatus
  $taskNow = $st.TaskRegistered
  if ($null -eq $taskNow) { try { $taskNow = [bool](Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue) } catch { } }
  $regNow = $st.Reg
  if (-not $regNow) { $regNow = (Get-RegState).RMPcie }
  if (-not $taskNow) { Bad 'Gen3 登录任务仍未注册'; return $false }
  if ($regNow -notmatch '(?i)0x5') { Bad ('RMPcieLinkSpeed 当前为 ' + $regNow + '（期望 0x5）'); return $false }
  Ok 'GEN3.CFG + RMPcieLinkSpeed=0x5 + Gen3 登录任务已就绪'
  $r2 = Invoke-Vendor -Exe $inst -Arguments @('-gen3', '-silent', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 300 -Tag '立即Gen3'
  if ($r2.Code -eq 0) { Ok '本次开机已请求切换到 Gen3' }
  else { Wr ('本次开机暂时没切到 Gen3（exit=' + $r2.Code + '）；下次冷启动/登录后任务会重试') }
  Add-Ran '只修复 PCIe Gen3 的 Windows 侧设置'
  return $true
}

function Invoke-ChainRollbackIfApplied {
  $chainScript = Join-Path $script:Here '启用旧ReBAR-Gen3.ps1'
  $localMarker = Join-Path $script:Here 'state\rebar-chain.applied'
  if (-not (Test-Path -LiteralPath $localMarker)) { return $true }
  if (-not (Test-Path -LiteralPath $chainScript)) { Bad ('发现旧 ReBAR 链标记，但缺少 ' + $chainScript + ' → 无法回滚'); return $false }
  if ($DryRun) { Info '[DryRun] 将回滚旧 ReBAR 链（恢复原生 Windows Boot Manager）'; return $true }
  Info '先回滚旧 ReBAR 链（恢复原生 Windows Boot Manager）'
  $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  # 路径含空格：Start-Process 的 ArgumentList 是单字符串，脚本路径必须显式加双引号，
  # 否则 PowerShell 的 -File 只会收到 D:\Program。
  $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $chainScript + '" -Rollback -Yes'
  try {
    $p = Start-Process -FilePath $psExe -ArgumentList $argLine -NoNewWindow -Wait -PassThru -ErrorAction Stop
    if ([int]$p.ExitCode -ne 0) { Bad ('旧 ReBAR 链回滚失败（exit=' + $p.ExitCode + '）'); return $false }
  } catch { Bad ('启动旧 ReBAR 链回滚失败: ' + $_.Exception.Message); return $false }
  return $true
}

function Invoke-UndoReBar {
  param($H)
  if (-not $H.Admin) { Bad '撤销 ReBAR 需要管理员权限'; return $false }
  if ($DryRun) { Info ('[DryRun] 将执行 40HXInstaller.exe -norebar -lang zh -efi ' + $script:EfiArg + '，并回滚旧 ReBAR 链/清理旧 Gen2 ReBAR 启动项'); return $true }
  if (-not (Invoke-ChainRollbackIfApplied)) { return $false }
  $ok = $true
  if (-not (Remove-LegacyReBarEntries)) { $ok = $false }
  $inst = Get-BestInstaller
  if ($inst) {
    $r = Invoke-Vendor -Exe $inst -Arguments @('-norebar', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag '撤销ReBAR'
    if ($r.Code -ne 0) { Bad ('v3 -norebar 失败（exit=' + $r.Code + '）；无法确认 ReBAR 已撤销'); $ok = $false }
    else { Ok '已关闭 v3 ReBAR（REBAR.CFG / BCD 策略已清除）' }
  } else { Wr '找不到有效的 v3 安装器，跳过关 ReBAR 策略'; $ok = $false }
  [void](Remove-LegacyTasks)
  Add-Ran '撤销 ReBAR（算力和 Gen3 保留）'
  return $ok
}

function Invoke-Uninstall {
  param($H)
  if (-not $H.Admin) { Bad '卸载需要管理员权限'; return $false }
  if (-not $Yes -and -not $DryRun) {
    $ans = Read-Host '这会移除解锁 EFI、算力/Gen3 设置、ReBAR、旧 Gen2 任务和驱动。输入 YES 继续'
    if ($ans -ne 'YES') { Ln '已取消，什么都没改。' 'Yellow'; $script:UninstallAborted = $true; return $false }
  }
  if ($DryRun) { Info '[DryRun] 将调用 40HXUninstaller.exe -y -lang zh 并清理旧 Gen2 任务'; return $true }
  if (-not (Invoke-ChainRollbackIfApplied)) { return $false }
  $legacyOk = Remove-LegacyReBarEntries
  $unOk = $true
  $u = Get-BestUninstaller
  if ($u) {
    $r = Invoke-Vendor -Exe $u -Arguments @('-y', '-lang', 'zh') -TimeoutSec 1200 -Tag '卸载'
    if ($r.Code -ne 0) { Wr ('v3 卸载器返回 ' + $r.Code + '；下面继续清理已知遗留'); $unOk = $false } else { Ok 'v3 卸载器已完成' }
  } else { Wr '找不到有效的 v3 卸载器，跳过官方卸载步骤'; $unOk = $false }
  [void](Remove-LegacyTasks)
  $legacyOk2 = Remove-LegacyReBarEntries
  $unOk = $unOk -and $legacyOk -and $legacyOk2
  try {
    $stillTask = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($stillTask) {
      try {
        Unregister-ScheduledTask -TaskName $stillTask.TaskName -TaskPath $stillTask.TaskPath -Confirm:$false -ErrorAction Stop
        Ok ('已补删残留的 Gen3 计划任务: ' + $script:TaskName)
      } catch { Wr ('卸载后 Gen3 任务仍在，且删除失败: ' + $_.Exception.Message); $unOk = $false }
    }
  } catch { }
  $fwAfter = Get-FirmwareState
  if ($fwAfter.Available -and $fwAfter.Main) {
    Wr ('卸载后仍存在 40HX Unlock 固件启动项 ' + $fwAfter.Main.Name + ' —— 建议再跑一次卸载器，或进 BIOS 手动删除')
    $unOk = $false
  }
  if ($unOk) {
    try {
      if (Test-Path -LiteralPath $script:StableDir) {
        Remove-Item -LiteralPath $script:StableDir -Recurse -Force -ErrorAction Stop
        Ok ('已删除稳定工具副本目录: ' + $script:StableDir)
      }
    } catch { Wr ('删除稳定工具副本目录失败: ' + $_.Exception.Message) }
  }
  Add-Ran '卸载解锁 + 清理 Gen2 遗留'
  return $unOk
}

function Invoke-OldReBarChain {
  param($H)
  if (-not (Test-Admin)) { Bad '使用旧 ReBAR 链需要管理员权限'; return $false }
  $chainScript = Join-Path $script:Here '启用旧ReBAR-Gen3.ps1'
  if (-not (Test-Path -LiteralPath $chainScript)) { Bad ('缺少 ' + $chainScript); return $false }
  if ($H -and $H.Fw -and $H.Fw.Available -and -not $H.Fw.Main) {
    Bad '还没有装 v3 Gen3：请先按当前模式选 1/2（原生）或 6/7（官方驱动）安装/修复，再回来选 4 接旧 ReBAR 链'
    return $false
  }
  if ($DryRun) { Info '[DryRun] 将运行 启用旧ReBAR-Gen3.ps1 -Yes（修改 bootmgfw.efi 并创建 Windows Direct 备用项）'; return $true }
  Ln ''
  Ln '---- 选项 4：改用旧 ReBAR（保留 v3 算力/Gen3）----' 'Yellow'
  Ln '  · 不能把启动项直接换成旧 ReBAR EFI，否则会丢掉 v3 EFI 的 Gen3 fuse shadow 清除；'
  Ln '     本选项把旧 ReBAR EFI 作为 v3 EFI 之后的第二级引导。'
  Ln '  · 会改系统盘 ESP 的 \EFI\Microsoft\Boot\bootmgfw.efi，并保留 '
  Ln '     bootwin1.efi 和 "Windows Direct (no Gen3/ReBAR)" 固件备用项。'
  Ln '  · 链异常时可能进不了 Windows；可在 BIOS 启动菜单选 Windows Direct 恢复。'
  Ln '   · Windows 更新可能覆盖 bootmgfw.efi；之后重跑本选项即可恢复旧 ReBAR 链。'
  Ln '   · 不改 v3 EFI、算力、Gen3 设置；回滚用 恢复Gen3原引导.cmd。'
  if (-not $Yes) {
    $ans = Read-Host '确认请输入 YES 回车，其它任意输入取消'
    if ($ans -ne 'YES') { Ln ''; Ln '已取消，什么都没改。' 'Yellow'; $script:ChainAborted = $true; return $false }
  }
  $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  # 路径含空格：Start-Process 的 ArgumentList 是单字符串，脚本路径必须显式加双引号，
  # 否则 PowerShell 的 -File 只会收到 D:\Program。
  $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $chainScript + '" -Yes'
  try {
    $p = Start-Process -FilePath $ps -ArgumentList $argLine -NoNewWindow -Wait -PassThru -ErrorAction Stop
    if ([int]$p.ExitCode -ne 0) { Bad ('旧 ReBAR 链脚本返回退出码 ' + $p.ExitCode); return $false }
  } catch { Bad ('启动旧 ReBAR 链脚本失败: ' + $_.Exception.Message); return $false }
  Add-Ran '旧 ReBAR 链（保留 v3 Gen3）'
  return $true
}

function Invoke-MergedEfi {
  param($H)
  if (-not (Test-Admin)) { Bad '部署合并 EFI 需要管理员权限'; return $false }
  $deployScript = Join-Path $script:Here '启用合并Gen3-ReBAR.ps1'
  if (-not (Test-Path -LiteralPath $deployScript)) { Bad ('缺少 ' + $deployScript); return $false }
  if ($H -and $H.Fw -and $H.Fw.Available -and -not $H.Fw.Main) {
    Bad '还没有装 v3 Gen3：请先按当前模式选 1/2（原生）或 6/7（官方驱动）安装/修复，再回来选 5 部署合并 EFI'
    return $false
  }
  if ($DryRun) { Info '[DryRun] 将回滚旧链并把合并版 40HXUNLK.EFI 部署到 ESP（Gen3 + ReBAR 单 EFI）'; return $true }
  Ln ''
  Ln '---- 选项 5：单 EFI 合并 Gen3 + ReBAR ----' 'Yellow'
  Ln '  · 新的 40HXUNLK.EFI 在 Gen3 的 XVE 策略之后、PLM 门关闭之前执行 ReBAR，不再走旧完整 EFI。'
  Ln '  · 会先把选项 4 的旧链回滚到原生 Windows Boot Manager，再备份当前 v3 EFI 并替换 40HXUNLK.EFI / bootx64.efi。'
  Ln '  · 不改 v3 的算力/Gen3 任务和注册表；会写 GEN3.CFG=1、REBAR.CFG=1，并启用 40HX Unlock 启动项的 ReBAR loadoptions。'
  Ln '  · 之后选 2/7 会启用 ReBAR、选 1/6 会关闭 ReBAR；EFI 均为 v317。回退本次手动部署用 恢复合并前EFI.cmd。'
  if (-not $Yes) {
    $ans = Read-Host '确认部署请输入 YES 回车，其它任意输入取消'
    if ($ans -ne 'YES') { Ln ''; Ln '已取消，什么都没改。' 'Yellow'; $script:MergedAborted = $true; return $false }
  }
  $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $deployScript + '" -Yes'
  try {
    $p = Start-Process -FilePath $ps -ArgumentList $argLine -NoNewWindow -Wait -PassThru -ErrorAction Stop
    if ([int]$p.ExitCode -ne 0) { Bad ('合并 EFI 部署脚本返回退出码 ' + $p.ExitCode); return $false }
  } catch { Bad ('启动合并 EFI 部署脚本失败: ' + $_.Exception.Message); return $false }
  Add-Ran '合并 Gen3+ReBAR EFI（单 EFI）'
  return $true
}

# ---------------------------------------------------------------------------
# 菜单与下一步
# ---------------------------------------------------------------------------
function Show-NextSteps {
  param([string]$Pick)
  Ln ''
  Ln '==== 下一步 ====' 'Cyan'
  if ($Pick -eq '5') {
    Ln '1. 必须【完全关机】再开机（不是重启）'
    Ln '2. 进入 Windows 后等待约 15 秒，再双击 解锁状态检查.bat'
    Ln '3. 期望：PCIe Gen3 x16 且 BAR1 8192 MiB（单 EFI，不再有旧 ReBAR 链）'
    Ln '4. 若 ReBAR 仍未生效：运行 收集EFI日志.cmd，把新日志发回'
    Ln '5. 要回退：双击 恢复合并前EFI.cmd；旧链可重跑 一键解锁40HX.bat 选 4'
  } elseif ($Pick -eq '4') {
    Ln '1. 必须【完全关机】再开机（不是重启）'
    Ln '2. 开机时旧 ReBAR EFI 界面可能出现或短暂等待；按任意键或等待即可'
    Ln '3. 进入 Windows 后等待约 15 秒，再双击 解锁状态检查.bat；BAR1 应变为 8192 MiB'
    Ln '4. 若链启动失败：进 BIOS 启动菜单选 Windows Direct (no Gen3/ReBAR)'
    Ln '5. Windows 更新后若 ReBAR 消失，重新运行 一键解锁40HX.bat 选 4'
  } elseif ($Pick -eq '3') {
    Ln '1. 若刚才没有立即切到 Gen3，完全关机再开机一次'
    Ln '2. 登录后等待约 15 秒，再双击 解锁状态检查.bat'
  } elseif ($Pick -in @('6','7')) {
    Ln '1. 先把显示器接到核显/备用输出；换 ID 后旧 1F0B 驱动不再绑定，40HX 会变状态码 28，直到装官方驱动'
    Ln '2. 【完全关机】再开机；EFI 把 ID 换成 1F07（36 SM）或 1F06（34 SM）'
    Ln '3. 在 Windows 安装官方 NVIDIA 驱动（支持 RTX 2070 / RTX 2060 SUPER），不要用魔改驱动'
    Ln '4. 装好官方驱动后，重跑本入口选 3 修复 Gen3（写新类键的 RMPcieLinkSpeed=5 并重建任务），再完全关机再开机'
    Ln '5. 使用 V17/V19 显示覆盖的：官方驱动装好后先运行 显示补丁迁移.cmd，再冷启动；J1 DP 实测支持热插拔'
    Ln '   （若体检已显示已换 ID 1F07/1F06，说明此前已完成换 ID：跳过 1-2 步，确认官方驱动后选 3 修 Gen3；显示补丁迁移仍照做）'
  } else {
    Ln '1. 必须【完全关机】再开机（不是重启）；最好拔电 10 秒再开'
    Ln '2. 开机时若看到 40HX Unlock 跑码界面，属正常现象'
    Ln '3. 进入 Windows 后等待约 15 秒，让 40HX PCIe Gen3 Bring-up 把链路切到 Gen3 x16'
    Ln '4. 双击 解锁状态检查.bat，或运行 payload\gen3\40HXCheck.exe 复核'
    if ($Pick -eq '2') { Ln '5. 本次选了 ReBAR：冷启动后看 BAR1 是否变为 8192 MiB；失败会自动回滚' }
  }
}

function Write-NextStepsFile {
  param([string]$Pick, [string]$Text)
  try {
    $p = Join-Path $script:Here '下一步-重启后看这里.txt'
    $check = 'powershell -NoProfile -ExecutionPolicy Bypass -File "' + $script:Here + '\一键解锁40HX.ps1" -Choice check'
    if ($Pick -in @('6','7')) {
      $linesDev = @(
        ('CMP 40HX 官方驱动 + DEVID 换 ID 已部署 —— 下一步（模式 ' + $Pick + '，' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '）'),
        '',
        '★ 关键：换 ID 后旧 1F0B/魔改驱动不再绑定，40HX 会变成“3D 视频控制器”（状态码 28）；装好官方驱动前它不能出图/跑算力。',
        '  · 请先把显示器接到主板核显或备用显示输出；不要只依赖 40HX（输入来自 40HX 的显示器在装官方驱动前会黑屏）。',
        '  · 确认已下载官方 NVIDIA 驱动（>= 621.01，支持 RTX 2070 / RTX 2060 SUPER）。',
        '',
        '步骤：',
        '  1) 完全关机再开机（不是“重启”）。EFI 会把设备 ID 换成 1F07（36 SM）或 1F06（34 SM）。',
        '  2) 在 Windows 里安装官方 NVIDIA 驱动；设备名变为 RTX 2070 / RTX 2060 SUPER。',
        '  3) 重跑本入口选 3 修复 Gen3（或双击 一键修复Gen3.cmd）：给新的 1F07/1F06 类键写 RMPcieLinkSpeed=5 并重建 Gen3 任务。',
        '  4) 再完全关机再开机；登录后等待约 15 秒，再双击 解锁状态检查.bat。',
        '  5) 若使用 V17/V19 显示覆盖：官方驱动装好后运行 显示补丁迁移.cmd（提供你的 VBIOS 文件），再冷启动。',
        '    （若体检已显示已换 ID 1F07/1F06：跳过 1-2 步，确认官方驱动后选 3 修 Gen3；显示补丁迁移仍照做）',
        '     J1 DP 实测支持热插拔（拔掉再插上系统可识别）；J5 DVI→HDMI 可作备用。',
        '',
        ('本次结果：' + $Text),
        ('本次日志：' + $script:LogPath),
        '★ 若设备状态码 = 28：表示官方驱动还没装好，不是 EFI 失败。',
        '回滚：在包目录（本目录）以管理员打开终端，运行 payload\gen3\40HXInstaller.exe -nodevid-swap -lang zh -efi payload\gen3-custom\40HXUNLK.EFI，再完全关机，重装回 1F0B 驱动；彻底卸载：一键卸载.cmd',
        ''
      )
      [IO.File]::WriteAllLines($p, $linesDev, (New-Object System.Text.UTF8Encoding($true)))
      return
    }
    $headline = if ($Pick -eq '5' -or $Pick -eq '2') { 'CMP 40HX 合并 Gen3+ReBAR EFI 已部署 —— 下一步' } elseif ($Pick -eq '4') { 'CMP 40HX 旧 ReBAR + Gen3 链已启用 —— 下一步' } else { 'CMP 40HX PCIe Gen3 安装完成 —— 下一步' }
    $rollback = if ($Pick -eq '5') { '回退合并 EFI：双击本目录 恢复合并前EFI.cmd；旧链回退：重跑本入口选 4' } elseif ($Pick -eq '2') { '彻底卸载：一键卸载.cmd；要重新部署 v317 请重跑本入口选 1/2' } elseif ($Pick -eq '4') { '回滚旧 ReBAR 链：双击本目录 恢复Gen3原引导.cmd（不会卸载算力/Gen3）' } else { '回滚：双击本目录 一键卸载.cmd' }
    $extra = if ($Pick -eq '5' -or $Pick -eq '2') { '★ 若 ReBAR 仍未生效：双击本目录 收集EFI日志.cmd，把 logs\ESP-*.zip 发回。' } elseif ($Pick -eq '4') { '★ 若链启动失败：进 BIOS 启动菜单选 Windows Direct (no Gen3/ReBAR)。Windows 更新后若 ReBAR 消失，重跑本入口选 4。' } else { '' }
    $lines = @(
      ($headline + '（' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '，模式 ' + $Pick + '）'),
      '',
      '★ 必须【完全关机】再开机（不是“重启”）：算力解锁和 Gen3 熔丝影子清除都在开机 EFI 阶段完成。',
      '  做法：开始菜单→关机，最好拔电 10 秒再开机。',
      '',
      '开机后确认：',
      '  a) 双击本目录 解锁状态检查.bat',
      ('  b) ' + $check),
      '  c) 登录后等待约 15 秒，让计划任务 40HX PCIe Gen3 Bring-up 切换链路',
      '',
      ('本次结果：' + $Text),
      ('本次日志：' + $script:LogPath),
      $extra,
      $rollback,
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
Ln ' 一键解锁 40HX（算力 + PCIe Gen3 + ReBAR）—— v3 Gen3 引擎' 'Cyan'
Ln '============================================================' 'Cyan'
Info ('本脚本目录: ' + $script:Here)
Info ('v3 工具目录: ' + $script:Gen3Dir)
if ($MainDir) { Info ('MainDir 参数: ' + $MainDir + '（Gen3 模式不依赖旧主线安装器）') }
Info ('本次日志: ' + $script:LogPath)

if ($Choice -eq 'check') {
  $H = Get-Health
  Show-Health $H
  Show-SetupHints $H
  Show-Verdict $H
  Ln ''
  if ($H.Admin) {
    $adv = Get-Advice $H
    Ln ('★ 建议: 选项 ' + $adv.Recommended + ' —— ' + $adv.Why) 'Cyan'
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
$adv = Get-Advice $H
Ln ''
Ln ('★ 本机推荐: 选项 ' + $adv.Recommended + ' —— ' + $adv.Why) 'Cyan'
Ln '  （推荐只影响回车默认项；装什么由你定）'

if ($Choice -eq 'force') { $Choice = '1'; $Force = $true }

if ($Choice -eq 'menu') {
  $selNow = ''
  if ($Yes) { $selNow = [string]$adv.Recommended }
  else {
    Ln ''
    Ln '---- 要做什么？（直接回车 = 上面那个推荐项）----' 'Cyan'
    Ln '  1  解锁算力 + PCIe Gen3             （默认主线：v3 EFI + 登录任务）'
    Ln '  2  解锁算力 + PCIe Gen3 + ReBAR 8GiB（v317 EFI；v3.1.5 -rebar 启用内置 ReBAR）'
    Ln '  3  只修复 PCIe Gen3 的 Windows 侧设置（需要已装 Gen3 EFI；不解算力/不动 ReBAR）'
    Ln '  4  旧 ReBAR 8GiB 链（仅旧 v3.0.0 EFI 需要；v317 已内置，不用这个）'
    Ln '  5  手动重新部署 v317 合并 EFI（含 ReBAR；会先回滚旧链/备份）'
    Ln '  6  官方驱动 + DEVID 换 ID（算力 + Gen3，不带 ReBAR；需自行装官方驱动）'
    Ln '  7  官方驱动 + DEVID 换 ID + ReBAR 8GiB（同上，并开 ReBAR）'
    Ln '  f  强行安装                         （跳过本脚本的体检劝退）'
    Ln '  r  只体检（什么都不改）'
    Ln '  u  撤销 ReBAR（选项2关 v3 策略；选项4回滚旧链；算力/Gen3 保留）'
    Ln '  x  我先去 BIOS 改设置（现在什么都不改）'
    for ($try = 1; $try -le 3; $try++) {
      $ans = Read-Host ('  输入 1 / 2 / 3 / 4 / 5 / 6 / 7 / f / r / u / x 后回车（回车 = ' + [string]$adv.Recommended + '）')
      if ([string]::IsNullOrWhiteSpace($ans)) { $selNow = [string]$adv.Recommended; break }
      $a = $ans.Trim().ToLowerInvariant()
      if ($a -in @('1','2','3','4','5','6','7','f','force','r','check','u','undo','x')) { $selNow = $a; break }
      Wr ('输入 "' + $ans + '" 不认识（只认 1 / 2 / 3 / 4 / 5 / 6 / 7 / f / r / u / x）')
    }
    if (-not $selNow) { Bad '连续 3 次输入都不认识 → 什么都没改'; Set-Rc 2 'bad-menu-choice'; exit 2 }
  }
  if ($selNow -eq 'x') { Ln ''; Ln '好 —— 去 BIOS 改设置，改完回来重跑本入口（本次什么都没改）。' 'Green'; Set-Rc 0 'user-go-bios'; exit 0 }
  if ($selNow -eq 'f' -or $selNow -eq 'force') { $selNow = '1'; $Force = $true }
  if ($selNow -eq 'u' -or $selNow -eq 'undo') { $Choice = 'undo' }
  elseif ($selNow -eq 'r' -or $selNow -eq 'check') { $Choice = 'check' }
  else { $Choice = [string]$selNow }
  Ln ''
  Ln ('== 你的选择：' + $Choice + $(if ($Force) { '（强制）' } else { '' }) + ' ==') 'Cyan'
}

if ($Choice -eq 'check') {
  Ln ''
  Ln '只体检：什么都没改。' 'Green'
  Set-Rc 0 'check-only'
  exit 0
}

if ($Choice -eq 'undo') {
  Ln ''
  Ln '== 撤销 ReBAR（算力和 Gen3 不动）==' 'Cyan'
  if (Invoke-UndoReBar $H) {
    Ln ''
    Ln 'ReBAR 撤销完成。完全关机再开机后，BAR1 应回到 64 MiB（算力/Gen3 不受影响）。' 'Green'
    Set-Rc 0 'undo-done'
    exit 0
  }
  Ln ''
  Ln '撤销未能全部完成（上面有 [失败]/[注意] 行）' 'Red'
  Set-Rc 1 'undo-partial'
  exit 1
}

if ($Choice -eq 'uninstall') {
  Ln ''
  Ln '== 卸载 40HX 解锁 ==' 'Cyan'
  if (Invoke-Uninstall $H) {
    Ln ''
    Ln '卸载完成。重启一次；如需恢复原始状态，请按上面提示检查。' 'Green'
    Set-Rc 0 'uninstall'
    exit 0
  }
  if ($script:UninstallAborted) { Set-Rc 0 'user-abort'; exit 0 }
  Ln ''
  Ln '卸载未全部完成（见上面提示）' 'Red'
  Set-Rc 1 'uninstall-partial'
  exit 1
}

if ($Choice -in @('2','7')) {
  Ln ''
  Ln '---- 选项 2/7（ReBAR 8 GiB）必须知情的事 ----' 'Yellow'
  Ln '  1) ReBAR 只能在开机 EFI 阶段配置；v3 的 ReBAR 仍是实验性功能。'
  Ln '  2) 需要 BIOS 打开 Above 4G Decoding；不满足时 EFI 会整体回滚，系统照常启动。'
  Ln '  3) 首次冷启动后看 BAR1 是否从 64 MiB 变成 8192 MiB。'
  Ln '  4) 随时可退：双击 一键解锁40HX.bat 选 u（不会动算力和 Gen3）。'
  $rebarRisk = ($H.Above4G.State -ne 'yes') -or ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0')
  if ($rebarRisk) {
    if ($Force) { Wr '按 -Force 继续（Above 4G 未知 / 设备状态码异常）' }
    else {
      Wr 'ReBAR 前提没完全满足 —— 现在装选项 2/7 有风险'
      if ($Yes) { Bad '非交互模式且没给 -Force → 不自动放行，退出（要强行装请加 -Force）'; Set-Rc 2 'need-force'; exit 2 }
      $ans = Read-Host '确实要强制装吗？输入 FORCE 回车继续，其它任意键退出'
      if ($ans -ne 'FORCE') { Ln ''; Ln '已停下，什么也没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
      Wr '用户执意继续（FORCE）'
    }
  }
}

if ($Choice -in @('6','7')) {
  Ln ''
  Ln '---- 选项 6/7（官方驱动 + DEVID 换 ID）必须知情的事 ----' 'Yellow'
  if ($H.IsSwapped) {
    Ln ('  当前已经是 DEVID 换 ID 状态（设备 ' + $H.DevId + '）；选 6/7 会重装 v317 EFI/Gen3 策略/DEVID 标记，不会更换驱动。')
    Ln '  如果只是 Gen3 没起来或想刷新 Gen3 设置，选 3 即可。'
  } else {
    Ln '  1) 换 ID 后旧 1F0B/魔改驱动不再绑定，40HX 会变成“3D 视频控制器”（状态码 28），直到安装官方 NVIDIA 驱动。'
    Ln '  2) 请先把显示器接到主板核显或备用显示输出，并确认已下载官方 NVIDIA 驱动（支持 RTX 2070 / RTX 2060 SUPER）。'
    Ln '  3) 必须完全关机再开机，ID 才会变成 1F07（36 SM）或 1F06（34 SM）；装好官方驱动后再回来选 3 修 Gen3。'
    Ln '  4) 用 V17/V19 显示覆盖的，装完官方驱动后需运行 显示补丁迁移.cmd 迁移到新类键；换 ID 前显示补丁绑在 1F0B 键。'
  }
  if (-not $DryRun) {
    if ($Yes) {
      if (-not $Force) { Bad '非交互模式装选项 6/7 必须显式 -Force（先确认显示器/备用输出和官方驱动已准备好）'; Set-Rc 2 'need-force'; exit 2 }
      Wr '按 -Force 继续（非交互）'
    } else {
      $ansDev = Read-Host '确认已把显示器接到核显/备用输出、并准备好官方驱动？输入 DEVID 回车继续，其它退出'
      if ($ansDev -ne 'DEVID') { Ln ''; Ln '已停下，什么都没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
    }
  }
}

if ($Choice -notin @('1','2','3','4','5','6','7')) {
  Bad ('未知选择: ' + $Choice)
  Set-Rc 2 'bad-choice'
  exit 2
}

if ($Force) {
  Ln ''
  Ln '==== 强制模式 ====' 'Yellow'
  Ln '  · 本脚本会跳过体检劝退；实际安装由 v3 安装器执行。'
  Ln '  · 前提硬门槛（Secure Boot / UEFI）仍可能让安装器失败。'
}

Ln ''
Ln ('== 开始执行：选项 ' + $Choice + ' ==') 'Cyan'
$fail = $false
if ($Choice -in @('1','2','6','7')) {
  if (-not (Invoke-Install $H $Choice)) { $fail = $true }
  elseif (-not $DryRun) {
    Write-NextStepsFile $Choice ('算力 + PCIe Gen3' + $(if ($Choice -in @('2','7')) { ' + ReBAR 8 GiB' } else { '' }) + $(if ($Choice -in @('6','7')) { ' + DEVID 换 ID（待装官方驱动）' } else { '' }))
  }
} elseif ($Choice -eq '3') {
  if (-not (Invoke-RepairGen3 $H)) { $fail = $true }
  elseif (-not $DryRun) {
    Write-NextStepsFile '3' '只修复 PCIe Gen3 Windows 设置（算力/ReBAR 未改）'
  }
} elseif ($Choice -eq '4') {
  if (-not (Invoke-OldReBarChain $H)) { $fail = $true }
  elseif (-not $DryRun) {
    Write-NextStepsFile '4' '旧 ReBAR 8GiB（链式，保留 v3 Gen3）'
  }
} elseif ($Choice -eq '5') {
  if (-not (Invoke-MergedEfi $H)) { $fail = $true }
  elseif (-not $DryRun) {
    Write-NextStepsFile '5' '单 EFI 合并 Gen3 + ReBAR（不再走旧链）'
  }
}

if ($script:ChainAborted) { Set-Rc 0 'user-abort'; exit 0 }
if ($script:MergedAborted) { Set-Rc 0 'user-abort'; exit 0 }
if ($fail) {
  Ln ''
  Ln '完成但有失败项：请查看上方 [失败] 行和本次日志。' 'Red'
  Set-Rc 1 ('choice=' + $Choice)
  exit 1
}
Ln ''
Ln ('完成。记录：' + (($script:Ran) -join '；')) 'Green'
if (-not $DryRun) { Show-NextSteps $Choice }
Ln ''
Ln ('日志: ' + $script:LogPath) 'Cyan'
Set-Rc 0 ('choice=' + $Choice)
exit 0
