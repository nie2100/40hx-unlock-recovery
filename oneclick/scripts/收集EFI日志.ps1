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

  foreach ($rel in @('\40hx_log.txt','\EFI\40HX\GEN3.CFG','\EFI\40HX\REBAR.CFG','\EFI\40HX\REBAR-CHAIN.CFG','\EFI\40HX\DEVID.CFG','\EFI\40HX\DISPLAY.CFG')) {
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
  Add-Hash $esp '\EFI\40HX\DISPLAY.CFG'
  Add-Hash $esp '\EFI\Boot\bootx64.efi.40hx.bak'
  Add-Hash $esp '\EFI\Boot\bootx64.efi.pre-merge.bak'
  Add-Hash $esp '\EFI\40HX\40HXUNLK.EFI.pre-merge.bak'
  $pkgEfi = Join-Path $script:Here 'payload\gen3\files\40HXUNLK.EFI'
  if (Test-Path -LiteralPath $pkgEfi) {
    try {
      $ph = (Get-FileHash -LiteralPath $pkgEfi -Algorithm SHA256).Hash.ToLower()
      [void]$hashLines.Add(('EXPECTED  v3.2.1  {0}  payload\gen3\files\40HXUNLK.EFI' -f $ph))
    } catch { }
  }
  $hashLines | Set-Content -LiteralPath (Join-Path $dest 'hashes.txt') -Encoding UTF8

  try {
    $listing = Get-ChildItem -LiteralPath (Esp-Path $esp '\EFI\40HX') -Force -Recurse -ErrorAction SilentlyContinue |
      Select-Object FullName,Length,LastWriteTime
    $listing | Format-Table -AutoSize | Out-String | Set-Content -LiteralPath (Join-Path $dest 'ESP-EFI-40HX-listing.txt') -Encoding UTF8
  } catch { }

  $inst = Join-Path $script:Here 'payload\gen3\40HXInstaller.exe'
  if (Test-Path -LiteralPath $inst) {
    Say '[*] 运行 40HXInstaller.exe -status -lang en ...' Yellow
    $stTxt = ''
    $stTmp = Join-Path $env:TEMP ('40hx_collect_status_' + $PID + '.txt')
    try { Remove-Item -LiteralPath $stTmp -Force -ErrorAction SilentlyContinue } catch { }
    try {
      # 安装器默认把 stdout 重定向到 %TEMP%\40HX_installer.log，直接捕获会得到空文件；用 -log 指定输出文件再读。
      $pst = Start-Process -FilePath $inst -ArgumentList @('-elevated', '-status', '-lang', 'en', '-log', ('"' + $stTmp + '"')) -PassThru -WindowStyle Hidden -WorkingDirectory (Split-Path -Parent $inst) -ErrorAction Stop
      if (-not $pst.WaitForExit(120000)) { try { $pst.Kill() } catch { } }
      if (Test-Path -LiteralPath $stTmp) { $stTxt = [IO.File]::ReadAllText($stTmp, [Text.Encoding]::UTF8) }
    } catch { $stTxt = 'ERROR: ' + $_.Exception.Message }
    if (-not $stTxt.Trim()) { $stTxt = '（-status 无输出：可能 NVIDIA 驱动未加载或 40HXInstaller 无法枚举 GPU；见 driver.txt）' }
    $stTxt | Set-Content -LiteralPath (Join-Path $dest '40HX-status.txt') -Encoding UTF8
    try { Remove-Item -LiteralPath $stTmp -Force -ErrorAction SilentlyContinue } catch { }
    Say '[OK] 已保存 40HX-status.txt' Green
  }

  # -display-status 会自行挂载 ESP；先卸载采集器已挂载的 ESP，避免出现 Cannot mount the ESP。
  $espDismounted = Dismount-EspDiag
  if (-not $espDismounted) { Say '[注意] 采集器未能先卸载 ESP，display-status 可能无法挂载' Yellow }

  # 上游 v3.2.1 显示自检（只读；需管理员/已装驱动）。-silent 避免未启用显示时弹出模态框。
  $dispStatusDest = Join-Path $dest 'display-status.txt'
  try {
    if (-not (Test-Path -LiteralPath $inst)) {
      'ERROR: 缺少 payload\gen3\40HXInstaller.exe，未运行 -display-status。' | Set-Content -LiteralPath $dispStatusDest -Encoding UTF8
      Say '[注意] 缺少安装器，未采集 display-status.txt' Yellow
    } else {
      $dlog = Join-Path $env:TEMP ('40hx_collect_display_' + $PID + '.txt')
      try { Remove-Item -LiteralPath $dlog -Force -ErrorAction SilentlyContinue } catch { }
      $dp = Start-Process -FilePath $inst -ArgumentList @('-elevated', '-display-status', '-lang', 'en', '-silent', '-log', ('"' + $dlog + '"')) -PassThru -WindowStyle Hidden -WorkingDirectory (Split-Path -Parent $inst) -ErrorAction Stop
      $dTimedOut = $false
      if (-not $dp.WaitForExit(120000)) { $dTimedOut = $true; try { $dp.Kill() } catch { } }
      $dCode = if ($dTimedOut) { 'timeout' } else { [string]$dp.ExitCode }
      $dout = ''
      if (Test-Path -LiteralPath $dlog) { try { $dout = [IO.File]::ReadAllText($dlog, [Text.Encoding]::UTF8) } catch { } }
      if (-not $dout.Trim()) { $dout = '（-display-status 无输出：可能 NVIDIA 驱动未就绪、显示输出未启用，或安装器无法枚举显示设备）' }
      (('exit=' + $dCode + ' timedOut=' + $dTimedOut) + [Environment]::NewLine + $dout) | Set-Content -LiteralPath $dispStatusDest -Encoding UTF8
      Say ('[OK] 已保存 display-status.txt（exit=' + $dCode + '）') Green
      try { Remove-Item -LiteralPath $dlog -Force -ErrorAction SilentlyContinue } catch { }
    }
  } catch {
    try { ('ERROR: ' + $_.Exception.Message) | Set-Content -LiteralPath $dispStatusDest -Encoding UTF8 } catch { }
    Say ('[注意] display-status 失败: ' + $_.Exception.Message) Yellow
  }

  # Windows 侧驱动/任务证据（驱动没起来时，-status 可能读不到真实 SS0/PCIe）
  try {
    $diag = New-Object System.Collections.ArrayList
    [void]$diag.Add('==== ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ====')
    $smiExe = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    [void]$diag.Add('nvidia-smi: ' + $(if (Test-Path -LiteralPath $smiExe) { $smiExe } else { 'MISSING' }))
    if (Test-Path -LiteralPath $smiExe) {
      try {
        $smiOutTxt = (& $smiExe '--query-gpu=name,driver_version' '--format=csv,noheader' 2>&1 | Out-String)
        [void]$diag.Add('--- nvidia-smi --query-gpu=name,driver_version ---')
        [void]$diag.Add($smiOutTxt.Trim())
      } catch { [void]$diag.Add('nvidia-smi 失败: ' + $_.Exception.Message) }
    }
    [void]$diag.Add('--- sc query nvlddmkm ---')
    try { [void]$diag.Add(((& sc.exe query nvlddmkm 2>&1 | Out-String).Trim())) } catch { [void]$diag.Add('sc 失败: ' + $_.Exception.Message) }
    [void]$diag.Add('--- 40HX PnP 设备 ---')
    try {
      $foundDev = $false
      foreach ($d in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_(1F0B|1F06|1F07)' })) {
        $foundDev = $true
        $pc = ''
        try { $pc = [string]((Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue).Data) } catch { }
        [void]$diag.Add(('{0} | status={1} | problem={2} | {3}' -f $d.InstanceId, $d.Status, $pc, $d.FriendlyName))
      }
      if (-not $foundDev) { [void]$diag.Add('没有匹配到 VEN_10DE&DEV_(1F0B|1F06|1F07) 的 PnP 设备') }
    } catch { [void]$diag.Add('PnP 查询失败: ' + $_.Exception.Message) }
    [void]$diag.Add('--- Win32_VideoController ---')
    try {
      foreach ($v in @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)) { [void]$diag.Add(('{0} | driver={1} | {2}' -f $v.Name, $v.DriverVersion, $v.PNPDeviceID)) }
    } catch { }
    $diag | Set-Content -LiteralPath (Join-Path $dest 'driver.txt') -Encoding UTF8
    Say '[OK] 已保存 driver.txt（nvidia-smi / nvlddmkm / PnP / 显示适配器）' Green
  } catch { Say ('[注意] 采集驱动信息失败: ' + $_.Exception.Message) Yellow }

  try {
    $taskLines = @()
    $t = Get-ScheduledTask -TaskName '40HX PCIe Gen3 Bring-up' -ErrorAction SilentlyContinue
    if ($t) {
      $taskLines += ('Task: ' + $t.TaskName + ' | State=' + $t.State)
      $inf = Get-ScheduledTaskInfo -TaskName '40HX PCIe Gen3 Bring-up' -ErrorAction SilentlyContinue
      if ($inf) { $taskLines += ('LastRunTime=' + $inf.LastRunTime + ' | LastTaskResult=' + $inf.LastTaskResult + ' | NextRunTime=' + $inf.NextRunTime) }
    } else { $taskLines += 'Task 40HX PCIe Gen3 Bring-up: NOT FOUND' }
    $taskLines | Set-Content -LiteralPath (Join-Path $dest 'Gen3-task.txt') -Encoding UTF8
  } catch { }

  foreach ($extra in @(
      @($env:ProgramData, '40HXUnlock\gen3_status.txt', 'gen3_status.txt'),
      @($env:TEMP, '40HX_installer.log', '40HX_installer.log'))) {
    try {
      $p = Join-Path $extra[0] $extra[1]
      if (Test-Path -LiteralPath $p) {
        Copy-Item -LiteralPath $p -Destination (Join-Path $dest $extra[2]) -Force -ErrorAction SilentlyContinue
        Say ('[OK] 拷出 ' + $extra[1]) Green
      }
    } catch { }
  }

  $packageLogs = Join-Path $script:Here 'logs'
  if (Test-Path -LiteralPath $packageLogs) {
    $sel = @(Get-ChildItem -LiteralPath $packageLogs -File -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match '^(Gen3-|ReBAR-Chain-|40HX-GSP|显示补丁迁移-|Display-|显示VBIOS生成-)' } |
      Sort-Object LastWriteTime -Descending | Select-Object -First 10)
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
Say '请把上面的 zip（或目录）发回。重点文件是 EFI_40HX_LOGS 里的最新日志、40hx_log.txt、hashes.txt、driver.txt、40HX-status.txt、Gen3-task.txt、display-status.txt。' Cyan
exit 0
