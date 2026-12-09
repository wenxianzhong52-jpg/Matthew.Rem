# Matthew.Rem - floating reminder ball (PowerShell 5.1 + WPF, zero dependencies)
$ErrorActionPreference = 'Stop'

$AppName   = 'Matthew.Rem'
$Dir       = Join-Path $env:USERPROFILE 'Matthew.Rem'
$TodoFile  = Join-Path $Dir 'todos.json'
$StateFile = Join-Path $Dir 'state.json'
$LogFile   = Join-Path $Dir 'error.log'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$Inv       = [System.Globalization.CultureInfo]::InvariantCulture
$script:idsAdded = $false

if (-not (Test-Path -LiteralPath $Dir)) { [void](New-Item -ItemType Directory -Path $Dir -Force) }

function Write-Log([string]$msg) {
    try { Add-Content -LiteralPath $LogFile -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -Encoding UTF8 } catch {}
}

# ---------------------------------------------------------------- data layer
function New-Id { return [guid]::NewGuid().ToString('N').Substring(0, 8) }

function To-Bool($v) {
    if ($null -eq $v) { return $false }
    if ($v -is [bool]) { return $v }
    $s = ([string]$v).Trim().ToLowerInvariant()
    return ($s -in @('true', '1', 'yes', 'y', 'done', [string][char]0x662F, ([string][char]0x5B8C + [char]0x6210)))
}

function Read-Root {
    # returns $null when the file is unreadable / invalid JSON (never overwrite in that case)
    if (-not (Test-Path -LiteralPath $TodoFile)) { return [pscustomobject]@{ version = 1; items = @() } }
    try { $txt = [System.IO.File]::ReadAllText($TodoFile, [System.Text.Encoding]::UTF8) } catch { return $null }
    if ([string]::IsNullOrWhiteSpace($txt)) { return [pscustomobject]@{ version = 1; items = @() } }
    try { $obj = ConvertFrom-Json -InputObject $txt } catch { return $null }
    if ($obj -is [System.Array]) { $obj = [pscustomobject]@{ version = 1; items = $obj } }
    if ($null -eq $obj) { return [pscustomobject]@{ version = 1; items = @() } }
    if (-not ($obj.PSObject.Properties.Name -contains 'items')) { Add-Member -InputObject $obj -NotePropertyName items -NotePropertyValue @() }
    return $obj
}

function Get-Items($root) {
    $list = New-Object System.Collections.ArrayList
    foreach ($raw in @($root.items)) {
        if ($null -eq $raw) { continue }
        if ($raw -is [string]) {
            $it = [pscustomobject][ordered]@{ id = ''; text = $raw; done = $false; due = $null }
            $script:idsAdded = $true
        } else { $it = $raw }
        foreach ($p in @('id', 'text', 'done', 'due')) {
            if (-not ($it.PSObject.Properties.Name -contains $p)) { Add-Member -InputObject $it -NotePropertyName $p -NotePropertyValue $null }
        }
        if ([string]::IsNullOrWhiteSpace([string]$it.id)) { $it.id = New-Id; $script:idsAdded = $true }
        $it.done = To-Bool $it.done
        if ($null -eq $it.text) { $it.text = '' }
        [void]$list.Add($it)
    }
    return ,$list
}

function Save-Root($root, $list) {
    $root.items = $list.ToArray()
    $json = ConvertTo-Json -InputObject $root -Depth 6
    [System.IO.File]::WriteAllText($TodoFile, $json, $Utf8NoBom)
    $script:lastStamp = Get-Stamp
}

function Get-Stamp {
    $f = Get-Item -LiteralPath $TodoFile -ErrorAction SilentlyContinue
    if ($f) { return ('{0}-{1}' -f $f.LastWriteTimeUtc.Ticks, $f.Length) }
    return ''
}

function Get-DueInfo($due) {
    if ($null -eq $due) { return $null }
    if ($due -is [datetime]) { return [pscustomobject]@{ Date = $due; HasTime = ($due.TimeOfDay.TotalSeconds -gt 0) } }
    $s = ([string]$due).Trim().Replace([string][char]0xFF1A, ':')
    if ($s -eq '') { return $null }
    $dt = [datetime]::MinValue
    $none = [System.Globalization.DateTimeStyles]::None
    foreach ($f in @('yyyy-M-d H:mm', 'yyyy-M-d H:mm:ss', 'yyyy-M-d\THH:mm', 'yyyy-M-d\THH:mm:ss', 'yyyy/M/d H:mm', 'M-d H:mm', 'M/d H:mm', 'H:mm')) {
        if ([datetime]::TryParseExact($s, $f, $Inv, $none, [ref]$dt)) { return [pscustomobject]@{ Date = $dt; HasTime = $true } }
    }
    foreach ($f in @('yyyy-M-d', 'yyyy/M/d', 'M-d', 'M/d')) {
        if ([datetime]::TryParseExact($s, $f, $Inv, $none, [ref]$dt)) { return [pscustomobject]@{ Date = $dt.Date; HasTime = $false } }
    }
    return $null
}

function ConvertTo-DueString($info) {
    if ($null -eq $info) { return $null }
    if ($info.HasTime) { return $info.Date.ToString('yyyy-MM-dd HH:mm', $Inv) }
    return $info.Date.ToString('yyyy-MM-dd', $Inv)
}

function Format-Due($info) {
    $now = Get-Date; $d = $info.Date
    $diff = ($d.Date - $now.Date).Days
    if ($diff -eq 0) { $day = 'Today' }
    elseif ($diff -eq 1) { $day = 'Tomorrow' }
    elseif ($diff -eq -1) { $day = 'Yesterday' }
    else { $day = $d.ToString('MMM d', $Inv) }
    if ($info.HasTime) { $txt = $day + ' ' + $d.ToString('HH:mm', $Inv); $over = ($d -lt $now) }
    else { $txt = $day; $over = ($d.Date -lt $now.Date) }
    return [pscustomobject]@{ Text = $txt; Overdue = $over; Today = ($diff -eq 0) }
}

function Get-Prop($o, [string]$n) { $p = $o.PSObject.Properties[$n]; if ($p) { return $p.Value }; return $null }
function Set-Prop($o, [string]$n, $v) {
    if ($o.PSObject.Properties[$n]) { $o.$n = $v } else { Add-Member -InputObject $o -NotePropertyName $n -NotePropertyValue $v }
}
function Get-RemindBefore($it) {
    $v = Get-Prop $it 'remindBefore'
    $n = 0
    if ($null -ne $v -and [int]::TryParse([string]$v, [ref]$n) -and $n -gt 0) { return $n }
    return 0
}
function Get-NowStamp { return (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $Inv) }
function Get-StampDate($v) {
    if ($null -eq $v -or [string]$v -eq '') { return $null }
    $i = Get-DueInfo $v
    if ($i) { return $i.Date }
    return $null
}

