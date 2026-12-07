#requires -Version 5.1
<#
  下班倒计时 · Windows 桌面置顶挂件
  ---------------------------------------------------------------
  无边框、半透明、始终置顶的小卡片，秒级倒数距离下班还有多久。

  · 按住卡片任意位置拖动，松手记住位置
  · 右上角两个按钮：齿轮＝设置上下班时间，箭头＝收起成小胶囊
  · 双击卡片空白处也能收起
  · 始终在其他窗口之上，不进任务栏、不进 Alt+Tab
  · 跟随系统浅色 / 深色

  数据：%LOCALAPPDATA%\OffworkCountdown\settings.json

  用法：
    start-widget.vbs                                          启动（无黑框）
    powershell -File offwork-countdown.ps1 -InstallStartup    开机自启
    powershell -File offwork-countdown.ps1 -UninstallStartup  取消自启
    powershell -File offwork-countdown.ps1 -SelfTest          自检（不开窗）
#>
[CmdletBinding()]
param(
  [switch]$InstallStartup,
  [switch]$UninstallStartup,
  [switch]$SelfTest,
  [string]$Snapshot = '',
  [switch]$SnapshotCollapsed,
  [string]$SnapshotBg = '#FF2A2E38'
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml

# 多显示器：用 System.Windows.Forms.Screen 拿到所有屏幕的工作区（SystemParameters.WorkArea 只有主屏）
$script:HasScreens = $false
try {
  Add-Type -AssemblyName System.Windows.Forms
  $script:HasScreens = $null -ne [System.Windows.Forms.Screen]::AllScreens
}
catch { $script:HasScreens = $false }

$script:AppName = '下班倒计时'
$script:CardWidth = 252
$script:RootMargin = 26
$script:GlyphFont = 'Segoe MDL2 Assets'

# 图标字形：优先 Segoe MDL2 Assets（Win10/11 自带），缺失时退回普通符号
$script:HasMdl2 = $false
try {
  $script:HasMdl2 = @([System.Windows.Media.Fonts]::SystemFontFamilies | Where-Object { $_.Source -eq 'Segoe MDL2 Assets' }).Count -gt 0
}
catch { $script:HasMdl2 = $false }

$script:GlyphGear = if ($script:HasMdl2) { [string][char]0xE713 } else { [string][char]0x2699 }
$script:GlyphDown = if ($script:HasMdl2) { [string][char]0xE70D } else { [string][char]0x25BE }
$script:GlyphUp = if ($script:HasMdl2) { [string][char]0xE70E } else { [string][char]0x25B4 }

# ---------------------------------------------------------------------------
# 开机自启
# ---------------------------------------------------------------------------
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$startupDir = [Environment]::GetFolderPath('Startup')
$shortcutPath = Join-Path $startupDir 'Offwork Countdown.lnk'

if ($InstallStartup -or $UninstallStartup) {
  if ($InstallStartup) {
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = "$env:SystemRoot\System32\wscript.exe"
    $shortcut.Arguments = '"' + (Join-Path $scriptDir 'start-widget.vbs') + '"'
    $shortcut.WorkingDirectory = $scriptDir
    $shortcut.Description = $script:AppName
    $shortcut.Save()
    Write-Host "已设置开机自启：$shortcutPath"
  }
  else {
    if (Test-Path -LiteralPath $shortcutPath) { Remove-Item -LiteralPath $shortcutPath -Force }
    Write-Host '已取消开机自启。'
  }
  return
}

# ---------------------------------------------------------------------------
# 单实例（自检模式不占用）
# ---------------------------------------------------------------------------
$script:mutex = $null
if (-not $SelfTest -and -not $Snapshot) {
  $createdNew = $false
  $script:mutex = New-Object System.Threading.Mutex($true, 'Local\OffworkCountdownWidget', [ref]$createdNew)
  if (-not $createdNew) { return }
}

# ---------------------------------------------------------------------------
# 颜色 / 几何
# ---------------------------------------------------------------------------
function ConvertTo-Color([string]$hex) {
  $h = $hex.TrimStart('#')
  if ($h.Length -eq 8) {
    return [System.Windows.Media.Color]::FromArgb(
      [Convert]::ToByte($h.Substring(0, 2), 16),
      [Convert]::ToByte($h.Substring(2, 2), 16),
      [Convert]::ToByte($h.Substring(4, 2), 16),
      [Convert]::ToByte($h.Substring(6, 2), 16))
  }
  return [System.Windows.Media.Color]::FromArgb(
    255,
    [Convert]::ToByte($h.Substring(0, 2), 16),
    [Convert]::ToByte($h.Substring(2, 2), 16),
    [Convert]::ToByte($h.Substring(4, 2), 16))
}

function Brush([string]$hex) {
  New-Object System.Windows.Media.SolidColorBrush (ConvertTo-Color $hex)
}

function Tint([string]$hex, [int]$alpha) {
  $color = ConvertTo-Color $hex
  New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb($alpha, $color.R, $color.G, $color.B))
}

function Accent-Gradient([string]$hex) {
  $color = ConvertTo-Color $hex
  $brush = New-Object System.Windows.Media.LinearGradientBrush
  $brush.StartPoint = New-Object System.Windows.Point(0, 0)
  $brush.EndPoint = New-Object System.Windows.Point(1, 0)
  $brush.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.Color]::FromArgb(120, $color.R, $color.G, $color.B), 0)))
  $brush.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.Color]::FromArgb(255, $color.R, $color.G, $color.B), 1)))
  return $brush
}

function Parsed-MinField([string]$text) {
  if ($null -eq $text) { return $null }
  if ($text -match '^\s*(\d{1,2}):(\d{2})\s*$') {
    $h = [int]$Matches[1]
    $m = [int]$Matches[2]
    if ($h -lt 24 -and $m -lt 60) { return ($h * 3600 + $m * 60) }
  }
  return $null
}

function Format-Clock([string]$text) {
  $sec = Parsed-MinField $text
  if ($null -eq $sec) { return '--:--' }
  return ('{0:00}:{1:00}' -f [math]::Floor($sec / 3600), [math]::Floor(($sec % 3600) / 60))
}

