#Requires -Version 5.1
# 部署合并版 EFI：v3 算力/Gen3 + ReBAR 在 Gen3 的 XVE/PLM 窗口内完成 + v3.1.5 +2 SM/RT core + 7-Gate 显示。
# 不会走旧完整 ReBAR EFI。部署前会回滚旧的“v3 -> 旧 ReBAR”链。
# 用法：
#   启用合并Gen3-ReBAR.cmd          部署
#   恢复合并前EFI.cmd              恢复部署前的 v3 EFI
param([switch]$Restore, [switch]$Yes)

$ErrorActionPreference = 'Continue'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Here = Split-Path -Parent $script:ScriptDir
$script:CustomEfi = Join-Path $script:Here 'payload\gen3-custom\40HXUNLK.EFI'
$script:CopyHelper = Join-Path $script:Here 'payload\gen3-custom\copy_efi_verified.ps1'
$script:ChainScript = Join-Path $script:ScriptDir '启用旧ReBAR-Gen3.ps1'
$script:CustomSha = 'eb73d5ddcbb48e4f0b9f9e72e8f1f4269864340378491848dea2d16bc6b2652b'
$script:LocalChain = Join-Path $script:Here 'state\rebar-chain.applied'
$script:LocalMerged = Join-Path $script:Here 'state\merged-efi.applied'
$script:Efi40 = '\EFI\40HX\40HXUNLK.EFI'
$script:Bootx64 = '\EFI\Boot\bootx64.efi'
$script:Pre40 = '\EFI\40HX\40HXUNLK.EFI.pre-merge.bak'
$script:PreBoot = '\EFI\Boot\bootx64.efi.pre-merge.bak'
$script:Gen3Cfg = '\EFI\40HX\GEN3.CFG'
$script:ReBarCfg = '\EFI\40HX\REBAR.CFG'
$script:EspRoot = $null; $script:EspPart = $null; $script:EspPreMounted = $false; $script:EspLeak = $false