# Should this item pop a reminder right now?  (only items with a due TIME; date-only items never pop up)
function Test-ReminderDue($it, [datetime]$now) {
    if (To-Bool $it.done) { return $false }
    $info = Get-DueInfo $it.due
    if ($null -eq $info -or -not $info.HasTime) { return $false }
    $su = Get-StampDate (Get-Prop $it 'snoozeUntil')
    if ($su) { return ($now -ge $su) }
    $last = Get-StampDate (Get-Prop $it 'remindedAt')
    $points = @($info.Date)
    $rb = Get-RemindBefore $it
    if ($rb -gt 0) { $points += $info.Date.AddMinutes(-$rb) }
    foreach ($pt in $points) {
        if ($pt -le $now -and ($null -eq $last -or $pt -gt $last)) { return $true }
    }
    return $false
}

function Update-Todos([string]$fn, $a1, $a2, $a3) {
    $root = Read-Root
    if ($null -eq $root) { $script:parseError = $true; Refresh-UI; return }
    $list = Get-Items $root
    & $fn $list $a1 $a2 $a3
    Save-Root $root $list
    $script:parseError = $false
    $script:Items = $list
    Refresh-UI
}
function Do-Toggle($list, $a1, $a2, $a3) {
    foreach ($it in $list) { if ([string]$it.id -eq [string]$a1) { $it.done = [bool]$a2; if ([bool]$a2) { Set-Prop $it 'snoozeUntil' $null } } }
}
function Do-Delete($list, $a1, $a2, $a3) {
    for ($i = $list.Count - 1; $i -ge 0; $i--) { if ([string]$list[$i].id -eq [string]$a1) { $list.RemoveAt($i) } }
}
function Do-Add($list, $a1, $a2, $a3) {
    $o = [pscustomobject][ordered]@{ id = (New-Id); text = $a1; done = $false; due = $a2; remindBefore = [int]$a3 }
    [void]$list.Add($o)
}
function Do-MarkFired($list, $a1, $a2, $a3) {
    $ids = @($a1)
    foreach ($it in $list) {
        if ($ids -contains [string]$it.id) { Set-Prop $it 'remindedAt' (Get-NowStamp); Set-Prop $it 'snoozeUntil' $null }
    }
}
function Do-Snooze($list, $a1, $a2, $a3) {
    foreach ($it in $list) {
        if ([string]$it.id -eq [string]$a1) {
            Set-Prop $it 'remindedAt' (Get-NowStamp)
            Set-Prop $it 'snoozeUntil' ((Get-Date).AddMinutes([int]$a2).ToString('yyyy-MM-dd HH:mm:ss', $Inv))
        }
    }
}

function Load-Todos {
    $root = Read-Root
    if ($null -eq $root) { $script:parseError = $true; return }
    $script:idsAdded = $false
    $list = Get-Items $root
    $script:parseError = $false
    $script:Items = $list
    if ($script:idsAdded) { try { Save-Root $root $list } catch { Write-Log $_.Exception.Message } }
    $script:lastStamp = Get-Stamp
}

if ($env:MREM_TEST) { return }   # unit-test hook: stop after data layer

# ---------------------------------------------------------------- UI
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

$mutex = New-Object System.Threading.Mutex($false, 'Local\Matthew.Rem.Singleton')
if (-not $mutex.WaitOne(0)) { exit 0 }

$script:Items = New-Object System.Collections.ArrayList
$script:parseError = $false
$script:lastStamp = ''
$script:expanded = $false
$script:panelMoved = $false
$script:quitting = $false
$script:ballLeft = 0.0
$script:ballTop = 0.0
$script:selectedDate = $null
$script:calMonth = (Get-Date).Date.AddDays(1 - (Get-Date).Day)
$script:calVisible = $true
$script:remindOptions = @(0, 5, 15, 30, 60)
$script:remindIdx = 0
$script:remWin = $null
$script:remQueue = New-Object 'System.Collections.Generic.Queue[string]'
$script:recentFired = @{}
$script:openCount = 0

