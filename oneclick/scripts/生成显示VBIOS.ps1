#Requires -Version 5.1
# =============================================================================
# 生成显示VBIOS.ps1 —— 把用户自己的原版 ASUS CMP 40HX VBIOS 生成 V20 / V19 / V17 / V16
#   · PowerShell 移植自：
#     https://github.com/cat3399/cmp40hx-display-unlock/blob/main/poc/vbios/patch_vbios.py
#     原脚本 Copyright (c) 2026 cat3399 and contributors，MIT License
#     移植部分 Copyright (c) 2026 nie2100，MIT License
#     完整 MIT 许可见本包根目录 LICENSE 与 payload\vbios\LICENSE。
#   · 只用于 Windows 显示类键的 vbios 软件覆盖，不刷写显卡 SPI；不要写回 SPI。
#   · 输入既可以是 327168 字节的 VBIOS 镜像，也可以是从 40HX 备份出的 1047040 字节
#     整颗闪存镜像（自动取 0x28600 起的 327168 字节）。
# =============================================================================
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$InputPath,
  [Parameter(Mandatory = $true)][string]$OutputPath,
  [ValidateSet('v20', 'v19', 'v17', 'v16')][string]$PatchProfile = 'v19',
  [switch]$PureDvid
)

$ErrorActionPreference = 'Stop'
$script:ExpectedLen = 0x4FE00
$script:FlashLen = 0xFFA00
$script:FlashImageOffset = 0x28600
$script:ExpectedStockSha256 = '980b52f4220b63acab1f8d34ef018157c16a293402711a6a98cebf215ea9a7b4'
$script:ExpectedStock2Sha256 = 'da1bf8b337ccf3a45228dd22b2e6576adf3940f598bf2c9acf191c53acfb5981'
$script:ExpectedV17Sha256 = '6cf7c283cc58fcd564076a9f3056d0814d0e6f75c3431ab71ff6cd76ff32643a'
$script:ExpectedV19Sha256 = '81b9af9d0d860b66f79e5df75854c1108fdf2ee7aac9b23f48e3feadc4146871'
$script:ExpectedV19Variant2Sha256 = '50e310d56d1f249a03dba95efca9d975a204f565e93be4a88ac7c0c221fcbd16'

function Get-Sha256Hex([byte[]]$Data) {
  $h = [System.Security.Cryptography.SHA256]::Create()
  try {
    return ([BitConverter]::ToString($h.ComputeHash($Data)).Replace('-', '').ToLowerInvariant())
  } finally {
    $h.Dispose()
  }
}

function Convert-HexToBytes([string]$Hex) {
  if (($Hex.Length % 2) -ne 0) { throw "十六进制长度不是偶数: $Hex" }
  [byte[]]$b = New-Object byte[] ($Hex.Length / 2)
  for ($i = 0; $i -lt $b.Length; $i++) {
    $b[$i] = [Convert]::ToByte($Hex.Substring($i * 2, 2), 16)
  }
  return ,$b
}

function Get-BytesHex([byte[]]$Data, [int]$Offset, [int]$Count) {
  if ($Offset -lt 0 -or $Count -lt 0 -or ($Offset + $Count) -gt $Data.Length) { throw '读取字节范围越界' }
  [byte[]]$slice = New-Object byte[] $Count
  [Array]::Copy($Data, $Offset, $slice, 0, $Count)
  return ([BitConverter]::ToString($slice).Replace('-', '').ToLowerInvariant())
}

function Test-BlockBytes([byte[]]$Data, [int]$Offset, [byte[]]$Expected) {
  if ($Offset -lt 0 -or ($Offset + $Expected.Length) -gt $Data.Length) { return $false }
  for ($i = 0; $i -lt $Expected.Length; $i++) {
    if ($Data[$Offset + $i] -ne $Expected[$i]) { return $false }
  }
  return $true
}

function Set-ByteChecked([byte[]]$Data, [int]$Offset, [int]$Old, [int]$New, [string]$Label) {
  if ($Data[$Offset] -ne $Old) {
    throw ("[{0}] Mismatch at 0x{1:X5}: expected 0x{2:X2}, got 0x{3:X2}" -f $Label, $Offset, $Old, $Data[$Offset])
  }
  $Data[$Offset] = [byte]$New
}

