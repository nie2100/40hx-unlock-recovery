#Requires -Version 5.1
# =============================================================================
# NVAPI-PCIe训练.ps1 —— 用 NVAPI 先把 GPU 限制到 P8，再逐级请求 Gen2/Gen3 链路速率
#
# 只作为 40HXInstaller.exe -gen3 / -gen2-only 失败后的兜底：不改 RMPcieLinkSpeed、
# 不改计划任务、不改 EFI/DEVID/ReBAR/显示。请求前写与安装器相同格式的暂停标记
# （HKLM\SOFTWARE\CMP40HX\PCIePaused\<bdf>，UTC RFC3339 + 原因；空值在安装器里
# 也算暂停）。回读成功才清除；已发出请求后失败保留标记，未发请求的前置失败不写。
# NVAPI 接口 ID/结构按 40HX Control Panel PcieTrain：GetPCIEInfo=0x000200A4，
# 当前速率在 4+16、宽度在 4+16+8，SetPstateClientLimits 的 limit 8→0 为 P8→恢复 P0。
# 退出码：0=本次实际训练成功；5=已是目标（未训练）；6=DryRun 只读完成；
#         1=训练失败；2=环境/前置失败（含 Gen2-only 当前高于 Gen2）；3=已暂停；4=已有训练在运行
# 用法（仅内部/排查）：powershell -File NVAPI-PCIe训练.ps1 -Mode gen3 [-DryRun]
# =============================================================================
param(
  [ValidateSet('gen2','gen3')][string]$Mode = 'gen3',
  [switch]$DryRun
)
$ErrorActionPreference = 'Continue'

$script:PausedPath = 'SOFTWARE\CMP40HX\PCIePaused'
$script:BdfPattern = '^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[01][0-9a-fA-F]\.0$'
$script:Smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'

function Say { param([string]$T = '', [string]$Color = 'Gray') Write-Host $T -ForegroundColor $Color }
function Ok { param([string]$T) Say ('[OK] ' + $T) 'Green' }
function Warn { param([string]$T) Say ('[注意] ' + $T) 'Yellow' }
function Fail { param([string]$T) Say ('[失败] ' + $T) 'Red' }

function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Get-PauseState {
  $r = @{ Ok = $true; Error = ''; Reasons = @() }
  try {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($script:PausedPath, $false)
    if ($null -ne $key) {
      try {
        # 与安装器 PCIePauses 一致：合法 BDF 值名存在即视为暂停，空值/读取失败也不能放行。
        foreach ($n in $key.GetValueNames()) {
          if ($n -notmatch $script:BdfPattern) { continue }
          $v = ''
          try {
            $raw = $key.GetValue($n, $null)
            if ($null -ne $raw) { $v = [string]$raw }
          } catch { $v = '读取失败' }
          if ([string]::IsNullOrEmpty($v)) { $v = '空暂停记录（empty PCIe pause record）' }
          $r.Reasons += ($n + ' ' + $v)
        }
      } finally { $key.Close() }
    }
  } catch { $r.Ok = $false; $r.Error = $_.Exception.Message }
  return $r
}

function Set-PauseMarker {
  param([string]$Bdf, [string]$Reason)
  try {
    $key = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($script:PausedPath)
    if ($null -eq $key) { return '无法打开 PCIe 暂停键' }
    try {
      $key.SetValue($Bdf, ([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture) + ' ' + $Reason), [Microsoft.Win32.RegistryValueKind]::String)
      try { $key.Flush() } catch { }
    } finally { $key.Close() }
    return ''
  } catch { return $_.Exception.Message }
}

function Clear-PauseMarker {
  param([string]$Bdf)
  try {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($script:PausedPath, $true)
    if ($null -eq $key) { return '' }
    try {
      if ($null -ne $key.GetValue($Bdf, $null)) {
        $key.DeleteValue($Bdf, $false)
        try { $key.Flush() } catch { }
      }
    } finally { $key.Close() }
    return ''
  } catch { return $_.Exception.Message }
}

function Get-SmiFirst {
  param([string]$Query, [string]$Format = 'csv,noheader')
  try {
    $lines = @(& $script:Smi ('--query-gpu=' + $Query) ('--format=' + $Format) 2>$null)
    foreach ($l in $lines) {
      if (-not [string]::IsNullOrWhiteSpace([string]$l)) { return ([string]$l).Trim() }
    }
    return ''
  } catch { return '' }
}

