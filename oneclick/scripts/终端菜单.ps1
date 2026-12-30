#Requires -Version 5.1
# =============================================================================
# 终端菜单.ps1 —— 维护工具共用的终端选择菜单（不执行任何业务）
#   · ↑↓ 移动、Enter 确认、Esc 取消；可选数字键直接选择。
#   · 仅在进入菜单/窗口尺寸变化时清屏，按键重绘原位覆写，避免闪烁。
# =============================================================================
function Test-TerminalMenuTuiAvailable {
  try {
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
    return $true
  } catch { return $false }
}

function Read-TerminalMenuKey {
  try {
    $keyInfo = [Console]::ReadKey($true)
    if ($null -eq $keyInfo) { return $null }
    return [string]$keyInfo.Key
  } catch { return $null }
}

$script:TerminalMenuScreen = ''
$script:TerminalMenuRows = 0
$script:TerminalMenuWidth = 0
$script:TerminalMenuHeight = 0

function Get-TerminalMenuConsoleSize {
  try {
    if ([Console]::IsOutputRedirected) { return $null }
    $w = [int][Console]::WindowWidth
    $h = [int][Console]::WindowHeight
    if ($w -lt 1 -or $h -lt 1) { return $null }
    return @{ Width = $w; Height = $h }
  } catch { return $null }
}

function Set-TerminalMenuCursorHome {
  try { [Console]::SetCursorPosition(0, 0); return $true } catch { return $false }
}

function Get-TerminalMenuCursorLeft {
  try { return [int][Console]::CursorLeft } catch { return -1 }
}

function Write-TerminalMenuLine {
  param([string]$Text, [string]$Color, [int]$FillWidth)
  Write-Host $Text -NoNewline -ForegroundColor $Color
  $left = Get-TerminalMenuCursorLeft
  $pad = if ($left -ge 0) { $FillWidth - $left } else { $FillWidth - $Text.Length }
  if ($pad -gt 0) { Write-Host (' ' * $pad) -NoNewline -ForegroundColor $Color }
  Write-Host ''
}

function Show-TerminalMenuFrame {
  param([string]$ScreenKey, [object[]]$Lines = @())
  $size = Get-TerminalMenuConsoleSize
  if (-not $size) {
    foreach ($line in @($Lines)) {
      $text = if ($null -ne $line.Text) { [string]$line.Text } else { '' }
      $color = if ($line.Color) { [string]$line.Color } else { 'Gray' }
      Write-Host $text -ForegroundColor $color
    }
    return
  }

  $width = [int]$size.Width
  $height = [int]$size.Height
  $maxWidth = [Math]::Max(1, $width - 1)
  $visibleRows = [Math]::Max(1, $height - 1)
  $needClear = ($script:TerminalMenuScreen -ne $ScreenKey) -or ($script:TerminalMenuWidth -ne $width) -or ($script:TerminalMenuHeight -ne $height)
  if ($needClear) {
    try { Clear-Host } catch { }
    [void](Set-TerminalMenuCursorHome)
    $script:TerminalMenuScreen = $ScreenKey
    $script:TerminalMenuWidth = $width
    $script:TerminalMenuHeight = $height
    $script:TerminalMenuRows = 0
  } elseif (-not (Set-TerminalMenuCursorHome)) {
    try { Clear-Host } catch { }
    [void](Set-TerminalMenuCursorHome)
    $script:TerminalMenuRows = 0
  }

  $frameLines = @($Lines)
  if ($frameLines.Count -gt $visibleRows) { $frameLines = @($frameLines[0..($visibleRows - 1)]) }
  foreach ($line in $frameLines) {
    $text = if ($null -ne $line.Text) { [string]$line.Text } else { '' }
    $color = if ($line.Color) { [string]$line.Color } else { 'Gray' }
    Write-TerminalMenuLine -Text $text -Color $color -FillWidth $maxWidth
  }
  for ($row = $frameLines.Count; $row -lt $script:TerminalMenuRows; $row++) {
    Write-TerminalMenuLine -Text '' -Color 'Gray' -FillWidth $maxWidth
  }
  $script:TerminalMenuRows = $frameLines.Count
}

function Get-TerminalMenuOptionText {
  param($Option)
  if ($Option -is [hashtable]) {
    if ($null -ne $Option.Text) { return [string]$Option.Text }
    return ''
  }
  return [string]$Option
}

