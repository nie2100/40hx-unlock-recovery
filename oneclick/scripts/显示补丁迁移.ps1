#Requires -Version 5.1
# =============================================================================
# 显示补丁迁移.ps1 —— 显示输出解锁（随包零售 222744 Option ROM / 旧版 V19 回退）
#   · -Profile rtx2070（默认）= 随包零售 RTX 2070 EVO V2 Option ROM + 16 个显示 RM 键（原生 J1 DP++ / J5 / 自动 Gen3）
#   · -Profile standard = 旧版 V19（回退用）；-Profile dpplus = 旧版 V19 的 J1 被动式 DP→HDMI 转接头支持
#   · -Profile v20 = 旧版 V20（V19 + J1 DP++ 双模；同样面向被动式 DP→HDMI 转接头）
#   · 用于 1F0B 或 DEVID 换 ID（1F06/1F07）后启用显示输出；上游 v3.2.1 的显示门控是 opt-in，需要 DISPLAY.CFG
#   · 只接受 ASUS 40HX 设备（SUBSYS_88041043 或 HardwareID 含 CC_0302），不会误改真正的 RTX 2070/2060 SUPER
#   · 默认使用包内 payload\gen3\files\RTX2070-222744.optrom（校验 SHA256 a8285770…）；只有选旧版 V19 回退时才通过 NvAPI 读取当前 VBIOS 生成 V19
#   · 实际写入交给上游 40HXInstaller.exe：先 -display-disable 清除旧 profile，再写零售 Option ROM / V19 与 16 个显示 RM 键、关闭 GSP、设置 HDCP、DISPLAY.CFG 和注册表备份
#   · 旧版 v317 显示补丁（类键含 vbios/RM 键但无上游备份）不能被 v3.2.1 覆盖；脚本会拒绝并提示先 DDU/重装当前驱动
#   · 需要管理员；启用后必须完全关机再开机。回滚用 -Restore（等价 -display-disable）。
# 原理与 V19 来源：cat3399/cmp40hx-display-unlock（MIT）；上游 v3.2.1 集成
# =============================================================================
param(
  [string]$VbiosPath = '',
  [ValidateSet('rtx2070','standard','dpplus','v20')][string]$Profile = 'rtx2070',
  [switch]$DryRun,
  [switch]$Restore,
  [switch]$NoPrompt
)
$ErrorActionPreference = 'Stop'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$script:Installer = Join-Path $script:Here 'payload\gen3\40HXInstaller.exe'
$script:RetailRom = Join-Path $script:Here 'payload\gen3\files\RTX2070-222744.optrom'
$logDir = Join-Path $script:Here 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
$script:Log = Join-Path $logDir ('显示补丁迁移-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c; Add-Content -LiteralPath $script:Log -Value $m -Encoding UTF8 }
function Fail([string]$m) { Say ('[失败] ' + $m) 'Red'; throw $m }
function ActionBand([string]$m) { Write-Host $m -ForegroundColor Black -BackgroundColor Yellow }

function Get-Sha256Hex([byte[]]$b) {
  $h = [Security.Cryptography.SHA256]::Create()
  try { return [BitConverter]::ToString($h.ComputeHash($b)).Replace('-', '').ToLowerInvariant() } finally { $h.Dispose() }
}

function Get-V20RevertedV19Bytes([byte[]]$b) {
  # V20 = V19 + DCB[4] TMDS 双模通路 + Conn[0].dp=2；校验五段 checksum 后还原两处并重算 ROM[0]。
  if ($null -eq $b -or $b.Length -ne 327168) { return $null }
  $dcb = @(0x62, 0x0F, 0x80, 0x02, 0x20, 0x00, 0x02, 0x00)
  for ($i = 0; $i -lt 8; $i++) { if ($b[0x53EF + $i] -ne $dcb[$i]) { return $null } }
  $conn = @(0x46, 0x80, 0x02, 0x00)
  for ($i = 0; $i -lt 4; $i++) { if ($b[0x55CA + $i] -ne $conn[$i]) { return $null } }
  $segments = @(0x00000, 0x0F400, 0x20400, 0x2BA00, 0x4E200, 0x4FE00)
  for ($n = 0; $n -lt 5; $n++) {
    $sum = 0
    for ($i = $segments[$n]; $i -lt $segments[$n + 1]; $i++) { $sum = ($sum + $b[$i]) -band 0xFF }
    if ($sum -ne 0) { return $null }
  }
  $copy = New-Object byte[] $b.Length
  [Array]::Copy($b, 0, $copy, 0, $b.Length)
  $copy[0x53EF] = 0x0F
  for ($i = 1; $i -lt 8; $i++) { $copy[0x53EF + $i] = 0 }
  $copy[0x55CA] = 0x46; $copy[0x55CB] = 0; $copy[0x55CC] = 0x02; $copy[0x55CD] = 0
  $s = 0
  for ($i = 0; $i -lt 0xF3FF; $i++) { $s = ($s + $copy[$i]) -band 0xFF }
  $copy[0xF3FF] = [byte]((256 - $s) -band 0xFF)
  return ,$copy
}

function Get-V20BaseV19Sha256([byte[]]$b) {
  $reverted = Get-V20RevertedV19Bytes $b
  if ($null -eq $reverted -or $reverted -isnot [byte[]]) { return '' }
  return Get-Sha256Hex $reverted
}

function Get-DisplayClassState {
  param([string]$InstanceId)
  $res = @{ ClassKey = ''; Backup = $false; Blockers = @(); Error = '' }
  try {
    $instNoPci = $InstanceId -replace '^PCI\\', ''
    $enumKey = 'HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\' + $instNoPci
    $drvRel = [string](Get-ItemProperty -LiteralPath $enumKey -Name 'Driver' -ErrorAction Stop).Driver
    if ([string]::IsNullOrWhiteSpace($drvRel)) { $res.Error = '设备还没有绑定显示类键'; return $res }
    $psKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\' + $drvRel
    if (-not (Test-Path -LiteralPath $psKey)) { $res.Error = '找不到 ' + $psKey; return $res }
    $res.ClassKey = $psKey
    $p = Get-ItemProperty -LiteralPath $psKey -ErrorAction Stop
    $res.Backup = ($null -ne $p.CMP40HXDisplayBackupV1)
    foreach ($n in @('CMP40HXDisplayBackupV1','vbios','RmDisableGsp','RmDisableDisplay','EdidLock')) {
      if ($null -ne $p.$n) { $res.Blockers += $n }
    }
  } catch { $res.Error = $_.Exception.Message }
  return $res
}

function Assert-PackageInstaller {
  if (-not (Test-Path -LiteralPath $script:Installer -PathType Leaf)) { Fail ('找不到 ' + $script:Installer + '；请重新解压完整包') }
  $sha = Get-Sha256Hex ([IO.File]::ReadAllBytes($script:Installer))
  if ($sha -ne '05fbad710982b0d22c809aa2b02384b1d64cc1362ec6e8bd4f96a68adeb84bdb') { Fail ('包内 40HXInstaller.exe 哈希不符: ' + $sha + '；请重新解压完整包') }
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
    Say '[失败] 需要管理员权限。请双击 维护工具\重新启用或补做显示输出.cmd（会弹 UAC）。' 'Red'
    exit 1
  }

  Say '============================================================'
  if ($Restore) { Say ' 40HX 关闭显示输出（恢复之前的显示设置）' }
  else { Say ' 40HX 重新启用或补做显示输出（默认随包零售 RTX 2070 profile）' }
  Say '============================================================'
  if ($Restore) {
    if ($DryRun) { Say 'DryRun: 将调用 40HXInstaller.exe -display-disable（未执行）' 'Yellow'; exit 0 }
    Assert-PackageInstaller
    $vlogR = Join-Path $logDir ('Display-restore-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
    $pR = Start-Process -FilePath $script:Installer -ArgumentList @('-elevated', '-display-disable', '-lang', 'zh', '-silent', '-log', ('"' + $vlogR + '"')) -PassThru -WindowStyle Hidden -WorkingDirectory (Split-Path -Parent $script:Installer) -ErrorAction Stop
    if (-not $pR.WaitForExit(300000)) { try { $pR.Kill() } catch { }; Fail '安装器显示还原超时' }
    $codeR = [int]$pR.ExitCode
    $logR = ''
    if (Test-Path -LiteralPath $vlogR) { try { $logR = [IO.File]::ReadAllText($vlogR) } catch { } }
    if ($logR) { Add-Content -LiteralPath $script:Log -Value $logR -Encoding UTF8 }
    if ($codeR -ne 0) { Fail ('显示设置还原失败（exit=' + $codeR + '）。日志: ' + $vlogR) }
    Say '[OK] 已执行 -display-disable（若有显示 profile 则已还原注册表/显示配置；否则为空操作）。' 'Green'
    Say '必须【完全关机】再开机（不是“重启”）才生效。' 'Yellow'
    exit 0
  }
  $profileLabel = if ($Profile -eq 'dpplus') { 'J1 DP++（被动式 DP→HDMI 转接头，旧版 V19）' }
    elseif ($Profile -eq 'v20') { 'J1 DP++ 双模（被动式 DP→HDMI 转接头，旧版 V20）' }
    elseif ($Profile -eq 'standard') { '旧版 V19（回退用）' }
    else { '随包零售 RTX 2070 EVO V2 Option ROM（+ 16 个显示 RM 键）' }
  Say ('目标显示 profile：' + $profileLabel) 'Cyan'
  if ($DryRun) { Say ('模式：DryRun（只检查，不写注册表/不调用安装器；Profile=' + $Profile + '）') 'Yellow' }

  $knownRetail = @(
    'a8285770f7596da6aa0aa517580e2ed4a563fa44024852f6d24dbe468741ca8a',
    'ad8495fd3b7589627e8a16d4308381ef3f9b045314cf6e2007db419ec1e24e3b'
  )
  $knownV19 = @(
    '50e310d56d1f249a03dba95efca9d975a204f565e93be4a88ac7c0c221fcbd16',
    '81b9af9d0d860b66f79e5df75854c1108fdf2ee7aac9b23f48e3feadc4146871',
    'dfe7ed94af32ba160c79ca43cbbfd66d9cb77dbb5741d1772b27299b0f838e84',
    'b295b4acd7bfca82d3da5f86e55f896d4733e609009b1d0aa371d856c5355aec'
  )
  $knownDpPlus = @(
    '17c460a8de793f6363b4fdf3f66688384f94cfea84555e3bc8c80596b7d32a3d',
    'aee65592da858180d19ccbdfe5b6ab2672aaa7ae2090b5ed2ee0effa1ecce786',
    '8664544fdca8c0f7212a1a8a8cbef1bbb3e93b5a46b99ae410ea3ca595e6e4d9',
    '468425115652b02dbedd3ffeee053b74351da4e2fd4f9ec3e709f058946e2ad7'
  )
  $knownV20 = @(
    'e5ea00ae4c98519351d68094a85a9ec761b520956e87d00245390305e5bfdaee',
    'cae469c87ca5bad2e657a721927ef7241d66f522960dc170e1840ef018620879'
  )

  if ($Profile -eq 'rtx2070') {
    if ([string]::IsNullOrWhiteSpace($VbiosPath)) {
      if (-not (Test-Path -LiteralPath $script:RetailRom -PathType Leaf)) { Fail ('包内缺少随包零售 Option ROM: ' + $script:RetailRom + '；请重新解压完整包') }
      $VbiosPath = $script:RetailRom
      Say ('使用随包零售 Option ROM: ' + $VbiosPath) 'Green'
    }
    $VbiosPath = ([string]$VbiosPath).Trim().Trim('"').Trim("'")
    if ([string]::IsNullOrWhiteSpace($VbiosPath)) { Fail '没有提供零售 Option ROM 文件路径' }
    if (-not (Test-Path -LiteralPath $VbiosPath -PathType Leaf)) { Fail ('找不到 ROM 文件: ' + $VbiosPath) }
    $vbiosFull = (Resolve-Path -LiteralPath $VbiosPath).Path
    $bytes = [IO.File]::ReadAllBytes($vbiosFull)
    if ($bytes.Length -notin @(328192, 1047040)) { Fail ('零售 ROM 大小不对：' + $bytes.Length + ' 字节；支持 328192 字节 Option ROM 或 1047040 字节完整 222744.rom') }
    if ($bytes[0] -ne 0x55 -or $bytes[1] -ne 0xAA) { Fail 'ROM 不是 55 AA 开头的有效 Option ROM' }
    $vbiosSha = Get-Sha256Hex $bytes
    Say ('ROM: ' + $vbiosFull) 'Gray'
    Say ('大小: ' + $bytes.Length + ' 字节，SHA256: ' + $vbiosSha) 'Gray'
    if ($knownRetail -notcontains $vbiosSha) {
      Fail ('不是已验证的零售 RTX 2070 EVO V2 ROM（SHA256=' + $vbiosSha + '）；随包文件应为 328192 字节、SHA256 a8285770…')
    }
  } else {
    $explicitVbios = -not [string]::IsNullOrWhiteSpace($VbiosPath)
    if ([string]::IsNullOrWhiteSpace($VbiosPath) -and -not $DryRun) {
      $nvapiBytes = Read-CurrentVbiosNvapi
      if ($null -ne $nvapiBytes -and $nvapiBytes.Length -gt 0) {
        if ($nvapiBytes.Length -eq 328192 -and ($knownRetail -contains (Get-Sha256Hex $nvapiBytes))) {
          Say '当前显示 profile 是随包零售 RTX 2070（NvAPI 读回 328192 字节零售 Option ROM）；切换到旧版 profile 需要原版 40HX VBIOS 或包内 显示覆盖-V19.rom。' 'Yellow'
        } else {
          $autoPath = Join-Path $script:Here ('运行中VBIOS备份-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.rom')
          [IO.File]::WriteAllBytes($autoPath, $nvapiBytes)
          $VbiosPath = $autoPath
          Say ('未提供 VBIOS；已通过 NvAPI 读取当前运行 VBIOS（' + $nvapiBytes.Length + ' 字节）: ' + $autoPath) 'Green'
        }
      }
    }

    if ([string]::IsNullOrWhiteSpace($VbiosPath)) {
      $generated = Join-Path $script:Here '显示覆盖-V19.rom'
      if (Test-Path -LiteralPath $generated -PathType Leaf) {
        if ($NoPrompt) { $VbiosPath = $generated }
        else {
          Say ('检测到已生成的 V19: ' + $generated) 'Gray'
          ActionBand '>> 直接回车使用检测到的 V19；或输入原版 40HX VBIOS / 已生成 V19 的路径'
          $answer = Read-Host '  >'
          if ([string]::IsNullOrWhiteSpace($answer)) { $VbiosPath = $generated } else { $VbiosPath = $answer }
        }
      } elseif ($NoPrompt) {
        Fail ('当前没有可用的旧版 VBIOS 来源（NvAPI 读回的是零售 Option ROM 或读取失败），且包根目录没有 显示覆盖-V19.rom；非交互模式不询问 VBIOS。请交互运行 维护工具\切换DP接口有源或无源模式.cmd（会提示放入原版 40HX VBIOS），或先把原版 40HX VBIOS / 已生成的 V19 放到包根目录')
      } else {
        ActionBand '>> NvAPI 没读到可用的旧版镜像；请把原版 40HX VBIOS（1MB 整颗备份或 327KB 镜像）或已有 V19 拖进本窗口后回车'
        $VbiosPath = Read-Host '  >'
      }
    }
    $VbiosPath = ([string]$VbiosPath).Trim().Trim('"').Trim("'")
    if ([string]::IsNullOrWhiteSpace($VbiosPath)) { Fail '没有提供 VBIOS 文件路径' }
    if (-not (Test-Path -LiteralPath $VbiosPath -PathType Leaf)) { Fail ('找不到 VBIOS 文件: ' + $VbiosPath) }
    $vbiosFull = (Resolve-Path -LiteralPath $VbiosPath).Path
    $bytes = [IO.File]::ReadAllBytes($vbiosFull)
    $tryGenerate = $false
    if ($bytes.Length -eq 1047040) {
      $tryGenerate = $true
    } elseif ($bytes.Length -eq 327168) {
      $inSha = Get-Sha256Hex $bytes
      $isV20 = ($knownV20 -contains $inSha) -or ($knownV19 -contains (Get-V20BaseV19Sha256 $bytes))
      $needStoredV19 = (-not $explicitVbios) -and ((($knownDpPlus -contains $inSha) -and ($Profile -ne 'dpplus')) -or ($isV20 -and ($Profile -ne 'v20')))
      if ($needStoredV19) {
        # 当前显示在 DP++/V20 模式时，NvAPI 读到的是改造后的镜像；切到其它 profile 需要标准 V19 作输入。
        $storedV19 = Join-Path $script:Here '显示覆盖-V19.rom'
        if (Test-Path -LiteralPath $storedV19 -PathType Leaf) {
          $storedBytes = [IO.File]::ReadAllBytes($storedV19)
          if ($storedBytes.Length -eq 327168 -and ($knownV19 -contains (Get-Sha256Hex $storedBytes))) {
            $vbiosFull = (Resolve-Path -LiteralPath $storedV19).Path
            $bytes = $storedBytes
            Say ('当前显示在 J1 DP++/V20 模式；切换使用包内 显示覆盖-V19.rom') 'Gray'
          } else {
            Fail '当前显示在 J1 DP++/V20 模式；包内 显示覆盖-V19.rom 不是已知标准 V19，请提供原版 40HX VBIOS 或标准 V19（-VbiosPath）'
          }
        } else {
          $reverted = $null
          if ($isV20) {
            $cand = Get-V20RevertedV19Bytes $bytes
            if ($null -ne $cand -and $cand -is [byte[]] -and ($knownV19 -contains (Get-Sha256Hex $cand))) { $reverted = $cand }
          }
          if ($null -ne $reverted) {
            if (-not $DryRun) {
              [IO.File]::WriteAllBytes($storedV19, $reverted)
              Say ('已从当前 V20 还原出标准 V19 并保存: ' + $storedV19) 'Gray'
            }
            $vbiosFull = $storedV19
            $bytes = $reverted
          } else {
            Fail '当前显示在 J1 DP++/V20 模式且包内没有 显示覆盖-V19.rom；请提供原版 40HX VBIOS 或标准 V19（-VbiosPath）'
          }
        }
      } elseif ($knownV19 -notcontains $inSha -and -not $isV20 -and $knownDpPlus -notcontains $inSha) {
        $tryGenerate = $true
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
      } else {
        Fail ('自动生成 V19 失败（退出码 ' + $genCode + '）。请提供原版 40HX VBIOS（1MB 或 327KB）或已生成的 V19；日志: ' + $genLog)
      }
    } elseif ($tryGenerate -and $DryRun) {
      Fail 'DryRun 不生成 V19；请提供已生成的 V19，或不带 -DryRun 运行以自动生成'
    }

    if ($bytes.Length -ne 327168) { Fail ('VBIOS 大小不对：' + $bytes.Length + ' 字节；支持原版 1047040 字节整颗备份自动生成，或 327168 字节 V19；328192 字节零售 Option ROM 不能作为旧版 profile 输入') }
    if ($bytes[0] -ne 0x55 -or $bytes[1] -ne 0xAA) { Fail 'VBIOS 不是 55 AA 开头的有效 ROM' }
    $vbiosSha = Get-Sha256Hex $bytes
    Say ('VBIOS: ' + $vbiosFull) 'Gray'
    Say ('大小: ' + $bytes.Length + ' 字节，SHA256: ' + $vbiosSha) 'Gray'
    $acceptedSha = ($knownV19 -contains $vbiosSha) -or
      (($Profile -eq 'dpplus') -and ($knownDpPlus -contains $vbiosSha)) -or
      (($Profile -eq 'v20') -and (($knownV20 -contains $vbiosSha) -or ($knownV19 -contains (Get-V20BaseV19Sha256 $bytes))))
    if (-not $acceptedSha) {
      Fail ('这个 327KB ROM 不是当前 profile 接受的 V19/V20/DP++ 映像（SHA256=' + $vbiosSha + '）；请用原版 VBIOS 生成 V19')
    }
    if (($knownV19 -contains $vbiosSha) -and -not $DryRun) {
      $storedV19 = Join-Path $script:Here '显示覆盖-V19.rom'
      try {
        [IO.File]::WriteAllBytes($storedV19, $bytes)
        Say ('已保存标准 V19 供切换使用: ' + $storedV19) 'Gray'
      } catch { Say ('[提示] 无法保存标准 V19 备份: ' + $_.Exception.Message) 'Yellow' }
    } elseif (-not $DryRun) {
      $revertedV19 = Get-V20RevertedV19Bytes $bytes
      if ($null -ne $revertedV19 -and $revertedV19 -is [byte[]] -and ($knownV19 -contains (Get-Sha256Hex $revertedV19))) {
        $storedV19 = Join-Path $script:Here '显示覆盖-V19.rom'
        try {
          [IO.File]::WriteAllBytes($storedV19, $revertedV19)
          Say ('已保存 V20 还原出的标准 V19 供切换使用: ' + $storedV19) 'Gray'
        } catch { Say ('[提示] 无法保存标准 V19 备份: ' + $_.Exception.Message) 'Yellow' }
      }
    }
  }

  # 只选当前在位的 40HX 显示设备。有原生 1F0B 时只认原生；否则优先 ASUS SUBSYS_88041043，
  # 最后才按 CC_0302（3D 控制器）回退，避免同机真正的 RTX 2070/2060 SUPER 被误认。
  $all = @(Get-PnpDevice -PresentOnly -ErrorAction Stop | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_(1F0B|1F06|1F07)' })
  $native = New-Object System.Collections.ArrayList
  $asus = New-Object System.Collections.ArrayList
  $cc = New-Object System.Collections.ArrayList
  foreach ($d in $all) {
    $hw = ''
    try { $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction SilentlyContinue).Data) -join ',' } catch { }
    if ($d.InstanceId -match 'DEV_1F0B') { [void]$native.Add($d) }
    elseif ($d.InstanceId -match 'SUBSYS_88041043') { [void]$asus.Add($d) }
    elseif ($hw -match 'CC_0302') { [void]$cc.Add($d) }
  }
  $targets = @()
  if ($native.Count -gt 0) { $targets += $native }
  if ($asus.Count -gt 0) { $targets += $asus }
  if ($targets.Count -eq 0) { $targets = $cc }
  if ($targets.Count -eq 0) {
    $ids = (@($all | ForEach-Object { $_.InstanceId }) -join '; ')
    Fail ('没有找到在位的 40HX（SUBSYS_88041043 / CC_0302）设备。当前 NVIDIA 设备: ' + $(if ($ids) { $ids } else { '无' }) + '；如果刚换完 ID 还没装官方驱动，请先装驱动，设备正常后再启用显示。')
  }
  if ($targets.Count -ne 1) {
    $ids = (@($targets | ForEach-Object { $_.InstanceId }) -join '; ')
    Fail ('检测到多个 40HX 候选设备（' + $ids + '）；为避免改错显示类键，请只保留一张 40HX 或手动处理')
  }
  $target = $targets[0]
  if ($target.InstanceId -match 'DEV_([0-9A-Fa-f]{4})') { $devId = $Matches[1].ToUpperInvariant() } else { $devId = '' }
  if ($Profile -eq 'dpplus') { $action = '-display-enable-dpplus' }
  elseif ($Profile -eq 'v20') { $action = '-display-enable-v20' }
  elseif ($devId -eq '1F0B') { $action = '-display-enable' }
  elseif ($devId -in @('1F06','1F07')) { $action = '-display-enable-swap' }
  else { Fail ('不支持的设备 ID: ' + $devId) }
  Say ('目标设备: ' + $target.InstanceId) 'Cyan'
  Say ('设备 ID: ' + $devId + '；将执行 40HXInstaller.exe ' + $action + '（会关闭 GSP）') 'Gray'
  # v3.2.1 不会覆盖旧版显示配置。没有上游备份却存在 vbios/RM 键时，先拒绝而不是让安装器写到一半才失败。
  $st0 = Get-DisplayClassState $target.InstanceId
  if ($st0.Error) { Fail ('无法检查当前显示类键，不能安全启用显示：' + $st0.Error) }
  if (-not $st0.Backup -and $st0.Blockers.Count -gt 0) {
    Fail ('当前显示类键还保留旧版显示配置（' + $st0.ClassKey + '：' + ($st0.Blockers -join ', ') + '）；这通常是旧版 v317 显示补丁。v3.2.1 不能覆盖这些值，请先用 DDU 卸载并重装当前 NVIDIA 驱动（显示器接核显/备用输出），再再次运行一键解锁40HX.bat自动收尾。')
  }

  if ($DryRun) { Say 'DryRun: 未调用安装器，未写 DISPLAY.CFG/注册表。' 'Yellow'; exit 0 }

  # 上游只允许一个活动显示 profile：先还原旧 profile（没有旧 profile 时是空操作），
  # 否则 -display-enable 会以 "Restore the previous profile" 失败。
  Assert-PackageInstaller
  $preLog = Join-Path $logDir ('Display-disable-before-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
  Say '先清除旧显示 profile（如已启用；-display-disable）...' 'Gray'
  try {
    $pd = Start-Process -FilePath $script:Installer -ArgumentList @('-elevated', '-display-disable', '-lang', 'zh', '-silent', '-log', ('"' + $preLog + '"')) -PassThru -WindowStyle Hidden -WorkingDirectory (Split-Path -Parent $script:Installer) -ErrorAction Stop
  } catch { Fail ('启动 40HXInstaller.exe -display-disable 失败: ' + $_.Exception.Message) }
  if (-not $pd.WaitForExit(300000)) { try { $pd.Kill() } catch { }; Fail '安装器显示还原超时（300 秒）' }
  $preCode = [int]$pd.ExitCode
  if (Test-Path -LiteralPath $preLog) { try { Add-Content -LiteralPath $script:Log -Value ([IO.File]::ReadAllText($preLog)) -Encoding UTF8 } catch { } }
  if ($preCode -ne 0) { Fail ('启用前还原旧显示设置失败（exit=' + $preCode + '）。日志: ' + $preLog) }

  $st1 = Get-DisplayClassState $target.InstanceId
  if ($st1.Error) { Fail ('还原旧显示设置后无法检查显示类键：' + $st1.Error) }
  if ($st1.Blockers.Count -gt 0) {
    Fail ('还原旧显示设置后，类键仍有 v3.2.1 不能覆盖的值（' + $st1.ClassKey + '：' + ($st1.Blockers -join ', ') + '）。请用 DDU 卸载并重装当前 NVIDIA 驱动后再启用显示。')
  }

  Assert-PackageInstaller
  $dispLog = Join-Path $logDir ('Display-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
  Say ('调用 40HXInstaller.exe ' + $action + ' ...') 'Cyan'
  try {
    $p = Start-Process -FilePath $script:Installer -ArgumentList @('-elevated', $action, ('"' + $vbiosFull + '"'), '-lang', 'zh', '-silent', '-log', ('"' + $dispLog + '"')) -PassThru -WindowStyle Hidden -WorkingDirectory (Split-Path -Parent $script:Installer) -ErrorAction Stop
  } catch { Fail ('启动 40HXInstaller.exe 失败: ' + $_.Exception.Message) }
  if (-not $p.WaitForExit(300000)) { try { $p.Kill() } catch { }; Fail '安装器显示命令超时（300 秒）' }
  $code = [int]$p.ExitCode
  $dispOut = ''
  if (Test-Path -LiteralPath $dispLog) { try { $dispOut = [IO.File]::ReadAllText($dispLog) } catch { } }
  if ($dispOut) { Add-Content -LiteralPath $script:Log -Value $dispOut -Encoding UTF8 }
  if ($code -ne 0) {
    $hint = ''
    if ($dispOut -match '(?i)refusing to overwrite existing') { $hint = '旧版显示配置仍在当前类键（vbios/RM 键）；请先用 DDU 卸载并重装当前 NVIDIA 驱动，再运行本工具。' }
    elseif ($dispOut -match '(?i)Restore the previous profile|display-disable') { $hint = '显示输出已经启用过；先运行 维护工具\关闭显示输出.cmd（-display-disable）再重试。' }
    elseif ($dispOut -match '(?i)Update FULL EFI|EFI at .* differs|Fuse') { $hint = 'ESP 上的 EFI 不是当前 v3.2.1：先用一键解锁40HX.bat重新部署本包，再启用显示。' }
    elseif ($dispOut -match '(?i)does not match this command') { $hint = '当前设备 ID 与命令不匹配；确认 DEVID 状态后重试。' }
    Fail ('安装器显示命令失败（exit=' + $code + '）。' + $hint + ' 日志: ' + $dispLog)
  }
  if ($Profile -eq 'rtx2070') {
    Say ('[OK] 已启用 40HX 显示输出：' + $profileLabel + '（DISPLAY.CFG 已写入；零售 Option ROM + 16 个显示 RM 键已写入当前驱动类键；GSP 已关闭）') 'Green'
  } else {
    Say ('[OK] 已启用 40HX 显示输出：' + $profileLabel + '（DISPLAY.CFG 已写入；V19/V20/16 个 RM 键已写入当前驱动类键；GSP 已关闭）') 'Green'
  }
  Say '必须【完全关机】再开机（不是“重启”）；登录后等约 15 秒，双击 解锁状态检查.bat 或运行 40HXInstaller.exe -display-status 检查。' 'Yellow'
  Say 'J1 DP 出图/热插拔与 J5 输出已在实测验证正常；J5 物理 DVI 但实际输出 HDMI 2.0b，直插 DVI 显示器无图属预期；DVI 显示器用 J1 DP→DVI 主动式或 DP→VGA，J5 用 DVI→HDMI 无源转接头。' 'Yellow'
  Say '回滚：运行 维护工具\关闭显示输出.cmd（等价于 40HXInstaller.exe -display-disable）。' 'Gray'
  Say '需要切回旧版 V19（回退）、旧版 J1 DP++ 或旧版 V20：运行 维护工具\切换DP接口有源或无源模式.cmd（或本脚本 -Profile standard/dpplus/v20）。' 'Gray'
  Say ('本次日志: ' + $script:Log) 'Gray'
  exit 0
} catch {
  Say ('[错误] ' + $_.Exception.Message) 'Red'
  if ($script:Log) { Say ('日志: ' + $script:Log) 'Gray' }
  exit 1
}