function Get-SmiNameCount {
  try {
    $lines = @(& $script:Smi '--query-gpu=name' '--format=csv,noheader' 2>$null)
    $n = 0
    foreach ($l in $lines) { if (-not [string]::IsNullOrWhiteSpace([string]$l)) { $n++ } }
    return $n
  } catch { return -1 }
}

function Get-Bdf {
  $raw = Get-SmiFirst 'pci.bus_id'
  if ($raw -match '^([0-9A-Fa-f]{8}):([0-9A-Fa-f]{2}):([0-9A-Fa-f]{2})\.0$') {
    $b = ($Matches[1].Substring(4) + ':' + $Matches[2] + ':' + $Matches[3] + '.0').ToLowerInvariant()
    if ($b -match $script:BdfPattern) { return $b }
  }
  return ''
}

function Enter-PcieMutexes {
  $r = @{ Ok = $false; Error = ''; Held = @() }
  foreach ($n in @('Global\40HXPcieTrain', 'Global\40HXGen3SingleInstance')) {
    $m = $null
    try {
      $m = New-Object System.Threading.Mutex($false, $n)
      $got = $false
      try { $got = $m.WaitOne(0) }
      catch [System.Threading.AbandonedMutexException] { $got = $true }
      if (-not $got) {
        try { $m.Dispose() } catch { }
        $r.Error = '另一个 PCIe 训练/操作正在运行（' + $n + '）'
        foreach ($h in $r.Held) { try { $h.ReleaseMutex() } catch { }; try { $h.Dispose() } catch { } }
        return $r
      }
      $r.Held += $m
    } catch {
      if ($null -ne $m) { try { $m.Dispose() } catch { } }
      $r.Error = '无法创建 PCIe 互斥锁 ' + $n + '：' + $_.Exception.Message
      foreach ($h in $r.Held) { try { $h.ReleaseMutex() } catch { }; try { $h.Dispose() } catch { } }
      return $r
    }
  }
  $r.Ok = $true
  return $r
}

function Exit-PcieMutexes {
  param($Held)
  foreach ($h in @($Held)) { try { $h.ReleaseMutex() } catch { }; try { $h.Dispose() } catch { } }
}

$cs = @'
using System;
using System.Runtime.InteropServices;