function Set-BlockChecked([byte[]]$Data, [int]$Offset, [string]$OldHex, [string]$NewHex, [string]$Label) {
  [byte[]]$oldBytes = Convert-HexToBytes $OldHex
  [byte[]]$newBytes = Convert-HexToBytes $NewHex
  if ($oldBytes.Length -ne $newBytes.Length) { throw "[$Label] 新旧字节长度不一致" }
  if (-not (Test-BlockBytes $Data $Offset $oldBytes)) {
    $got = Get-BytesHex $Data $Offset $oldBytes.Length
    throw ("[{0}] Mismatch at 0x{1:X5}: got {2}, expected {3}" -f $Label, $Offset, $got, $OldHex)
  }
  [Array]::Copy($newBytes, 0, $Data, $Offset, $newBytes.Length)
}

function Get-UInt16LE([byte[]]$Data, [int]$Offset) {
  return [int]$Data[$Offset] -bor ([int]$Data[$Offset + 1] -shl 8)
}

function Set-UInt16LE([byte[]]$Data, [int]$Offset, [int]$Value) {
  $Data[$Offset] = [byte]($Value -band 0xFF)
  $Data[$Offset + 1] = [byte](($Value -shr 8) -band 0xFF)
}

function Set-UInt32LE([byte[]]$Data, [int]$Offset, [long]$Value) {
  $Data[$Offset] = [byte]($Value -band 0xFF)
  $Data[$Offset + 1] = [byte](($Value -shr 8) -band 0xFF)
  $Data[$Offset + 2] = [byte](($Value -shr 16) -band 0xFF)
  $Data[$Offset + 3] = [byte](($Value -shr 24) -band 0xFF)
}

function Encode-Ps6([int]$NomMhz, [int]$MinMhz, [int]$MaxMhz) {
  if ($NomMhz -lt 0 -or $NomMhz -gt 0x3FFF -or $MinMhz -lt 0 -or $MinMhz -gt 0x3FFF -or $MaxMhz -lt 0 -or $MaxMhz -gt 0x3FFF) {
    throw 'P-State 时钟超出 0x3FFF'
  }
  $packed = ($MinMhz -band 0x3FFF) -bor (($MaxMhz -band 0x3FFF) -shl 14)
  [byte[]]$out = New-Object byte[] 6
  Set-UInt16LE $out 0 $NomMhz
  Set-UInt32LE $out 2 $packed
  return ,$out
}

function Fix-Sum8([byte[]]$Data, [int]$Start, [int]$End) {
  $s = 0
  for ($i = $Start; $i -lt ($End - 1); $i++) { $s = ($s + $Data[$i]) -band 0xFF }
  $Data[$End - 1] = [byte]((256 - $s) -band 0xFF)
}

function Convert-BytesToHex([byte[]]$Data) {
  return ([BitConverter]::ToString($Data).Replace('-', '').ToLowerInvariant())
}