$T_Hide    = 'Hide'
$T_Show    = 'Show'
$T_Quit    = 'Quit'
$T_Fold    = 'Collapse'
$T_Unfold  = 'Expand'

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Matthew.Rem" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ResizeMode="NoResize" SizeToContent="WidthAndHeight"
        ShowActivated="False" WindowStartupLocation="Manual" UseLayoutRounding="True"
        FontFamily="Microsoft YaHei UI, Segoe UI">
  <Window.Resources>
    <Style x:Key="Flat" TargetType="Button">
      <Setter Property="Foreground" Value="#FFB6C0DD"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Padding" Value="8,3"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#33FFFFFF"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Padding" Value="12,6"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="#FF6C8CFF" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FF8AA3FF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Input" TargetType="TextBox">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="CaretBrush" Value="White"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border Background="#26FFFFFF" CornerRadius="8" Padding="8,6" BorderThickness="1" BorderBrush="#22FFFFFF">
              <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Chk" TargetType="CheckBox">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="box" Width="18" Height="18" CornerRadius="5" BorderThickness="1.5" BorderBrush="#99B6C0DD" Background="Transparent" Cursor="Hand">
              <Path x:Name="tick" Data="M3.5,9 L7.5,13 L14.5,5" Stroke="White" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Visibility="Collapsed"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="box" Property="Background" Value="#FF6C8CFF"/>
                <Setter TargetName="box" Property="BorderBrush" Value="#FF6C8CFF"/>
                <Setter TargetName="tick" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Grid>
    <Grid x:Name="BallRoot" Width="76" Height="76" Cursor="Hand">
      <Ellipse Width="56" Height="56" HorizontalAlignment="Center" VerticalAlignment="Center">
        <Ellipse.Fill>
          <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
            <GradientStop Color="#FF6C8CFF" Offset="0"/>
            <GradientStop Color="#FF8E5CF7" Offset="1"/>
          </LinearGradientBrush>
        </Ellipse.Fill>
        <Ellipse.Effect>
          <DropShadowEffect BlurRadius="14" ShadowDepth="3" Opacity="0.4"/>
        </Ellipse.Effect>
      </Ellipse>
      <TextBlock x:Name="BallText" Text="To-do" Foreground="White" FontSize="13" FontWeight="Bold"
                 HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
      <Border x:Name="Badge" Background="#FFEF4444" CornerRadius="9" MinWidth="18" Height="18"
              HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,6,6,0" Padding="4,0"
              Visibility="Collapsed" IsHitTestVisible="False">
        <TextBlock x:Name="BadgeText" Text="0" Foreground="White" FontSize="11" FontWeight="Bold"
                   HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
    </Grid>
    <Border x:Name="PanelRoot" Visibility="Collapsed" Width="364" Margin="12" CornerRadius="16"
            Background="#F01E2233" BorderBrush="#33FFFFFF" BorderThickness="1" Padding="14">
      <Border.Effect>
        <DropShadowEffect BlurRadius="18" ShadowDepth="4" Opacity="0.45"/>
      </Border.Effect>
      <Grid>
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Grid x:Name="Header" Grid.Row="0" Background="Transparent" Margin="0,0,0,8" Cursor="SizeAll">
          <StackPanel HorizontalAlignment="Left">
            <TextBlock Text="Matthew.Rem" Foreground="White" FontSize="16" FontWeight="SemiBold"/>
            <TextBlock x:Name="SubText" Foreground="#FF9AA5C4" FontSize="11" Margin="0,2,0,0"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top">
            <Button x:Name="BtnCal" Content="Calendar" Style="{StaticResource Flat}"/>
            <Button x:Name="BtnHide" Content="Hide" Style="{StaticResource Flat}" Margin="2,0,0,0"/>
            <Button x:Name="BtnFold" Content="Collapse" Style="{StaticResource Flat}" Margin="2,0,0,0"/>
          </StackPanel>
        </Grid>
        <Grid Grid.Row="1" Margin="0,0,0,8">
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Left">
            <Button x:Name="BtnAll" Content="All" Style="{StaticResource Flat}" Padding="12,3"/>
            <Button x:Name="BtnToday" Content="Today" Style="{StaticResource Flat}" Padding="12,3" Margin="4,0,0,0"/>
          </StackPanel>
          <TextBlock x:Name="FilterText" HorizontalAlignment="Right" VerticalAlignment="Center" Foreground="#FF9AA5C4" FontSize="11"/>
        </Grid>
        <StackPanel x:Name="CalSection" Grid.Row="2" Margin="0,0,0,8">
          <Grid Margin="0,0,0,4">
            <Button x:Name="BtnPrev" Content="‹" Style="{StaticResource Flat}" HorizontalAlignment="Left" FontSize="16" Padding="14,0"/>
            <TextBlock x:Name="CalTitle" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="White" FontSize="13" FontWeight="SemiBold"/>
            <Button x:Name="BtnNext" Content="›" Style="{StaticResource Flat}" HorizontalAlignment="Right" FontSize="16" Padding="14,0"/>
          </Grid>
          <UniformGrid Columns="7">
            <TextBlock Text="Mon" HorizontalAlignment="Center" Foreground="#FF7E89A8" FontSize="11"/>
            <TextBlock Text="Tue" HorizontalAlignment="Center" Foreground="#FF7E89A8" FontSize="11"/>
            <TextBlock Text="Wed" HorizontalAlignment="Center" Foreground="#FF7E89A8" FontSize="11"/>
            <TextBlock Text="Thu" HorizontalAlignment="Center" Foreground="#FF7E89A8" FontSize="11"/>
            <TextBlock Text="Fri" HorizontalAlignment="Center" Foreground="#FF7E89A8" FontSize="11"/>
            <TextBlock Text="Sat" HorizontalAlignment="Center" Foreground="#FFB48EAD" FontSize="11"/>
            <TextBlock Text="Sun" HorizontalAlignment="Center" Foreground="#FFB48EAD" FontSize="11"/>
          </UniformGrid>
          <UniformGrid x:Name="CalGrid" Columns="7" Rows="6" Margin="0,2,0,0"/>
        </StackPanel>
        <ScrollViewer Grid.Row="3" MaxHeight="190" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="ListPanel"/>
        </ScrollViewer>
        <StackPanel Grid.Row="4" Margin="0,10,0,0">
          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <Grid Grid.Column="0">
              <TextBox x:Name="TaskBox" Style="{StaticResource Input}"/>
              <TextBlock x:Name="TaskHint" Text="Add a to-do..." Foreground="#FF7E89A8" FontSize="13" Margin="10,0,0,0"
                         VerticalAlignment="Center" IsHitTestVisible="False"/>
            </Grid>
            <Button x:Name="BtnAdd" Grid.Column="1" Content="Add" Style="{StaticResource Accent}" Margin="6,0,0,0"/>
          </Grid>
          <Grid Margin="0,6,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="120"/>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <Grid Grid.Column="0">
              <TextBox x:Name="DueBox" Style="{StaticResource Input}"/>
              <TextBlock x:Name="DueHint" Text="Time, e.g. 18:30" Foreground="#FF7E89A8" FontSize="12" Margin="10,0,0,0"
                         VerticalAlignment="Center" IsHitTestVisible="False"/>
            </Grid>
            <Button x:Name="BtnRemind" Grid.Column="1" Content="On time" Style="{StaticResource Flat}" Background="#26FFFFFF" Padding="10,6" Margin="6,0,0,0"/>
            <TextBlock x:Name="FormHint" Grid.Column="2" Foreground="#FF9AA5C4" FontSize="11" Margin="8,0,0,0"
                       VerticalAlignment="Center" TextWrapping="Wrap"/>
          </Grid>
        </StackPanel>
      </Grid>
    </Border>
  </Grid>
</Window>
'@

$app = New-Object System.Windows.Application
$app.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown
$app.Add_DispatcherUnhandledException({ param($s, $e) Write-Log $e.Exception.ToString(); $e.Handled = $true })