public static class NvPcieTrain
{
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)]
    static extern IntPtr LoadLibrary(string fileName);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)]
    static extern IntPtr GetProcAddress(IntPtr module, string procName);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate IntPtr QueryInterfaceFn(uint id);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate int NvInitFn();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate int NvEnumPhysicalGpusFn(IntPtr gpuHandles, out uint count);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate int NvGetPcieInfoFn(IntPtr gpu, IntPtr data);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate int NvSetPcieSpeedFn(IntPtr gpu, uint speed);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate int NvSetPstateClientLimitsFn(IntPtr gpu, uint client, uint limit);

    static NvInitFn init;
    static NvEnumPhysicalGpusFn enumPhysical;
    static NvGetPcieInfoFn getPcieInfo;
    static NvSetPcieSpeedFn setPcieSpeed;
    static NvSetPstateClientLimitsFn setPstateClientLimits;
    static bool loaded;
    static string loadError = "";

    static Delegate Resolve(QueryInterfaceFn qi, uint id, Type type)
    {
        IntPtr ptr = qi(id);
        if (ptr == IntPtr.Zero) return null;
        return Marshal.GetDelegateForFunctionPointer(ptr, type);
    }

    public static bool EnsureApi(out string error)
    {
        if (loaded) { error = ""; return true; }
        string dll = IntPtr.Size == 8 ? "nvapi64.dll" : "nvapi.dll";
        IntPtr module = LoadLibrary(dll);
        if (module == IntPtr.Zero) { loadError = "无法加载 " + dll; error = loadError; return false; }
        IntPtr qiPtr = GetProcAddress(module, "nvapi_QueryInterface");
        if (qiPtr == IntPtr.Zero) { loadError = "找不到 nvapi_QueryInterface"; error = loadError; return false; }
        QueryInterfaceFn qi = (QueryInterfaceFn)Marshal.GetDelegateForFunctionPointer(qiPtr, typeof(QueryInterfaceFn));
        init = (NvInitFn)Resolve(qi, 0x0150E828, typeof(NvInitFn));
        enumPhysical = (NvEnumPhysicalGpusFn)Resolve(qi, 0xE5AC921F, typeof(NvEnumPhysicalGpusFn));
        getPcieInfo = (NvGetPcieInfoFn)Resolve(qi, 0xE3795199, typeof(NvGetPcieInfoFn));
        setPcieSpeed = (NvSetPcieSpeedFn)Resolve(qi, 0x3BD32008, typeof(NvSetPcieSpeedFn));
        setPstateClientLimits = (NvSetPstateClientLimitsFn)Resolve(qi, 0xFDFC7D49, typeof(NvSetPstateClientLimitsFn));
        if (init == null || enumPhysical == null || getPcieInfo == null || setPcieSpeed == null || setPstateClientLimits == null)
        {
            loadError = "当前驱动缺少 PCIe 控制接口（需要支持 PCIe 训练的 NVIDIA 驱动）";
            error = loadError;
            return false;
        }
        loaded = true;
        error = "";
        return true;
    }

    public static int Init()
    {
        return init == null ? -1 : init();
    }

    public static IntPtr GetGpu(out string error, out int count)
    {
        error = "";
        count = 0;
        IntPtr arr = Marshal.AllocHGlobal(IntPtr.Size * 64);
        try
        {
            uint c;
            int rc = enumPhysical(arr, out c);
            count = (int)c;
            if (rc != 0 || c == 0) { error = "找不到 NVIDIA 物理显卡（NVAPI " + rc + "）"; return IntPtr.Zero; }
            if (c > 64) { error = "NVIDIA 物理显卡数量异常"; return IntPtr.Zero; }
            return Marshal.ReadIntPtr(arr, 0);
        }
        finally { Marshal.FreeHGlobal(arr); }
    }

    public static bool ReadLink(IntPtr gpu, out int rate, out int lanes, out int gen, out string error)
    {
        rate = 0;
        lanes = 0;
        gen = 0;
        error = "";
        IntPtr buf = Marshal.AllocHGlobal(256);
        try
        {
            for (int i = 0; i < 256; i++) Marshal.WriteByte(buf, i, 0);
            Marshal.WriteInt32(buf, 0, 0x000200A4);
            int rc = getPcieInfo(gpu, buf);
            if (rc != 0) { error = "读取 PCIe 链路失败（NVAPI " + rc + "）"; return false; }
            rate = Marshal.ReadInt32(buf, 4 + 16);
            lanes = Marshal.ReadInt32(buf, 4 + 16 + 8);
            gen = rate >= 8000 ? 3 : rate >= 5000 ? 2 : rate >= 2500 ? 1 : 0;
            return true;
        }
        finally { Marshal.FreeHGlobal(buf); }
    }

    public static int SetPcieSpeed(IntPtr gpu, uint speed)
    {
        return setPcieSpeed == null ? -1 : setPcieSpeed(gpu, speed);
    }

    public static int SetPstateClientLimits(IntPtr gpu, uint client, uint limit)
    {
        return setPstateClientLimits == null ? -1 : setPstateClientLimits(gpu, client, limit);
    }
}
'@