try {
  $inFull = [System.IO.Path]::GetFullPath($InputPath)
  $outFull = [System.IO.Path]::GetFullPath($OutputPath)
  if (-not [System.IO.File]::Exists($inFull)) { throw "找不到输入文件: $inFull" }
  if ($inFull -ieq $outFull) { throw '输入和输出不能是同一个文件' }
  $outDir = [System.IO.Path]::GetDirectoryName($outFull)
  if (-not [System.IO.Directory]::Exists($outDir)) { throw "输出目录不存在: $outDir" }
  if ($PureDvid) { $PatchProfile = 'v16' }

  [byte[]]$inputBytes = [System.IO.File]::ReadAllBytes($inFull)
  if ($inputBytes.Length -eq $script:FlashLen) {
    if ($inputBytes[0x28600] -ne 0x55 -or $inputBytes[0x28601] -ne 0xAA) {
      throw "输入是 1047040 字节，但 0x28600 处不是 55 AA，无法定位 40HX VBIOS 镜像"
    }
    [byte[]]$image = New-Object byte[] $script:ExpectedLen
    [Array]::Copy($inputBytes, $script:FlashImageOffset, $image, 0, $script:ExpectedLen)
    Write-Host "输入是 1047040 字节整颗闪存备份，已从 0x28600 提取 327168 字节 VBIOS 镜像。"
    $inputBytes = $image
  }

  if ($inputBytes.Length -ne $script:ExpectedLen) {
    throw ("输入 VBIOS 大小不对：{0} 字节；需要 40HX 的 327168 字节镜像，或 1047040 字节整颗闪存备份" -f $inputBytes.Length)
  }
  if ($inputBytes[0] -ne 0x55 -or $inputBytes[1] -ne 0xAA) { throw 'VBIOS 不是 55 AA 开头的有效 Option ROM' }
  $pcir = Get-UInt16LE $inputBytes 0x18
  if ($pcir -lt 0 -or ($pcir + 8) -gt $inputBytes.Length) { throw 'PCIR 头偏移越界' }
  if ($inputBytes[$pcir] -ne 0x50 -or $inputBytes[$pcir + 1] -ne 0x43 -or $inputBytes[$pcir + 2] -ne 0x49 -or $inputBytes[$pcir + 3] -ne 0x52) {
    throw '缺少 PCIR 头'
  }
  $vid = Get-UInt16LE $inputBytes ($pcir + 4)
  $did = Get-UInt16LE $inputBytes ($pcir + 6)
  if ($vid -ne 0x10DE -or $did -ne 0x1F0B) {
    throw ("拒绝修改 PCI {0:X4}:{1:X4}（需要 10DE:1F0B CMP 40HX）" -f $vid, $did)
  }

  $stockSha = Get-Sha256Hex $inputBytes
  Write-Host ("Input  : {0} ({1} bytes, SHA256={2})" -f $inFull, $inputBytes.Length, $stockSha)
  $stockVariant = ''
  if ($stockSha -eq $script:ExpectedStockSha256) { $stockVariant = 'reference' }
  elseif ($stockSha -eq $script:ExpectedStock2Sha256) { $stockVariant = 'issue51' }
  if (-not $stockVariant) {
    Write-Host 'WARNING: Input SHA256 differs from the two known ASUS CMP 40HX dumps; strict byte assertions will still run.'
  } elseif ($stockVariant -eq 'issue51' -and $PatchProfile -notin @('v19', 'v20')) {
    throw '这个 ASUS CMP 40HX VBIOS 变体只支持 V19 / V20（-PatchProfile v19 或 v20）'
  }

  [byte[]]$raw = New-Object byte[] $inputBytes.Length
  [Array]::Copy($inputBytes, 0, $raw, 0, $inputBytes.Length)

  # 1. BIT display script root pointers
  $a = Convert-HexToBytes '200d04'
  if (-not (Test-BlockBytes $raw 0x5231 $a)) { throw "BIT 'd' DP Info signature mismatch" }
  $a = Convert-HexToBytes '220502'
  if (-not (Test-BlockBytes $raw 0x4F35 $a)) { throw "BIT 'U' IED signature mismatch" }
  $a = Convert-HexToBytes '420d02'
  if (-not (Test-BlockBytes $raw 0x6819 $a)) { throw 'Display scripting signature mismatch' }
  Set-UInt16LE $raw 0x03CC 0x5231
  [byte[]]$iedPtr = @(0x35, 0x4F, 0x00, 0x00, 0x00)
  [Array]::Copy($iedPtr, 0, $raw, 0x03CE, 5)
  Set-UInt16LE $raw 0x03E1 0x6819

  # 2. GPIO v4.1 HPD entries
  $gpios = @(
    @(0x4C04, '0eff0041ef00', '0e070041bf01'),
    @(0x4C16, '11ff0044ef00', '11520044bf01'),
    @(0x4C1C, '12ff0045bf01', '125e0045bf01'),
    @(0x4C52, '1bff0043ef00', '1b510043bf01')
  )
  foreach ($g in $gpios) { Set-BlockChecked $raw $g[0] $g[1] $g[2] 'GPIO' }

  # 3. DCB 4.1 and connector table
  $pureDvid = ($PatchProfile -eq 'v16')
  $j5W1 = if ($pureDvid) { [uint32]0x00000010 } else { [uint32]0x00020010 }
  $j5Conn = if ($pureDvid) { [uint32]0x00001331 } else { [uint32]0x00001361 }
  $raw[0x53AE] = 0x10
  $dcbEntries = @(
    @([uint32]0x02800F66, [uint32]0x04600020),
    @([uint32]0x02011F52, [uint32]0x00020010),
    @([uint32]0x04822F76, [uint32]0x04600010),
    @([uint32]0x01033F32, $j5W1)
  )
  if ($PatchProfile -eq 'v20') {
    # V20: add DCB[4] (J1 TMDS dual-mode path, type=2, i2c=6, link=2)
    $dcbEntries += ,@([uint32]0x02800F62, [uint32]0x00020020)
  }
  for ($i = 0; $i -lt 16; $i++) {
    if ($i -lt $dcbEntries.Count) {
      $w0 = $dcbEntries[$i][0]
      $w1 = $dcbEntries[$i][1]
    } else {
      $w0 = [uint32]0x0000000F
      $w1 = [uint32]0
    }
    Set-UInt32LE $raw (0x53CF + $i * 8) $w0
    Set-UInt32LE $raw (0x53CF + $i * 8 + 4) $w1
  }
  $raw[0x55C7] = 0x10
  $conn0 = if ($PatchProfile -eq 'v20') { [uint32]0x00028046 } else { [uint32]0x00020046 }
  $connectors = @(
    $conn0,
    [uint32]0x00010161,
    [uint32]0x01000246,
    $j5Conn
  )
  for ($i = 0; $i -lt 4; $i++) { Set-UInt32LE $raw (0x55CA + $i * 4) $connectors[$i] }

  # 4. TMDS PLL, IED drive, SOR sequence
  $tmdsPll = @(
    @(0x52D0, 0x00, 0x05), @(0x52D1, 0x01, 0x05),
    @(0x52E2, 0x00, 0x58), @(0x52E9, 0x01, 0x00),
    @(0x5303, 0x00, 0x05), @(0x5304, 0x01, 0x05),
    @(0x5315, 0x00, 0x48), @(0x531C, 0x01, 0x00),
    @(0x5336, 0x00, 0x05), @(0x5337, 0x01, 0x05),
    @(0x5348, 0x00, 0x38), @(0x534F, 0x01, 0x00),
    @(0x5368, 0x00, 0x03), @(0x5369, 0x00, 0x05), @(0x536A, 0x01, 0x03),
    @(0x537B, 0x00, 0x38), @(0x5382, 0x01, 0x00),
    @(0x5396, 0xFC, 0x0C), @(0x5397, 0xFF, 0xF0),
    @(0x539A, 0x01, 0x42), @(0x539B, 0x00, 0x04)
  )
  foreach ($e in $tmdsPll) { Set-ByteChecked $raw $e[0] $e[1] $e[2] 'TMDS_PLL' }

  $iedDrive = @(
    @(0x563F, 0x3A, 0x33), @(0x564D, 0x3A, 0x33),
    @(0x5677, 0x3A, 0x33), @(0x5685, 0x3A, 0x33),
    @(0x56AE, 0x3F, 0x33), @(0x56B7, 0x3F, 0x33),
    @(0x56BD, 0x0A, 0x0F), @(0x56BE, 0x0A, 0x0F), @(0x56BF, 0x0A, 0x0F), @(0x56C0, 0x0A, 0x00),
    @(0x56C6, 0x0A, 0x0F), @(0x56C7, 0x0A, 0x0F), @(0x56C8, 0x0A, 0x0F), @(0x56C9, 0x0A, 0x00),
    @(0x56DA, 0x3D, 0x3F), @(0x56DB, 0x3E, 0x3F), @(0x56DD, 0x3A, 0x33),
    @(0x56E7, 0x05, 0x03), @(0x56E8, 0x05, 0x03), @(0x56E9, 0x05, 0x03), @(0x56EA, 0x05, 0x00),
    @(0x5708, 0x40, 0x20), @(0x5715, 0x40, 0x20)
  )
  foreach ($e in $iedDrive) { Set-ByteChecked $raw $e[0] $e[1] $e[2] 'IED0_DRIVE' }

  $sorSeq = @(
    @(0x5CD7, 0x1F, 0x03),
    @(0x5CDB, 0x06, 0x02), @(0x5CDF, 0x06, 0x02), @(0x5CE3, 0x06, 0x02),
    @(0x5CFB, 0x1F, 0x03), @(0x5CFF, 0x1F, 0x03), @(0x5D03, 0x1F, 0x03),
    @(0x5D07, 0x1F, 0x03), @(0x5D0B, 0x1F, 0x03), @(0x5D0F, 0x1F, 0x03), @(0x5D13, 0x1F, 0x03)
  )
  foreach ($e in $sorSeq) { Set-ByteChecked $raw $e[0] $e[1] $e[2] 'SOR_SEQ_INST' }

  # 5. v19 DisplayPort BIT 'd' fixes
  if ($PatchProfile -in @('v19', 'v20')) {
    Set-BlockChecked $raw 0x5D3C '6e38c16140fcffffff01000000' '6e38c161400cf0ffff42040000' 'DP_PLL_CTL'
    Set-BlockChecked $raw 0x5D49 '7a0cc0614010030001' '7a0cc0614010030505' 'DP_SOR_PLL0'
    Set-BlockChecked $raw 0x5D5B '7ab8c1614000050000' '7ab8c1614000050038' 'DP_SOR_PLL4'
    foreach ($e in @(@(0x623B, 0x50), @(0x624C, 0x50), @(0x625D, 0x40), @(0x626E, 0x30))) {
      $old = '6e30c16160ff0fffff00{0:x2}0000' -f $e[1]
      Set-BlockChecked $raw $e[0] $old '6e30c16160ff0fffff00200000' 'DP_ENT3_TX_PU'
    }
    Set-BlockChecked $raw 0x6819 '420d02071304030a0428231923' '420d02071304030a0428232823' 'DP_INFO_HDR'
    if (-not (Test-BlockBytes $raw 0x68AC (Convert-HexToBytes '0171c3f9c3f8c30b'))) {
      throw 'DP_INFO LEVELS trailing sentinel mismatch at 0x68ac'
    }
    Set-BlockChecked $raw 0x6834 (
      '140022190a331e14442b28661e0033250f442f21662800443214663c0066' +
      '140022190a331e14442b28661e0033250f442f21662800443214663c0066' +
      '140022190a331e14442b28661e0033250f442f21662800443214663c0066' +
      '0f00221609331d0e44271266170033210944270e661f0044270966270066'
    ) (
      '1501021b0b032116042b29061e0103230e042d1e06280104301306350106' +
      '1400021909031f13042924061d0003220c042919062600042d1006330006' +
      '0b00020f0603130e041818040e0002120703160f04120003160904170004' +
      '0f0022170a331e0f44271266170033210944270e661f0144270866270066'
    ) 'DP_INFO_LEVELS'
    # LPWR_PCIE 功耗状态链路表 @ 0x2DC50（5 条 × 12 字节）：清 byte8 bits 1:0（0xFB -> 0xF8）
    for ($i = 0; $i -lt 5; $i++) {
      Set-ByteChecked $raw (0x2DC50 + $i * 12 + 8) 0xFB 0xF8 'LPWR_PCIE'
    }
  }

  # 6. PMU-safe HUBCLK and DISPCLK curves
  if (-not (Test-BlockBytes $raw 0x75B5 (Convert-HexToBytes '000b0f1b0000007100ffff'))) {
    throw 'Clock Domain HUBCLK mismatch'
  }
  if (-not (Test-BlockBytes $raw 0x75D6 (Convert-HexToBytes '0000041b0000008000ffff'))) {
    throw 'Clock Domain DISPCLK mismatch'
  }
  [Array]::Copy((Convert-HexToBytes '020c0f170200007100ffff'), 0, $raw, 0x75B5, 11)
  [Array]::Copy((Convert-HexToBytes '010104000000008000ffff'), 0, $raw, 0x75D6, 11)

  $progPatches = @(
    @(0x20982, 0x1F, 0x11), @(0x2099E, 0x0F, 0x01),
    @(0x209BA, 0x0F, 0x01), @(0x209D6, 0x0F, 0x01),
    @(0x20AB6, 0x1F, 0x12), @(0x20AD2, 0x1F, 0x12),
    @(0x20AEE, 0x1F, 0x12), @(0x20B0A, 0x1F, 0x12)
  )
  foreach ($e in $progPatches) { Set-ByteChecked $raw $e[0] $e[1] $e[2] 'CLK_PROG' }

  $stock27 = Encode-Ps6 27 27 27
  $stock27Hex = Convert-BytesToHex $stock27
  $psPatches = @(
    @(0, 0x07, @(540, 405, 648), @(1080, 810, 1080)),
    @(3, 0x0C, @(540, 405, 810), @(1080, 810, 1330)),
    @(6, 0x0F, @(540, 405, 810), @(1080, 810, 1330))
  )
  foreach ($ps in $psPatches) {
    $psOff = 0x2BB55 + 10 + $ps[0] * 65
    if ($raw[$psOff] -ne $ps[1]) {
      throw ("P-State[{0}] header mismatch at 0x{1:X5}" -f $ps[0], $psOff)
    }
    $hubOff = $psOff + 5 + 4 * 6
    $dispOff = $psOff + 5 + 7 * 6
    if (-not (Test-BlockBytes $raw $hubOff $stock27) -or -not (Test-BlockBytes $raw $dispOff $stock27)) {
      throw ("P-State[{0}] HUB/DISP stock 27MHz check failed" -f $ps[0])
    }
    $hubHex = Convert-BytesToHex (Encode-Ps6 $ps[2][0] $ps[2][1] $ps[2][2])
    $dispH = Convert-BytesToHex (Encode-Ps6 $ps[3][0] $ps[3][1] $ps[3][2])
    [Array]::Copy((Convert-HexToBytes $hubHex), 0, $raw, $hubOff, 6)
    [Array]::Copy((Convert-HexToBytes $dispH), 0, $raw, $dispOff, 6)
  }

  # 7. Recompute and verify checksums
  Fix-Sum8 $raw 0x00000 0x0F400
  Fix-Sum8 $raw 0x20400 0x2BA00
  Fix-Sum8 $raw 0x2BA00 0x4E200
  foreach ($seg in @(@('ROM[0]', 0x00000, 0x0F400), @('ROM[1]', 0x0F400, 0x20400), @('ROM[2]', 0x20400, 0x2BA00), @('ROM[3]', 0x2BA00, 0x4E200), @('ROM[4]', 0x4E200, 0x4FE00))) {
    $s = 0
    for ($i = $seg[1]; $i -lt $seg[2]; $i++) { $s = ($s + $raw[$i]) -band 0xFF }
    if ($s -ne 0) { throw ("{0} checksum verification failed (sum8=0x{1:x2})" -f $seg[0], $s) }
  }

  $diffCount = 0
  for ($i = 0; $i -lt $raw.Length; $i++) { if ($raw[$i] -ne $inputBytes[$i]) { $diffCount++ } }
  [System.IO.File]::WriteAllBytes($outFull, $raw)
  $outSha = Get-Sha256Hex $raw
  $label = switch ($PatchProfile) {
    'v20' { 'V20 (J5 HDMI 2.0b + J1 Native DP + J1 DP++ dual-mode)' }
    'v19' { 'V19 (J5 HDMI 2.0b + J1 Native DP 1.4a)' }
    'v17' { 'V17 (J5 HDMI 2.0b)' }
    default { 'V16 (J5 Pure DVI-D)' }
  }
  Write-Host ("Output : {0} ({1} bytes, {2} bytes patched, {3})" -f $outFull, $raw.Length, $diffCount, $label)
  Write-Host ("SHA256 : {0}" -f $outSha)
  if ($PatchProfile -eq 'v20') {
    [byte[]]$reverted = New-Object byte[] $raw.Length
    [Array]::Copy($raw, 0, $reverted, 0, $raw.Length)
    [Array]::Copy((Convert-HexToBytes '0f00000000000000'), 0, $reverted, 0x53EF, 8)
    [Array]::Copy((Convert-HexToBytes '46000200'), 0, $reverted, 0x55CA, 4)
    Fix-Sum8 $reverted 0x00000 0x0F400
    $revertedSha = Get-Sha256Hex $reverted
    if ($stockVariant -eq 'reference' -and $revertedSha -eq $script:ExpectedV19Sha256) {
      Write-Host 'VERIFIED: V20 base matches the reference proven V19 digest!'
    } elseif ($stockVariant -eq 'issue51' -and $revertedSha -eq $script:ExpectedV19Variant2Sha256) {
      Write-Host 'VERIFIED: V20 base matches the reference proven V19 digest (issue #51 variant)!'
    } else {
      Write-Host 'WARNING: V20 base SHA256 is not a known reference digest; display enable may reject it.'
    }
  } elseif ($PatchProfile -eq 'v19' -and $outSha -eq $script:ExpectedV19Sha256) {
    Write-Host 'VERIFIED: Exact byte-for-byte match with reference proven V19 digest!'
  } elseif ($PatchProfile -eq 'v19' -and $outSha -eq $script:ExpectedV19Variant2Sha256) {
    Write-Host 'VERIFIED: Exact byte-for-byte match with reference proven V19 digest (issue #51 variant)!'
  } elseif ($PatchProfile -eq 'v17' -and $outSha -eq $script:ExpectedV17Sha256) {
    Write-Host 'VERIFIED: Exact byte-for-byte match with reference proven V17 digest!'
  } else {
    Write-Host 'WARNING: Output SHA256 is not a known reference digest; display enable may reject it.'
  }
  exit 0
} catch {
  Write-Host ("[失败] " + $_.Exception.Message) -ForegroundColor Red
  exit 1
}
