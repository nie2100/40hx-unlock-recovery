#Requires -Version 5.1
# 收集 ESP 上的 v3 Rust EFI 日志 / 旧 ReBAR 日志 / 配置和引导文件哈希。
# 只读拷出，不改 ESP。需要管理员。
param([switch]$NoZip)

$ErrorActionPreference = 'Continue'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$script:EspRoot = $null
$script:EspPart = $null
$script:EspPreMounted = $false
$script:EspLeak = $false

function Say([string]$T, [string]$C='Gray') { Write-Host $T -ForegroundColor $C }
function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}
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
  if (-not $script:EspPart) { Say '[失败] 定位不到系统盘 ESP 分区' 'Red'; return $null }
  $wantGuid = ([string]$script:EspPart.Guid).Trim('{', '}').ToLower()
  if (-not $wantGuid) { Say '[失败] 系统盘 ESP 分区 GUID 读不到' 'Red'; return $null }
  $letters = @('Y','X','W','V','U','T','S','R','Q','P','O','N','M','L','K')
  foreach ($dl in $letters) {
    if ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft'))) {
      $gotGuid = Get-EspVolumeGuid ($dl + ':')
      if ($gotGuid -eq $wantGuid) { $script:EspRoot = $dl + ':'; $script:EspPreMounted = $true; return $script:EspRoot }
    }
  }
  foreach ($dl in $letters) {
    if (Test-Path ($dl + ':\')) { continue }
    $null = (mountvol ($dl + ':') /S 2>&1)
    if (-not ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft')))) {
      if (Test-Path ($dl + ':\')) {
        if (-not (Remove-EspLetter ($dl + ':'))) { $script:EspLeak = $true }
      }
      continue
    }
    $gotGuid = Get-EspVolumeGuid ($dl + ':')
    if ($gotGuid -ne $wantGuid) {
      if (-not (Remove-EspLetter ($dl + ':'))) { $script:EspLeak = $true }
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
    if (-not (Remove-EspLetter $script:EspRoot)) { $ok = $false }
  }
  $script:EspRoot = $null; $script:EspPreMounted = $false
  return $ok
}
function Esp-Path { param([string]$Root, [string]$Rel) return (Join-Path $Root $Rel.TrimStart('\')) }

Say '============================================================' Cyan
Say ' 收集 EFI 启动日志（只读，不改 ESP）' Cyan
Say '============================================================' Cyan
if (-not (Test-Admin)) { Say '[失败] 必须管理员运行' Red; exit 2 }

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$dest = Join-Path $script:Here ('logs\ESP-' + $stamp)
New-Item -ItemType Directory -Force -Path $dest | Out-Null
$hashLines = New-Object System.Collections.ArrayList
function Add-Hash([string]$EspRoot, [string]$Rel) {
  $p = Esp-Path $EspRoot $Rel
  if (Test-Path -LiteralPath $p) {
    try {
      $it = Get-Item -LiteralPath $p
      $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower()
      [void]$hashLines.Add(('{0}  {1}  bytes={2}  mtime={3}' -f $h, $Rel, $it.Length, $it.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))
    } catch { [void]$hashLines.Add(('ERROR {0}: {1}' -f $Rel, $_.Exception.Message)) }
  } else { [void]$hashLines.Add(('MISSING {0}' -f $Rel)) }
}

$esp = Mount-EspDiag
if (-not $esp) { Say '[失败] ESP 挂载失败' Red; exit 1 }
try {
  $logsSrc = Esp-Path $esp '\EFI\40HX\LOGS'
  if (Test-Path -LiteralPath $logsSrc) {
    Copy-Item -LiteralPath $logsSrc -Destination (Join-Path $dest 'EFI_40HX_LOGS') -Recurse -Force -ErrorAction SilentlyContinue
    Say ('[OK] 拷出 Rust EFI 日志: ' + $logsSrc) Green
  } else { Say '[注意] ESP 上没有 \EFI\40HX\LOGS 目录' Yellow }

  foreach ($rel in @('\40hx_log.txt','\EFI\40HX\GEN3.CFG','\EFI\40HX\REBAR.CFG','\EFI\40HX\REBAR-CHAIN.CFG','\EFI\40HX\DEVID.CFG')) {
    $src = Esp-Path $esp $rel
    if (Test-Path -LiteralPath $src) {
      $name = $rel.TrimStart('\').Replace('\','_')
      Copy-Item -LiteralPath $src -Destination (Join-Path $dest $name) -Force -ErrorAction SilentlyContinue
      Say ('[OK] 拷出 ' + $rel) Green
    }
  }

  Add-Hash $esp '\EFI\40HX\40HXUNLK.EFI'
  Add-Hash $esp '\EFI\40HX\40HXUNLK-REBAR.EFI'
  Add-Hash $esp '\EFI\Boot\bootx64.efi'
  Add-Hash $esp '\EFI\Microsoft\Boot\bootmgfw.efi'
  Add-Hash $esp '\EFI\Microsoft\Boot\bootwin1.efi'
  Add-Hash $esp '\EFI\Microsoft\Boot\bootmgfw.efi.gen3-rebar.bak'
  Add-Hash $esp '\EFI\40HX\GEN3.CFG'
  Add-Hash $esp '\EFI\40HX\REBAR.CFG'
  Add-Hash $esp '\EFI\40HX\DEVID.CFG'
  $hashLines | Set-Content -LiteralPath (Join-Path $dest 'hashes.txt') -Encoding UTF8

  try {
    $listing = Get-ChildItem -LiteralPath (Esp-Path $esp '\EFI\40HX') -Force -Recurse -ErrorAction SilentlyContinue |
      Select-Object FullName,Length,LastWriteTime
    $listing | Format-Table -AutoSize | Out-String | Set-Content -LiteralPath (Join-Path $dest 'ESP-EFI-40HX-listing.txt') -Encoding UTF8
  } catch { }

  $inst = Join-Path $script:Here 'payload\gen3\40HXInstaller.exe'
  if (Test-Path -LiteralPath $inst) {
    Say '[*] 运行 40HXInstaller.exe -status -lang en ...' Yellow
    try {
      $st = (& $inst -status -lang en 2>&1 | Out-String)
      $st | Set-Content -LiteralPath (Join-Path $dest '40HX-status.txt') -Encoding UTF8
      Say '[OK] 已保存 40HX-status.txt' Green
    } catch { Say ('[注意] 运行 status 失败: ' + $_.Exception.Message) Yellow }
  }

  $packageLogs = Join-Path $script:Here 'logs'
  if (Test-Path -LiteralPath $packageLogs) {
    $sel = @(Get-ChildItem -LiteralPath $packageLogs -File -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match '^(Gen3-|ReBAR-Chain-|40HX-GSP)' } |
      Sort-Object LastWriteTime -Descending | Select-Object -First 6)
    $localDest = Join-Path $dest 'package-latest-logs'
    New-Item -ItemType Directory -Force -Path $localDest | Out-Null
    foreach ($it in $sel) { Copy-Item -LiteralPath $it.FullName -Destination (Join-Path $localDest $it.Name) -Force -ErrorAction SilentlyContinue }
  }
} finally {
  $dm = Dismount-EspDiag
  if (-not $dm -or $script:EspLeak) { Say '[注意] ESP 盘符未能干净卸载，请手动检查' Yellow }
}

$zip = $dest + '.zip'
if (-not $NoZip) {
  try {
    Compress-Archive -Path $dest -DestinationPath $zip -Force
    Say ('[OK] 日志包: ' + $zip) Green
  } catch { Say ('[注意] 压缩失败（不影响已拷出的目录）: ' + $_.Exception.Message) Yellow }
}
Say ('[OK] 目录: ' + $dest) Green
Say ''
Say '请把上面的 zip（或目录）发回。重点文件是 EFI_40HX_LOGS 里的最新日志、40hx_log.txt、hashes.txt。' Cyan
exit 0