$win = [System.Windows.Markup.XamlReader]::Parse($xaml)
$BallRoot  = $win.FindName('BallRoot');  $PanelRoot = $win.FindName('PanelRoot')
$Badge     = $win.FindName('Badge');     $BadgeText = $win.FindName('BadgeText')
$Header    = $win.FindName('Header');    $SubText   = $win.FindName('SubText')
$ListPanel = $win.FindName('ListPanel')
$TaskBox   = $win.FindName('TaskBox');   $DueBox    = $win.FindName('DueBox')
$TaskHint  = $win.FindName('TaskHint');  $DueHint   = $win.FindName('DueHint')
$CalSection = $win.FindName('CalSection'); $CalGrid = $win.FindName('CalGrid'); $CalTitle = $win.FindName('CalTitle')
$BtnPrev = $win.FindName('BtnPrev'); $BtnNext = $win.FindName('BtnNext'); $BtnCal = $win.FindName('BtnCal')
$BtnAll = $win.FindName('BtnAll'); $BtnToday = $win.FindName('BtnToday'); $FilterText = $win.FindName('FilterText')
$BtnRemind = $win.FindName('BtnRemind'); $FormHint = $win.FindName('FormHint')
$BtnAdd    = $win.FindName('BtnAdd');    $BtnHide   = $win.FindName('BtnHide'); $BtnFold = $win.FindName('BtnFold')

function Brush([string]$hex) { return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex) }

# ---- position / state
function Save-State {
    try {
        $o = [pscustomobject]@{ x = [math]::Round($script:ballLeft); y = [math]::Round($script:ballTop); calendar = [bool]$script:calVisible }
        [System.IO.File]::WriteAllText($StateFile, (ConvertTo-Json -InputObject $o), $Utf8NoBom)
    } catch { Write-Log $_.Exception.Message }
}
function Get-Bounds([double]$x, [double]$y) {
    $pw = [System.Windows.SystemParameters]::PrimaryScreenWidth
    $ph = [System.Windows.SystemParameters]::PrimaryScreenHeight
    if ($x -ge 0 -and $y -ge 0 -and $x -lt $pw -and $y -lt $ph) {
        $wa = [System.Windows.SystemParameters]::WorkArea
        return @($wa.Left, $wa.Top, $wa.Right, $wa.Bottom)
    }
    $vl = [System.Windows.SystemParameters]::VirtualScreenLeft; $vt = [System.Windows.SystemParameters]::VirtualScreenTop
    return @($vl, $vt, ($vl + [System.Windows.SystemParameters]::VirtualScreenWidth), ($vt + [System.Windows.SystemParameters]::VirtualScreenHeight))
}
function Fit-Window([double]$w, [double]$h) {
    $b = Get-Bounds $win.Left $win.Top
    $l = [math]::Max([math]::Min($win.Left, $b[2] - $w), $b[0])
    $t = [math]::Max([math]::Min($win.Top, $b[3] - $h), $b[1])
    if ([math]::Abs($l - $win.Left) -gt 0.5) { $win.Left = $l }
    if ([math]::Abs($t - $win.Top) -gt 0.5) { $win.Top = $t }
}

$wa0 = [System.Windows.SystemParameters]::WorkArea
$script:ballLeft = $wa0.Right - 110
$script:ballTop = $wa0.Top + 220
if (Test-Path -LiteralPath $StateFile) {
    try {
        $st = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($StateFile, [System.Text.Encoding]::UTF8))
        $vl = [System.Windows.SystemParameters]::VirtualScreenLeft; $vt = [System.Windows.SystemParameters]::VirtualScreenTop
        $vw = [System.Windows.SystemParameters]::VirtualScreenWidth; $vh = [System.Windows.SystemParameters]::VirtualScreenHeight
        $sx = [double]$st.x; $sy = [double]$st.y
        if ($st.PSObject.Properties['calendar']) { $script:calVisible = [bool]$st.calendar }
        $script:ballLeft = [math]::Max($vl, [math]::Min($sx, $vl + $vw - 76))
        $script:ballTop = [math]::Max($vt, [math]::Min($sy, $vt + $vh - 76))
    } catch { Write-Log ('state: ' + $_.Exception.Message) }
}
$win.Left = $script:ballLeft
$win.Top = $script:ballTop

# ---- rendering
function New-Row($r) {
    $it = $r.Item
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = '0,3,0,3'
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::Auto
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    $c3 = New-Object System.Windows.Controls.ColumnDefinition; $c3.Width = [System.Windows.GridLength]::Auto
    [void]$g.ColumnDefinitions.Add($c1); [void]$g.ColumnDefinitions.Add($c2); [void]$g.ColumnDefinitions.Add($c3)

    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Style = $win.FindResource('Chk')
    $cb.IsChecked = [bool]$r.Done
    $cb.Tag = [string]$it.id
    $cb.VerticalAlignment = 'Top'
    $cb.Margin = '2,2,10,0'
    $cb.Add_Click({ param($s, $e) Update-Todos 'Do-Toggle' $s.Tag ([bool]$s.IsChecked) })
    [System.Windows.Controls.Grid]::SetColumn($cb, 0)
    [void]$g.Children.Add($cb)

    $sp = New-Object System.Windows.Controls.StackPanel
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = [string]$it.text
    $tb.TextWrapping = 'Wrap'
    $tb.FontSize = 13
    if ($r.Done) {
        $tb.Foreground = Brush '#FF7E89A8'
        $tb.TextDecorations = [System.Windows.TextDecorations]::Strikethrough
    } else { $tb.Foreground = Brush '#FFFFFFFF' }
    [void]$sp.Children.Add($tb)
    if ($r.Info) {
        $fd = Format-Due $r.Info
        $dt = New-Object System.Windows.Controls.TextBlock
        $dt.FontSize = 11
        $dt.TextWrapping = 'Wrap'
        $dt.Margin = '0,1,0,0'
        if ((-not $r.Done) -and $fd.Overdue) {
            $dt.Text = ('Overdue · ' + $fd.Text)
            $dt.Foreground = Brush '#FFFF7B7B'
        } else {
            $dt.Text = $fd.Text
            if ((-not $r.Done) -and $fd.Today) { $dt.Foreground = Brush '#FFFFC857' } else { $dt.Foreground = Brush '#FF8F9ABB' }
        }
        if ((-not $r.Done) -and $r.Info.HasTime) {
            $rb = Get-RemindBefore $it
            if ($rb -gt 0) { $dt.Text = $dt.Text + (' · {0} min early' -f $rb) }
            $su = Get-StampDate (Get-Prop $it 'snoozeUntil')
            if ($su -and $su -gt (Get-Date)) { $dt.Text = $dt.Text + (' · snoozed until ' + $su.ToString('HH:mm', $Inv)) }
        }
        [void]$sp.Children.Add($dt)
    }
    [System.Windows.Controls.Grid]::SetColumn($sp, 1)
    [void]$g.Children.Add($sp)

    $del = New-Object System.Windows.Controls.Button
    $del.Style = $win.FindResource('Flat')
    $del.Content = [string][char]0x2715
    $del.Tag = [string]$it.id
    $del.VerticalAlignment = 'Top'
    $del.Padding = '6,1'
    $del.Foreground = Brush '#FF6F7A99'
    $del.Add_Click({ param($s, $e) Update-Todos 'Do-Delete' $s.Tag })
    [System.Windows.Controls.Grid]::SetColumn($del, 2)
    [void]$g.Children.Add($del)
    return $g
}

