#Requires -Version 5.1
# =============================================================================
# 切换被动转接头.ps1 —— J1 被动式 DP→HDMI 转接头支持（DP++）与标准 V19 互切
#   · 只切换显示 profile（标准 V19 ↔ J1 DP++），不改 EFI / DEVID / ReBAR；会关闭 GSP。
#   · 实际工作调用 显示补丁迁移.ps1 -Profile dpplus/standard。
#   · 只在 J1 接“被动式（无芯片）DP→HDMI 转接头/线”时启用 DP++；
#     原生 DP 显示器、有源 DP→HDMI 转换器、J5 都保持标准 V19。
#   · 切换后必须【完全关机】再开机才生效；切回标准 V19 用同一脚本选 2。
# =============================================================================
param([ValidateSet('on','off','')][string]$Mode = '')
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
    @{ Text = '启用被动式 DP→HDMI 转接头支持（J1 DP++）'; Detail = '仅用于 J1 接无芯片的被动式 DP→HDMI 转接头/线。' },
    @{ Text = '切回标准 V19（默认）'; Detail = '原生 DP 显示器、有源 DP→HDMI 转换器、J5 都用这一项。' }
  ) -DefaultIndex 1 -NumberKeys -Hint '↑↓ 选择   Enter 确认   1/2 直接选择   Esc 取消'
  if ($choice -lt 0) {
    Write-Host ''
    Write-Host '已取消，什么都没改。' -ForegroundColor Yellow
    exit 0
  }
  $Mode = if ($choice -eq 0) { 'on' } else { 'off' }
}
$prof = if ($Mode -eq 'on') { 'dpplus' } else { 'standard' }
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
& $psExe -NoProfile -ExecutionPolicy Bypass -File $script:Migration -Profile $prof
exit $LASTEXITCODE
