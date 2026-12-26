#Requires -Version 5.1
# =============================================================================
# 一键解锁40HX.ps1 —— CMP 40HX 算力 + PCIe Gen3 + ReBAR 一键入口
#
# 当前方案：CMP40HX-Windows v3.2.0（上游 #51 更新构建；统一 volatile Fuse 阶段）
#   · Rust FULL EFI：每次开机执行 Fuse 阶段（算力 / RT core / +2 SM / PCIe Gen3 能力）
#   · Windows 侧：RMPcieLinkSpeed=0x5 + 计划任务 40HX PCIe Gen3 Bring-up；登录 15 秒后由 RM 切 Gen3
#   · ReBAR：v3.2.0 EFI 的 opt-in 8 GiB BAR1 重定位（REBAR.CFG）
#   · 显示输出：v3.2.0 改为 -display-enable（opt-in），需 V19 并关闭 GSP；本包由 官方驱动收尾.cmd 包装
#   · DEVID：v3.2.0 原生支持；写入 DEVID 策略前需先还原显示设置（标准安装会自动 -display-disable）
# 当前菜单：
#   1 = 原生 1F0B + ReBAR 8 GiB（需已装 1F0B 魔改驱动）
#   2 = DEVID 换 ID（官方驱动）+ ReBAR 8 GiB
#   3 = 只修复 PCIe Gen3 的 Windows 侧设置（不改 EFI/ID/ReBAR）
#   4 = 原生 1F0B，不启用 ReBAR（需已装 1F0B 魔改驱动）
#   5 = DEVID 换 ID（官方驱动），不启用 ReBAR
#   1/2/4/5 共同：算力 + Gen3 + RT/光追（DX12 Feature Level 12_2）+ +2 SM（仅非缺陷芯片）
#     显示输出需单独启用：装好驱动后运行 官方驱动收尾.cmd（生成 V19 + -display-enable；会关闭 GSP）。
#     2/5 冷启动换 ID 后先用 DDU 卸载旧驱动，再装官方驱动。
#   u = 撤销 ReBAR（算力/Gen3 保留）；uninstall = 安装器 -uninstall + Gen2 清理
#   旧 ReBAR 链/合并 EFI 已退役；历史链可用 恢复Gen3原引导.cmd 回滚。
# 说明：包内只带 40HXInstaller.exe；上游 40HXCheck/40HXUninstaller 已由本包入口替代。
# =============================================================================
[CmdletBinding()]
param(
  [ValidateSet('1','2','3','4','5','menu','check','undo','uninstall')][string]$Choice = 'menu',
  [string]$MainDir = '',
  [switch]$Force,
  [switch]$DryRun,
  [switch]$Yes,
  [int]$MainTimeoutSec = 1800
)

$ErrorActionPreference = 'Continue'

$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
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
$script:LegacyReBarDescs = @('40HX Unlock + ReBAR', '40HX REBAR TEST')
$script:LogDir = Join-Path $script:Here 'logs'
$script:RcFile = Join-Path $script:Here '一键解锁40HX-上次退出码.txt'
$script:BkDir = Join-Path $script:Here 'backup-EFI'
$script:LogPath = ''
$script:LogReady = $false
$script:Ran = New-Object System.Collections.ArrayList
$script:UninstallAborted = $false
$script:FwGuid = '{8be4df61-93ca-11d2-aa0d-00e098032b8c}'
$script:FwTypeLoaded = $false
$script:Expected = @{
  Installer   = 'e91ff1e33a1a938b45a35cb0fba739884285dc2240a9d6e6d795d500d0aa861e'
  Efi         = 'f2fb02a6e8f8683e5709b4c92725b58cfda77d0dbf41825b89f59fe0c2e31c2f'
  CustomEfi   = 'f2fb02a6e8f8683e5709b4c92725b58cfda77d0dbf41825b89f59fe0c2e31c2f'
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
    Available = $false; Raw = ''; GpuDetected = $null; SecureBoot = $null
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
        RMPcieLinkSpeed = $p.RMPcieLinkSpeed
      }
    } catch { }
  }
  return $out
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
  $out = @()
  $base = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
  try {
    foreach ($k in @(Get-ChildItem -LiteralPath $base -ErrorAction Stop)) {
      if ($k.PSChildName -notmatch '^\d{4}$') { continue }
      try {
        $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop
        if ($null -ne $p.CMP40HXDisplayBackupV1) { $out += $k.PSChildName }
      } catch { }
    }
  } catch { }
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
# ESP 只读核对（体检用）：两条引导 EFI 必须都等于包内 v3.2.0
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
  $H.SystemDisk = Get-SystemDiskInfo
  $H.DiskStyle = [string]$H.SystemDisk.Style
  $H.DiskLabel = if ($H.SystemDisk.Number -ge 0) { '（磁盘 ' + $H.SystemDisk.Number + $(if ($H.SystemDisk.Name) { '：' + $H.SystemDisk.Name } else { '' }) + '）' } else { '' }
  $H.Blockers = New-Object System.Collections.ArrayList
  $H.Warnings = New-Object System.Collections.ArrayList
  $H.InstallerOk = (Test-Hash $script:InstallerSrc $script:Expected.Installer)
  $H.MbrToolOk = (Test-Path -LiteralPath (Join-Path $script:Here 'MBR转GPT.cmd') -PathType Leaf)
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
  $H.CustomEfiOk = (Test-Hash $script:CustomEfi $script:Expected.CustomEfi)
  $H.EspChecked = $false; $H.EspA = ''; $H.EspB = ''; $H.EspM = ''; $H.DisplayCfg = ''; $H.DisplayOn = $false
  $H.DisplayManaged = $false; $H.DisplayManagedSlots = @()
  $H.LegacyDisplay = @()
  $H.EspBad = New-Object System.Collections.ArrayList
  $H.EspError = ''
  try { $H.LegacyDisplay = @(Get-LegacyDisplayWarnings) } catch { $H.LegacyDisplay = @() }
  try { $H.DisplayManagedSlots = @(Get-DisplayManagedSlots); $H.DisplayManaged = ($H.DisplayManagedSlots.Count -gt 0) } catch { }

  if (-not $H.Admin) { [void]$H.Warnings.Add('非管理员：读不到固件启动项/BootOrder 与 ESP EFI 校验，也不能执行安装') }
  if ($H.FwType -notmatch '(?i)UEFI') { [void]$H.Blockers.Add('固件不是 UEFI 模式（当前 ' + $H.FwType + '）：Gen3 解锁 EFI 只能在 UEFI+GPT 下运行') }
  if ($H.DiskStyle -eq 'MBR') {
    [void]$H.Blockers.Add('系统盘是 MBR' + $H.DiskLabel + '：本方案要求 GPT + UEFI → 先用根目录 MBR转GPT.cmd 转 GPT；先备份/暂停 BitLocker，转换后重启进 BIOS 关闭 CSM/改 UEFI，否则可能无法启动')
    if (-not $H.MbrToolOk) { [void]$H.Blockers.Add('包内根目录 MBR转GPT.cmd 缺失 → 重新解压完整包；不要直接安装') }
  } elseif ($H.DiskStyle -ne 'GPT') {
    [void]$H.Warnings.Add('读不到系统盘分区样式（需要管理员 / Storage 接口）；请自行确认是 GPT。若为 MBR，先用 MBR转GPT.cmd 转换（见 README）')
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
  if ($H.Fw.Available -and @($H.Fw.OldReBar).Count -gt 0) { [void]$H.Warnings.Add('发现旧 Gen2 ReBAR 启动项（' + @($H.Fw.OldReBar).Count + ' 个）→ 安装/卸载时会清理') }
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
  if ($H.EspBad.Count -gt 0) { [void]$H.Warnings.Add('ESP 上的解锁 EFI 与包内 v3.2.0 不一致（' + ($H.EspBad -join '，') + '）：可能是旧版/第三方解锁工具占用了引导（也可能是 Windows Boot Manager 组件不一致）→ 按当前模式重新安装本包（原生 1/4，官方 2/5）覆盖两条路径；只跑「一键修复Gen3」会因 EFI 校验不一致而失败') }
  return $H
}