function Set-SegStyle($btn, [bool]$active) {
    if ($active) { $btn.Background = Brush '#FF3B4A78'; $btn.Foreground = Brush '#FFFFFFFF' }
    else { $btn.Background = Brush '#00000000'; $btn.Foreground = Brush '#FFB6C0DD' }
}

function Build-Calendar($map) {
    $CalGrid.Children.Clear()
    $first = $script:calMonth
    $CalTitle.Text = $first.ToString('MMMM yyyy', $Inv)
    $offset = ([int]$first.DayOfWeek + 6) % 7
    $start = $first.AddDays(-$offset)
    $today = (Get-Date).Date
    for ($i = 0; $i -lt 42; $i++) {
        $d = $start.AddDays($i)
        $key = $d.ToString('yyyy-MM-dd', $Inv)
        $isSel = ($null -ne $script:selectedDate) -and ($d.Date -eq $script:selectedDate.Date)
        $cell = New-Object System.Windows.Controls.Border
        $cell.Height = 34
        $cell.Margin = '1'
        $cell.CornerRadius = New-Object System.Windows.CornerRadius(8)
        $cell.Cursor = [System.Windows.Input.Cursors]::Hand
        $cell.Background = Brush '#00000000'
        $cell.Tag = $key
        if ($isSel) { $cell.Background = Brush '#FF6C8CFF' }
        elseif ($d.Date -eq $today) {
            $cell.BorderBrush = Brush '#FF6C8CFF'
            $cell.BorderThickness = New-Object System.Windows.Thickness(1.5)
        }
        $g = New-Object System.Windows.Controls.Grid
        $t = New-Object System.Windows.Controls.TextBlock
        $t.Text = [string]$d.Day
        $t.FontSize = 12
        $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'
        $t.Margin = '0,-5,0,0'
        if ($isSel) { $t.Foreground = Brush '#FFFFFFFF' }
        elseif ($d.Month -eq $first.Month) { $t.Foreground = Brush '#FFE6EBFA' }
        else { $t.Foreground = Brush '#FF59647F' }
        [void]$g.Children.Add($t)
        if ($map.ContainsKey($key)) {
            $m = $map[$key]
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = 5; $dot.Height = 5
            $dot.HorizontalAlignment = 'Center'; $dot.VerticalAlignment = 'Bottom'
            $dot.Margin = '0,0,0,4'
            if ($isSel) { $dot.Fill = Brush '#FFFFFFFF' }
            elseif ($m.Open -gt 0 -and $m.Overdue) { $dot.Fill = Brush '#FFEF4444' }
            elseif ($m.Open -gt 0) { $dot.Fill = Brush '#FFFFC857' }
            else { $dot.Fill = Brush '#FF7E89A8' }
            [void]$g.Children.Add($dot)
        }
        $cell.Child = $g
        $cell.Add_MouseLeftButtonUp({ param($s, $e) Select-Day ([string]$s.Tag) })
        [void]$CalGrid.Children.Add($cell)
    }
}

function Select-Day([string]$key) {
    $d = [datetime]::ParseExact($key, 'yyyy-MM-dd', $Inv)
    if ($null -ne $script:selectedDate -and $script:selectedDate.Date -eq $d.Date) { $script:selectedDate = $null }
    else {
        $script:selectedDate = $d.Date
        $script:calMonth = $d.Date.AddDays(1 - $d.Day)
    }
    Refresh-UI
}

function Refresh-UI {
    $ListPanel.Children.Clear()
    $now = Get-Date
    $today = $now.Date
    $rows = @(); $idx = 0
    $map = @{}
    $open = 0; $overdue = $false
    foreach ($it in $script:Items) {
        $info = Get-DueInfo $it.due
        $key = [long]::MaxValue
        $done = [bool]$it.done
        if ($info) {
            $key = $info.Date.Ticks
            $dk = $info.Date.ToString('yyyy-MM-dd', $Inv)
            if (-not $map.ContainsKey($dk)) { $map[$dk] = [pscustomobject]@{ Open = 0; Done = 0; Overdue = $false } }
            if ($done) { $map[$dk].Done++ } else {
                $map[$dk].Open++
                if ((Format-Due $info).Overdue) { $map[$dk].Overdue = $true }
            }
        }
        if (-not $done) {
            $open++
            if ($info -and (Format-Due $info).Overdue) { $overdue = $true }
        }
        $show = $true
        if ($null -ne $script:selectedDate) { $show = ($info -and $info.Date.Date -eq $script:selectedDate.Date) }
        if ($show) { $rows += [pscustomobject]@{ Item = $it; Done = $done; Key = $key; Idx = $idx; Info = $info } }
        $idx++
    }
    $sorted = @($rows | Sort-Object -Property @{ Expression = { $_.Done } }, @{ Expression = { $_.Key } }, @{ Expression = { $_.Idx } })
    foreach ($r in $sorted) { [void]$ListPanel.Children.Add((New-Row $r)) }
    if ($sorted.Count -eq 0) {
        $e = New-Object System.Windows.Controls.TextBlock
        if ($null -ne $script:selectedDate) { $e.Text = 'Nothing scheduled for this day. Add a to-do below.' } else { $e.Text = 'No to-dos yet. Add one below.' }
        $e.Foreground = Brush '#FF7E89A8'; $e.FontSize = 12; $e.Margin = '0,10,0,10'; $e.HorizontalAlignment = 'Center'
        [void]$ListPanel.Children.Add($e)
    }

    # header / filter texts
    $wk = @('Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat')[[int]$now.DayOfWeek]
    if ($script:parseError) {
        $SubText.Text = 'todos.json has a format error. Please fix it and save.'
        $SubText.Foreground = Brush '#FFFF7B7B'
    } else {
        $SubText.Text = ('{0}, {1} · {2} open' -f $wk, $now.ToString('MMM d', $Inv), $open)
        $SubText.Foreground = Brush '#FF9AA5C4'
    }
    $isAll = ($null -eq $script:selectedDate)
    $isTodaySel = ((-not $isAll) -and $script:selectedDate.Date -eq $today)
    Set-SegStyle $BtnAll $isAll
    Set-SegStyle $BtnToday $isTodaySel
    if ($isAll) { $FilterText.Text = $(if ($script:Items.Count -eq 1) { '1 item' } else { ('{0} items' -f $script:Items.Count) }); $FormHint.Text = '' }
    else {
        $FilterText.Text = ('{0} · {1}' -f $script:selectedDate.ToString('MMM d', $Inv), $(if ($sorted.Count -eq 1) { '1 item' } else { ('{0} items' -f $sorted.Count) }))
        $FormHint.Text = ('Adding to {0} (time optional)' -f $script:selectedDate.ToString('MMM d', $Inv))
    }
    if ($script:calVisible) { $CalSection.Visibility = 'Visible' } else { $CalSection.Visibility = 'Collapsed' }
    Set-SegStyle $BtnCal $script:calVisible
    Build-Calendar $map

    # badge
    if ($open -gt 0) {
        $BadgeText.Text = [string]$open
        if ($overdue) { $Badge.Background = Brush '#FFEF4444' } else { $Badge.Background = Brush '#FFF59E0B' }
        $Badge.Visibility = 'Visible'
    } else { $Badge.Visibility = 'Collapsed' }
    $BallRoot.ToolTip = ('Matthew.Rem · {0} open' -f $open)
    $script:openCount = $open
}

