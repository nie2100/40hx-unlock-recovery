#Requires -Version 5.1
# =============================================================================
# 启用旧ReBAR-Gen3.ps1（仅保留 -Rollback 清理历史链；v3.2.0 已不需要旧 ReBAR 链）
#
# 注意：v3.2.0 起部署分支已退役，只有 -Rollback 生效（由 恢复Gen3原引导.cmd 调用）。
# 下面关于旧 ReBAR 链的部署说明只作历史背景，部署入口已不再提供。
# 历史背景：在保留 v3 算力+PCIe Gen3 的前提下，把“旧的 ReBAR EFI”
# 作为第二级引导接到 v3 Gen3 EFI 后面。
#
# 目的：
#   原来的 v3 EFI 自带实验性 ReBAR 在本机没有生效（BAR1 仍 64 MiB），而旧包的
#   C 版 40HXUNLK-REBAR.EFI 在这台机器上可以成功。
#   不能直接把启动项换成旧 ReBAR EFI，因为那样会丢掉 v3 EFI 在开机阶段清除的
#   Gen3 fuse shadow（Gen3 会回到 Gen1/Gen2）。
#
# 本脚本的链：
#   固件 40HX Unlock 启动项
#     -> \EFI\40HX\40HXUNLK.EFI          （v3：算力 + Gen3 shadow）
#     -> \EFI\Microsoft\Boot\bootmgfw.efi （旧的 ReBAR EFI 的改写版：算力 + 旧ReBAR）
#     -> \EFI\Microsoft\Boot\bootwin1.efi （真正的 Windows Boot Manager）
#     -> Windows
#
# 注意：
#   · 这是对 ESP 上 Windows Boot Manager 的改动，不是改 v3 EFI。会先把真正的
#     Windows Boot Manager 备份为 bootmgfw.efi.gen3-rebar.bak，并复制为
#     bootwin1.efi；旧 ReBAR EFI 的引导文件名通过等长字符串补丁改成 bootwin1.efi。
#   · 会创建一个固件启动项 “Windows Direct (no Gen3/ReBAR)” 指向 bootwin1.efi，
#     作为链失败时的备用入口（BIOS 启动菜单里可选）。
#   · Windows 更新可能重新覆盖 bootmgfw.efi，从而让链失效（Gen3 仍在，只是 ReBAR
#     不再应用）；再运行一次本脚本即可恢复链。
#   · 没有修改 v3 EFI 的 ReBAR 策略；v3 仍会尝试它的实验性 ReBAR，失败后继续启动，
#     随后旧 ReBAR 生效。
#
# 回滚：本脚本 -Rollback / 双击 恢复Gen3原引导.cmd。
# 完成后必须【完全关机】再开机，不是“重启”。
# =============================================================================
[CmdletBinding()]
param(
  [switch]$Rollback,
  [switch]$Yes
)

$ErrorActionPreference = 'Continue'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$script:Payload = Join-Path $script:Here 'payload'
# 仅历史部署分支使用；当前包不再提供此文件
$script:ChainFile = Join-Path $script:Payload 'EFI\40HXUNLK-REBAR-CHAIN.EFI'
$script:CopyHelper = Join-Path $script:Here 'payload\gen3\copy_efi_verified.ps1'
$script:V3Sha = 'f2fb02a6e8f8683e5709b4c92725b58cfda77d0dbf41825b89f59fe0c2e31c2f'
$script:ChainSha = '21db64564bf37adc84205a3d9ef870187893c6a73030942af1561c439f56c4d8'
$script:OldSha = 'db28d8035b21dd6560201bdc2df42fa44fada2d8e590296c8a60d6639821f44f'
$script:V3EfiPath = '\EFI\40HX\40HXUNLK.EFI'
$script:BootmgfwPath = '\EFI\Microsoft\Boot\bootmgfw.efi'
$script:BootwinPath = '\EFI\Microsoft\Boot\bootwin1.efi'
$script:BackupPath = '\EFI\Microsoft\Boot\bootmgfw.efi.gen3-rebar.bak'
$script:MarkerPath = '\EFI\40HX\REBAR-CHAIN.CFG'
$script:MainDesc = '40HX Unlock'
$script:RecoveryDesc = 'Windows Direct (no Gen3/ReBAR)'
$script:RecoveryPath = '\EFI\Microsoft\Boot\bootwin1.efi'
$script:LogDir = Join-Path $script:Here 'logs'
$script:BkDir = Join-Path $script:Here 'backup-EFI'
$script:RcFile = Join-Path $script:Here '旧ReBAR-Gen3-上次退出码.txt'
$script:LocalMarker = Join-Path $script:Here 'state\rebar-chain.applied'
$script:LogPath = ''
$script:LogReady = $false
$script:EspRoot = $null
$script:EspPart = $null
$script:EspPreMounted = $false
$script:EspLeak = $false
$script:RecoveryReady = $false
$script:FwGuid = '{8be4df61-93ca-11d2-aa0d-00e098032b8c}'
$script:FwTypeLoaded = $false