function Invoke-NvapiTraining {
  param([IntPtr]$Gpu, [string]$Bdf, [int]$CurrentGen, [int]$TargetGen)
  $rates = @{ 2 = 5000; 3 = 8000 }
  $p8Touched = $false
  try {
    $p8Touched = $true
    $rc = [NvPcieTrain]::SetPstateClientLimits($Gpu, 1, 8)
    if ($rc -ne 0) { Fail ('限制到 P8 失败（NVAPI ' + $rc + '），未请求速率'); return 2 }
    $ps = ''
    $deadline = (Get-Date).AddSeconds(12)
    while ((Get-Date) -lt $deadline) {
      Start-Sleep -Milliseconds 300
      $ps = Get-SmiFirst 'pstate' 'csv,noheader'
      if ($ps -eq 'P8') { break }
    }
    if ($ps -ne 'P8') {
      Fail ('12 秒内未进入 P8（当前 ' + $(if ($ps) { $ps } else { '读不到' }) + '），未请求速率')
      return 2
    }
    Say '已进入 P8，开始请求链路速率' 'Cyan'
    $gen = $CurrentGen
    while ($gen -lt $TargetGen) {
      $gen++
      $speed = $rates[$gen]
      if ($null -eq $speed) { Fail ('不支持的 PCIe 代数 ' + $gen); return 2 }
      $mk = Set-PauseMarker $Bdf ('SET_PCIE_SPEED(' + $gen + ') interrupted before verified completion')
      if ($mk) { Fail ('无法写 PCIe 暂停标记：' + $mk); return 2 }
      $src = [NvPcieTrain]::SetPcieSpeed($Gpu, [uint32]$speed)
      if ($src -ne 0) {
        $null = Set-PauseMarker $Bdf ('SET_PCIE_SPEED(' + $gen + ') failed (NVAPI ' + $src + ')')
        Fail ('请求 Gen' + $gen + '（' + $speed + ' MT/s）失败：NVAPI ' + $src + '；已保留暂停标记，需彻底断电后恢复')
        return 1
      }
      Start-Sleep -Milliseconds 800
      $r2 = 0; $l2 = 0; $g2 = 0; $le2 = ''
      if (-not [NvPcieTrain]::ReadLink($Gpu, [ref]$r2, [ref]$l2, [ref]$g2, [ref]$le2)) {
        $null = Set-PauseMarker $Bdf ('SET_PCIE_SPEED(' + $gen + ') readback failed after request')
        Fail ('训练后读取链路失败：' + $le2 + '；已保留暂停标记')
        return 1
      }
      Say ('请求 Gen' + $gen + '（' + $speed + ' MT/s）→ 当前 Gen' + $g2 + ' x' + $l2 + '（' + $r2 + ' MT/s）') 'Gray'
      if ($g2 -lt $gen) {
        $null = Set-PauseMarker $Bdf ('SET_PCIE_SPEED(' + $gen + ') did not reach Gen' + $gen + ' (readback Gen' + $g2 + ')')
        Fail ('请求 Gen' + $gen + ' 后链路仍为 Gen' + $g2 + '；已保留暂停标记')
        return 1
      }
      $clr = Clear-PauseMarker $Bdf
      if ($clr) { Fail ('清除 PCIe 暂停标记失败：' + $clr); return 1 }
    }
    $r3 = 0; $l3 = 0; $g3 = 0; $le3 = ''
    if (-not [NvPcieTrain]::ReadLink($Gpu, [ref]$r3, [ref]$l3, [ref]$g3, [ref]$le3)) {
      $null = Set-PauseMarker $Bdf ('PCIe Gen' + $TargetGen + ' readback failed after training')
      Fail ('训练后读取链路失败：' + $le3)
      return 1
    }
    if ($g3 -lt $TargetGen) {
      $null = Set-PauseMarker $Bdf ('PCIe Gen' + $TargetGen + ' readback failed after training (readback Gen' + $g3 + ')')
      Fail ('训练后回读未达到 Gen' + $TargetGen + '（当前 Gen' + $g3 + '）')
      return 1
    }
    Ok ('NVAPI 训练成功：当前链路 Gen' + $g3 + ' x' + $l3 + '（' + $r3 + ' MT/s）')
    return 0
  } finally {
    if ($p8Touched) {
      $p0rc = [NvPcieTrain]::SetPstateClientLimits($Gpu, 1, 0)
      if ($p0rc -eq 0) { Say '恢复 P0：已恢复' 'Gray' }
      else { Warn ('恢复 P0 失败（NVAPI ' + $p0rc + '）；请重启电脑') }
    }
  }
}

function Invoke-LockedTraining {
  param([IntPtr]$Gpu, [int]$TargetGen)
  $p = Get-PauseState
  if (-not $p.Ok) { Fail ('读取 PCIe 暂停标记失败：' + $p.Error); return 2 }
  if (@($p.Reasons).Count -gt 0) {
    foreach ($r in $p.Reasons) { Fail ('PCIe 请求已暂停：' + $r) }
    Say '先彻底断电，再按 排查指引.md 清除暂停记录（-pcie-resume <槽位>）；本次未发出任何速率请求。' 'Yellow'
    return 3
  }
  $rate = 0; $lanes = 0; $curGen = 0; $linkErr = ''
  if (-not [NvPcieTrain]::ReadLink($Gpu, [ref]$rate, [ref]$lanes, [ref]$curGen, [ref]$linkErr)) { Fail $linkErr; return 2 }
  if ($curGen -eq $TargetGen) { Ok ('已是 Gen' + $curGen + ' x' + $lanes + '（目标 Gen' + $TargetGen + '），无需训练'); return 5 }
  if ($curGen -gt $TargetGen) { Fail ('当前链路 Gen' + $curGen + ' 高于目标 Gen' + $TargetGen + '；NVAPI 不降速，未发请求'); return 2 }
  $bdf = Get-Bdf
  if (-not $bdf) { Fail '读不到 40HX 的 PCI 槽位（nvidia-smi pci.bus_id）'; return 2 }
  return (Invoke-NvapiTraining -Gpu $Gpu -Bdf $bdf -CurrentGen $curGen -TargetGen $TargetGen)
}