function Format-Duration([int]$seconds) {
  if ($seconds -lt 0) { $seconds = -$seconds }
  return ('{0:00}:{1:00}:{2:00}' -f [math]::Floor($seconds / 3600), [math]::Floor(($seconds % 3600) / 60), ($seconds % 60))
}

# ---------------------------------------------------------------------------
# 设置读写
# ---------------------------------------------------------------------------
$script:DataDir = if ($env:OFFWORK_COUNTDOWN_HOME) { $env:OFFWORK_COUNTDOWN_HOME } else { Join-Path $env:LOCALAPPDATA 'OffworkCountdown' }
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'

# %LOCALAPPDATA% 被策略限制时，退回到脚本旁边的 _data 目录，保证位置/时间能存住
$script:FallbackDir = Join-Path $scriptDir '_data'
$script:FallbackSettingsPath = Join-Path $script:FallbackDir 'settings.json'

$script:Cfg = @{ start = '09:00'; end = '18:00'; left = $null; top = $null; collapsed = $false }

function Load-Cfg {
  try {
    if (-not (Test-Path -LiteralPath $script:SettingsPath)) {
      if (-not (Test-Path -LiteralPath $script:FallbackSettingsPath)) { return }
      $script:DataDir = $script:FallbackDir
      $script:SettingsPath = $script:FallbackSettingsPath
    }
    $raw = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($key in 'start', 'end') {
      if ($raw.$key -is [string] -and $null -ne (Parsed-MinField $raw.$key)) { $script:Cfg[$key] = (Format-Clock $raw.$key) }
    }
    foreach ($key in 'left', 'top') {
      $value = $raw.$key
      if ($value -is [double] -or $value -is [int] -or $value -is [long]) { $script:Cfg[$key] = [double]$value }
    }
    if ($raw.collapsed -is [bool]) { $script:Cfg.collapsed = $raw.collapsed }
    if ((Parsed-MinField $script:Cfg.start) -ge (Parsed-MinField $script:Cfg.end)) {
      $script:Cfg.start = '09:00'
      $script:Cfg.end = '18:00'
    }
  }
  catch { }
}

function Save-Cfg {
  try {
    if (-not (Test-Path -LiteralPath $script:DataDir)) {
      New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null
    }
    $script:Cfg | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    return $true
  }
  catch {
    try {
      if ($script:DataDir -ne $script:FallbackDir) {
        if (-not (Test-Path -LiteralPath $script:FallbackDir)) {
          New-Item -ItemType Directory -Path $script:FallbackDir -Force | Out-Null
        }
        $script:Cfg | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:FallbackSettingsPath -Encoding UTF8
        $script:DataDir = $script:FallbackDir
        $script:SettingsPath = $script:FallbackSettingsPath
        return $true
      }
    }
    catch { }
    return $false
  }
}

Load-Cfg

# ---------------------------------------------------------------------------
# 主题
# ---------------------------------------------------------------------------
$script:IsDark = $false
try {
  $personalize = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop
  $script:IsDark = ($personalize.AppsUseLightTheme -eq 0)
}
catch { $script:IsDark = $false }

if ($script:IsDark) {
  $script:T = @{
    cardTop = '#FA232936'; cardEnd = '#FC171B24'
    border  = '#40FFFFFF'
    text    = '#FFF4F7FC'; text2 = '#FFB9C1CF'; text3 = '#FF9BA4B4'
    track   = '#FF313847'; field = '#1FFFFFFF'
    idle    = '#FF8E97A9'; working = '#FF7AA5FF'
    lastHour = '#FFF2B455'; done = '#FF4CD9A4'
    chipBg  = '#33FFFFFF'
    hover   = '#1FFFFFFF'
  }
}
else {
  $script:T = @{
    cardTop = '#FCFEFFFF'; cardEnd = '#FBEDF1F8'
    border  = '#22000000'
    text    = '#FF11141A'; text2 = '#FF4E5666'; text3 = '#FF6A7284'
    track   = '#FFDDE1E9'; field = '#0F000000'
    idle    = '#FF7D8598'; working = '#FF2C5FD6'
    lastHour = '#FF96570A'; done = '#FF0A7A4E'
    chipBg  = '#11000000'
    hover   = '#12000000'
  }
}

# ---------------------------------------------------------------------------
# 状态
# ---------------------------------------------------------------------------
function Get-PhaseInfo([datetime]$now) {
  $startSec = Parsed-MinField $script:Cfg.start
  if ($null -eq $startSec) { $startSec = 9 * 3600 }
  $endSec = Parsed-MinField $script:Cfg.end
  if ($null -eq $endSec) { $endSec = 18 * 3600 }

  $sec = $now.Hour * 3600 + $now.Minute * 60 + $now.Second
  $span = $endSec - $startSec
  if ($span -le 0) { $span = 32400 }

  $remaining = $endSec - $sec

  $phase = 'working'
  if ($remaining -le 0) { $phase = 'done' }
  elseif ($remaining -le 3600) { $phase = 'lastHour' }
  elseif ($sec -lt $startSec) { $phase = 'idle' }

  if ($remaining -le 0) { $progress = 1.0 }
  elseif ($sec -le $startSec) { $progress = 0.0 }
  else { $progress = [math]::Min(1.0, ($sec - $startSec) / [double]$span) }

  return [pscustomobject]@{
    Phase     = $phase
    Remaining = $remaining
    Overtime  = [math]::Max(0, -$remaining)
    Progress  = $progress
  }
}

function Get-Accent($phase) {
  switch ($phase) {
    'idle' { return $script:T.idle }
    'lastHour' { return $script:T.lastHour }
    'done' { return $script:T.done }
    default { return $script:T.working }
  }
}

function Get-PhaseLabel($phase) {
  switch ($phase) {
    'idle' { return '未上班' }
    'lastHour' { return '最后一小时' }
    'done' { return '已下班' }
    default { return '工作中' }
  }
}