try {
  if (-not (Test-Path -LiteralPath $script:LogDir)) { New-Item -ItemType Directory -Force -Path $script:LogDir | Out-Null }
  $script:LogPath = Join-Path $script:LogDir ('ReBAR-Chain-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
  [IO.File]::WriteAllText($script:LogPath, '', [Text.Encoding]::UTF8)
  $script:LogReady = $true
  try {
    Get-ChildItem -LiteralPath $script:LogDir -Filter 'ReBAR-Chain-*.log' -File -ErrorAction SilentlyContinue |
      Sort-Object LastWriteTime -Descending | Select-Object -Skip 10 |
      Remove-Item -Force -ErrorAction SilentlyContinue
  } catch { }
} catch { $script:LogReady = $false }

function Ln { param([string]$T = '', [string]$Color = 'Gray') Write-Host $T -ForegroundColor $Color }
function Add-Log { param([string]$T) if ($script:LogReady) { try { Add-Content -LiteralPath $script:LogPath -Value $T -Encoding UTF8 -ErrorAction SilentlyContinue } catch { } } }
function Say { param([string]$T = '', [string]$Color = 'Gray') Write-Host $T -ForegroundColor $Color; Add-Log $T }
function Info { param([string]$T) Say ('  - ' + $T) }
function Ok   { param([string]$T) Say ('[OK] ' + $T) 'Green' }
function Wr   { param([string]$T) Say ('[注意] ' + $T) 'Yellow' }
function Bad  { param([string]$T) Say ('[失败] ' + $T) 'Red' }
function Ensure-Dir { param([string]$P) if (-not (Test-Path -LiteralPath $P)) { New-Item -ItemType Directory -Force -Path $P | Out-Null } }
function Get-FileSha256 { param([string]$Path) if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' } try { return ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()) } catch { return '' } }
function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}
function Set-Rc {
  param([int]$Code, [string]$Note = '')
  try { ('exit=' + $Code + $(if ($Note) { '  state=' + $Note } else { '' }) + '  time=' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) | Out-File -Encoding ascii -FilePath $script:RcFile -ErrorAction Stop } catch { }
}

# ---------------------------------------------------------------------------
# ESP 挂载（沿用旧主线已验证的“系统盘 ESP + 卷 GUID 核对”逻辑）
# ---------------------------------------------------------------------------
function Get-EspPartition {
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
function Get-EspVolumeGuid {
  param([string]$Letter)
  $o = (mountvol $Letter /L 2>&1 | Out-String)
  $m = [regex]::Match($o, '(?i)Volume\{([0-9a-f-]{36})\}')
  if ($m.Success) { return $m.Groups[1].Value.ToLower() }
  return ''
}
function Remove-EspLetter {
  param([string]$Letter)
  if (-not $Letter) { return $true }
  $null = (mountvol ($Letter) /D 2>&1)
  $code = $LASTEXITCODE
  $still = Test-Path (($Letter.TrimEnd('\')) + '\')
  return ((-not $still) -and ($code -eq 0))
}
function Mount-EspDiag {
  if ($script:EspRoot -and (Test-Path ($script:EspRoot + '\EFI'))) { return $script:EspRoot }
  $script:EspRoot = $null; $script:EspPreMounted = $false
  if (-not $script:EspPart) { $script:EspPart = Get-EspPartition }
  if (-not $script:EspPart) { Bad '定位不到系统盘 ESP 分区（Get-Partition 拿不到）→ 拒绝挂载/写入'; return $null }
  $wantGuid = ([string]$script:EspPart.Guid).Trim('{', '}').ToLower()
  if (-not $wantGuid) { Bad '系统盘 ESP 分区 GUID 读不到 → 拒绝挂载/写入'; return $null }
  $letters = @('Y','X','W','V','U','T','S','R','Q','P','O','N','M','L','K')
  foreach ($dl in $letters) {
    if ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft'))) {
      $gotGuid = Get-EspVolumeGuid ($dl + ':')
      if ($gotGuid -eq $wantGuid) { $script:EspRoot = $dl + ':'; $script:EspPreMounted = $true; return $script:EspRoot }
      Wr ('盘符 ' + $dl + ': 里挂着 EFI 目录但不是系统盘 ESP（卷 GUID 不符）→ 跳过')
    }
  }
  foreach ($dl in $letters) {
    if (Test-Path ($dl + ':\')) { continue }
    $null = (mountvol ($dl + ':') /S 2>&1)
    if (-not ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft')))) {
      if (Test-Path ($dl + ':\')) {
        if (Remove-EspLetter ($dl + ':')) { Wr ('盘符 ' + $dl + ': 挂上的卷里没有 EFI 目录 → 已卸载') }
        else { Bad ('盘符 ' + $dl + ': 挂错卷且卸载失败 → 残留盘符'); $script:EspLeak = $true }
      }
      continue
    }
    $gotGuid = Get-EspVolumeGuid ($dl + ':')
    if ($gotGuid -ne $wantGuid) {
      if (Remove-EspLetter ($dl + ':')) { Wr ('盘符 ' + $dl + ': 卷 GUID 不符 → 已卸载，继续') }
      else { Bad ('盘符 ' + $dl + ': 不是系统盘 ESP 且卸载失败'); $script:EspLeak = $true }
      continue
    }
    $script:EspRoot = $dl + ':'; $script:EspPreMounted = $false
    return $script:EspRoot
  }
  return $null
}
function Dismount-EspDiag {
  if (-not $script:EspRoot) { return $true }
  $ok = $true
  if (-not $script:EspPreMounted) {
    if (-not (Remove-EspLetter $script:EspRoot)) { Bad ('卸载 ESP 盘符 ' + $script:EspRoot + ' 失败（请手动 mountvol ' + $script:EspRoot + ' /D）'); $ok = $false }
  }
  $script:EspRoot = $null; $script:EspPreMounted = $false
  return $ok
}
function Esp-Path { param([string]$Root, [string]$Rel) return (Join-Path $Root $Rel.TrimStart('\')) }

# ---------------------------------------------------------------------------
# 固件变量 / 启动项
# ---------------------------------------------------------------------------
function Initialize-FwAccess {
  if (-not (Test-Admin)) { return $false }
  if ($script:FwTypeLoaded) { try { return ([FwVarChain]::EnablePrivilege() -eq 'ok') } catch { return $false } }
  $signature = @'
using System;
using System.Runtime.InteropServices;
public class FwVarChain {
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
  try { return ([FwVarChain]::EnablePrivilege() -eq 'ok') } catch { return $false }
}
function Re-EnableFwPriv { if (-not $script:FwTypeLoaded) { return }; try { $null = [FwVarChain]::EnablePrivilege() } catch { } }
function Read-FwVar {
  param([string]$Name)
  $buf = New-Object byte[] 8192
  $len = [FwVarChain]::GetFirmwareEnvironmentVariableW($Name, $script:FwGuid, $buf, [uint32]$buf.Length)
  if ($len -le 0) { return $null }
  if ($len -gt $buf.Length) {
    $buf = New-Object byte[] ([int]$len)
    $len = [FwVarChain]::GetFirmwareEnvironmentVariableW($Name, $script:FwGuid, $buf, [uint32]$buf.Length)
    if ($len -le 0 -or $len -gt $buf.Length) { return $null }
  }
  $out = New-Object byte[] ([int]$len)
  [Array]::Copy($buf, $out, $len)
  return $out
}
function Write-FwVar { param([string]$Name, [byte[]]$Data) return [FwVarChain]::SetFirmwareEnvironmentVariableW($Name, $script:FwGuid, $Data, [uint32]$Data.Length) }
function Remove-FwVar { param([string]$Name) return [FwVarChain]::SetFirmwareEnvironmentVariableW($Name, $script:FwGuid, (New-Object byte[] 0), [uint32]0) }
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
function New-BootEntryBytes {
  param([byte[]]$DeviceNode, [string]$Description, [string]$EfiPath, [uint32]$Attributes = 1, [byte[]]$OptionalData = $null)
  $out = New-Object System.Collections.Generic.List[byte]
  $pathUtf16 = [Text.Encoding]::Unicode.GetBytes($EfiPath)
  $fpLen = 4 + $pathUtf16.Length + 2
  $pathList = New-Object System.Collections.Generic.List[byte]
  $pathList.AddRange($DeviceNode)
  $pathList.Add(0x04); $pathList.Add(0x04)
  $pathList.Add([byte]($fpLen -band 0xFF)); $pathList.Add([byte](($fpLen -shr 8) -band 0xFF))
  $pathList.AddRange($pathUtf16); $pathList.Add(0); $pathList.Add(0)
  $pathList.Add(0x7F); $pathList.Add(0xFF); $pathList.Add(0x04); $pathList.Add(0x00)
  $descBytes = [Text.Encoding]::Unicode.GetBytes($Description)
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
    foreach ($i in $range) { if ($used -notcontains $i) { return $i } }
  }
  return -1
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
      $bp = Join-Path $BackupDir ('BootOrder.before-ReBARChain-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bin')
      [IO.File]::WriteAllBytes($bp, $cur)
      Info ('BootOrder 原顺序已备份: ' + $bp)
    } catch { Wr ('BootOrder 备份失败（' + $_.Exception.Message + '）→ 拒绝改写'); return $false }
  }
  $bytes = New-Object System.Collections.Generic.List[byte]
  foreach ($idx in $Indices) { $bytes.AddRange([BitConverter]::GetBytes([uint16]$idx)) }
  return (Write-FwVar 'BootOrder' $bytes.ToArray())
}

# ---------------------------------------------------------------------------
# 文件 / 引导项辅助
# ---------------------------------------------------------------------------
function Test-RealWindowsBootManager {
  param([string]$Path)
  try {
    $it = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($it.Length -le 500000) { return $false }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $u = [Text.Encoding]::Unicode.GetString($bytes)
    if ($u -notmatch 'Windows Boot Manager') { return $false }
    return $true
  } catch { return $false }
}
function Copy-EfiVerified {
  param([string]$Source, [string]$Destination)
  if (-not (Test-Path -LiteralPath $script:CopyHelper)) { Bad ('缺少 EFI 复制校验器: ' + $script:CopyHelper); return $false }
  $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $out = (& $ps -NoProfile -ExecutionPolicy Bypass -File $script:CopyHelper -Source $Source -Destination $Destination 2>&1 | Out-String)
  if ($LASTEXITCODE -ne 0) { Bad ('EFI 复制失败: ' + $out.Trim()); return $false }
  if ((Get-FileSha256 $Destination) -ne (Get-FileSha256 $Source)) { Bad ('EFI 复制后回读哈希不一致: ' + $Destination); return $false }
  return $true
}
function Ensure-RecoveryEntry {
  $entries = @(Get-AllBootEntries)
  $main = @($entries | Where-Object { $_.Entry.Description -eq $script:MainDesc }) | Select-Object -First 1
  if (-not $main) { Bad '找不到 40HX Unlock 启动项（本旧链只用于旧 v3.0.0 EFI；新包 1-5 均部署 v3.2.0，不需要旧链）'; return $false }
  $mainPath = Get-EntryPath $main.Entry
  if ($mainPath -notmatch '40HXUNLK\.EFI') { Bad ('40HX Unlock 启动项没有指向 40HXUNLK.EFI: ' + $mainPath); return $false }
  $rec = @($entries | Where-Object { $_.Entry.Description -eq $script:RecoveryDesc }) | Select-Object -First 1
  if (-not $rec) {
    $tpl = @($entries | Where-Object { $_.Entry.Description -eq 'Windows Boot Manager' }) | Select-Object -First 1
    if (-not $tpl) { $tpl = $main }
    if (-not $tpl -or -not $tpl.Entry.DeviceNode) { Wr '找不到可参考的启动项设备路径 → 跳过 Windows Direct 备用项'; return $false }
    $slot = Get-FreeBootSlot $entries
    if ($slot -lt 0) { Wr '没有空闲 Boot#### 槽位 → 跳过 Windows Direct 备用项'; return $false }
    $bytes = New-BootEntryBytes -DeviceNode $tpl.Entry.DeviceNode -Description $script:RecoveryDesc -EfiPath $script:RecoveryPath -Attributes ([uint32]$tpl.Entry.Attributes)
    if (-not (Write-FwVar ('Boot{0:X4}' -f $slot) $bytes)) { Wr '写 Windows Direct 启动项失败 → 跳过'; return $false }
    $back = Read-FwVar ('Boot{0:X4}' -f $slot)
    if (-not $back -or [Convert]::ToBase64String($back) -ne [Convert]::ToBase64String($bytes)) { Wr 'Windows Direct 启动项回读不一致 → 跳过'; return $false }
    Ok ('已创建备用启动项 Boot{0:X4}: {1}' -f $slot, $script:RecoveryDesc)
    $entries = @(Get-AllBootEntries)
    $rec = @($entries | Where-Object { $_.Entry.Description -eq $script:RecoveryDesc }) | Select-Object -First 1
  }
  if (-not $rec) { return $false }
  $order = @(Get-BootOrderIndices)
  if ($order.Count -eq 0) { Wr '读不到 BootOrder → 无法把 40HX Unlock / Windows Direct 排好'; return $false }
  $new = @([int]$main.Index, [int]$rec.Index) + @($order | Where-Object { [int]$_ -ne [int]$main.Index -and [int]$_ -ne [int]$rec.Index })
  if ((Format-BootOrderIndices $order) -ne (Format-BootOrderIndices $new)) {
    if (-not (Write-BootOrderIndices -Indices $new -BackupDir $script:BkDir)) { Wr 'BootOrder 写入失败（备用项可能需要在 BIOS 手动选）'; return $false }
    $rd = @(Get-BootOrderIndices)
    if ((Format-BootOrderIndices $rd) -ne (Format-BootOrderIndices $new)) { Wr 'BootOrder 回读不一致（备用项可能仍需 BIOS 手动选）'; return $false }
    Ok ('BootOrder 已排好: ' + (Format-BootOrderIndices $rd) + '（40HX Unlock 第一，Windows Direct 第二）')
  } else { Ok ('BootOrder 已符合: ' + (Format-BootOrderIndices $order)) }
  return $true
}
function Remove-RecoveryEntry {
  $entries = @(Get-AllBootEntries)
  $recs = @($entries | Where-Object { $_.Entry.Description -eq $script:RecoveryDesc })
  if ($recs.Count -eq 0) { Info '没有 Windows Direct 备用项'; return $true }
  $order = @(Get-BootOrderIndices)
  $recIdx = @($recs | ForEach-Object { [int]$_.Index })
  if ($order.Count -gt 0) {
    $new = @($order | Where-Object { $recIdx -notcontains [int]$_ })
    if ($new.Count -gt 0 -and (Format-BootOrderIndices $new) -ne (Format-BootOrderIndices $order)) {
      if (-not (Write-BootOrderIndices -Indices $new -BackupDir $script:BkDir)) { Wr 'BootOrder 更新失败 → 暂不删备用项'; return $false }
    }
  }
  $allOk = $true
  foreach ($r in $recs) {
    if (Remove-FwVar $r.Name) { Ok ('已删除备用启动项 ' + $r.Name + ' (' + $script:RecoveryDesc + ')') }
    else { Wr ('删除备用启动项 ' + $r.Name + ' 失败，可进 BIOS 手动忽略/删除'); $allOk = $false }
  }
  return $allOk
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------
Ln '============================================================' 'Cyan'
if ($Rollback) { Ln ' 旧 ReBAR + Gen3 链回滚（v3.2.0 不再部署旧链）' 'Cyan' }
else { Ln ' 旧 ReBAR + Gen3 链（部署已退役）' 'Cyan' }
Ln '============================================================' 'Cyan'
Info ('本脚本目录: ' + $script:Here)
Info ('本次日志: ' + $script:LogPath)

if (-not (Test-Admin)) { Bad '必须管理员运行（请用 恢复Gen3原引导.cmd，它会自动提权）'; Set-Rc 2 'not-admin'; exit 2 }
try {
  if (-not $Rollback) {
    $sbv = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction Stop).UEFISecureBootEnabled
    if ($sbv -eq 1) { Bad 'Secure Boot 开着：旧 ReBAR EFI 未签名，链不会执行。先在 BIOS 关闭 Secure Boot。'; Set-Rc 2 'secure-boot'; exit 2 }
  }
} catch { }
try {
  $blv = Get-BitLockerVolume -MountPoint ($env:SystemDrive + '\') -ErrorAction Stop
  if ($blv -and ([string]$blv.ProtectionStatus) -match '(?i)^(on|1)$') {
    Bad 'BitLocker 开着：改 ESP 启动文件可能触发恢复密钥。先暂停/关闭 BitLocker。'
    Set-Rc 2 'bitlocker'; exit 2
  }
} catch { }

if (-not $Rollback) {
  Bad 'v3.2.0 已内置 ReBAR 策略，旧 ReBAR 链已退役；本脚本仅保留 -Rollback 用于清理历史链。请用 恢复Gen3原引导.cmd 回滚。'
  Set-Rc 2 'retired'
  exit 2
}

if (-not $Rollback) {
  Ln ''
  Ln '---- 这会修改什么 ----' 'Yellow'
  Ln '  1) 把 ESP 上真正的 Windows Boot Manager（bootmgfw.efi）备份为 bootmgfw.efi.gen3-rebar.bak'
  Ln '  2) 把它复制为 bootwin1.efi，作为新的 Windows 启动文件'
  Ln '  3) 将旧 ReBAR EFI 的等长字符串补丁成 bootwin1.efi，并放到 bootmgfw.efi 的位置'
  Ln '  4) 新增固件启动项 "Windows Direct (no Gen3/ReBAR)" 指向 bootwin1.efi（链失败时备用）'
  Ln ''
  Ln '  引导链将变成：' 'Cyan'
  Ln '    40HX Unlock -> v3 Gen3 EFI -> 旧 ReBAR EFI -> bootwin1.efi -> Windows'
  Ln ''
  Ln '  风险与注意：' 'Yellow'
  Ln '    · 修改系统盘启动文件，链异常时可能进不了 Windows；会创建 Windows Direct 备用项。'
  Ln '    · Windows 更新可能覆盖 bootmgfw.efi，导致 ReBAR 链失效（Gen3 通常还在），需要重跑本脚本。'
  Ln '    · 旧 ReBAR 开机界面可能出现并短暂等待（旧版行为）；按任意键或等待即可。'
  Ln '    · 本脚本不改 v3 EFI，也不改算力/Gen3 设置；回滚用 恢复Gen3原引导.cmd。'
  Ln ''
  if (-not $Yes) {
    $ans = Read-Host '确认继续请输入 YES 回车，其它任意输入取消'
    if ($ans -ne 'YES') { Ln ''; Ln '已取消，什么都没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
  }
} else {
  Ln ''
  Ln '---- 回滚说明 ----' 'Yellow'
  Ln '  将恢复 bootmgfw.efi 为真正的 Windows Boot Manager，删除 bootwin1.efi 和 Windows Direct 备用项，'
  Ln '  并删除链标记；不会卸载 v3 EFI / 算力 / Gen3。'
  Ln ''
  if (-not $Yes) {
    $ans = Read-Host '确认回滚请输入 YES 回车，其它任意输入取消'
    if ($ans -ne 'YES') { Ln ''; Ln '已取消，什么都没改。' 'Yellow'; Set-Rc 0 'user-abort'; exit 0 }
  }
}

$esp = Mount-EspDiag
if (-not $esp) { Bad 'ESP 挂载失败'; Set-Rc 1 'esp-mount-failed'; exit 1 }
$failed = $false
try {
  $bootmgfw = Esp-Path $esp $script:BootmgfwPath
  $bootwin = Esp-Path $esp $script:BootwinPath
  $backup = Esp-Path $esp $script:BackupPath
  $v3 = Esp-Path $esp $script:V3EfiPath
  $marker = Esp-Path $esp $script:MarkerPath

  if ($Rollback) {
    if (-not (Test-Path -LiteralPath $bootmgfw)) { Bad ('找不到 ' + $bootmgfw); $failed = $true }
    else {
      $curSha = Get-FileSha256 $bootmgfw
      if ($curSha -eq $script:ChainSha) {
        $src = ''
        if ((Test-Path -LiteralPath $bootwin) -and (Test-RealWindowsBootManager $bootwin)) { $src = $bootwin }
        elseif ((Test-Path -LiteralPath $backup) -and (Test-RealWindowsBootManager $backup)) { $src = $backup }
        if (-not $src) { Bad '找不到可恢复的真正 Windows Boot Manager（备份/bootwin1 都不在）'; $failed = $true }
        else {
          if (-not (Copy-EfiVerified -Source $src -Destination $bootmgfw)) { $failed = $true }
          else { Ok ('已恢复 ' + $bootmgfw + ' ← ' + $src) }
        }
      } elseif (Test-RealWindowsBootManager $bootmgfw) {
        Ok '当前 bootmgfw.efi 已经是真正的 Windows Boot Manager（链可能已被 Windows 更新覆盖），不再覆盖'
      } else {
        Bad '当前 bootmgfw.efi 既不是链文件，也不是可识别的 Windows Boot Manager → 不处理'
        $failed = $true
      }
    }
    if (-not $failed -and $Rollback) {
      # 回滚分支也要改 BootOrder / 删除备用启动项，必须先加载 FwVarChain。
      if (-not (Initialize-FwAccess)) {
        Bad '无法获得固件变量访问权限（安全软件/UEFI 保护？）'
        $failed = $true
      }
    }
    if (-not $failed) {
      $recOk = Remove-RecoveryEntry
      if (-not $recOk) {
        Wr 'Windows Direct 备用项没有完全删除；保留 bootwin1.efi 以保证系统仍可启动。'
        $failed = $true
      } else {
        foreach ($p in @($bootwin, $marker)) {
          if (Test-Path -LiteralPath $p) {
            try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop; Ok ('已删除 ' + $p) } catch { Wr ('删除 ' + $p + ' 失败: ' + $_.Exception.Message) }
          }
        }
        try { if (Test-Path -LiteralPath $script:LocalMarker) { Remove-Item -LiteralPath $script:LocalMarker -Force -ErrorAction Stop } } catch { }
        Ok '回滚完成（v3 EFI / 算力 / Gen3 未动）'
      }
    }
  } else {
    # 验证 v3 已装
    $v3Sha = Get-FileSha256 $v3
    if ($v3Sha -eq 'f2fb02a6e8f8683e5709b4c92725b58cfda77d0dbf41825b89f59fe0c2e31c2f') {
    Bad ('ESP 上的 EFI 是 v3.2.0（已内置 ReBAR 策略），旧 ReBAR 链已不需要 → 请改用 一键解锁40HX.bat 选 1/2 启用 ReBAR 或选 4/5 关闭 ReBAR'); $failed = $true
  } elseif ($v3Sha -ne $script:V3Sha) { Bad ('ESP 上的 v3 Gen3 EFI 哈希不符或不存在: ' + $v3Sha + ' → 请先按当前模式重装 v3.2.0（原生 1/4，官方 2/5）'); $failed = $true }
    $chainSha = Get-FileSha256 $script:ChainFile
    if ($chainSha -ne $script:ChainSha) { Bad ('旧 ReBAR 链文件缺失或哈希不符: ' + $script:ChainFile); $failed = $true }
    if (-not (Test-Path -LiteralPath $script:CopyHelper)) { Bad ('缺少 EFI 复制校验器: ' + $script:CopyHelper); $failed = $true }
    if ($failed) { throw 'precheck' }

    if (-not (Initialize-FwAccess)) { Bad '无法获得固件变量访问权限（安全软件/UEFI 保护？）'; $failed = $true; throw 'fw' }
    $entries = @(Get-AllBootEntries)
    $main = @($entries | Where-Object { $_.Entry.Description -eq $script:MainDesc }) | Select-Object -First 1
    if (-not $main) { Bad '找不到 40HX Unlock 启动项 → 请先按当前模式重装 v3.2.0（原生 1/4，官方 2/5）'; $failed = $true; throw 'main' }
    $mainPath = Get-EntryPath $main.Entry
    if ($mainPath -notmatch '40HXUNLK\.EFI') { Bad ('40HX Unlock 启动项路径不对: ' + $mainPath); $failed = $true; throw 'mainpath' }

    $curLen = 0; $curSha = ''
    if (Test-Path -LiteralPath $bootmgfw) {
      $curLen = (Get-Item -LiteralPath $bootmgfw).Length
      $curSha = Get-FileSha256 $bootmgfw
    }
    $isReal = Test-RealWindowsBootManager $bootmgfw
    $isChain = ($curSha -eq $script:ChainSha)
    if (-not $isReal -and -not $isChain) {
      Bad ('当前 bootmgfw.efi 既不是可识别的 Windows Boot Manager，也不是旧 ReBAR 链文件（长度 ' + $curLen + '）→ 拒绝改动')
      $failed = $true; throw 'bootmgr'
    }

    if ($isReal) {
      if (-not (Copy-EfiVerified -Source $bootmgfw -Destination $backup)) { $failed = $true; throw 'backup' }
      if (-not (Copy-EfiVerified -Source $bootmgfw -Destination $bootwin)) { $failed = $true; throw 'bootwin' }
    } else {
      if (-not (Test-RealWindowsBootManager $bootwin)) {
        if ((Test-Path -LiteralPath $backup) -and (Test-RealWindowsBootManager $backup)) {
          if (-not (Copy-EfiVerified -Source $backup -Destination $bootwin)) { $failed = $true; throw 'repairbootwin' }
          Wr '检测到链已存在但 bootwin1.efi 丢失 → 已从备份恢复'
        } else {
          Bad '当前是旧 ReBAR 链，但 bootwin1.efi 不存在且备份也不可用 → 拒绝继续'
          $failed = $true; throw 'missingbootwin'
        }
      }
    }

    if ($isReal) {
      if (-not (Copy-EfiVerified -Source $script:ChainFile -Destination $bootmgfw)) { $failed = $true; throw 'chainwrite' }
      Ok ('已安装旧 ReBAR 链: ' + $bootmgfw)
    } else {
      Ok '旧 ReBAR 链已在 bootmgfw.efi，跳过文件复制'
    }
    try {
      Ensure-Dir (Split-Path -Parent $script:LocalMarker)
      [IO.File]::WriteAllText($script:LocalMarker, ('chain=' + $script:ChainSha + "`r`napplied=" + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Wr ('写本地链标记失败（不影响启动；菜单 u 可能无法自动回滚）: ' + $_.Exception.Message) }
    try {
      $mark = 'CMP40HX_REBAR_CHAIN_V1=1' + "`r`n" + 'chain=' + $script:ChainSha + "`r`n" + 'at=' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + "`r`n"
      [IO.File]::WriteAllText($marker, $mark, (New-Object System.Text.UTF8Encoding($false)))
    } catch { Wr ('写链标记失败: ' + $_.Exception.Message) }

    $recOk = Ensure-RecoveryEntry
    $script:RecoveryReady = [bool]$recOk
    if (-not $recOk) { Wr 'Windows Direct 备用入口未完全就绪（链本身已装）' }
    if (-not $failed) { Ok '旧 ReBAR + Gen3 链安装完成' }
  }
} catch {
  if ($_.Exception.Message -notin @('precheck','fw','main','mainpath','bootmgr','backup','bootwin','repairbootwin','missingbootwin','chainwrite')) {
    Bad ('脚本异常: ' + $_.Exception.Message)
  }
  if (-not $failed) { $failed = $true }
} finally {
  $dm = Dismount-EspDiag
  if (-not $dm -or $script:EspLeak) { Bad 'ESP 盘符未能干净卸载（请手动 mountvol 检查）'; $failed = $true }
}

if ($failed) {
  Ln ''
  Ln '未完成（见上面 [失败] 行）。' 'Red'
  Set-Rc 1 $(if ($Rollback) { 'rollback-failed' } else { 'install-failed' })
  exit 1
}

Ln ''
if ($Rollback) {
  Ln '==== 回滚完成 ====' 'Green'
  Ln '现在 Windows Boot Manager 已恢复；完全关机再开机即可（这次是普通重启也行，但用关机最稳）。'
} else {
  Ln '==== 完成：现在请【完全关机】再开机（不是重启）====' 'Cyan'
  Ln '  正常链：40HX Unlock（v3 Gen3） -> 旧 ReBAR EFI -> bootwin1.efi（Windows）'
  Ln '  开机时旧 ReBAR 界面可能出现或短暂等待，按任意键/等待均可。'
  Ln '  进 Windows 后等约 15 秒，再双击 解锁状态检查.bat 复核 BAR1 = 8192 MiB。'
  if ($script:RecoveryReady) {
    Ln '  如果链启动失败：进 BIOS 启动菜单选择 "Windows Direct (no Gen3/ReBAR)"。'
  } else {
    Ln '  [注意] Windows Direct 备用项没有完全就绪：链启动失败时需要 Windows 安装/恢复 U 盘。'
  }
  Ln '  Windows 更新后若 ReBAR 再次消失，请用 一键解锁40HX.bat 选 1/2 重新启用（旧链部署已退役）。'
  Ln '  回滚：双击 恢复Gen3原引导.cmd。'
}
Ln ('日志: ' + $script:LogPath) 'Cyan'
Set-Rc 0 $(if ($Rollback) { 'rollback-done' } else { 'installed' })
exit 0
