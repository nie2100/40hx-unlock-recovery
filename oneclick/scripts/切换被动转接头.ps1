#Requires -Version 5.1
# =============================================================================
# 切换被动转接头.ps1 —— 随包零售 RTX 2070 profile 与旧版 V19/V20（含 J1 DP++）互切
#   · 只切换显示 profile（随包零售 RTX 2070 profile / 旧版 V19 DP++ / 旧版 V19 / 旧版 V20），不改 EFI / DEVID / ReBAR；会关闭 GSP。
#   · 实际工作调用 显示补丁迁移.ps1 -Profile rtx2070/standard/dpplus/v20。
#   · 随包零售 Option ROM 原生支持 J1 被动式 DP→HDMI、J5 和自动 Gen3；旧版 V19 仅作回退。
#   · 切换后必须【完全关机】再开机才生效。
# =============================================================================
param([ValidateSet('retail','v19','dpplus','v20','on','off','')][string]$Mode = '')
$ErrorActionPreference = 'Stop'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Migration = Join-Path $script:ScriptDir '显示补丁迁移.ps1'
if (-not (Test-Path -LiteralPath $script:Migration -PathType Leaf)) { Write-Host '[失败] 找不到 scripts\显示补丁迁移.ps1，请完整解压本包。' -ForegroundColor Red; exit 1 }
try {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $pr = New-Object Security.Principal.WindowsPrincipal($id)
  if (-not $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host '[失败] 需要管理员权限。请双击 维护工具\切换DP接口有源或无源模式.cmd（会弹 UAC）。' -ForegroundColor Red
    exit 1
  }
} catch { Write-Host ('[失败] 无法检查管理员权限: ' + $_.Exception.Message) -ForegroundColor Red; exit 1 }
if ([string]::IsNullOrWhiteSpace($Mode)) {
  $menuScript = Join-Path $script:ScriptDir '终端菜单.ps1'
  if (-not (Test-Path -LiteralPath $menuScript -PathType Leaf)) {
    Write-Host '[失败] 找不到 scripts\终端菜单.ps1，请完整解压本包。' -ForegroundColor Red
    exit 1
  }
  . $menuScript
  $choice = Read-TerminalMenuChoice -Title '40HX 切换 DP 接口有源或无源模式' -Description @(
    '只切换显示镜像，不改 EFI / DEVID / ReBAR；会关闭 GSP。',
    '切换后必须【完全关机】再开机（不是重启）才生效。'
  ) -Options @(
    @{ Text = '随包零售 RTX 2070 profile（默认，推荐）'; Detail = '原生 J1 DP++、J5 显示输出和自动 Gen3；随包分发，不用外部下载。' },
    @{ Text = '旧版 V19 J1 DP++（回退）'; Detail = '仅用于兼容旧版 V19 DP++ 镜像；不自动 Gen3。' },
    @{ Text = '切回旧版 V19（回退）'; Detail = '原生 DP 显示器、有源 DP→HDMI 转换器、J5 的旧版 V19 回退。' },
    @{ Text = '旧版 V20 J1 DP++（回退，被动转接头）'; Detail = 'V19 + J1 TMDS 双模通路/Conn[0].dp=2（DCB[4] 写法）；不自动 Gen3。' }
  ) -DefaultIndex 0 -NumberKeys -Hint '↑↓ 选择   Enter 确认   1/2/3/4 直接选择   Esc 取消'
  if ($choice -lt 0) {
    Write-Host ''
    Write-Host '已取消，什么都没改。' -ForegroundColor Yellow
    exit 0
  }
  $Mode = if ($choice -eq 0) { 'retail' } elseif ($choice -eq 1) { 'dpplus' } elseif ($choice -eq 2) { 'v19' } else { 'v20' }
}
$prof = switch ($Mode) {
  'retail' { 'rtx2070' }
  'v19' { 'standard' }
  'dpplus' { 'dpplus' }
  'v20' { 'v20' }
  'on' { 'dpplus' }
  'off' { 'standard' }
  default { '' }
}
if (-not $prof) {
  Write-Host '[失败] 无法识别要切换的显示 profile。' -ForegroundColor Red
  exit 1
}
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
& $psExe -NoProfile -ExecutionPolicy Bypass -File $script:Migration -Profile $prof
exit $LASTEXITCODE
