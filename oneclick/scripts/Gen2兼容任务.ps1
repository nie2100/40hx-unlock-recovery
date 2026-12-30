#Requires -Version 5.1
# =============================================================================
# Gen2兼容任务.ps1 —— 部署/移除旧版 Gen2 Windows 侧重训任务
#
# 旧 OnlyEFI 方案的两段式：
#   1) v3.2.1 EFI（GEN2.CFG=1）在开机时预埋 Gen2 策略并设置双端 TLS=2；
#   2) Windows 登录后，旧重训工具在驱动就绪后恢复两个被驱动改写的策略寄存器，
#      再触发 Roots Port retrain。
# 本脚本只装第二段，不改 EFI/DEVID/ReBAR/显示；重训由任务里的旧工具完成。
# =============================================================================
param([ValidateSet('Install','Remove','Status')][string]$Action = 'Install')
$ErrorActionPreference = 'Continue'
$Here = Split-Path -Parent $PSScriptRoot
$Pkg = Join-Path $Here 'payload\gen2-legacy'
$WinDir = Join-Path $env:ProgramData 'CMP40HXGen2\windows'
$DrvDir = Join-Path $env:ProgramData 'CMP40HXGen2\drivers'
$RunDir = Join-Path $env:ProgramData 'Gen2Win'
$RunCmd = Join-Path $RunDir 'RunRebind.cmd'
$TaskName = 'Gen2Win Rebind'
$Expected = @{
  '40hx-retrain-inpout.ps1' = 'ece8c287e0d447a9486f4e7f311fc8e3d3b2044603e6e401c1acf453cfae6cdf'
  'Unpack-Drivers.ps1'      = '35b85169e1e4568c97535d3504af34aa4fe8b8687e4fbb2174affb8e3d6a0fbe'
  'RunRebind.cmd'           = '2b35730e5bc822e64c1dc6faf261e739acbc102e0accdcfcafe720572429eda1'
  'WinRing0x64.sys.b64'     = '8901e885f481348d97165ed1a56796256300b6df0a28d769057f0211f7a666a1'
  'inpoutx64.sys.b64'       = '7f399dd97e68d9b9304ab582969a17f871ac19346e692de58774ffd5761a4678'
  'inpoutx64.dll.b64'       = '1b54128176f66f9d1e276c34fa54f1457019fd7f5e9f97c6973ec13f8bbed8c5'
}
# Only project-owned copies. Shared System32 WinRing0/inpout files are preserved.
$DriverHashes = @{
  'C:\ProgramData\CMP40HXGen2\drivers\inpoutx64.dll' = '5f27ed4d5cd58a1ee23deeb802e09e73f3a1d884ce2135f6e827f67b171269e7'
}
function Say { param([string]$Text, [string]$Color = 'Gray') Write-Host $Text -ForegroundColor $Color }
function Fail { param([string]$Text) Say ('[失败] ' + $Text) 'Red' }
function Ok { param([string]$Text) Say ('[OK] ' + $Text) 'Green' }
function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}
function Get-Sha256Hex { param([string]$Path) try { return ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()) } catch { return '' } }
function Ensure-Dir { param([string]$Path) if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Force -Path $Path -ErrorAction Stop | Out-Null } }
function Get-ActionText {
  param($Task)
  try { return ((@($Task.Actions) | ForEach-Object { [string]$_.Execute + ' ' + [string]$_.Arguments }) -join ' ') } catch { return '' }
}
if (-not (Test-Admin)) { Fail '需要管理员权限（由维护工具/主脚本提权后调用）'; exit 2 }

