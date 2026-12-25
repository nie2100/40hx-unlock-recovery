#Requires -Version 5.1
# =============================================================================
# 显示补丁迁移.ps1 —— 把 V17/V19 显示覆盖迁移到当前活动的 40HX 显示类键
#   · 用于 DEVID 换 ID（1F0B -> 1F07/1F06）或官方驱动重装后，显示类键被重建的情况
#   · 只接受 40HX 设备（ASUS SUBSYS_88041043，或 HardwareID 含 CC_0302），不会误改真正的 RTX 2070/2060 SUPER
#   · 不内置成品 VBIOS：优先通过 NVIDIA NvAPI 读取当前运行的 VBIOS 映像并自动生成 V19；读取失败时可直接提供自己的原版
#     40HX VBIOS（1MB 整颗备份或 327KB 镜像），已有 V17/V19 也可直接使用
#   · 先 reg export 备份当前类键，再写 vbios + 16 个 RM 键，逐项读回校验
#   · 需要管理员；写完必须完全关机再开机。J1 DP 本机实测支持热插拔。
# 原理与 V17/V19 来源：cat3399/cmp40hx-display-unlock（MIT）
# =============================================================================
param(
  [string]$VbiosPath = '',
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$logDir = Join-Path $script:Here 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
$script:Log = Join-Path $logDir ('显示补丁迁移-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c; Add-Content -LiteralPath $script:Log -Value $m -Encoding UTF8 }
function Fail([string]$m) { Say ('[失败] ' + $m) 'Red'; throw $m }

function Get-Sha256Hex([byte[]]$b) {
  $h = [Security.Cryptography.SHA256]::Create()
  try { return [BitConverter]::ToString($h.ComputeHash($b)).Replace('-', '').ToLowerInvariant() } finally { $h.Dispose() }
}

function Read-CurrentVbiosNvapi {
  try {
    if (-not ('NvApiVbiosReader' -as [type])) {
      Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class NvApiVbiosReader {
  [DllImport("nvapi64.dll", CallingConvention = CallingConvention.Cdecl)]
  private static extern IntPtr nvapi_QueryInterface(uint id);

  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int InitFn();
  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int EnumFn(IntPtr[] handles, out uint count);
  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int PciFn(IntPtr gpu, out uint dev, out uint sub, out uint rev, out uint ext);
  [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int GetVbiosFn(IntPtr gpu, ref NV_GPU_VBIOS_IMAGE image);

  [StructLayout(LayoutKind.Sequential)]
  private struct NV_GPU_VBIOS_IMAGE {
    public uint version;
    public uint size;
    public IntPtr buffer;
  }

  public static byte[] Read() {
    IntPtr initPtr = nvapi_QueryInterface(0x0150E828);
    IntPtr enumPtr = nvapi_QueryInterface(0xE5AC921F);
    IntPtr pciPtr = nvapi_QueryInterface(0x2DDFB66E);
    IntPtr getPtr = nvapi_QueryInterface(0xFC13EE11);
    if (initPtr == IntPtr.Zero || enumPtr == IntPtr.Zero || pciPtr == IntPtr.Zero || getPtr == IntPtr.Zero) return null;

    var init = (InitFn)Marshal.GetDelegateForFunctionPointer(initPtr, typeof(InitFn));
    if (init() != 0) return null;

    var enumerate = (EnumFn)Marshal.GetDelegateForFunctionPointer(enumPtr, typeof(EnumFn));
    var getPci = (PciFn)Marshal.GetDelegateForFunctionPointer(pciPtr, typeof(PciFn));
    var getVbios = (GetVbiosFn)Marshal.GetDelegateForFunctionPointer(getPtr, typeof(GetVbiosFn));
    var handles = new IntPtr[64];
    uint count = 0;
    if (enumerate(handles, out count) != 0) return null;

    for (uint i = 0; i < count; i++) {
      uint dev, sub, rev, ext;
      if (handles[i] == IntPtr.Zero || getPci(handles[i], out dev, out sub, out rev, out ext) != 0) continue;
      uint vendor = dev & 0xFFFFu;
      uint device = (dev >> 16) & 0xFFFFu;
      if (vendor != 0x10DEu || sub != 0x88041043u) continue;
      if (device != 0x1F0Bu && device != 0x1F07u && device != 0x1F06u) continue;

      uint bufferSize = 0xFA000u;
      IntPtr buffer = Marshal.AllocHGlobal((int)bufferSize);
      try {
        var image = new NV_GPU_VBIOS_IMAGE { version = 0x00020010u, size = bufferSize, buffer = buffer };
        if (getVbios(handles[i], ref image) != 0 || image.size == 0 || image.size > bufferSize) continue;
        var bytes = new byte[(int)image.size];
        Marshal.Copy(buffer, bytes, 0, (int)image.size);
        return bytes;
      } finally {
        Marshal.FreeHGlobal(buffer);
      }
    }
    return null;
  }
}
'@
    }
    $bytes = [NvApiVbiosReader]::Read()
    if ($null -eq $bytes -or $bytes.Length -eq 0) { return $null }
    return $bytes
  } catch {
    Say ('[提示] NvAPI 读取当前 VBIOS 失败：' + $_.Exception.Message) 'Yellow'
    return $null
  }
}

try {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $pr = New-Object Security.Principal.WindowsPrincipal($id)
  if (-not $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Say '[失败] 需要管理员权限。请双击 显示补丁迁移.cmd（会弹 UAC）。' 'Red'
    exit 1
  }

  Say '============================================================'
  Say ' 40HX 显示输出解锁（自动生成 V19 + 迁移）'
  Say '============================================================'
  if ($DryRun) { Say '模式：DryRun（只检查，不写注册表/不备份）' 'Yellow' }

  if ([string]::IsNullOrWhiteSpace($VbiosPath) -and -not $DryRun) {
    $nvapiBytes = Read-CurrentVbiosNvapi
    if ($null -ne $nvapiBytes -and $nvapiBytes.Length -gt 0) {
      $autoPath = Join-Path $script:Here ('运行中VBIOS备份-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.rom')
      [IO.File]::WriteAllBytes($autoPath, $nvapiBytes)
      $VbiosPath = $autoPath
      Say ('未提供 VBIOS；已通过 NvAPI 读取当前运行 VBIOS（' + $nvapiBytes.Length + ' 字节）: ' + $autoPath) 'Green'
    }
  }

  if ([string]::IsNullOrWhiteSpace($VbiosPath)) {
    $generated = Join-Path $script:Here '显示覆盖-V19.rom'
    if (Test-Path -LiteralPath $generated -PathType Leaf) {
      $answer = Read-Host ('检测到 ' + $generated + '；直接回车使用，或输入原版 40HX VBIOS / 其他 V17/V19 路径')
      if ([string]::IsNullOrWhiteSpace($answer)) { $VbiosPath = $generated } else { $VbiosPath = $answer }
    } else {
      $VbiosPath = Read-Host 'NvAPI 自动读取未成功；请把原版 40HX VBIOS（1MB 整颗备份或 327KB 镜像）或已有 V17/V19 拖进本窗口后回车'
    }
  }
  $VbiosPath = ([string]$VbiosPath).Trim().Trim('"').Trim("'")
  if ([string]::IsNullOrWhiteSpace($VbiosPath)) { Fail '没有提供 VBIOS 文件路径' }
  if (-not (Test-Path -LiteralPath $VbiosPath -PathType Leaf)) { Fail ('找不到 VBIOS 文件: ' + $VbiosPath) }
  $vbiosFull = (Resolve-Path -LiteralPath $VbiosPath).Path
  $bytes = [IO.File]::ReadAllBytes($vbiosFull)
  $knownPatched = @(
    'b295b4acd7bfca82d3da5f86e55f896d4733e609009b1d0aa371d856c5355aec',
    '268a61824e6c010df3e2b44a669ad86ab2c4a440528f002fbd57c3d8e3efd916',
    'dfe7ed94af32ba160c79ca43cbbfd66d9cb77dbb5741d1772b27299b0f838e84',
    '6cf7c283cc58fcd564076a9f3056d0814d0e6f75c3431ab71ff6cd76ff32643a',
    '15c774977fb433c501ce1b4a8f67ad6fba7c8b03d62c25fcf1b2afdc123968c3',
    '88b940f9fef468d834fde66668752c7ed6fdb0dfbd464f567a3171014cdac227'
  )
  $knownStock = @(
    '980b52f4220b63acab1f8d34ef018157c16a293402711a6a98cebf215ea9a7b4',
    'da1bf8b337ccf3a45228dd22b2e6576adf3940f598bf2c9acf191c53acfb5981'
  )
  $tryGenerate = $false
  $mustGenerate = $false
  if ($bytes.Length -eq 1047040) {
    $tryGenerate = $true
    $mustGenerate = $true
  } elseif ($bytes.Length -eq 327168) {
    $inSha = Get-Sha256Hex $bytes
    $isPatched = $knownPatched -contains $inSha
    $isStock = $knownStock -contains $inSha
    if (-not $isPatched) {
      $tryGenerate = $true
      if ($isStock) { $mustGenerate = $true }
    }
  }

  if ($tryGenerate -and -not $DryRun) {
    $generator = Join-Path $script:ScriptDir '生成显示VBIOS.ps1'
    if (-not (Test-Path -LiteralPath $generator -PathType Leaf)) { Fail '找不到 scripts\生成显示VBIOS.ps1，不能自动生成 V19' }
    $generated = Join-Path $script:Here '显示覆盖-V19.rom'
    Say ('输入是原版 VBIOS；自动生成 V19: ' + $generated) 'Cyan'
    $genLog = Join-Path $logDir ('显示VBIOS生成-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $genOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $generator -InputPath $vbiosFull -OutputPath $generated -PatchProfile v19 2>&1
    $genCode = $LASTEXITCODE
    try { ($genOut -join [Environment]::NewLine) | Set-Content -LiteralPath $genLog -Encoding UTF8 } catch { }
    if ($genCode -eq 0 -and (Test-Path -LiteralPath $generated -PathType Leaf)) {
      $vbiosFull = (Resolve-Path -LiteralPath $generated).Path
      $bytes = [IO.File]::ReadAllBytes($vbiosFull)
      Say ('已自动生成 V19: ' + $vbiosFull) 'Green'
    } elseif ($mustGenerate) {
      Fail ('自动生成 V19 失败（退出码 ' + $genCode + '）。日志: ' + $genLog)
    } else {
      Say ('[注意] 自动生成 V19 未成功（退出码 ' + $genCode + '），也不能确认这个 327KB ROM 已经是 V17/V19。日志: ' + $genLog) 'Yellow'
      $ans = Read-Host '若确认这是已有的 V17/V19，输入 PATCHED 回车继续；其它退出'
      if ($ans -ne 'PATCHED') { Fail '已取消：未确认 327KB ROM 是 V17/V19，没有写显示类键' }
    }
  } elseif ($tryGenerate -and $DryRun) {
    if ($mustGenerate) { Fail 'DryRun 下不能自动生成 V19；请指定已生成的 V19/V17，或用非 DryRun 运行' }
    Say '[注意] DryRun 不生成 V19；按提供的 327KB ROM 继续检查。' 'Yellow'
  }

  if ($bytes.Length -ne 327168) { Fail ('VBIOS 大小不对：' + $bytes.Length + ' 字节；支持原版 1047040 字节整颗备份自动生成，或 327168 字节 V17/V19') }
  if ($bytes[0] -ne 0x55 -or $bytes[1] -ne 0xAA) { Fail 'VBIOS 不是 55 AA 开头的有效 ROM' }
  $vbiosSha = Get-Sha256Hex $bytes
  Say ('VBIOS: ' + $vbiosFull) 'Gray'
  Say ('大小: ' + $bytes.Length + ' 字节，SHA256: ' + $vbiosSha) 'Gray'
  if ($knownPatched -notcontains $vbiosSha) {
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
  Say 'J1 DP（原生 DisplayPort）在本机 V19 + 7-Gate 方案下实测支持热插拔（拔掉再插上系统可识别）；J5 DVI 口实际输出 HDMI 2.0 信号，接 HDMI 显示器需 DVI→HDMI 转接头。' 'Yellow'
  Say '如果以后更新/重装官方驱动导致显示类键重建，需要重新运行本工具迁移。' 'Gray'
  Say ('本次日志: ' + $script:Log) 'Gray'
  exit 0
} catch {
  Say ('[错误] ' + $_.Exception.Message) 'Red'
  if ($script:Log) { Say ('日志: ' + $script:Log) 'Gray' }
  exit 1
}