# ---- expand / collapse / hide
function Expand-Panel {
    if ($script:expanded) { return }
    $script:ballLeft = $win.Left; $script:ballTop = $win.Top
    $script:panelMoved = $false
    $BallRoot.Visibility = 'Collapsed'; $PanelRoot.Visibility = 'Visible'
    $PanelRoot.Measure((New-Object System.Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
    $script:expanded = $true
    Fit-Window $PanelRoot.DesiredSize.Width $PanelRoot.DesiredSize.Height
    [void]$win.Activate()
    [void]$TaskBox.Focus()
}
function Collapse-Panel {
    if (-not $script:expanded) { return }
    if ($script:panelMoved) { $script:ballLeft = $win.Left; $script:ballTop = $win.Top }
    $PanelRoot.Visibility = 'Collapsed'; $BallRoot.Visibility = 'Visible'
    $script:expanded = $false
    $win.Left = $script:ballLeft; $win.Top = $script:ballTop
    Save-State
}
function Toggle-Panel { if ($script:expanded) { Collapse-Panel } else { Expand-Panel } }
function Hide-App { Collapse-Panel; $win.Hide() }
function Show-App { $win.Show(); $win.Topmost = $true }
function Toggle-App { if ($win.IsVisible) { Hide-App } else { Show-App } }
function Quit-App {
    $script:quitting = $true
    try { if ($null -ne $script:remWin) { $script:remWin.Close() } } catch {}
    try { $tray.Visible = $false; $tray.Dispose() } catch {}
    $app.Shutdown()
}
function Open-TodoFile {
    if (-not (Test-Path -LiteralPath $TodoFile)) { [System.IO.File]::WriteAllText($TodoFile, '{"version":1,"items":[]}', $Utf8NoBom) }
    Start-Process -FilePath 'notepad.exe' -ArgumentList ('"{0}"' -f $TodoFile)
}

function New-Menu {
    $m = New-Object System.Windows.Controls.ContextMenu
    $i1 = New-Object System.Windows.Controls.MenuItem; $i1.Header = ($T_Unfold + ' / ' + $T_Fold); $i1.Add_Click({ Toggle-Panel })
    $i2 = New-Object System.Windows.Controls.MenuItem; $i2.Header = $T_Hide; $i2.Add_Click({ Hide-App })
    $i3 = New-Object System.Windows.Controls.MenuItem; $i3.Header = 'Open to-do file'; $i3.Add_Click({ Open-TodoFile })
    $i4 = New-Object System.Windows.Controls.MenuItem; $i4.Header = $T_Quit; $i4.Add_Click({ Quit-App })
    [void]$m.Items.Add($i1); [void]$m.Items.Add($i2); [void]$m.Items.Add($i3)
    [void]$m.Items.Add((New-Object System.Windows.Controls.Separator)); [void]$m.Items.Add($i4)
    return $m
}
$BallRoot.ContextMenu = New-Menu
$PanelRoot.ContextMenu = New-Menu

# ---- mouse: ball drag / click, header drag
$BallRoot.Add_MouseLeftButtonDown({
    param($s, $e)
    $x0 = $win.Left; $y0 = $win.Top
    try { $win.DragMove() } catch {}
    if ([math]::Abs($win.Left - $x0) -lt 4 -and [math]::Abs($win.Top - $y0) -lt 4) {
        $win.Left = $x0; $win.Top = $y0
        Expand-Panel
    } else {
        $script:ballLeft = $win.Left; $script:ballTop = $win.Top
        Save-State
    }
})
$Header.Add_MouseLeftButtonDown({
    param($s, $e)
    $x0 = $win.Left; $y0 = $win.Top
    try { $win.DragMove() } catch {}
    if ([math]::Abs($win.Left - $x0) -ge 4 -or [math]::Abs($win.Top - $y0) -ge 4) { $script:panelMoved = $true }
})
$BtnFold.Add_Click({ Collapse-Panel })
$BtnHide.Add_Click({ Hide-App })
$win.Add_SizeChanged({ if ($script:expanded) { Fit-Window $win.ActualWidth $win.ActualHeight } })
$win.Add_Closing({ param($s, $e) if (-not $script:quitting) { $e.Cancel = $true; try { Hide-App } catch {} } })
$win.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Escape') { Collapse-Panel } })

# ---- add item
function Remind-Label([int]$m) { if ($m -le 0) { return 'On time' } else { return ('{0} min early' -f $m) } }

function Add-FromBoxes {
    $text = $TaskBox.Text.Trim()
    if ($text -eq '') { [void]$TaskBox.Focus(); return }
    $dueStr = $null
    $hasTime = $false
    $dueRaw = $DueBox.Text.Trim().Replace([string][char]0xFF1A, ':')
    if ($dueRaw -ne '') {
        $info = $null
        if ($null -ne $script:selectedDate -and $dueRaw -match '^\d{1,2}:\d{2}$') {
            $tm = Get-DueInfo $dueRaw
            if ($tm) { $info = [pscustomobject]@{ Date = $script:selectedDate.Date.Add($tm.Date.TimeOfDay); HasTime = $true } }
        } else { $info = Get-DueInfo $dueRaw }
        if ($null -eq $info) {
            $SubText.Text = 'Invalid time format, e.g. 18:30 or 12-25 09:00'
            $SubText.Foreground = Brush '#FFFF7B7B'
            [void]$DueBox.Focus()
            return
        }
        $dueStr = ConvertTo-DueString $info
        $hasTime = $info.HasTime
    } elseif ($null -ne $script:selectedDate) {
        $dueStr = $script:selectedDate.Date.ToString('yyyy-MM-dd', $Inv)
    }
    $rb = [int]$script:remindOptions[$script:remindIdx]
    if ($rb -gt 0 -and -not $hasTime) {
        $SubText.Text = 'An early reminder requires a specific time, e.g. 18:30'
        $SubText.Foreground = Brush '#FFFF7B7B'
        [void]$DueBox.Focus()
        return
    }
    $TaskBox.Text = ''; $DueBox.Text = ''
    $script:remindIdx = 0
    $BtnRemind.Content = (Remind-Label 0)
    Update-Todos 'Do-Add' $text $dueStr $rb
    [void]$TaskBox.Focus()
}
$BtnRemind.Add_Click({
    $script:remindIdx = ($script:remindIdx + 1) % $script:remindOptions.Count
    $BtnRemind.Content = (Remind-Label ([int]$script:remindOptions[$script:remindIdx]))
})
$BtnAll.Add_Click({ $script:selectedDate = $null; Refresh-UI })
$BtnToday.Add_Click({
    $t = (Get-Date).Date
    $script:selectedDate = $t
    $script:calMonth = $t.AddDays(1 - $t.Day)
    Refresh-UI
})
$BtnPrev.Add_Click({ $script:calMonth = $script:calMonth.AddMonths(-1); Refresh-UI })
$BtnNext.Add_Click({ $script:calMonth = $script:calMonth.AddMonths(1); Refresh-UI })
$BtnCal.Add_Click({ $script:calVisible = -not $script:calVisible; Save-State; Refresh-UI })
$BtnAdd.Add_Click({ Add-FromBoxes })
$TaskBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { Add-FromBoxes; $e.Handled = $true } })
$DueBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { Add-FromBoxes; $e.Handled = $true } })
$TaskBox.Add_TextChanged({ if ($TaskBox.Text.Length -gt 0) { $TaskHint.Visibility = 'Collapsed' } else { $TaskHint.Visibility = 'Visible' } })
$DueBox.Add_TextChanged({ if ($DueBox.Text.Length -gt 0) { $DueHint.Visibility = 'Collapsed' } else { $DueHint.Visibility = 'Visible' } })