if ($Action -eq 'Install') {
  $sources = @(
    @{ Src = (Join-Path $Pkg 'windows\40hx-retrain-inpout.ps1'); Dst = (Join-Path $WinDir '40hx-retrain-inpout.ps1'); Hash = $Expected['40hx-retrain-inpout.ps1'] },
    @{ Src = (Join-Path $Pkg 'windows\Unpack-Drivers.ps1');      Dst = (Join-Path $WinDir 'Unpack-Drivers.ps1');      Hash = $Expected['Unpack-Drivers.ps1'] },
    @{ Src = (Join-Path $Pkg 'windows\RunRebind.cmd');           Dst = $RunCmd;                                      Hash = $Expected['RunRebind.cmd'] },
    @{ Src = (Join-Path $Pkg 'drivers\WinRing0x64.sys.b64');     Dst = (Join-Path $DrvDir 'WinRing0x64.sys.b64');    Hash = $Expected['WinRing0x64.sys.b64'] },
    @{ Src = (Join-Path $Pkg 'drivers\inpoutx64.sys.b64');       Dst = (Join-Path $DrvDir 'inpoutx64.sys.b64');      Hash = $Expected['inpoutx64.sys.b64'] },
    @{ Src = (Join-Path $Pkg 'drivers\inpoutx64.dll.b64');       Dst = (Join-Path $DrvDir 'inpoutx64.dll.b64');      Hash = $Expected['inpoutx64.dll.b64'] }
  )
  foreach ($item in $sources) {
    if (-not (Test-Path -LiteralPath $item.Src -PathType Leaf)) { Fail ('缺少包内文件: ' + $item.Src); exit 1 }
    if ((Get-Sha256Hex $item.Src) -ne $item.Hash) { Fail ('包内文件哈希不符: ' + $item.Src); exit 1 }
  }
  try {
    Ensure-Dir $WinDir; Ensure-Dir $DrvDir; Ensure-Dir $RunDir
    foreach ($item in $sources) { Copy-Item -LiteralPath $item.Src -Destination $item.Dst -Force -ErrorAction Stop }
  } catch { Fail ('复制 Gen2 兼容组件失败: ' + $_.Exception.Message); exit 1 }

  # 先把三个内核驱动补到加载位置；任务里每次登录还会再自愈一次。
  $unpack = Join-Path $WinDir 'Unpack-Drivers.ps1'
  if (Test-Path -LiteralPath $unpack) {
    try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $unpack -All -Quiet | Out-Null } catch { }
  }

  $cmdLine = 'cmd.exe /d /c ' + $RunCmd
  $out = (& schtasks.exe /create /tn $TaskName /tr $cmdLine /sc onlogon /ru SYSTEM /rl HIGHEST /delay 0000:30 /f 2>&1 | Out-String)
  if ($LASTEXITCODE -ne 0) { Fail ('注册登录任务失败: ' + $out.Trim()); exit 1 }
  try {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    $act = Get-ActionText $task
    if ($act -notmatch 'RunRebind') { Fail ('登录任务动作不符: ' + $act); exit 1 }
  } catch { Fail ('登录任务注册后回读失败: ' + $_.Exception.Message); exit 1 }
  Ok 'Gen2 兼容重训任务已安装（登录后约 30 秒运行；完全关机再开机后生效）。'
  exit 0
}

if ($Action -eq 'Status') {
  try {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    Ok ('Gen2 兼容任务: ' + $TaskName + ' / ' + (Get-ActionText $task) + ' / ' + [string]$task.State)
    exit 0
  } catch {
    Say ('Gen2 兼容任务未安装: ' + $TaskName) 'Yellow'
    exit 1
  }
}

# Remove: Gen3 模式或卸载时调用。
try { Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false -ErrorAction Stop } catch { Fail ('删除 Gen2 兼容任务失败: ' + $_.Exception.Message); exit 1 }
foreach ($svc in @('inpoutx64T', 'WinRing0_40HX')) {
  try { & sc.exe stop $svc 2>&1 | Out-Null } catch { }
  try { & sc.exe delete $svc 2>&1 | Out-Null } catch { }
}
foreach ($f in @((Join-Path $WinDir '40hx-retrain-inpout.ps1'), (Join-Path $WinDir 'Unpack-Drivers.ps1'))) {
  try { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction Stop } } catch { }
}
Get-ChildItem -LiteralPath $DrvDir -Filter '*.b64' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
foreach ($kv in $DriverHashes.GetEnumerator()) {
  try {
    if ((Test-Path -LiteralPath $kv.Key) -and ((Get-Sha256Hex $kv.Key) -eq $kv.Value)) { Remove-Item -LiteralPath $kv.Key -Force -ErrorAction Stop }
  } catch { }
}
try { if (Test-Path -LiteralPath $RunDir) { Remove-Item -LiteralPath $RunDir -Recurse -Force -ErrorAction Stop } } catch { Fail ('删除 Gen2Win 包装目录失败: ' + $_.Exception.Message); exit 1 }
Ok 'Gen2 兼容任务与旧重训组件已移除。'
exit 0