# ---------------------------------------------------------------------------
# 控件工厂
# ---------------------------------------------------------------------------
function New-Glyph([string]$glyph, [double]$size, [string]$color) {
  $block = New-Object System.Windows.Controls.TextBlock
  $block.Text = $glyph
  $block.FontFamily = if ($script:HasMdl2) { New-Object System.Windows.Media.FontFamily($script:GlyphFont) } else { New-Object System.Windows.Media.FontFamily('Segoe UI Symbol, Segoe UI') }
  $block.FontSize = $size
  $block.Foreground = Brush $color
  $block.HorizontalAlignment = 'Center'
  $block.VerticalAlignment = 'Center'
  $block.TextAlignment = 'Center'
  $block.IsHitTestVisible = $false
  return $block
}

function Invoke-IconAction([string]$action) {
  switch ($action) {
    'settings' { Toggle-Settings }
    'collapse' { Toggle-Collapsed }
    default { }
  }
}

function New-IconButton([object]$visual, [string]$tip, [string]$action) {
  $button = New-Object System.Windows.Controls.Border
  $button.Width = 21
  $button.Height = 21
  $button.CornerRadius = New-Object System.Windows.CornerRadius(6)
  $button.Background = Brush '#00000000'
  $button.Tag = 'nodrag'
  $button.Uid = $action
  $button.Cursor = [System.Windows.Input.Cursors]::Hand
  $button.Child = $visual
  $button.ToolTip = $tip
  $button.HorizontalAlignment = 'Center'
  $button.VerticalAlignment = 'Center'
  $button.Add_MouseEnter({ param($s, $e) $s.Background = Tint $script:T.text 0x12 })
  $button.Add_MouseLeave({ param($s, $e) $s.Background = Brush '#00000000' })
  $button.Add_MouseLeftButtonUp({
      param($s, $e)
      $e.Handled = $true
      Invoke-IconAction $s.Uid
    })
  return $button
}

function New-TimeBox([string]$value) {
  $box = New-Object System.Windows.Controls.TextBox
  $box.Text = $value
  $box.Width = 68
  $box.Tag = 'nodrag'
  $box.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas, Cascadia Mono, Segoe UI')
  $box.FontSize = 12
  $box.Padding = New-Object System.Windows.Thickness(7, 4, 7, 4)
  $box.Background = Brush $script:T.field
  $box.Foreground = Brush $script:T.text
  $box.CaretBrush = Brush $script:T.text
  $box.BorderBrush = Brush $script:T.track
  $box.BorderThickness = New-Object System.Windows.Thickness(1)
  $box.TextAlignment = 'Center'
  $box.VerticalContentAlignment = 'Center'
  $box.Add_GotFocus({ param($s, $e) $s.SelectAll() })
  return $box
}

# ---------------------------------------------------------------------------
# 界面构建
# ---------------------------------------------------------------------------
$script:Window = New-Object System.Windows.Window
$window = $script:Window
$window.Title = $script:AppName
$window.WindowStyle = 'None'
$window.AllowsTransparency = $true
$window.Background = [System.Windows.Media.Brushes]::Transparent
$window.ShowInTaskbar = $false
$window.Topmost = $true
$window.ResizeMode = 'NoResize'
$window.SizeToContent = 'WidthAndHeight'
$window.WindowStartupLocation = 'Manual'

$root = New-Object System.Windows.Controls.Grid
$root.Margin = New-Object System.Windows.Thickness($script:RootMargin)

$glow = New-Object System.Windows.Controls.Border
$script:Glow = $glow
$glow.CornerRadius = New-Object System.Windows.CornerRadius(17)
$glow.BorderThickness = New-Object System.Windows.Thickness(1)
$glow.BorderBrush = Brush $script:T.working
$glow.Opacity = 0
$glow.IsHitTestVisible = $false
[void]$root.Children.Add($glow)

$card = New-Object System.Windows.Controls.Border
$script:Card = $card
$card.MinWidth = $script:CardWidth
$card.Width = $script:CardWidth
$card.CornerRadius = New-Object System.Windows.CornerRadius(16)
$card.BorderThickness = New-Object System.Windows.Thickness(0.75)
$card.BorderBrush = Brush $script:T.border
$card.Padding = New-Object System.Windows.Thickness(13, 11, 13, 12)
$card.Cursor = [System.Windows.Input.Cursors]::SizeAll
$card.Tag = 'card'

$cardBrush = New-Object System.Windows.Media.LinearGradientBrush
$cardBrush.StartPoint = New-Object System.Windows.Point(0, 0)
$cardBrush.EndPoint = New-Object System.Windows.Point(0.4, 1)
$cardBrush.GradientStops.Add((New-Object System.Windows.Media.GradientStop((ConvertTo-Color $script:T.cardTop), 0)))
$cardBrush.GradientStops.Add((New-Object System.Windows.Media.GradientStop((ConvertTo-Color $script:T.cardEnd), 1)))
$card.Background = $cardBrush

$shadow = New-Object System.Windows.Media.Effects.DropShadowEffect
$shadow.BlurRadius = 24
$shadow.ShadowDepth = 5
$shadow.Direction = 270
$shadow.Opacity = if ($script:IsDark) { 0.62 } else { 0.22 }
$shadow.Color = [System.Windows.Media.Colors]::Black
$card.Effect = $shadow

[void]$root.Children.Add($card)
$window.Content = $root

$body = New-Object System.Windows.Controls.StackPanel
$card.Child = $body

# ---- 头部 ----
$head = New-Object System.Windows.Controls.Grid
$head.Tag = 'nodrag'
$col0 = New-Object System.Windows.Controls.ColumnDefinition
$col0.Width = 'Auto'
$col1 = New-Object System.Windows.Controls.ColumnDefinition
$col1.Width = New-Object System.Windows.GridLength(1, 'Star')
$col2 = New-Object System.Windows.Controls.ColumnDefinition
$col2.Width = 'Auto'
$col3 = New-Object System.Windows.Controls.ColumnDefinition
$col3.Width = 'Auto'
[void]$head.ColumnDefinitions.Add($col0)
[void]$head.ColumnDefinitions.Add($col1)
[void]$head.ColumnDefinitions.Add($col2)
[void]$head.ColumnDefinitions.Add($col3)

$dot = New-Object System.Windows.Shapes.Ellipse
$script:Dot = $dot
$dot.Width = 7
$dot.Height = 7
$dot.Fill = Brush $script:T.working
$dot.VerticalAlignment = 'Center'
$dot.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
[System.Windows.Controls.Grid]::SetColumn($dot, 0)
[void]$head.Children.Add($dot)