function Say([string]$T, [string]$C='Gray') { Write-Host $T -ForegroundColor $C }
function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}
function Get-Sha([string]$P) { if ($P -and (Test-Path -LiteralPath $P)) { try { return (Get-FileHash -LiteralPath $P -Algorithm SHA256).Hash.ToLower() } catch { } }; return '' }
function Get-MainBootGuid {
  try { $out = (& bcdedit.exe /enum firmware 2>&1 | Out-String) } catch { return '' }
  foreach ($blk in ($out -split '\r?\n\r?\n')) {
    if ($blk -match 'description\s+40HX Unlock' -and $blk -match '\{([0-9a-fA-F-]{36})\}') {
      return $Matches[1].ToLowerInvariant()
    }
  }
  return ''
}
function Set-RebarLoadOption {
  $guid = Get-MainBootGuid
  if (-not $guid) {
    Say '[失败] 找不到 40HX Unlock 启动项；请先按当前模式安装 v317（原生 1/4，官方 2/5）再手动部署' Red
    return $false
  }
  $value = '40HXUNLK.EFI --experimental-rebar'
  $out = (& bcdedit.exe /set "{$guid}" loadoptions $value 2>&1 | Out-String)
  if ($LASTEXITCODE -ne 0) {
    Say ('[失败] 写入 40HX Unlock 启动项 loadoptions 失败: ' + $out.Trim()) Red
    return $false
  }
  $check = (& bcdedit.exe /enum "{$guid}" 2>&1 | Out-String)
  $pattern = '(?im)^\s*loadoptions\s+' + [regex]::Escape($value) + '\s*$'
  if ($check -notmatch $pattern) {
    Say '[失败] loadoptions 回读不一致（ReBAR 可能仍被 norebar 屏蔽）' Red
    return $false
  }
  Say ('[OK] 40HX Unlock loadoptions 已启用 ReBAR: ' + $value) Green
  return $true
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
  if (-not $script:EspPart) { Say '[失败] 定位不到 ESP' Red; return $null }
  $wantGuid = ([string]$script:EspPart.Guid).Trim('{', '}').ToLower()
  if (-not $wantGuid) { Say '[失败] ESP GUID 读不到' Red; return $null }
  $letters = @('Y','X','W','V','U','T','S','R','Q','P','O','N','M','L','K')
  foreach ($dl in $letters) {
    if ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft'))) {
      $got = Get-EspVolumeGuid ($dl + ':')
      if ($got -eq $wantGuid) { $script:EspRoot = $dl + ':'; $script:EspPreMounted = $true; return $script:EspRoot }
    }
  }
  foreach ($dl in $letters) {
    if (Test-Path ($dl + ':\')) { continue }
    $null = (mountvol ($dl + ':') /S 2>&1)
    if (-not ((Test-Path ($dl + ':\EFI\Boot')) -or (Test-Path ($dl + ':\EFI\Microsoft')))) {
      if (Test-Path ($dl + ':\')) { if (-not (Remove-EspLetter ($dl + ':'))) { $script:EspLeak = $true } }
      continue
    }
    $got = Get-EspVolumeGuid ($dl + ':')
    if ($got -ne $wantGuid) {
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
  if (-not $script:EspPreMounted) { if (-not (Remove-EspLetter $script:EspRoot)) { $ok = $false } }
  $script:EspRoot = $null; $script:EspPreMounted = $false
  return $ok
}
function Esp-Path { param([string]$Root, [string]$Rel) return (Join-Path $Root $Rel.TrimStart('\')) }
function Test-RealWindowsBootManager {
  param([string]$Path)
  try {
    $it = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($it.Length -le 500000) { return $false }
    $u = [Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($Path))
    return ($u -match 'Windows Boot Manager')
  } catch { return $false }
}
function Copy-EfiVerified {
  param([string]$Source, [string]$Destination)
  if (-not (Test-Path -LiteralPath $script:CopyHelper)) { Say ('[失败] 缺少 ' + $script:CopyHelper) Red; return $false }
  $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $out = (& $ps -NoProfile -ExecutionPolicy Bypass -File $script:CopyHelper -Source $Source -Destination $Destination 2>&1 | Out-String)
  if ($LASTEXITCODE -ne 0) { Say ('[失败] EFI 复制失败: ' + $out.Trim()) Red; return $false }
  if ((Get-Sha $Destination) -ne (Get-Sha $Source)) { Say ('[失败] 复制后哈希不一致: ' + $Destination) Red; return $false }
  return $true
}
function Invoke-ChainRollbackIfNeeded {
  if (-not (Test-Path -LiteralPath $script:LocalChain)) { return $true }
  if (-not (Test-Path -LiteralPath $script:ChainScript)) { Say '[失败] 有旧 ReBAR 链标记但缺少链脚本' Red; return $false }
  Say '[*] 先回滚旧 ReBAR 链（恢复原生 Windows Boot Manager）...' Yellow
  $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  & $ps -NoProfile -ExecutionPolicy Bypass -File $script:ChainScript -Rollback -Yes
  if ($LASTEXITCODE -ne 0) { Say '[失败] 旧 ReBAR 链回滚失败' Red; return $false }
  return $true
}

Say '============================================================' Cyan
Say ' 启用合并 Gen3 + ReBAR EFI（单 EFI：Gen3 XVE 策略后、PLM 关门前后 ReBAR）' Cyan
Say '============================================================' Cyan
if (-not (Test-Admin)) { Say '[失败] 必须管理员运行' Red; exit 2 }
try {
  $sb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction Stop).UEFISecureBootEnabled
  if ($sb -eq 1) { Say '[失败] Secure Boot 开着，未签名自定义 EFI 不会执行。' Red; exit 2 }
} catch { }
try {
  $bl = Get-BitLockerVolume -MountPoint ($env:SystemDrive + '\') -ErrorAction Stop
  if ($bl -and ([string]$bl.ProtectionStatus) -match '(?i)^(on|1)$') { Say '[失败] BitLocker 开着；先暂停/关闭 BitLocker 再改 ESP。' Red; exit 2 }
} catch { }

if ($Restore) {
  Say '模式：恢复合并前的 v3 EFI' Yellow
  if (-not $Yes) {
    $a = Read-Host '确认恢复请输入 YES'
    if ($a -ne 'YES') { Say '已取消。' Yellow; exit 0 }
  }
  if (-not (Invoke-ChainRollbackIfNeeded)) { exit 1 }
  $esp = Mount-EspDiag
  if (-not $esp) { exit 1 }
  $failed = $false
  try {
    $efi40 = Esp-Path $esp $script:Efi40
    $bootx = Esp-Path $esp $script:Bootx64
    $pre40 = Esp-Path $esp $script:Pre40
    $preBoot = Esp-Path $esp $script:PreBoot
    $customSha = Get-Sha $script:CustomEfi
    $cur40 = Get-Sha $efi40
    $curBoot = Get-Sha $bootx
    if ((Test-Path -LiteralPath $pre40) -and ($cur40 -ne (Get-Sha $pre40))) {
      if (-not (Copy-EfiVerified -Source $pre40 -Destination $efi40)) { $failed = $true }
      else { Say ('[OK] 恢复 ' + $efi40) Green }
    } elseif ($cur40 -eq $customSha) {
      Say '[注意] 没有 .pre-merge.bak，无法恢复原版 40HXUNLK.EFI（自定义 EFI 仍保留）' Yellow
      $failed = $true
    }
    if ((Test-Path -LiteralPath $preBoot) -and ($curBoot -ne (Get-Sha $preBoot))) {
      if (-not (Copy-EfiVerified -Source $preBoot -Destination $bootx)) { $failed = $true }
      else { Say ('[OK] 恢复 ' + $bootx) Green }
    }
    if (-not $failed) {
      if (Test-Path -LiteralPath $script:LocalMerged) { Remove-Item -LiteralPath $script:LocalMerged -Force -ErrorAction SilentlyContinue }
      Say '[OK] 已恢复部署前 v3 EFI（旧 ReBAR 链未恢复；需要时再运行 启用旧ReBAR-Gen3.cmd，已不在主菜单）。' Green
    }
  } finally {
    if (-not (Dismount-EspDiag) -or $script:EspLeak) { Say '[注意] ESP 未干净卸载' Yellow }
  }
  if ($failed) { exit 1 }
  exit 0
}

Say '模式：部署合并 EFI' Yellow
if (-not (Test-Path -LiteralPath $script:CustomEfi)) { Say ('[失败] 缺少 ' + $script:CustomEfi) Red; exit 1 }
if ((Get-Sha $script:CustomEfi) -ne $script:CustomSha) { Say '[失败] 合并 EFI 哈希不符，拒绝部署' Red; exit 1 }
$mergedMarker = ''
if (Test-Path -LiteralPath $script:LocalMerged) {
  $mline = @(Get-Content -LiteralPath $script:LocalMerged -ErrorAction SilentlyContinue | Where-Object { $_ -match '^merged=' } | Select-Object -First 1)
  if ($mline.Count -gt 0) { $mergedMarker = ([string]$mline[0] -replace '^merged=', '').Trim() }
}
if ($mergedMarker -eq $script:CustomSha) { Say '[注意] 看起来已部署过同一版本。' Yellow }
if (-not $Yes) {
  Say '  这会：回滚旧 ReBAR 链 -> 备份原 v3 EFI -> 部署新的合并 EFI 到 40HXUNLK.EFI 和 bootx64.efi。' Yellow
  Say '  不动 v3 的 Gen3/REBAR 任务和注册表；会写 GEN3.CFG=1、REBAR.CFG=1，并启用 40HX Unlock 启动项的 ReBAR loadoptions。' Yellow
  $a = Read-Host '确认部署请输入 YES'
  if ($a -ne 'YES') { Say '已取消。' Yellow; exit 0 }
}
if (-not (Invoke-ChainRollbackIfNeeded)) { exit 1 }
$esp = Mount-EspDiag
if (-not $esp) { exit 1 }
$failed = $false
try {
  $efi40 = Esp-Path $esp $script:Efi40
  $bootx = Esp-Path $esp $script:Bootx64
  $pre40 = Esp-Path $esp $script:Pre40
  $preBoot = Esp-Path $esp $script:PreBoot
  $bootmgr = Esp-Path $esp '\EFI\Microsoft\Boot\bootmgfw.efi'
  if (-not (Test-RealWindowsBootManager $bootmgr)) {
    Say '[失败] bootmgfw.efi 不是原生 Windows Boot Manager（旧链可能还没回滚）' Red
    $failed = $true
  }
  if (-not (Test-Path -LiteralPath $efi40)) { Say ('[失败] 找不到 ' + $efi40) Red; $failed = $true }
  if (-not $failed) {
    if (-not (Test-Path -LiteralPath $pre40)) {
      if ((Get-Sha $efi40) -ne $script:CustomSha) {
        if (-not (Copy-EfiVerified -Source $efi40 -Destination $pre40)) { $failed = $true }
        else { Say ('[OK] 备份原 v3 EFI: ' + $pre40) Green }
      } else { Say '[注意] 之前已部署自定义 EFI，但没有 .pre-merge.bak（无法恢复原版）' Yellow }
    }
    if (-not $failed -and -not (Test-Path -LiteralPath $preBoot)) {
      if ((Get-Sha $bootx) -ne $script:CustomSha) {
        if (-not (Copy-EfiVerified -Source $bootx -Destination $preBoot)) { $failed = $true }
        else { Say ('[OK] 备份原 bootx64: ' + $preBoot) Green }
      }
    }
  }
  if (-not $failed) {
    if (-not (Copy-EfiVerified -Source $script:CustomEfi -Destination $efi40)) { $failed = $true }
    if (-not $failed) { Say ('[OK] 已部署 ' + $efi40) Green }
  }
  if (-not $failed) {
    if (-not (Copy-EfiVerified -Source $script:CustomEfi -Destination $bootx)) { $failed = $true }
    if (-not $failed) { Say ('[OK] 已部署 ' + $bootx) Green }
  }
  if (-not $failed) {
    try {
      [IO.File]::WriteAllText((Esp-Path $esp $script:Gen3Cfg), 'CMP40HX_GEN3_V1=1' + "`n", (New-Object System.Text.UTF8Encoding($false)))
      [IO.File]::WriteAllText((Esp-Path $esp $script:ReBarCfg), 'CMP40HX_REBAR_V1=1' + "`n", (New-Object System.Text.UTF8Encoding($false)))
      Say '[OK] GEN3.CFG=1、REBAR.CFG=1 已写入' Green
    } catch { Say ('[注意] 写配置失败: ' + $_.Exception.Message) Yellow; $failed = $true }
  }
  if (-not $failed) {
    # 官方安装器选 1/4（不启用 ReBAR）时会写 loadoptions=norebar，它会覆盖 REBAR.CFG=1；
    # 合并版必须在 BCD 里清掉 norebar，显式开启 ReBAR 才会真正执行。
    if (-not (Set-RebarLoadOption)) { $failed = $true }
  }
  if (-not $failed) {
    try {
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $script:LocalMerged) | Out-Null
      [IO.File]::WriteAllText($script:LocalMerged, ('merged=' + $script:CustomSha + "`r`napplied=" + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
    Say '[OK] 合并 EFI 部署完成' Green
  }
} finally {
  if (-not (Dismount-EspDiag) -or $script:EspLeak) { Say '[注意] ESP 未干净卸载' Yellow }
}
if ($failed) { Say '[失败] 部署未完成（见上面）。' Red; exit 1 }
Say ''
Say '现在请【完全关机】再开机，不是重启。' Cyan
Say '开机跑码完后进 Windows，等约 15 秒，再运行 解锁状态检查.bat。' Cyan
Say '期望：PCIe Gen3 x16 + BAR1 8192 MiB。' Cyan
Say '如果 ReBAR 仍失败，请运行 收集EFI日志.cmd 并把新日志发回。' Yellow
Say '回退：恢复合并前EFI.cmd；旧链需要时再运行 启用旧ReBAR-Gen3.cmd（已不在菜单）。' Yellow
exit 0