# ---- tray icon
$bmp = New-Object System.Drawing.Bitmap 32, 32
$gfx = [System.Drawing.Graphics]::FromImage($bmp)
$gfx.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point(0, 0)), (New-Object System.Drawing.Point(32, 32)), [System.Drawing.Color]::FromArgb(108, 140, 255), [System.Drawing.Color]::FromArgb(142, 92, 247))
$gfx.FillEllipse($lg, 1, 1, 30, 30)
$pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 3)
$pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round; $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
$gfx.DrawLine($pen, 9, 17, 14, 22); $gfx.DrawLine($pen, 14, 22, 23, 11)
$gfx.Dispose()
$icon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $icon
$tray.Text = 'Matthew.Rem'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$m1 = $menu.Items.Add($T_Show); $m1.Add_Click({ Show-App })
$m2 = $menu.Items.Add($T_Hide); $m2.Add_Click({ Hide-App })
$m3 = $menu.Items.Add('Open to-do file'); $m3.Add_Click({ Open-TodoFile })
[void]$menu.Items.Add('-')
$m4 = $menu.Items.Add($T_Quit); $m4.Add_Click({ Quit-App })
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ param($s, $e) if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Toggle-App } })
$tray.Visible = $true

# ---- pop-up reminders
$popXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Matthew.Rem Reminder" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ResizeMode="NoResize" SizeToContent="WidthAndHeight"
        ShowActivated="False" Focusable="False" WindowStartupLocation="Manual" Left="-2000" Top="-2000" UseLayoutRounding="True"
        FontFamily="Microsoft YaHei UI, Segoe UI">
  <Window.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="#FFD5DBF0"/>
      <Setter Property="Background" Value="#26FFFFFF"/>
      <Setter Property="Padding" Value="12,7"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.8"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Border Width="344" Margin="10" CornerRadius="14" Background="#F51E2233" BorderBrush="#556C8CFF" BorderThickness="1.5" Padding="16,12">
    <Border.Effect>
      <DropShadowEffect BlurRadius="16" ShadowDepth="3" Opacity="0.5"/>
    </Border.Effect>
    <StackPanel>
      <Grid x:Name="PopHeader" Background="Transparent">
        <TextBlock x:Name="PopTitle" Text="To-do reminder" Foreground="#FF8AA3FF" FontSize="13" FontWeight="SemiBold"/>
        <TextBlock x:Name="PopMore" HorizontalAlignment="Right" Foreground="#FF7E89A8" FontSize="11"/>
      </Grid>
      <TextBlock x:Name="PopText" Foreground="White" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,6,0,3"/>
      <TextBlock x:Name="PopDue" Foreground="#FFFFC857" FontSize="13" TextWrapping="Wrap"/>
      <Grid Margin="0,10,0,0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <Button x:Name="PopDone" Grid.Column="0" Content="Done" Background="#FF6C8CFF" Foreground="White" Style="{StaticResource Btn}" Margin="0,0,8,0"/>
        <Button x:Name="PopClose" Grid.Column="1" Content="Dismiss" Style="{StaticResource Btn}" Padding="18,7"/>
      </Grid>
      <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
        <TextBlock Text="Snooze:" Foreground="#FF9AA5C4" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/>
        <Button x:Name="PopS5" Content="5 min" Style="{StaticResource Btn}" Padding="10,5" FontSize="12" Margin="0,0,6,0"/>
        <Button x:Name="PopS10" Content="10 min" Style="{StaticResource Btn}" Padding="10,5" FontSize="12" Margin="0,0,6,0"/>
        <Button x:Name="PopS30" Content="30 min" Style="{StaticResource Btn}" Padding="10,5" FontSize="12"/>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
'@