$lblTitle = New-Object System.Windows.Controls.TextBlock
$lblTitle.Text = '下班倒计时'
$lblTitle.FontSize = 11
$lblTitle.FontWeight = 'SemiBold'
$lblTitle.Foreground = Brush $script:T.text2
$lblTitle.VerticalAlignment = 'Center'
$lblTitle.IsHitTestVisible = $false
[System.Windows.Controls.Grid]::SetColumn($lblTitle, 1)
[void]$head.Children.Add($lblTitle)

# 齿轮：设置
$gear = New-IconButton (New-Glyph $script:GlyphGear 12 $script:T.text3) '设置上下班时间' 'settings'
$gear.Margin = New-Object System.Windows.Thickness(0, 0, 3, 0)
[System.Windows.Controls.Grid]::SetColumn($gear, 2)
[void]$head.Children.Add($gear)

# 箭头：收起 / 展开
$script:ChevronHi = New-Glyph $script:GlyphUp 10 $script:T.text3
$script:ChevronLo = New-Glyph $script:GlyphDown 10 $script:T.text3
$chevronHolder = New-Object System.Windows.Controls.Grid
$chevronHolder.IsHitTestVisible = $false
[void]$chevronHolder.Children.Add($script:ChevronLo)
[void]$chevronHolder.Children.Add($script:ChevronHi)
$script:ChevronHi.Visibility = 'Collapsed'
$collapseButton = New-IconButton $chevronHolder '收起为小胶囊' 'collapse'
[System.Windows.Controls.Grid]::SetColumn($collapseButton, 3)
[void]$head.Children.Add($collapseButton)

[void]$body.Children.Add($head)

# ---- 展开内容 ----
$expanded = New-Object System.Windows.Controls.StackPanel
$script:ExpandedPanel = $expanded
[void]$body.Children.Add($expanded)

$lblTime = New-Object System.Windows.Controls.TextBlock
$script:LblTime = $lblTime
$lblTime.Text = '00:00:00'
$lblTime.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas, Cascadia Mono, Segoe UI')
$lblTime.FontSize = 30
$lblTime.FontWeight = 'SemiBold'
$lblTime.Foreground = Brush $script:T.text
$lblTime.Margin = New-Object System.Windows.Thickness(0, 7, 0, 0)
[void]$expanded.Children.Add($lblTime)

$sub = New-Object System.Windows.Controls.StackPanel
$sub.Orientation = 'Horizontal'
$sub.Margin = New-Object System.Windows.Thickness(0, 6, 0, 0)
[void]$expanded.Children.Add($sub)

$chip = New-Object System.Windows.Controls.Border
$script:ChipBorder = $chip
$chip.CornerRadius = New-Object System.Windows.CornerRadius(999)
$chip.Padding = New-Object System.Windows.Thickness(7, 1, 7, 1)
$chip.Background = Brush $script:T.chipBg
$chip.VerticalAlignment = 'Center'
$lblChip = New-Object System.Windows.Controls.TextBlock
$script:LblChip = $lblChip
$lblChip.Text = '工作中'
$lblChip.FontSize = 10
$lblChip.FontWeight = 'SemiBold'
$lblChip.Foreground = Brush $script:T.text
$chip.Child = $lblChip
[void]$sub.Children.Add($chip)

$lblSub = New-Object System.Windows.Controls.TextBlock
$lblSub.Text = '距离下班'
$lblSub.FontSize = 11
$lblSub.Foreground = Brush $script:T.text3
$lblSub.VerticalAlignment = 'Center'
$lblSub.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
[void]$sub.Children.Add($lblSub)

$track = New-Object System.Windows.Controls.Border
$script:Track = $track
$track.Height = 4
$track.Margin = New-Object System.Windows.Thickness(0, 9, 0, 0)
$track.CornerRadius = New-Object System.Windows.CornerRadius(999)
$track.Background = Brush $script:T.track
$track.ClipToBounds = $true
[void]$expanded.Children.Add($track)
$trackGrid = New-Object System.Windows.Controls.Grid
$track.Child = $trackGrid
$fill = New-Object System.Windows.Controls.Border
$script:Fill = $fill
$fill.HorizontalAlignment = 'Left'
$fill.Width = 0
$fill.CornerRadius = New-Object System.Windows.CornerRadius(999)
$fill.Background = Accent-Gradient $script:T.working
[void]$trackGrid.Children.Add($fill)

$lblFoot = New-Object System.Windows.Controls.TextBlock
$script:LblFoot = $lblFoot
$lblFoot.Text = '09:00 → 18:00'
$lblFoot.FontSize = 10
$lblFoot.Foreground = Brush $script:T.text3
$lblFoot.Margin = New-Object System.Windows.Thickness(0, 7, 0, 0)
[void]$expanded.Children.Add($lblFoot)

# ---- 设置区 ----
$settings = New-Object System.Windows.Controls.StackPanel
$script:SettingsPanel = $settings
$settings.Visibility = 'Collapsed'
$settings.Tag = 'nodrag'
$settings.Margin = New-Object System.Windows.Thickness(0, 10, 0, 0)
[void]$expanded.Children.Add($settings)

$settingsBorder = New-Object System.Windows.Controls.Border
$settingsBorder.BorderThickness = New-Object System.Windows.Thickness(0, 0.75, 0, 0)
$settingsBorder.BorderBrush = Brush $script:T.border
$settingsBorder.Padding = New-Object System.Windows.Thickness(0, 9, 0, 0)
$settingsBorder.Tag = 'nodrag'
[void]$settings.Children.Add($settingsBorder)

$settingsBody = New-Object System.Windows.Controls.StackPanel
$settingsBody.Tag = 'nodrag'
$settingsBorder.Child = $settingsBody

function New-TimeRow([string]$label, [string]$value) {
  $row = New-Object System.Windows.Controls.StackPanel
  $row.Orientation = 'Horizontal'
  $row.Tag = 'nodrag'
  $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)
  $text = New-Object System.Windows.Controls.TextBlock
  $text.Text = $label
  $text.FontSize = 11
  $text.Foreground = Brush $script:T.text2
  $text.VerticalAlignment = 'Center'
  $text.Width = 72
  $text.IsHitTestVisible = $false
  [void]$row.Children.Add($text)
  [void]$row.Children.Add((New-TimeBox $value))
  return $row
}