function Get-TerminalMenuOptionDetail {
  param($Option)
  if ($Option -is [hashtable] -and $null -ne $Option.Detail) { return [string]$Option.Detail }
  return ''
}

function Read-TerminalMenuChoice {
  param(
    [Parameter(Mandatory = $true)][string]$Title,
    [string[]]$Description = @(),
    [Parameter(Mandatory = $true)][object[]]$Options,
    [int]$DefaultIndex = 0,
    [string]$Hint = '↑↓ 选择   Enter 确认   Esc 取消',
    [switch]$NumberKeys,
    [string]$ScreenKey = 'menu'
  )
  $count = @($Options).Count
  if ($count -le 0) { return -1 }
  $default = $DefaultIndex
  if ($default -lt 0) { $default = 0 }
  if ($default -ge $count) { $default = $count - 1 }

  if (-not (Test-TerminalMenuTuiAvailable)) {
    Write-Host ''
    Write-Host ('  ' + $Title) -ForegroundColor Cyan
    foreach ($line in @($Description)) { if ($line) { Write-Host ('  ' + $line) -ForegroundColor Gray } }
    for ($i = 0; $i -lt $count; $i++) {
      Write-Host ('  [' + ($i + 1) + '] ' + (Get-TerminalMenuOptionText $Options[$i])) -ForegroundColor White
      $detail = Get-TerminalMenuOptionDetail $Options[$i]
      if ($detail) { Write-Host ('      ' + $detail) -ForegroundColor DarkGray }
    }
    if ($Hint) { Write-Host ('  ' + $Hint) -ForegroundColor Yellow }
    $prompt = '  输入编号后回车（直接回车 = ' + ($default + 1) + '；q = 取消）'
    for ($try = 0; $try -lt 5; $try++) {
      $ans = Read-Host $prompt
      if ([string]::IsNullOrWhiteSpace($ans)) { return $default }
      $t = ([string]$ans).Trim()
      if ($t -in @('q', 'Q', 'esc', 'Esc', '取消')) { return -1 }
      $num = 0
      if ([int]::TryParse($t, [ref]$num) -and $num -ge 1 -and $num -le $count) { return ($num - 1) }
      Write-Host '  只接受编号；直接回车使用默认项。' -ForegroundColor Yellow
    }
    return -1
  }

  $focus = $default
  $script:TerminalMenuScreen = ''
  while ($true) {
    $lines = @(
      @{ Text = ''; Color = 'Gray' },
      @{ Text = ('  ' + $Title); Color = 'Cyan' },
      @{ Text = ''; Color = 'Gray' }
    )
    foreach ($line in @($Description)) { if ($null -ne $line) { $lines += @{ Text = ('  ' + [string]$line); Color = 'Gray' } } }
    $lines += @{ Text = ''; Color = 'Gray' }
    for ($i = 0; $i -lt $count; $i++) {
      $prefix = if ($focus -eq $i) { '>' } else { ' ' }
      $color = if ($focus -eq $i) { 'Cyan' } else { 'White' }
      $lines += @{ Text = ('  ' + $prefix + ' [' + ($i + 1) + '] ' + (Get-TerminalMenuOptionText $Options[$i])); Color = $color }
      $detail = Get-TerminalMenuOptionDetail $Options[$i]
      if ($detail) { $lines += @{ Text = ('        ' + $detail); Color = 'DarkGray' } }
    }
    $lines += @{ Text = ''; Color = 'Gray' }
    $lines += @{ Text = ('  ' + $Hint); Color = 'Yellow' }
    Show-TerminalMenuFrame -ScreenKey $ScreenKey -Lines $lines

    $key = Read-TerminalMenuKey
    if ($null -eq $key) { return -1 }
    switch ($key) {
      'UpArrow' { $focus = ($focus - 1 + $count) % $count }
      'DownArrow' { $focus = ($focus + 1) % $count }
      'Enter' { return $focus }
      'Spacebar' { return $focus }
      'Escape' { return -1 }
      default {
        if ($NumberKeys) {
          $digit = 0
          if ($key -match '^D([1-9])$') { $digit = [int]$Matches[1] }
          elseif ($key -match '^NumPad([1-9])$') { $digit = [int]$Matches[1] }
          if ($digit -ge 1 -and $digit -le $count) { return ($digit - 1) }
        }
      }
    }
  }
}