function Show-Reminder($it) {
    $w = [System.Windows.Markup.XamlReader]::Parse($popXaml)
    $w.Tag = [string]$it.id
    $info = Get-DueInfo $it.due
    $now = Get-Date
    $w.FindName('PopText').Text = [string]$it.text
    $pt = $w.FindName('PopTitle'); $pd = $w.FindName('PopDue')
    if ($info) {
        $fd = Format-Due $info
        $mins = [int][math]::Round(($info.Date - $now).TotalMinutes)
        if ($mins -gt 0) {
            $pt.Text = 'Due soon'
            $pd.Text = ('Due {0} · in {1} min' -f $fd.Text, $mins)
        } elseif ($mins -ge -1) {
            $pt.Text = "Time's up"
            $pd.Text = ('{0} · now' -f $fd.Text)
        } else {
            $pt.Text = 'Overdue'
            $pd.Text = ('{0} · {1} ago' -f $fd.Text, $(if (-$mins -lt 60) { ('{0} min' -f (-$mins)) } elseif (-$mins -lt 1440) { $h = [int][math]::Floor(-$mins / 60); if ($h -eq 1) { '1 hour' } else { ('{0} hours' -f $h) } } else { $dd = [int][math]::Floor(-$mins / 1440); if ($dd -eq 1) { '1 day' } else { ('{0} days' -f $dd) } }))
        }
    } else { $pd.Text = '' }
    $w.FindName('PopMore').Text = $(if ($script:remQueue.Count -gt 0) { ('{0} more' -f $script:remQueue.Count) } else { '' })
    $w.FindName('PopDone').Add_Click({ param($s, $e)
        $ww = [System.Windows.Window]::GetWindow($s)
        Update-Todos 'Do-Toggle' ([string]$ww.Tag) $true
        $ww.Close() })
    $w.FindName('PopClose').Add_Click({ param($s, $e) [System.Windows.Window]::GetWindow($s).Close() })
    foreach ($pair in @(@('PopS5', 5), @('PopS10', 10), @('PopS30', 30))) {
        $b = $w.FindName($pair[0]); $b.Tag = [int]$pair[1]
        $b.Add_Click({ param($s, $e)
            $ww = [System.Windows.Window]::GetWindow($s)
            Update-Todos 'Do-Snooze' ([string]$ww.Tag) ([int]$s.Tag)
            $ww.Close() })
    }
    $w.Add_Closed({ $script:remWin = $null; try { Show-NextReminder } catch { Write-Log $_.Exception.ToString() } })
    $script:remWin = $w

    # keep the toast from taking focus (WS_EX_NOACTIVATE), before it is shown
    $w.Add_SourceInitialized({
        param($s, $e)
        try {
            $h = (New-Object System.Windows.Interop.WindowInteropHelper($s)).Handle
            $ex = [MRemNative]::GetWindowLong($h, -20)
            [void][MRemNative]::SetWindowLong($h, -20, ($ex -bor 0x08000000))
        } catch { Write-Log ('noactivate: ' + $_.Exception.Message) }
    })
    $w.Add_SizeChanged({ param($s, $e) try { if ([math]::Abs($s.Opacity - 1) -lt 0.01) { Place-Toast $s } } catch {} })
    $w.Add_Loaded({
        param($s, $e)
        try { Place-Toast $s } catch { Write-Log $_.Exception.Message }
        try { Animate-Toast $s } catch { Write-Log $_.Exception.Message }
    })
    try { [System.Media.SystemSounds]::Asterisk.Play() } catch {}
    $w.Opacity = 0
    $w.Show()
}

function Show-NextReminder {
    if ($null -ne $script:remWin) { return }
    while ($script:remQueue.Count -gt 0) {
        $id = $script:remQueue.Dequeue()
        foreach ($it in $script:Items) {
            if ([string]$it.id -eq $id -and -not [bool]$it.done) { Show-Reminder $it; return }
        }
    }
}

function Check-Reminders {
    if ($script:parseError) { return }
    $now = Get-Date
    $ids = @()
    foreach ($it in $script:Items) {
        $id = [string]$it.id
        if ($script:recentFired.ContainsKey($id) -and ($now - $script:recentFired[$id]).TotalSeconds -lt 60) { continue }
        if (Test-ReminderDue $it $now) { $ids += $id }
    }
    if ($ids.Count -eq 0) { return }
    foreach ($id in $ids) { $script:recentFired[$id] = $now; $script:remQueue.Enqueue($id) }
    Update-Todos 'Do-MarkFired' $ids     # persist remindedAt first so a restart never re-fires
    Show-NextReminder
}

# native helper: window styles
if (-not ('MRemNative' -as [type])) {
    Add-Type -Namespace '' -Name MRemNative -MemberDefinition @'
[DllImport("user32.dll", SetLastError=true)] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
[DllImport("user32.dll", SetLastError=true)] public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
'@
}

function Get-ToastHome($w) {
    # bottom-left of the PRIMARY screen work area, above the taskbar
    $wa = [System.Windows.SystemParameters]::WorkArea
    return [pscustomobject]@{ Left = ($wa.Left + 12 - 10); Top = ($wa.Bottom - 12 + 10 - $w.ActualHeight) }
}
function Place-Toast($w) {
    $p = Get-ToastHome $w
    $w.Left = $p.Left
    $w.Top = $p.Top
}
function Animate-Toast($w) {
    $p = Get-ToastHome $w
    $ease = New-Object System.Windows.Media.Animation.CubicEase
    $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
    $slide = New-Object System.Windows.Media.Animation.DoubleAnimation
    $slide.From = $p.Left + 36; $slide.To = $p.Left
    $slide.Duration = New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds(260))
    $slide.EasingFunction = $ease
    $fade = New-Object System.Windows.Media.Animation.DoubleAnimation
    $fade.From = 0; $fade.To = 1
    $fade.Duration = New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds(260))
    $w.BeginAnimation([System.Windows.Window]::LeftProperty, $slide)
    $w.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
}

# ---- file reload + timers
Load-Todos
Refresh-UI

$script:tick = 0
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2)
$timer.Add_Tick({
    try {
        $script:tick++
        $st = Get-Stamp
        if ($st -ne $script:lastStamp) {
            $script:lastStamp = $st
            Load-Todos
            Refresh-UI
        } elseif (($script:tick % 15) -eq 0) { Refresh-UI }
        if (($script:tick % 3) -eq 0) { Check-Reminders }
    } catch { Write-Log $_.Exception.ToString() }
})
$timer.Start()

$win.Add_Loaded({ try { Check-Reminders } catch { Write-Log $_.Exception.ToString() } })

try {
    [void]$app.Run($win)
} catch {
    Write-Log $_.Exception.ToString()
} finally {
    try { $tray.Visible = $false; $tray.Dispose() } catch {}
    try { $mutex.ReleaseMutex() } catch {}
}