[void]$settingsBody.Children.Add((New-TimeRow '上班时间' $script:Cfg.start))
$script:StartBox = $settingsBody.Children[0].Children[1]

[void]$settingsBody.Children.Add((New-TimeRow '下班时间' $script:Cfg.end))
$script:EndBox = $settingsBody.Children[1].Children[1]

$hintLabel = New-Object System.Windows.Controls.TextBlock
$script:HintLabel = $hintLabel
$hintLabel.Text = '输入 HH:MM，回车或失焦即保存'
$hintLabel.FontSize = 10
$hintLabel.Foreground = Brush $script:T.text3
$hintLabel.TextWrapping = 'Wrap'
[void]$settingsBody.Children.Add($hintLabel)

$resetButton = New-Object System.Windows.Controls.TextBlock
$resetButton.Text = '重置位置'
$resetButton.FontSize = 10
$resetButton.Foreground = Brush $script:T.working
$resetButton.Cursor = [System.Windows.Input.Cursors]::Hand
$resetButton.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
$resetButton.Tag = 'nodrag'
$resetButton.Add_MouseLeftButtonUp({
    param($s, $e)
    $e.Handled = $true
    Reset-Position
  })
[void]$settingsBody.Children.Add($resetButton)

# ---- 收起态 ----
$collapsedPanel = New-Object System.Windows.Controls.StackPanel
$script:CollapsedPanel = $collapsedPanel
$collapsedPanel.Orientation = 'Horizontal'
$collapsedPanel.Visibility = 'Collapsed'
$collapsedPanel.Margin = New-Object System.Windows.Thickness(1, 0, 0, 0)
[void]$body.Children.Add($collapsedPanel)

$pillDot = New-Object System.Windows.Shapes.Ellipse
$script:PillDot = $pillDot
$pillDot.Width = 7
$pillDot.Height = 7
$pillDot.Fill = Brush $script:T.working
$pillDot.VerticalAlignment = 'Center'
$pillDot.Margin = New-Object System.Windows.Thickness(0, 0, 7, 0)
[void]$collapsedPanel.Children.Add($pillDot)

$pillLabel = New-Object System.Windows.Controls.TextBlock
$pillLabel.Text = '下班'
$pillLabel.FontSize = 11
$pillLabel.Foreground = Brush $script:T.text2
$pillLabel.VerticalAlignment = 'Center'
[void]$collapsedPanel.Children.Add($pillLabel)

$lblPill = New-Object System.Windows.Controls.TextBlock
$script:LblPill = $lblPill
$lblPill.Text = '00:00:00'
$lblPill.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas, Cascadia Mono, Segoe UI')
$lblPill.FontSize = 13
$lblPill.FontWeight = 'SemiBold'
$lblPill.Foreground = Brush $script:T.text
$lblPill.VerticalAlignment = 'Center'
$lblPill.Margin = New-Object System.Windows.Thickness(7, 0, 4, 0)
[void]$collapsedPanel.Children.Add($lblPill)

# ---------------------------------------------------------------------------
# 行为
# ---------------------------------------------------------------------------
function Test-NoDrag($source) {
  $current = $source
  try {
    while ($null -ne $current) {
      if ($current -is [System.Windows.FrameworkElement]) {
        if ("$($current.Tag)" -eq 'nodrag') { return $true }
        if ([object]::ReferenceEquals($current, $script:Card)) { return $false }
      }
      if ($current -is [System.Windows.Media.Visual] -or $current -is [System.Windows.Media.Media3D.Visual3D]) {
        $current = [System.Windows.Media.VisualTreeHelper]::GetParent($current)
      }
      else { return $false }
    }
  }
  catch { return $false }
  return $false
}

# Screen.WorkingArea 给的是物理像素，而 WPF 的 Window.Left/Top 是 DIP。
# 用窗口的「设备像素 → DIP」变换矩阵换算，才能在多显示器 + 缩放不一致时正确比较。
function ConvertTo-DipRect($rect) {
  $rx = [double]$rect.X
  $ry = [double]$rect.Y
  $rw = [double]$rect.Width
  $rh = [double]$rect.Height

  $matrix = $null
  try {
    $source = [System.Windows.PresentationSource]::FromVisual($script:Window)
    if ($null -ne $source -and $null -ne $source.CompositionTarget) {
      $matrix = $source.CompositionTarget.TransformFromDevice
    }
  }
  catch { $matrix = $null }

  if ($null -eq $matrix) { return (New-Object System.Windows.Rect($rx, $ry, $rw, $rh)) }

  $topLeft = $matrix.Transform((New-Object System.Windows.Point($rx, $ry)))
  $bottomRight = $matrix.Transform((New-Object System.Windows.Point(($rx + $rw), ($ry + $rh))))
  return (New-Object System.Windows.Rect($topLeft.X, $topLeft.Y, ($bottomRight.X - $topLeft.X), ($bottomRight.Y - $topLeft.Y)))
}