function Show-Health {
  param($H)
  Ln ''
  Ln '==== 体检（只读）====' 'Cyan'
  Ln ('  管理员: ' + $(if ($H.Admin) { '[OK] 是' } else { '[注意] 否（只读体检可跑，安装请用 一键解锁40HX.bat）' }))
  Ln ('  固件: ' + $(if ($H.FwType -match '(?i)UEFI') { '[OK] UEFI' } else { '[注意] ' + $H.FwType + '（本方案要求 UEFI）' }))
  Ln ('  系统盘: ' + $(if ($H.DiskStyle -eq 'GPT') { '[OK] GPT' + $H.DiskLabel } elseif ($H.DiskStyle -eq 'MBR') { '[失败] MBR' + $H.DiskLabel + ' → 必须先转 GPT（见下方指引）' } else { '[注意] 读不到分区样式' }))
  Ln ('  Secure Boot: ' + $(if ($H.SecureBoot -eq $true) { '[失败] 开着（必须先关）' } elseif ($H.SecureBoot -eq $false) { '[OK] 关着' } else { '[注意] 读不到' }))
  Ln ('  BitLocker: ' + $(if ($H.BitLocker -match '(?i)^(on|1)$') { '[失败] 开着（先暂停/关闭）' } elseif ($H.BitLocker -eq 'unknown') { '[注意] 读不到' } else { '[OK] ' + $H.BitLocker }))
  Ln ('  40HX 设备: ' + $(if ($H.GpuDetected) { '[OK] ' + $H.GpuName + $(if ($H.DevCode -and $H.DevCode -ne '0') { '，设备状态码 ' + $H.DevCode } else { '' }) } else { '[失败] 没检测到' }))
  if ($H.EspChecked) {
    $espBothOk = (($H.EspA -eq $script:Expected.CustomEfi) -and ($H.EspB -eq $script:Expected.CustomEfi))
    $aTxt = if ($H.EspA) { $H.EspA.Substring(0,12) + '…' } else { '缺失' }
    $bTxt = if ($H.EspB) { $H.EspB.Substring(0,12) + '…' } else { '缺失' }
    if ($espBothOk) { Ln ('  ESP EFI: [OK] 40HXUNLK.EFI=' + $aTxt + '  bootx64.efi=' + $bTxt + '（都是包内 v3.2.0）') }
    elseif ($H.EspBad.Count -gt 0) { Ln ('  ESP EFI: [注意] 40HXUNLK.EFI=' + $aTxt + '  bootx64.efi=' + $bTxt + ' —— 与包内 v3.2.0 不一致或被改写') 'Yellow' }
    elseif (-not $H.EspA -and -not $H.EspB) { Ln '  ESP EFI: 尚未安装' }
    elseif (-not $H.EspA) { Ln '  ESP EFI: 尚未安装（bootx64.efi 当前是 Windows 原件）' }
    else { Ln ('  ESP EFI: 40HXUNLK.EFI=' + $aTxt + '  bootx64.efi=' + $bTxt) }
  } elseif ($H.EspError) { Ln ('  ESP EFI: [注意] 读不到（' + $H.EspError + '）') 'Yellow' }
  if ($H.EspChecked) {
    if ($H.DisplayOn) { Ln ('  显示输出策略: [注意] 已启用（DISPLAY.CFG=' + $H.DisplayCfg + '）→ 标准安装（1/2/4/5）会先 -display-disable，装完需重新启用') 'Yellow' }
    else { Ln '  显示输出策略: 未启用（需要 DP/DVI 输出时运行 官方驱动收尾.cmd）' }
  }
  if ($H.DisplayManaged -and -not $H.DisplayOn) {
    Ln ('  显示备份: [注意] 检测到 CMP40HXDisplayBackupV1（槽 ' + ($H.DisplayManagedSlots -join ', ') + '），但 DISPLAY.CFG 未启用；标准安装会先 -display-disable') 'Yellow'
  }
  if (@($H.LegacyDisplay).Count -gt 0) {
    $ldTxt = (@($H.LegacyDisplay) | ForEach-Object { $_.Name + '（' + $_.Blockers + '）' }) -join '; '
    Ln ('  旧版显示配置: [注意] ' + $ldTxt + ' → v3.2.0 不能覆盖；启用显示前先用 DDU 重装当前 NVIDIA 驱动，再运行 官方驱动收尾.cmd') 'Yellow'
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
  Ln ('  Gen3 任务: ' + $(if ($H.TaskRegistered) { '[OK] 已注册' } else { '[注意] 未注册' }) + '   RMPcieLinkSpeed: ' + $H.RMPcie)
  if ($H.Status.Available) {
    $uTxt = if ($H.Unlocked -eq $true) { '[OK] unlocked=true' } elseif ($H.Unlocked -eq $false) { if ($H.DriverMissing) { '[注意] unlocked=false（NVIDIA 驱动没起来，SS0 读不到真实值；先修驱动）' } else { '[注意] unlocked=false' } } else { '读不到' }
    Ln ('  算力解锁: ' + $uTxt + $(if ($H.Dp4a -ge 0) { '   dp4a=' + $H.Dp4a + ' TOPS / WMMA=' + $H.Wmma + ' TFLOPS' } else { '' }))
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
  if ($H.DiskStyle -eq 'MBR') {
    Ln ''
    Ln '  ---- MBR 系统盘：先转 GPT（本方案硬门槛）----' 'Yellow'
    Ln '  1) 先备份重要数据；暂停/关闭 BitLocker（记下恢复密钥）——改引导可能索要恢复密钥。' 'Yellow'
    Ln '  2) 运行本包根目录的 MBR转GPT.cmd（封装微软 mbr2gpt）：先预检 + /validate；校验不过不改盘。不要直接在磁盘管理里强删分区。' 'Yellow'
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
  if ($H.PcieMax -ge 3) { [void]$parts.Add('PCIe 最大 Gen' + $H.PcieMax + $(if ($H.LinkWidth -gt 0) { ' x' + $H.LinkWidth } else { '' })) } elseif ($H.PcieMax -ge 1) { $ok = $false; [void]$parts.Add('PCIe 最大 Gen' + $H.PcieMax + '（未到 Gen3）') } else { $ok = $false; [void]$parts.Add('PCIe 速率读不到') }
  if ($rebarOn) { [void]$parts.Add('ReBAR 8 GiB 已开') } elseif ($H.Bar1 -eq 64) { [void]$parts.Add('ReBAR 未开（BAR1 64 MiB，可选功能）') } elseif ($H.Bar1 -gt 0) { [void]$parts.Add('BAR1 ' + $H.Bar1 + ' MiB') } else { [void]$parts.Add('BAR1 读不到') }
  if ($H.TaskRegistered) { [void]$parts.Add('Gen3 任务 已注册') } else { $ok = $false; [void]$parts.Add('Gen3 任务 未注册') }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') { $ok = $false; [void]$parts.Add('设备状态码 ' + $H.DevCode) }
  if ($H.EspBad.Count -gt 0) { $ok = $false; [void]$parts.Add('ESP EFI 与包内 v3.2.0 不一致') }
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
  if ($H.DiskStyle -eq 'MBR') { [void]$must.Add('系统盘是 MBR' + $H.DiskLabel + ' → 先用根目录 MBR转GPT.cmd 转 GPT（先备份/暂停 BitLocker；转换后重启进 BIOS 关闭 CSM/改 UEFI；否则可能无法启动）') }
  elseif ($H.DiskStyle -ne 'GPT') { [void]$nice.Add('读不到系统盘分区样式 → 请自行确认是 GPT；MBR 必须先转 GPT') }
  if (-not $H.GpuDetected) { [void]$must.Add('没检测到 CMP 40HX → 插紧/换槽；NVIDIA 驱动没装也要先装') }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    if ($H.DevCode -eq '28') { [void]$must.Add('设备状态码 = 28（没有匹配驱动）' + $(if ($H.IsSwapped) { ' → 用 DDU 卸载旧 NVIDIA/魔改驱动，再安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）；装好后运行 官方驱动收尾.cmd（Gen3 + 显示输出（会关闭 GSP））' } else { ' → 装回 1F0B 魔改驱动' })) }
    else { [void]$must.Add('设备状态码 = ' + $H.DevCode + '（43 = 驱动没起来）→ 设备管理器里「禁用设备→启用设备」，再【完全关机】再开机') }
  }
  if ($H.DriverMissing) { [void]$must.Add('nvidia-smi 看不到显卡（NVIDIA 驱动没起来）→ 先修驱动：DDU 后只装一种与当前设备 ID 匹配的驱动（原生 1F0B 用 1F0B 驱动；官方驱动走 2/5 的 DEVID 流程）；驱动没起来时 unlocked=false/PCIe 读不到不能当 EFI 没跑的证据') }
  if ($H.EspBad.Count -gt 0) { [void]$must.Add('ESP 上的解锁 EFI 与包内 v3.2.0 不一致（' + ($H.EspBad -join '，') + '）→ 按当前模式重新安装本包（原生 1/4，官方 2/5）覆盖两条路径；只跑「一键修复Gen3」会因 EFI 校验不一致而失败；混用过旧包/第三方解锁工具的先停用并清理') }
  if ($H.IsSwapped) { [void]$nice.Add('当前是官方驱动 + DEVID 模式（' + $H.DevId + '）；需要解锁 DP、DVI 输出口的，运行 官方驱动收尾.cmd（生成 V19 并调用上游 -display-enable-swap；会关闭 GSP）') }
  elseif ($H.GpuDetected) { [void]$nice.Add('想改用官方驱动（不再用魔改驱动）：重跑本入口选 2（带 ReBAR）或 5（不带 ReBAR）开始 DEVID 流程；先把显示器接核显/备用输出，换 ID 后准备 DDU 和官方驱动') }
  if ($H.GpuDetected) { [void]$nice.Add('需要 DP、DVI 显示输出：装好当前模式对应驱动后，运行 官方驱动收尾.cmd（生成 V19 + 上游 -display-enable/-display-enable-swap；会关闭 GSP）') }
  if ($H.Above4G.State -eq 'no') { [void]$nice.Add('Above 4G Decoding 无证据 → 想开 ReBAR 就先在 BIOS 打开 Above 4G memory/Crypto Currency mining（必要时关 CSM）') }
  if ($H.Above4G.State -eq 'unknown') { [void]$nice.Add('Above 4G Decoding 读不到 → 不确定时先别选 ReBAR；选 4 更稳，想试就选 1（DEVID 模式则选 2）') }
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
  if ($H.DiskStyle -eq 'MBR') { return @{ Recommended = 'r'; Why = '系统盘是 MBR' + $H.DiskLabel + ' → 先用根目录 MBR转GPT.cmd 转 GPT（先备份/暂停 BitLocker；转换后重启进 BIOS 关闭 CSM/改 UEFI），再回来重跑本入口。' } }
  if ($H.DiskStyle -ne 'GPT') { return @{ Recommended = 'r'; Why = '读不到系统盘分区样式 → 请先确认是 GPT；如果是 MBR，先跑 MBR转GPT.cmd（见 README/排查指引）。' } }
  if ($H.IsSwapped -and $H.DevOk -and $H.DevCode -eq '28') {
    return @{ Recommended = 'r'; Why = 'DEVID 已换 ID（' + $H.DevId + '）但还没有匹配驱动 → 用 DDU 卸载旧 NVIDIA/魔改驱动，再安装官方 NVIDIA 驱动（RTX 2070 / RTX 2060 SUPER）；装好后运行 官方驱动收尾.cmd（Gen3 + 显示输出（会关闭 GSP））。' }
  }
  if ($H.IsSwapped -and $H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    return @{ Recommended = 'r'; Why = '设备状态码 = ' + $H.DevCode + ' → 先修设备/驱动；装好官方驱动后运行 官方驱动收尾.cmd（Gen3 + 显示输出（会关闭 GSP））。' }
  }
  if ($H.IsSwapped -and -not $H.DriverMissing -and $H.EspBad.Count -eq 0) {
    return @{ Recommended = '3'; Why = 'DEVID 已换 ID（' + $H.DevId + '，官方驱动）：选 3 只刷新 Gen3 注册表/任务并请求链路；不重装 EFI/驱动。' }
  }
  if ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0') {
    return @{ Recommended = 'r'; Why = '设备管理器状态码 = ' + $H.DevCode + '（43 = 驱动没起来）→ 先按上面提示修好（设备管理器禁用→启用设备 / 完全关机再开机）再装。' }
  }
  if ($H.DriverMissing) {
    return @{ Recommended = 'r'; Why = 'nvidia-smi 看不到显卡（NVIDIA 驱动没起来）→ 先修驱动（DDU 后只装一种与当前设备 ID 匹配的驱动）；驱动没起来时 unlocked=false/PCIe 读不到不能当 EFI 没跑的证据。' }
  }
  if ($H.Blockers.Count -gt 0) {
    return @{ Recommended = 'r'; Why = '体检有阻塞项（见上面红字）→ 先处理干净再装；最常见是 Secure Boot 没关。' }
  }
  if ($H.EspBad.Count -gt 0) {
    $m = if ($H.IsSwapped) { if ($H.Bar1 -eq 8192) { '2' } else { '5' } } else { if ($H.Bar1 -eq 8192) { '1' } else { '4' } }
    return @{ Recommended = $m; Why = 'ESP 上的解锁 EFI 与包内 v3.2.0 不一致（' + ($H.EspBad -join '，') + '）→ 用本包选项 ' + $m + ' 重装覆盖两条 EFI 路径；只跑 一键修复Gen3 会因 EFI 校验不一致而失败。' }
  }
  if ($H.Bar1 -eq 8192) {
    return @{ Recommended = '1'; Why = '本机 ReBAR 现在就开着（BAR1=8192 MiB）→ 原生模式选 1 保持现状；选 4 会关掉 ReBAR。' }
  }
  if ($H.Above4G.State -eq 'yes') {
    return @{ Recommended = '1'; Why = '有 Above 4G 证据（4G 以上有 MMIO 窗口）→ 原生模式推荐选项 1：算力 + Gen3 + ReBAR 8 GiB。' }
  }
  if ($H.Above4G.State -eq 'no') {
    return @{ Recommended = '4'; Why = '没看到 4G 以上窗口（Above 4G Decoding 很可能没开）→ 原生模式先选 4（算力+Gen3）；要 ReBAR 先去 BIOS 打开 4G 以上解码再选 1。' }
  }
  return @{ Recommended = '4'; Why = 'Above 4G 读不到（未知）+ 没发现阻塞项 → 原生模式保守推荐 4（算力+Gen3）；想试 ReBAR 选 1。' }
}
# ---------------------------------------------------------------------------
# 安装 / 修复 / 撤销 / 卸载
# ---------------------------------------------------------------------------
function Invoke-Install {
  param($H, [string]$Pick)
  if ($H.DiskStyle -eq 'MBR') {
    Bad ('系统盘是 MBR' + $H.DiskLabel + '：本方案要求 GPT + UEFI，不能直接安装（-Force 也不会绕过）→ 先用根目录 MBR转GPT.cmd 转 GPT')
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
    Info ('[DryRun] 将执行 40HXInstaller.exe -y -lang zh -efi '+ $script:EfiArg + $(if (Test-RebarOption $Pick) { '，然后 -rebar -lang zh -efi ' + $script:EfiArg } else { '，然后 -norebar -lang zh -efi ' + $script:EfiArg }) + $(if (Test-DevidOption $Pick) { '，然后 -devid-swap -lang zh -efi ' + $script:EfiArg } else { '，然后 -nodevid-swap -lang zh -efi ' + $script:EfiArg }))
    if ($H.DisplayOn -or $H.DisplayManaged) { Info '[DryRun] 显示输出已启用或检测到上游显示备份：实际执行时会先调用 -display-disable，再写入 DEVID 策略' }
    Info ('[DryRun] 将把工具复制到 ' + $script:StableDir + '，并清理旧 Gen2 ReBAR 启动项/任务')
    return $true
  }
  if (-not (Install-StableTools)) { return $false }
  Info '安装不检查/不改 GSP；需要显示输出时由 官方驱动收尾.cmd 按上游要求关闭 GSP'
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
  Ok 'v3.2.0 安装器已完成 EFI + Gen3 策略 + 登录任务'
  if (Test-RebarOption $Pick) {
    $rr = Invoke-Vendor -Exe $inst -Arguments @('-rebar', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag 'ReBAR'
    if ($rr.Code -ne 0) { Bad ('启用 ReBAR 失败（exit=' + $rr.Code + '）'); return $false }
    Ok '已启用 v3 ReBAR（REBAR.CFG 策略）'
  } else {
    $rr = Invoke-Vendor -Exe $inst -Arguments @('-norebar', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 600 -Tag '关闭ReBAR'
    if ($rr.Code -ne 0) { Bad ('关闭 ReBAR 失败（exit=' + $rr.Code + '）；无法确认 ReBAR 已关，未完成'); return $false }
    Ok '已关闭 ReBAR（BAR1 保持原生 64 MiB）'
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
  if ($H.DisplayOn -or $H.DisplayManaged) {
    Info '检测到显示输出已启用或上游显示备份；v3.2.0 写入 DEVID 策略前必须先还原显示设置（-display-disable）'
    $dd = Invoke-Vendor -Exe $inst -Arguments @('-display-disable', '-lang', 'zh', '-silent') -TimeoutSec 300 -Tag '还原显示设置'
    if ($dd.Code -ne 0) { Bad ('还原显示设置失败（exit=' + $dd.Code + '）；请先在 显示补丁迁移 / 官方驱动收尾 中处理显示设置，再切换 ID'); return $false }
    Ok '显示设置已还原（-display-disable 已完成）；装好新 ID 驱动后如需显示请重跑 官方驱动收尾.cmd'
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
  $modeLabel = if (Test-DevidOption $Pick) { '官方驱动 DEVID 换 ID' } else { '原生 1F0B' }
  Add-Ran ('算力 + PCIe Gen3' + $(if (Test-RebarOption $Pick) { ' + ReBAR 8 GiB' } else { '（不启用 ReBAR）' }) + ' + ' + $modeLabel)
  return $true
}

function Invoke-RepairGen3 {
  param($H)
  if ($H.DiskStyle -eq 'MBR') {
    Bad ('系统盘是 MBR' + $H.DiskLabel + '：本方案要求 GPT + UEFI，不能只修 Windows 侧 Gen3（-Force 也不会绕过）→ 先用根目录 MBR转GPT.cmd 转 GPT')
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
  if (-not $H.Fw.Available) { Bad ('无法读取固件启动项，不能只修 Gen3: ' + $H.Fw.Error); return $false }
  if (-not $H.Fw.Main) {
    Bad '没有 40HX Unlock 启动项：Gen3 必须先由 v3 EFI 解锁，请先按当前模式重装 v3.2.0（原生选 1/4，官方驱动选 2/5）'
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
  Ok 'RMPcieLinkSpeed=0x5 + Gen3 登录任务已就绪'
  $r2 = Invoke-Vendor -Exe $inst -Arguments @('-gen3', '-silent', '-lang', 'zh', '-efi', $script:EfiArg) -TimeoutSec 300 -Tag '立即Gen3'
  if ($r2.Code -eq 0) { Ok '本次开机已请求切换到 Gen3' }
  else { Wr ('本次开机暂时没切到 Gen3（exit=' + $r2.Code + '）；下次冷启动/登录后任务会重试') }
  Add-Ran '只修复 PCIe Gen3 的 Windows 侧设置'
  return $true
}

function Invoke-ChainRollbackIfApplied {
  $chainScript = Join-Path $script:ScriptDir '启用旧ReBAR-Gen3.ps1'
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
  if ($DryRun) { Info '[DryRun] 将调用 40HXInstaller.exe -uninstall -y -lang zh 并清理旧 Gen2 任务'; return $true }
  if (-not (Invoke-ChainRollbackIfApplied)) { return $false }
  $legacyOk = Remove-LegacyReBarEntries
  $unOk = $true
  $u = Get-BestInstaller
  if ($u) {
    $r = Invoke-Vendor -Exe $u -Arguments @('-uninstall', '-y', '-lang', 'zh') -TimeoutSec 1200 -Tag '卸载'
    if ($r.Code -ne 0) { Wr ('v3 安装器内置卸载返回 ' + $r.Code + '；下面继续清理已知遗留'); $unOk = $false } else { Ok 'v3 安装器内置卸载已完成' }
  } else { Wr '找不到有效的 40HXInstaller.exe，无法执行内置卸载'; $unOk = $false }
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
    Wr ('卸载后仍存在 40HX Unlock 固件启动项 ' + $fwAfter.Main.Name + ' —— 建议再跑一次一键卸载，或进 BIOS 手动删除')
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

# ---------------------------------------------------------------------------
# 菜单与下一步
# ---------------------------------------------------------------------------
function Get-DevidFlowLines {
  return @(
    '准备：显示器先接主板核显/备用输出；准备 DDU、官方 NVIDIA 驱动（621.01+；上游验证 621.01，本机迁移前 621.14、v3.2.0 复验 621.47）；需要解锁 DP、DVI 输出口的，先准备自己的原版 40HX VBIOS（327KB 镜像或 1MB 整颗备份；本包会自动生成 V19，不内置成品 ROM）。',
    '1) 双击 一键解锁40HX.bat，选 2（带 ReBAR）或 5（不带 ReBAR）；按提示输入 DEVID 确认。脚本写 v3.2.0 EFI、Gen3 策略和 DEVID.CFG=1（选 2 还写 REBAR.CFG=1）。',
    '2) 【完全关机】再开机（不是“重启”）；EFI 把 PCI ID 换成 1F07（36 SM）或 1F06（34 SM）。进 Windows 后 40HX 会变成“3D 视频控制器”/设备状态码 28，这是正常现象。',
    '3) 用 DDU 完全卸载旧 NVIDIA/魔改驱动（按 DDU 提示操作；必要时重启）。不要直接覆盖安装。',
    '4) 安装官方 NVIDIA 驱动；设备名应为 NVIDIA GeForce RTX 2070 / RTX 2060 SUPER，设备状态码 0。不要再用 1F0B 魔改驱动。',
    '5) 运行 官方驱动收尾.cmd：自动给新的 1F07/1F06 类键修复 Gen3，并生成 V19、调用上游 -display-enable-swap 启用显示输出（会关闭 GSP；需要你的原版 VBIOS；包根已有 显示覆盖-V19.rom 时直接使用）。不接显示器的，只运行 一键修复Gen3.cmd。',
    '6) 再【完全关机】再开机；登录后等约 15 秒，双击 解锁状态检查.bat。选 2 时确认 BAR1 = 8192 MiB；选 5 不启用 ReBAR。J1 DP 出图/热插拔与 J5 DVI 输出已在 v3.2.0 验证正常。',
    'DVI 口注意：J5 DVI 口解锁后实际输出的是 HDMI 2.0 信号；接 HDMI 显示器需要 DVI→HDMI 转接头才能正常使用（J1 是 DP 输出）。'
  )
}

function Show-NextSteps {
  param([string]$Pick, $H)
  Ln ''
  Ln '==== 下一步 ====' 'Cyan'
  if (Test-DevidOption $Pick) {
    foreach ($line in Get-DevidFlowLines) { Ln ('  ' + $line) }
    Ln '  ★ 若本次体检已显示“DEVID 已换 ID 且官方驱动状态码 0”：可跳过第 3-4 步，直接运行 官方驱动收尾.cmd（第 5 步）。但若此前用旧版启用过显示输出（类键含 vbios），不能跳过：v3.2.0 不能覆盖旧显示键，需先 DDU 重装当前驱动。'
    Ln '  ★ 同一台机器若还有真正的 RTX 2070/2060 SUPER：不要用 DEVID 模式（设备 ID 相同会误匹配）。'
  } elseif (Test-NativeOption $Pick) {
    if ($H -and $H.IsSwapped) {
      Ln '1. 本次从 DEVID/官方驱动切回原生：先把显示器接到核显/备用输出，并准备 1F0B 魔改驱动'
      Ln '2. 【完全关机】再开机；EFI 关闭 DEVID 后设备回到 1F0B。旧官方驱动不再绑定，装回魔改驱动前 40HX 会变状态码 28'
      Ln '3. 在 Windows 安装/确认 1F0B 魔改驱动；若驱动安装异常，可先用 DDU 清理旧 NVIDIA 驱动'
      Ln '4. 显示输出需重新启用：装好 1F0B 驱动后运行 官方驱动收尾.cmd（生成 V19 + -display-enable；会关闭 GSP）'
      if ($Pick -eq '1') { Ln '5. 本次含 ReBAR：冷启动后看 BAR1 是否变为 8192 MiB；失败会自动回滚' }
    } else {
      Ln '1. 确认 1F0B 魔改驱动已安装（本入口不安装驱动）'
      Ln '2. 必须【完全关机】再开机（不是重启）；最好拔电 10 秒再开'
      Ln '3. 开机时若看到 40HX Unlock 跑码界面，属正常现象'
      Ln '4. 进入 Windows 后等待约 15 秒，再双击 解锁状态检查.bat'
      if ($Pick -eq '1') { Ln '5. 本次含 ReBAR：冷启动后看 BAR1 是否变为 8192 MiB；失败会自动回滚' }
    }
    Ln '  ★ 需要 DP/DVI 显示：装好驱动后运行 官方驱动收尾.cmd（生成 V19 + 上游 -display-enable；会关闭 GSP）'
  } elseif ($Pick -eq '3') {
    Ln '1. 若刚才没有立即切到 Gen3，完全关机再开机一次'
    Ln '2. 登录后等待约 15 秒，再双击 解锁状态检查.bat'
  } else {
    Ln '1. 登录后等待约 15 秒，再双击 解锁状态检查.bat'
  }
}
function Write-NextStepsFile {
  param([string]$Pick, [string]$Text, $H)
  try {
    $p = Join-Path $script:Here '下一步-重启后看这里.txt'
    $check = 'powershell -NoProfile -ExecutionPolicy Bypass -File "' + $script:ScriptDir + '\一键解锁40HX.ps1" -Choice check'
    if (Test-DevidOption $Pick) {
      $flowLines = @()
      foreach ($line in Get-DevidFlowLines) { $flowLines += ('  ' + $line) }
      $linesDev = @(
        ('CMP 40HX 官方驱动 + DEVID 换 ID 已部署 —— 下一步（模式 ' + $Pick + '，' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '）'),
        '',
        '★ 换 ID 后旧 1F0B/魔改驱动不再绑定，40HX 会变成“3D 视频控制器”（状态码 28）；装官方驱动前不能出图/跑算力。',
        '',
        '完整流程：'
      ) + $flowLines + @(
        '  ★ 若本次体检已显示“DEVID 已换 ID 且官方驱动状态码 0”：可跳过第 3-4 步，直接运行 官方驱动收尾.cmd（第 5 步）。但若此前用旧版启用过显示输出（类键含 vbios），不能跳过：v3.2.0 不能覆盖旧显示键，需先 DDU 重装当前驱动。',
        '  ★ 同一台机器若还有真正的 RTX 2070/2060 SUPER：不要用 DEVID 模式（设备 ID 相同会误匹配）。',
        '',
        ('本次结果：' + $Text),
        ('本次日志：' + $script:LogPath),
        '★ 若设备状态码 = 28：表示官方驱动还没装好，不是 EFI 失败。',
        '回滚：在包目录以管理员打开终端，运行 payload\gen3\40HXInstaller.exe -nodevid-swap -lang zh -efi payload\gen3\files\40HXUNLK.EFI，再完全关机，重装回 1F0B 驱动；彻底卸载：一键卸载.cmd',
        ''
      )
      [IO.File]::WriteAllLines($p, $linesDev, (New-Object System.Text.UTF8Encoding($true)))
      return
    }
    $headline = if ($Pick -eq '1') { 'CMP 40HX 原生 1F0B + ReBAR 8 GiB 已部署 —— 下一步' }
                elseif ($Pick -eq '4') { 'CMP 40HX 原生 1F0B（不启用 ReBAR）已部署 —— 下一步' }
                elseif ($Pick -eq '3') { 'CMP 40HX Gen3 修复完成 —— 下一步' }
                else { 'CMP 40HX 安装完成 —— 下一步' }
    $notes = @()
    if (Test-NativeOption $Pick) {
      if ($H -and $H.IsSwapped) {
        $notes += '★ 本次从官方 DEVID 模式切回原生 1F0B：完全关机再开机后设备回到 1F0B；旧官方驱动不再绑定，请安装/确认 1F0B 魔改驱动。'
        $notes += '  显示输出需重新启用：装好 1F0B 驱动后运行 官方驱动收尾.cmd（生成 V19 + -display-enable；会关闭 GSP）。如装魔改驱动异常，可先用 DDU 清理旧 NVIDIA 驱动。'
      } else {
        $notes += '★ 确认 1F0B 魔改驱动已安装（本入口不安装驱动）。'
      }
    } elseif ($Pick -eq '3') {
      $notes += '★ 选项 3 只修复 Windows 侧 Gen3，不改 EFI/ID/ReBAR。'
    }
    if ($H -and $H.GpuDetected) { $notes += '★ 需要 DP/DVI 显示输出：装好驱动后运行 官方驱动收尾.cmd（生成 V19 + 上游 -display-enable/-display-enable-swap；会关闭 GSP）；之后完全关机再开机。' }
    $rollback = if (Test-NativeOption $Pick) { '回滚：双击本目录 一键卸载.cmd；要改回官方驱动模式，重跑本入口选 2/5（需要 DDU 和官方驱动）。' } else { '回滚：双击本目录 一键卸载.cmd。' }
    $lines = @(
      ($headline + '（模式 ' + $Pick + '，' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '）'),
      '',
      '★ 必须【完全关机】再开机（不是“重启”）：算力解锁和 Gen3 熔丝影子清除都在开机 EFI 阶段完成。',
      '  做法：开始菜单→关机，最好拔电 10 秒再开机。',
      ''
    )
    $lines += $notes
    $lines += @(
      '',
      '开机后确认：',
      '  a) 双击本目录 解锁状态检查.bat',
      ('  b) ' + $check),
      '  c) 登录后等待约 15 秒，让计划任务 40HX PCIe Gen3 Bring-up 切换链路',
      ''
    )
    if (Test-RebarOption $Pick) { $lines += '★ 本次含 ReBAR：冷启动后看 BAR1 是否变为 8192 MiB；失败会自动回滚。' }
    $lines += @(
      ('本次结果：' + $Text),
      ('本次日志：' + $script:LogPath),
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
Info ('本包目录: ' + $script:Here)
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

if ($Choice -eq 'menu') {
  $selNow = ''
  if ($Yes) { $selNow = [string]$adv.Recommended }
  else {
    Ln ''
    Ln '---- 安装/修复（直接回车 = 上面那个推荐项）----' 'Cyan'
    Ln '  1  原生 1F0B + ReBAR 8GiB（需已装 1F0B 魔改驱动）'
    Ln '  2  DEVID 换 ID（官方驱动）+ ReBAR 8GiB'
    Ln '  3  只修复 Gen3（Windows 侧；不改 EFI/ID/ReBAR）'
    Ln '  4  原生 1F0B，不启用 ReBAR（需已装 1F0B 魔改驱动）'
    Ln '  5  DEVID 换 ID（官方驱动），不启用 ReBAR'
    Ln '     1/2/4/5 共同：算力 + Gen3 + RT/光追（DX12 Feature Level 12_2）+ +2 SM（仅非缺陷）'
    Ln '     显示输出可选：装好驱动后运行 官方驱动收尾.cmd（V19 + -display-enable/-swap；会关闭 GSP）；2/5 换 ID 后先用 DDU 卸载旧驱动，再装官方驱动'
    Ln '     2/5 是官方驱动路线，步骤较多：选择后本入口会打印完整流程，README 顶部也有摘要'
    Ln ''
    Ln '---- 其它 ----' 'Cyan'
    Ln '  r  只体检（什么都不改）'
    Ln '  u  撤销 ReBAR（算力/Gen3 保留）'
    Ln '  x  先去 BIOS 改设置（现在什么都不改）'
    Ln '  旧 ReBAR 链已退役；历史链可用 恢复Gen3原引导.cmd 回滚'
    for ($try = 1; $try -le 3; $try++) {
      $ans = Read-Host ('  输入 1 / 2 / 3 / 4 / 5 / r / u / x 后回车（回车 = ' + [string]$adv.Recommended + '）')
      if ([string]::IsNullOrWhiteSpace($ans)) { $selNow = [string]$adv.Recommended; break }
      $a = $ans.Trim().ToLowerInvariant()
      if ($a -in @('1','2','3','4','5','r','check','u','undo','x')) { $selNow = $a; break }
      Wr ('输入 "' + $ans + '" 不认识（只认 1 / 2 / 3 / 4 / 5 / r / u / x）')
    }
    if (-not $selNow) { Bad '连续 3 次输入都不认识 → 什么都没改'; Set-Rc 2 'bad-menu-choice'; exit 2 }
  }
  if ($selNow -eq 'x') { Ln ''; Ln '好 —— 去 BIOS 改设置，改完回来重跑本入口（本次什么都没改）。' 'Green'; Set-Rc 0 'user-go-bios'; exit 0 }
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

if (Test-RebarOption $Choice) {
  Ln ''
  Ln '---- 选项 1/2（ReBAR 8 GiB）必须知情的事 ----' 'Yellow'
  Ln '  1) ReBAR 只能在开机 EFI 阶段配置；v3 的 ReBAR 仍是实验性功能。'
  Ln '  2) 需要 BIOS 打开 Above 4G Decoding；不满足时 EFI 会整体回滚，系统照常启动。'
  Ln '  3) 首次冷启动后看 BAR1 是否从 64 MiB 变成 8192 MiB。'
  Ln '  4) 随时可退：双击 一键解锁40HX.bat 选 u（不会动算力和 Gen3）。'
  $rebarRisk = ($H.Above4G.State -ne 'yes') -or ($H.DevOk -and $H.DevCode -and $H.DevCode -ne '0')
  if ($rebarRisk) {
    if ($Force) { Wr '按 -Force 继续（Above 4G 未知 / 设备状态码异常）' }
    else {
      Wr 'ReBAR 前提没完全满足 —— 现在装选项 1/2 有风险'
      if ($Yes) { Bad '非交互模式且没给 -Force → 不自动放行，退出（要强行装请加 -Force）'; Set-Rc 2 'need-force'; exit 2 }
      $ans = Read-Host '确实要强制装吗？输入 FORCE 回车继续，其它任意键退出'
      if ($ans -ne 'FORCE') { Ln ''; Ln '已停下，什么也没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
      Wr '用户执意继续（FORCE）'
    }
  }
}

if (Test-DevidOption $Choice) {
  Ln ''
  Ln '---- 选项 2/5（DEVID 换 ID + 官方驱动）完整流程 ----' 'Yellow'
  if ($H.IsSwapped) {
    Ln ('  当前已经是 DEVID 换 ID 状态（设备 ' + $H.DevId + '）；选 2/5 会重装 v3.2.0 EFI/Gen3 策略/DEVID 标记，不会更换驱动。')
    Ln '  官方驱动正常（状态码 0）时，只想刷新 Gen3 请选 3；若状态码 28 或驱动异常，准备 DDU 和官方驱动后重新处理。'
  }
  foreach ($line in Get-DevidFlowLines) { Ln ('  ' + $line) }
  Ln '  ★ 若本次体检已显示“DEVID 已换 ID 且官方驱动状态码 0”：可跳过第 3-4 步，直接运行 官方驱动收尾.cmd（第 5 步）。但若此前用旧版启用过显示输出（类键含 vbios），不能跳过：v3.2.0 不能覆盖旧显示键，需先 DDU 重装当前驱动。'
  Ln '  ★ 同一台机器若还有真正的 RTX 2070/2060 SUPER：不要用 DEVID 模式（设备 ID 相同会误匹配）。'
  if (-not $DryRun) {
    if ($Yes) {
      if (-not $Force) { Bad '非交互模式装选项 2/5 必须显式 -Force（先确认显示器/备用输出、DDU 和官方驱动已准备好）'; Set-Rc 2 'need-force'; exit 2 }
      Wr '按 -Force 继续（非交互）'
    } else {
      $ansDev = Read-Host '确认已把显示器接到核显/备用输出、并准备好 DDU 和官方驱动？输入 DEVID 回车继续，其它退出'
      if ($ansDev -ne 'DEVID') { Ln ''; Ln '已停下，什么都没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
    }
  }
}

if ((Test-NativeOption $Choice) -and $H.IsSwapped) {
  Ln ''
  Ln '---- 选项 1/4（切回原生 1F0B）必须知情的事 ----' 'Yellow'
  Ln ('  当前已经是 DEVID 官方驱动模式（' + $H.DevId + '）；切换到 1F0B 通常没有正向收益，反而要重装魔改驱动并重新启用显示输出。')
  Ln '  仅在你有明确理由（例如特意要回到 1F0B 魔改驱动）时才继续。'
  Ln '  1) 希望确认切回时，选 1/4 会关闭 DEVID（-nodevid-swap）；下次完全关机再开机后设备回到原生 1F0B。'
  Ln '  2) 旧官方驱动不再绑定，装回 1F0B 魔改驱动前 40HX 会变状态码 28，不能出图/跑算力。'
  Ln '  3) 先把显示器接到核显或备用显示输出，并准备 1F0B 魔改驱动。'
  Ln '  4) 显示输出需重新启用：装好 1F0B 驱动后运行 官方驱动收尾.cmd（生成 V19 + -display-enable；会关闭 GSP）。'
  if (-not $DryRun) {
    if ($Yes) {
      if (-not $Force) { Bad '非交互模式从 DEVID 切回原生 1F0B 必须显式 -Force（先确认显示器/备用输出和魔改驱动已准备好）'; Set-Rc 2 'need-force'; exit 2 }
      Wr '按 -Force 继续（非交互）'
    } else {
      $ansNative = Read-Host '确认已把显示器接到核显/备用输出、并准备好 1F0B 魔改驱动？输入 NATIVE 回车继续，其它退出'
      if ($ansNative -ne 'NATIVE') { Ln ''; Ln '已停下，什么都没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
    }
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
  Ln '  · 系统盘 MBR 不因 -Force 放行；请先用根目录 MBR转GPT.cmd 转 GPT。'
}

Ln ''
Ln ('== 开始执行：选项 ' + $Choice + ' ==') 'Cyan'
$fail = $false
if (Test-InstallOption $Choice) {
  if (-not (Invoke-Install $H $Choice)) { $fail = $true }
  elseif (-not $DryRun) {
    $installText = '算力 + PCIe Gen3' + $(if (Test-RebarOption $Choice) { ' + ReBAR 8 GiB' } else { '（不启用 ReBAR）' }) + $(if (Test-DevidOption $Choice) { ' + 官方驱动 DEVID 换 ID（待装官方驱动）' } else { ' + 原生 1F0B' })
    Write-NextStepsFile $Choice $installText $H
  }
} elseif ($Choice -eq '3') {
  if (-not (Invoke-RepairGen3 $H)) { $fail = $true }
  elseif (-not $DryRun) {
    Write-NextStepsFile '3' '只修复 PCIe Gen3 Windows 设置（算力/ReBAR 未改）' $H
  }
}

if ($fail) {
  Ln ''
  Ln '完成但有失败项：请查看上方 [失败] 行和本次日志。' 'Red'
  Set-Rc 1 ('choice=' + $Choice)
  exit 1
}
Ln ''
Ln ('完成。记录：' + (($script:Ran) -join '；')) 'Green'
if (-not $DryRun) { Show-NextSteps $Choice $H }
Ln ''
Ln ('日志: ' + $script:LogPath) 'Cyan'
Set-Rc 0 ('choice=' + $Choice)
exit 0