Say '== NVAPI PCIe 训练（先进入 P8 再请求 Gen2/Gen3）==' 'Cyan'
if ([IntPtr]::Size -ne 8) { Fail '需要 64 位 PowerShell（NVAPI 与 32/64 位注册表视图一致）'; exit 2 }
$pause = Get-PauseState
if (-not $pause.Ok) { Fail ('读取 PCIe 暂停标记失败：' + $pause.Error); exit 2 }
if (@($pause.Reasons).Count -gt 0) {
  foreach ($r in $pause.Reasons) { Fail ('PCIe 请求已暂停：' + $r) }
  Say '先彻底断电，再按 排查指引.md 清除暂停记录（-pcie-resume <槽位>）；本次未发出任何速率请求。' 'Yellow'
  exit 3
}
if (-not $DryRun -and -not (Test-Admin)) { Fail '需要管理员权限'; exit 2 }
if (-not (Test-Path -LiteralPath $script:Smi -PathType Leaf)) { Fail ('找不到 nvidia-smi：' + $script:Smi); exit 2 }
$nameCount = Get-SmiNameCount
if ($nameCount -lt 1) { Fail '未找到 NVIDIA 显卡（或 nvidia-smi 读不到设备），未训练'; exit 2 }
if ($nameCount -gt 1) { Fail ('检测到 ' + $nameCount + ' 块 NVIDIA 显卡，无法确定 40HX，未训练'); exit 2 }

try { Add-Type -TypeDefinition $cs -Language CSharp -ErrorAction Stop }
catch { Fail ('无法加载 NVAPI 训练辅助代码：' + $_.Exception.Message); exit 2 }
$apiErr = ''
if (-not [NvPcieTrain]::EnsureApi([ref]$apiErr)) { Fail $apiErr; exit 2 }
$initRc = [NvPcieTrain]::Init()
if ($initRc -ne 0) { Fail ('NvAPI_Initialize 失败（' + $initRc + '）'); exit 2 }
$gpuErr = ''
$gpuCount = 0
$gpu = [NvPcieTrain]::GetGpu([ref]$gpuErr, [ref]$gpuCount)
if ([IntPtr]::Zero -eq $gpu) { Fail $gpuErr; exit 2 }
if ($gpuCount -ne 1) { Fail ('NVAPI 检测到 ' + $gpuCount + ' 块物理显卡，无法确定 40HX，未训练'); exit 2 }

$target = if ($Mode -eq 'gen2') { 2 } else { 3 }
$maxGen = 0
$maxRaw = Get-SmiFirst 'pcie.link.gen.max' 'csv,noheader,nounits'
if (-not [int]::TryParse($maxRaw, [ref]$maxGen)) { Fail ('读不到本机最高 PCIe 代数（nvidia-smi 返回：' + $maxRaw + '）'); exit 2 }
if ($maxGen -lt $target) { Fail ('本机最高只到 Gen' + $maxGen + '，目标 Gen' + $target + ' 不支持，未发请求'); exit 2 }
$rate = 0; $lanes = 0; $curGen = 0; $linkErr = ''
if (-not [NvPcieTrain]::ReadLink($gpu, [ref]$rate, [ref]$lanes, [ref]$curGen, [ref]$linkErr)) { Fail $linkErr; exit 2 }
if ($curGen -lt 1) { Fail ('链路配置读取异常（' + $rate + ' MT/s），未训练'); exit 2 }
Say ('当前链路 Gen' + $curGen + ' x' + $lanes + '（' + $rate + ' MT/s），本机最高 Gen' + $maxGen + '，目标 Gen' + $target) 'Gray'
if ($curGen -eq $target) { Ok ('已是 Gen' + $curGen + ' x' + $lanes + '，无需训练'); exit 5 }
if ($curGen -gt $target) {
  if ($Mode -eq 'gen2') { Fail ('当前链路 Gen' + $curGen + ' 高于 Gen2-only 目标 Gen2；NVAPI 不降速，未发请求（检查 GEN2.CFG/冷启动）') }
  else { Fail ('当前链路 Gen' + $curGen + ' 高于目标 Gen' + $target + '；NVAPI 不降速，未发请求') }
  exit 2
}
if ($DryRun) { Warn ('需要 NVAPI P8 训练：Gen' + $curGen + ' -> Gen' + $target + '（DryRun 未执行，未改 P-State/链路）'); exit 6 }

$mx = Enter-PcieMutexes
if (-not $mx.Ok) { Fail $mx.Error; exit 4 }
$rc = 1
try { $rc = Invoke-LockedTraining -Gpu $gpu -TargetGen $target }
finally { Exit-PcieMutexes $mx.Held }
exit $rc