function Get-PrimaryWorkArea {
  if ($script:HasScreens) {
    try { return (ConvertTo-DipRect ([System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea)) } catch { }
  }
  return [System.Windows.SystemParameters]::WorkArea
}

function Get-ScreenWorkArea([double]$left, [double]$top, [double]$width, [double]$height) {
  # 在所有屏幕里挑：与窗口矩形重叠面积最大的那块；完全不重叠时挑中心点最近的那块。
  if (-not $script:HasScreens) { return [System.Windows.SystemParameters]::WorkArea }

  $screens = $null
  try { $screens = [System.Windows.Forms.Screen]::AllScreens } catch { }
  if ($null -eq $screens -or $screens.Count -eq 0) { return [System.Windows.SystemParameters]::WorkArea }

  $cx = $left + $width / 2
  $cy = $top + $height / 2
  $best = $null
  $bestArea = -1.0
  $nearest = $null
  $bestDist = [double]::MaxValue

  foreach ($screen in $screens) {
    $b = ConvertTo-DipRect $screen.WorkingArea
    $il = [math]::Max($left, $b.Left)
    $it = [math]::Max($top, $b.Top)
    $ir = [math]::Min($left + $width, $b.Right)
    $ib = [math]::Min($top + $height, $b.Bottom)
    if ($ir -gt $il -and $ib -gt $it) {
      $area = ($ir - $il) * ($ib - $it)
      if ($area -gt $bestArea) { $bestArea = $area; $best = $b }
    }
    $sx = [math]::Max($b.Left, [math]::Min($cx, $b.Right))
    $sy = [math]::Max($b.Top, [math]::Min($cy, $b.Bottom))
    $dist = ($sx - $cx) * ($sx - $cx) + ($sy - $cy) * ($sy - $cy)
    if ($dist -lt $bestDist) { $bestDist = $dist; $nearest = $b }
  }

  if ($null -ne $best) { return $best }
  if ($null -ne $nearest) { return $nearest }
  return [System.Windows.SystemParameters]::WorkArea
}

function Clamp-Window {
  $width = $script:Window.ActualWidth
  $height = $script:Window.ActualHeight
  if ($width -le 0) { $width = $script:CardWidth + 2 * $script:RootMargin }
  if ($height -le 0) { $height = 160 }
  $work = Get-ScreenWorkArea $script:Window.Left $script:Window.Top $width $height
  $minLeft = [double]$work.Left
  $minTop = [double]$work.Top
  $maxLeft = [math]::Max($minLeft, [double]$work.Right - $width)
  $maxTop = [math]::Max($minTop, [double]$work.Bottom - $height)
  if ($script:Window.Left -lt $minLeft) { $script:Window.Left = $minLeft }
  if ($script:Window.Top -lt $minTop) { $script:Window.Top = $minTop }
  if ($script:Window.Left -gt $maxLeft) { $script:Window.Left = $maxLeft }
  if ($script:Window.Top -gt $maxTop) { $script:Window.Top = $maxTop }
}

function Save-Position {
  Clamp-Window
  $script:Cfg.left = [math]::Round($script:Window.Left)
  $script:Cfg.top = [math]::Round($script:Window.Top)
  [void](Save-Cfg)
}

function Reset-Position {
  $work = Get-PrimaryWorkArea
  $script:Window.Left = [double]$work.Right - $script:Window.ActualWidth - 24
  $script:Window.Top = [double]$work.Top + 64
  Save-Position
}

function Set-Collapsed([bool]$collapsed) {
  $script:Cfg.collapsed = $collapsed
  if ($collapsed) {
    $script:ExpandedPanel.Visibility = 'Collapsed'
    $script:CollapsedPanel.Visibility = 'Visible'
    $script:Card.MinWidth = 0
    $script:Card.Width = [double]::NaN
  }
  else {
    $script:ExpandedPanel.Visibility = 'Visible'
    $script:CollapsedPanel.Visibility = 'Collapsed'
    $script:Card.MinWidth = $script:CardWidth
    $script:Card.Width = $script:CardWidth
  }
  if ($script:Window.IsLoaded) {
    # 尺寸变了，重新保证整卡还在当前所在的那块屏幕里
    $script:Window.UpdateLayout()
    Clamp-Window
  }
  [void](Save-Cfg)
}

function Toggle-Collapsed { Set-Collapsed (-not $script:Cfg.collapsed) }

function Toggle-Settings {
  $open = $script:SettingsPanel.Visibility -ne 'Visible'
  if ($open) {
    $script:SettingsPanel.Visibility = 'Visible'
    $script:ChevronHi.Visibility = 'Visible'
    $script:ChevronLo.Visibility = 'Collapsed'
    $script:StartBox.Text = $script:Cfg.start
    $script:EndBox.Text = $script:Cfg.end
    $script:StartBox.Focus() | Out-Null
    $script:StartBox.SelectAll()
  }
  else {
    $script:SettingsPanel.Visibility = 'Collapsed'
    $script:ChevronHi.Visibility = 'Collapsed'
    $script:ChevronLo.Visibility = 'Visible'
  }
  return $open
}

function Apply-Times {
  $startSec = Parsed-MinField $script:StartBox.Text
  $endSec = Parsed-MinField $script:EndBox.Text

  if ($null -eq $startSec -or $null -eq $endSec -or $endSec -le $startSec) {
    $script:StartBox.BorderBrush = Brush '#FFD14A4A'
    $script:EndBox.BorderBrush = Brush '#FFD14A4A'
    $script:HintLabel.Text = '格式需为 HH:MM，且下班时间晚于上班时间'
    $script:HintLabel.Foreground = Brush '#FFD14A4A'
    return $false
  }

  $script:Cfg.start = Format-Clock $script:StartBox.Text
  $script:Cfg.end = Format-Clock $script:EndBox.Text
  $script:StartBox.Text = $script:Cfg.start
  $script:EndBox.Text = $script:Cfg.end
  $script:StartBox.BorderBrush = Brush $script:T.track
  $script:EndBox.BorderBrush = Brush $script:T.track
  $script:HintLabel.Text = '已保存'
  $script:HintLabel.Foreground = Brush $script:T.text3
  [void](Save-Cfg)
  Update-Widget
  return $true
}

function Update-Widget {
  $state = Get-PhaseInfo (Get-Date)
  $accent = Get-Accent $state.Phase

  $script:Dot.Fill = Brush $accent
  $script:PillDot.Fill = Brush $accent
  $script:Glow.BorderBrush = Brush $accent
  $script:Fill.Background = Accent-Gradient $accent
  $script:ChipBorder.Background = Tint $accent 0x24

  if ($state.Phase -eq 'done') {
    $script:LblTime.Text = Format-Duration $state.Overtime
    $script:LblTime.FontSize = 22
    $script:LblTime.Foreground = Brush $accent
    $script:LblFoot.Text = '加班中 · {0} 下班' -f (Format-Clock $script:Cfg.end)
    $script:LblPill.Text = '+{0}' -f (Format-Duration $state.Overtime)
    $script:LblPill.Foreground = Brush $accent
    $script:LblChip.Foreground = Brush $accent
  }
  else {
    $script:LblTime.Text = Format-Duration $state.Remaining
    $script:LblTime.FontSize = 30
    $script:LblTime.Foreground = Brush $script:T.text
    $script:LblFoot.Text = '{0} → {1} · 完成 {2}%' -f (Format-Clock $script:Cfg.start), (Format-Clock $script:Cfg.end), [math]::Round($state.Progress * 100)
    $script:LblPill.Text = Format-Duration $state.Remaining
    $script:LblPill.Foreground = Brush $script:T.text
    $script:LblChip.Foreground = Brush $script:T.text
  }
  $script:LblChip.Text = Get-PhaseLabel $state.Phase

  $trackWidth = $script:Track.ActualWidth
  if ($trackWidth -le 0) { $trackWidth = 226 }
  $script:Fill.Width = [math]::Max(0, [math]::Min($trackWidth, $trackWidth * $state.Progress))
}

# ---- 拖动 / 双击 ----
$card.Add_MouseLeftButtonDown({
    param($s, $e)
    if ($e.ClickCount -eq 2) {
      if (-not (Test-NoDrag $e.OriginalSource)) { Toggle-Collapsed }
      return
    }
    if (Test-NoDrag $e.OriginalSource) { return }
    try { $script:Window.DragMove() } catch { }
    Save-Position
  })

# ---- 右键菜单 ----
$menu = New-Object System.Windows.Controls.ContextMenu
$miSettings = New-Object System.Windows.Controls.MenuItem
$miSettings.Header = '设置上下班时间'
$miSettings.Add_Click({ [void](Toggle-Settings) })
$miToggle = New-Object System.Windows.Controls.MenuItem
$miToggle.Header = '收起 / 展开'
$miToggle.Add_Click({ Toggle-Collapsed })
$miReset = New-Object System.Windows.Controls.MenuItem
$miReset.Header = '重置位置'
$miReset.Add_Click({ Reset-Position })
$miExit = New-Object System.Windows.Controls.MenuItem
$miExit.Header = '退出'
$miExit.Add_Click({ $script:Window.Close() })
[void]$menu.Items.Add($miSettings)
[void]$menu.Items.Add($miToggle)
[void]$menu.Items.Add($miReset)
[void]$menu.Items.Add((New-Object System.Windows.Controls.Separator))
[void]$menu.Items.Add($miExit)
$card.ContextMenu = $menu

# ---- 时间输入 ----
$script:StartBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Enter' -or $e.Key -eq 'Return') { [void](Apply-Times); $e.Handled = $true } })
$script:EndBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Enter' -or $e.Key -eq 'Return') { [void](Apply-Times); $e.Handled = $true } })
$script:StartBox.Add_LostFocus({ [void](Apply-Times) })
$script:EndBox.Add_LostFocus({ [void](Apply-Times) })

# ---- 截图（预览用，不影响正常运行）----
function Save-Snapshot([string]$path) {
  $script:Window.UpdateLayout()
  $original = $script:Window.Background
  try {
    $script:Window.Background = Brush $SnapshotBg
    $script:Window.UpdateLayout()

    $scale = 2.0
    $width = [int][math]::Max(1, [math]::Ceiling($script:Window.ActualWidth * $scale))
    $height = [int][math]::Max(1, [math]::Ceiling($script:Window.ActualHeight * $scale))

    $bitmap = New-Object System.Windows.Media.Imaging.RenderTargetBitmap(
      $width, $height, (96 * $scale), (96 * $scale), [System.Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($script:Window)

    $encoder = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [System.IO.File]::Create($path)
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
    Write-Host "snapshot: $path ($width x $height)"

    $metrics = @(
      "window    {0:N1} x {1:N1}" -f $script:Window.ActualWidth, $script:Window.ActualHeight
      "position  left={0:N1} top={1:N1}" -f $script:Window.Left, $script:Window.Top
      "card      {0:N1} x {1:N1}" -f $script:Card.ActualWidth, $script:Card.ActualHeight
      "expanded  visible={0} high={1:N1}" -f $script:ExpandedPanel.Visibility, $script:ExpandedPanel.ActualHeight
      "pill      visible={0} high={1:N1}" -f $script:CollapsedPanel.Visibility, $script:CollapsedPanel.ActualHeight
      "gear      1x1={0}" -f ('{0:N1}' -f $gear.ActualWidth)
      "collapse  1x1={0}" -f ('{0:N1}' -f $collapseButton.ActualWidth)
      "gear x={0:N1}  collapse x={1:N1}" -f $gear.TranslatePoint((New-Object System.Windows.Point(0, 0)), $script:Card).X, $collapseButton.TranslatePoint((New-Object System.Windows.Point(0, 0)), $script:Card).X
      "time      {0} font={1} w={2:N1}" -f $script:LblTime.Text, $script:LblTime.FontSize, $script:LblTime.ActualWidth
      "track     w={0:N1} fill={1:N1}" -f $script:Track.ActualWidth, $script:Fill.Width
      "foot      {0}" -f $script:LblFoot.Text
    )
    [System.IO.File]::WriteAllLines([System.IO.Path]::ChangeExtension($path, '.txt'), $metrics)
    $metrics | ForEach-Object { Write-Host "  $_" }
  }
  finally {
    $script:Window.Background = $original
  }
}

# ---- 载入 ----
$window.Add_Loaded({
    $work = Get-PrimaryWorkArea
    if ($null -ne $script:Cfg.left -and $null -ne $script:Cfg.top) {
      $script:Window.Left = [double]$script:Cfg.left
      $script:Window.Top = [double]$script:Cfg.top
    }
    else {
      $script:Window.Left = [double]$work.Right - $script:Window.ActualWidth - 24
      $script:Window.Top = [double]$work.Top + 64
    }
    if ($SnapshotCollapsed) { Set-Collapsed $true }
    Clamp-Window
    if ($script:Cfg.collapsed) { Set-Collapsed $true }
    Update-Widget
    Save-Position

    if ($Snapshot) {
      $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::ApplicationIdle, [action]{
          try { Save-Snapshot $Snapshot } catch { }
          $script:Window.Close()
        }) | Out-Null
    }
  })

$window.Add_Closing({ Save-Position })

# 显示器增删 / 分辨率变化后，把卡片拉回仍然存在的屏幕上
try {
  [Microsoft.Win32.SystemEvents]::DisplaySettingsChanged += {
    try {
      $script:Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [action]{
          if ($script:Window.IsLoaded) {
            $script:Window.UpdateLayout()
            Clamp-Window
            Save-Position
          }
        }) | Out-Null
    }
    catch { }
  }
}
catch { }

# ---- 主循环 ----
$script:Tick = 0
$script:Pulse = 0.0
$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(250)
$script:Timer.Add_Tick({
    $script:Tick++
    Update-Widget

    if ((Get-PhaseInfo (Get-Date)).Phase -eq 'done') {
      $script:Pulse = ($script:Pulse + 0.055) % 1.0
      $script:Glow.Opacity = 0.12 + 0.7 * (1 - [math]::Abs(2 * $script:Pulse - 1))
    }
    else {
      $script:Glow.Opacity = 0
    }

    if ($script:Tick % 12 -eq 0) { $script:Window.Topmost = $true }
  })

# ---------------------------------------------------------------------------
# 自检：不显示窗口，验证构建 / 交互函数 / 配置读写
# ---------------------------------------------------------------------------
if ($SelfTest) {
  $results = New-Object System.Collections.ArrayList
  function Assert([string]$name, [bool]$ok, [string]$detail) {
    [void]$results.Add([pscustomobject]@{ Name = $name; Ok = $ok; Detail = $detail })
  }

  Assert 'window built' ($null -ne $script:Card -and $null -ne $script:ExpandedPanel) ''
  Assert 'gear is settings' ($gear.Uid -eq 'settings') $gear.Uid
  Assert 'chevron is collapse' ($collapseButton.Uid -eq 'collapse') $collapseButton.Uid
  Assert 'icons differ' (-not [object]::ReferenceEquals($gear.Child, $collapseButton.Child)) ''
  Assert 'gear glyph present' ($gear.Child.Text -eq $script:GlyphGear) $gear.Child.Text
  Assert 'chevron glyph present' ($script:ChevronLo.Text -eq $script:GlyphDown) $script:ChevronLo.Text
  Assert 'settings starts closed' ($script:SettingsPanel.Visibility -eq 'Collapsed') ''
  $opened = Toggle-Settings
  Assert 'settings opens' ($opened -and $script:SettingsPanel.Visibility -eq 'Visible') ''
  $closed = Toggle-Settings
  Assert 'settings closes' ((-not $closed) -and $script:SettingsPanel.Visibility -eq 'Collapsed') ''

  Set-Collapsed $true
  Assert 'collapse hides expanded' ($script:ExpandedPanel.Visibility -eq 'Collapsed') ''
  Assert 'collapse shows pill' ($script:CollapsedPanel.Visibility -eq 'Visible') ''
  Set-Collapsed $false
  Assert 'expand restores' ($script:ExpandedPanel.Visibility -eq 'Visible' -and $script:CollapsedPanel.Visibility -eq 'Collapsed') ''

  $script:StartBox.Text = '09:00'
  $script:EndBox.Text = '18:00'
  Assert 'valid times accepted' (Apply-Times) "start=$($script:Cfg.start) end=$($script:Cfg.end)"
  Assert 'café text preserved' ($script:Cfg.end -eq '18:00') $script:Cfg.end

  $script:StartBox.Text = 'abc'
  $script:EndBox.Text = '18:00'
  Assert 'invalid time rejected' (-not (Apply-Times)) ''
  Assert 'invalid keeps old config' ($script:Cfg.start -eq '09:00') $script:Cfg.start

  $script:StartBox.Text = '18:00'
  $script:EndBox.Text = '09:00'
  Assert 'inverted range rejected' (-not (Apply-Times)) ''

  $script:StartBox.Text = '09:00'
  $script:EndBox.Text = '18:30'
  Assert 'half hour accepted' ((Apply-Times) -and $script:Cfg.end -eq '18:30') $script:Cfg.end
  $script:Cfg.end = '18:00'
  $script:Cfg.start = '09:00'

  Assert 'config saved' (Save-Cfg) $script:SettingsPath
  Assert 'config file exists' (Test-Path -LiteralPath $script:SettingsPath) ''

  $saved = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
  Assert 'config round-trip' ($saved.start -eq '09:00' -and $saved.end -eq '18:00') "$($saved.start)-$($saved.end)"

  $infoWorking = Get-PhaseInfo (Get-Date '2026-12-04T10:30:00')
  Assert '10:30 is working' ($infoWorking.Phase -eq 'working') $infoWorking.Phase
  $infoLast = Get-PhaseInfo (Get-Date '2026-12-04T17:30:00')
  Assert '17:30 is lastHour' ($infoLast.Phase -eq 'lastHour') $infoLast.Phase
  $infoDone = Get-PhaseInfo (Get-Date '2026-12-04T19:15:00')
  Assert '19:15 is done' ($infoDone.Phase -eq 'done') $infoDone.Phase
  Assert 'overtime counts' ($infoDone.Overtime -eq 4500) $infoDone.Overtime
  $infoIdle = Get-PhaseInfo (Get-Date '2026-12-04T07:20:00')
  Assert '07:20 is idle' ($infoIdle.Phase -eq 'idle') $infoIdle.Phase
  Assert 'progress at 10:30' ([math]::Abs($infoWorking.Progress - (5400.0 / 32400.0)) -lt 0.001) $infoWorking.Progress

  $failed = @($results | Where-Object { -not $_.Ok })
  foreach ($row in $results) {
    '{0} {1}{2}' -f $(if ($row.Ok) { '[ok]  ' } else { '[FAIL]' }), $row.Name, $(if ($row.Detail) { " -> $($row.Detail)" } else { '' })
  }
  "`n$($results.Count - $failed.Count)/$($results.Count) passed"
  if ($script:mutex) { $script:mutex.ReleaseMutex() }
  if ($failed.Count -gt 0) { exit 1 }
  exit 0
}

# ---------------------------------------------------------------------------
# 运行
# ---------------------------------------------------------------------------
$script:Timer.Start()
try {
  [void]$window.ShowDialog()
}
finally {
  $script:Timer.Stop()
  if ($script:mutex) { $script:mutex.ReleaseMutex() }
}
