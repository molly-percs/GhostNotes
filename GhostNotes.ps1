<#
  GhostNotes - transparente Notizen fuer Windows (PowerShell + WPF, keine Installation noetig)

  Starten:   powershell -STA -File GhostNotes.ps1
  Autostart: powershell -STA -File GhostNotes.ps1 -Autostart
#>
param([switch]$Autostart, [switch]$NoRun, [string]$AppVersion = '')

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# Alles liegt in einem Ordner im Benutzerprofil. Nicht in AppData: Programme aus dem Microsoft Store
# (z. B. Claude) bekommen dort einen eigenen, umgeleiteten Ordner, den der Explorer nicht sieht.
$AppDir   = if ($env:GHOSTNOTES_HOME) { $env:GHOSTNOTES_HOME } else { Join-Path $env:USERPROFILE 'GhostNotes' }
$DataFile = Join-Path $AppDir 'notes.json'
$LogFile  = Join-Path $AppDir 'error.log'
New-Item -ItemType Directory -Force -Path $AppDir | Out-Null

# Notizen vom alten Speicherort uebernehmen
$oldData = Join-Path $env:LOCALAPPDATA 'GhostNotes\notes.json'
if (-not $env:GHOSTNOTES_HOME -and -not (Test-Path $DataFile) -and (Test-Path $oldData)) { Copy-Item $oldData $DataFile }

function Write-Log($err) {
    try { Add-Content -Path $LogFile -Encoding UTF8 -Value ("[{0:yyyy-MM-dd HH:mm:ss}] {1}" -f (Get-Date), ($err | Out-String)) } catch {}
}

# ---------- Icon (kleiner Geist) ----------
function New-GhostBitmap([int]$size) {
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.PushTransform((New-Object Windows.Media.ScaleTransform ($size / 64), ($size / 64)))
    $geo = [Windows.Media.Geometry]::Parse('M 10,32 A 22,22 0 0 1 54,32 L 54,58 L 46,51 L 39,58 L 32,51 L 25,58 L 18,51 L 10,58 Z')
    $dc.DrawGeometry([Windows.Media.Brushes]::White, (New-Object Windows.Media.Pen ([Windows.Media.Brushes]::DimGray), 3), $geo)
    $dc.DrawEllipse([Windows.Media.Brushes]::Black, $null, (New-Object Windows.Point 25, 30), 4, 5.5)
    $dc.DrawEllipse([Windows.Media.Brushes]::Black, $null, (New-Object Windows.Point 39, 30), 4, 5.5)
    $dc.Pop(); $dc.Close()
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap $size, $size, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv); $bmp.Freeze()
    return $bmp
}

function Save-Icon($path) {
    # .ico mit mehreren Groessen (PNG-komprimiert), damit es auf Desktop und Taskleiste scharf ist
    # kleine Groessen als klassisches Bitmap (zeigt jede Windows-Stelle an), 256 als PNG
    $sizes = 16, 20, 24, 32, 40, 48, 64, 256
    $pngs = foreach ($s in $sizes) {
        $bmp = New-GhostBitmap $s
        if ($s -eq 256) {
            $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
            $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
            $ms = New-Object IO.MemoryStream; $enc.Save($ms); , $ms.ToArray()
            continue
        }
        $conv = New-Object Windows.Media.Imaging.FormatConvertedBitmap $bmp, ([Windows.Media.PixelFormats]::Bgra32), $null, 0
        $px = New-Object byte[] ($s * $s * 4)
        $conv.CopyPixels($px, $s * 4, 0)
        $maskRow = [int]([Math]::Ceiling($s / 32.0) * 4)
        $ms = New-Object IO.MemoryStream
        $w = New-Object IO.BinaryWriter $ms
        $w.Write([uint32]40); $w.Write([int32]$s); $w.Write([int32]($s * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
        $w.Write([uint32]0); $w.Write([uint32]($s * $s * 4 + $maskRow * $s)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
        for ($y = $s - 1; $y -ge 0; $y--) { $w.Write($px, $y * $s * 4, $s * 4) }   # Bitmaps stehen auf dem Kopf
        $w.Write((New-Object byte[] ($maskRow * $s)))
        $w.Flush(); , $ms.ToArray()
    }
    $bw = New-Object IO.BinaryWriter ([IO.File]::Create($path))
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $d = $sizes[$i] % 256
        $bw.Write([byte]$d); $bw.Write([byte]$d); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pngs[$i].Length); $bw.Write([uint32]$offset)
        $offset += $pngs[$i].Length
    }
    foreach ($png in $pngs) { $bw.Write($png) }
    $bw.Close()
}

if (-not ('GN.Native' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace GN {
  public static class Native {
    [DllImport("user32.dll")] public static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint affinity);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appID);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mods, uint vk);
    [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
  }
  public static class Wheel {
    public static int Hsv(double h, double s, double v) {
      h = ((h % 360) + 360) % 360;
      double c = v * s, x = c * (1 - Math.Abs((h / 60) % 2 - 1)), m = v - c, r = 0, g = 0, b = 0;
      if (h < 60) { r = c; g = x; } else if (h < 120) { r = x; g = c; } else if (h < 180) { g = c; b = x; }
      else if (h < 240) { g = x; b = c; } else if (h < 300) { r = x; b = c; } else { r = c; b = x; }
      int R = (int)Math.Round((r + m) * 255), G = (int)Math.Round((g + m) * 255), B = (int)Math.Round((b + m) * 255);
      return (R << 16) | (G << 8) | B;
    }
    public static double[] ToHsv(byte r, byte g, byte b) {
      double R = r / 255.0, G = g / 255.0, B = b / 255.0;
      double max = Math.Max(R, Math.Max(G, B)), min = Math.Min(R, Math.Min(G, B)), d = max - min, h = 0;
      if (d > 0) {
        if (max == R) h = 60 * (((G - B) / d) % 6);
        else if (max == G) h = 60 * ((B - R) / d + 2);
        else h = 60 * ((R - G) / d + 4);
      }
      if (h < 0) h += 360;
      return new double[] { h, max == 0 ? 0 : d / max, max };
    }
    public static int[] Pixels(int size) {
      int[] px = new int[size * size]; double rad = size / 2.0;
      for (int y = 0; y < size; y++) for (int x = 0; x < size; x++) {
        double dx = x + 0.5 - rad, dy = y + 0.5 - rad, d = Math.Sqrt(dx * dx + dy * dy);
        double a = Math.Max(0, Math.Min(1, rad - d));
        if (a <= 0) continue;
        double h = (Math.Atan2(dy, dx) * 180 / Math.PI + 360) % 360;
        int rgb = Hsv(h, Math.Min(1, d / rad), 1.0), A = (int)(a * 255);
        int R = ((rgb >> 16) & 255) * A / 255, G = ((rgb >> 8) & 255) * A / 255, B = (rgb & 255) * A / 255;
        px[y * size + x] = (A << 24) | (R << 16) | (G << 8) | B;
      }
      return px;
    }
  }
}
'@
}

# ---------- Daten ----------
$script:Notes   = New-Object System.Collections.ArrayList
$script:Wins    = @{}        # Id -> Kontext der offenen Notizfenster
$script:Exiting = $false
$script:HideFromCapture = -not $env:GHOSTNOTES_SHOWINCAPTURE

function New-NoteObject($src) {
    $n = [pscustomobject]@{
        Id = [guid]::NewGuid().ToString('N'); Created = (Get-Date); Text = ''
        Left = [double]::NaN; Top = [double]::NaN; Width = 320.0; Height = 220.0
        Open = $true; OnTop = $true; Bg = 0.3; Fg = 0.9; BgColor = '#1C1C1E'; FgColor = '#FFFFFF'; Rich = ''
    }
    if ($src) {
        foreach ($p in $src.PSObject.Properties) {
            if ($n.PSObject.Properties[$p.Name] -and $null -ne $p.Value) { $n.($p.Name) = $p.Value }
        }
        # alte Version: Hell/Dunkel -> Farben
        if (-not $src.PSObject.Properties['BgColor'] -and $src.PSObject.Properties['Dark'] -and -not $src.Dark) {
            $n.BgColor = '#FAFAFA'; $n.FgColor = '#000000'
        }
        if ($n.Created -isnot [datetime]) {
            $d = Get-Date
            if ([datetime]::TryParse([string]$n.Created, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$d)) { $n.Created = $d.ToLocalTime() } else { $n.Created = Get-Date }
        }
    }
    return $n
}

# liegt noch eine neuere Zwischendatei herum (Absturz beim Speichern), diese verwenden
$TmpFile = "$DataFile.tmp"
if ((Test-Path $TmpFile) -and (-not (Test-Path $DataFile) -or (Get-Item $TmpFile).LastWriteTime -gt (Get-Item $DataFile).LastWriteTime)) {
    try { $null = ConvertFrom-Json ([IO.File]::ReadAllText($TmpFile)); Copy-Item $TmpFile $DataFile -Force } catch { Write-Log $_ }
}
if (Test-Path $DataFile) {
    try {
        $raw = [IO.File]::ReadAllText($DataFile)
        if ($raw.Trim()) { foreach ($j in (ConvertFrom-Json $raw)) { [void]$script:Notes.Add((New-NoteObject $j)) } }
    } catch {
        Write-Log $_
        Copy-Item $DataFile ("$DataFile.defekt-{0:yyyyMMdd-HHmmss}" -f (Get-Date))
    }
}

function Save-Now {
    $arr = @(foreach ($n in $script:Notes) {
        $l = [double]$n.Left; $t = [double]$n.Top
        if ([double]::IsNaN($l)) { $l = 100 }; if ([double]::IsNaN($t)) { $t = 100 }
        [ordered]@{
            Id = $n.Id; Created = $n.Created.ToString('o'); Text = $n.Text
            Left = [Math]::Round($l, 1); Top = [Math]::Round($t, 1)
            Width = [Math]::Round([double]$n.Width, 1); Height = [Math]::Round([double]$n.Height, 1)
            Open = [bool]$n.Open; OnTop = [bool]$n.OnTop; Bg = [double]$n.Bg; Fg = [double]$n.Fg
            BgColor = [string]$n.BgColor; FgColor = [string]$n.FgColor; Rich = [string]$n.Rich
        }
    })
    $json = '[]'
    if ($arr.Count) { $json = ConvertTo-Json -InputObject $arr -Depth 3 }
    $tmp = "$DataFile.tmp"
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
    [IO.File]::Copy($tmp, $DataFile, $true)
    [IO.File]::Delete($tmp)
}

$script:SaveTimer = New-Object Windows.Threading.DispatcherTimer
$script:SaveTimer.Interval = [TimeSpan]::FromMilliseconds(400)
$script:SaveTimer.Add_Tick({ $script:SaveTimer.Stop(); Save-Now; Update-ListIfVisible })
function Request-Save { $script:SaveTimer.Stop(); $script:SaveTimer.Start() }

# ---------- Bewegung (kritisch gedaempft, unterbrechbar: startet immer vom aktuellen Wert) ----------
$script:Motion = [Windows.SystemParameters]::ClientAreaAnimation
$script:Ease = New-Object Windows.Media.Animation.ExponentialEase -Property @{ EasingMode = 'EaseOut'; Exponent = 6 }
$script:Ease.Freeze()
$script:OpacityDP = [Windows.UIElement]::OpacityProperty
$script:ScaleXDP  = [Windows.Media.ScaleTransform]::ScaleXProperty
$script:ScaleYDP  = [Windows.Media.ScaleTransform]::ScaleYProperty

function Animate($obj, $dp, [double]$to, [int]$ms, $From = $null, [scriptblock]$Then = $null) {
    $a = New-Object Windows.Media.Animation.DoubleAnimation
    $a.To = $to
    if ($null -ne $From) { $a.From = [double]$From }
    if (-not $script:Motion) { $ms = 1 }
    $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    $a.EasingFunction = $script:Ease
    if ($Then) { $a.Add_Completed($Then) }
    $obj.BeginAnimation($dp, $a)
}

function Animate-Scale($st, [double]$to, [int]$ms, $From = $null) {
    if (-not $script:Motion) { $st.BeginAnimation($script:ScaleXDP, $null); $st.BeginAnimation($script:ScaleYDP, $null); $st.ScaleX = 1; $st.ScaleY = 1; return }
    Animate $st $script:ScaleXDP $to $ms -From $From
    Animate $st $script:ScaleYDP $to $ms -From $From
}

# ---------- Aussehen ----------
function Clamp($v, $lo, $hi) { [Math]::Min([double]$hi, [Math]::Max([double]$lo, [double]$v)) }

function Get-Color($hex, $fallback) {
    try { return [Windows.Media.ColorConverter]::ConvertFromString([string]$hex) } catch { return [Windows.Media.ColorConverter]::ConvertFromString($fallback) }
}

function New-Brush($a, $r, $g, $b) {
    $br = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromArgb([byte](Clamp $a 0 255), [byte]$r, [byte]$g, [byte]$b))
    $br.Freeze(); return $br
}

function Update-Look($c) {
    $n = $c.Note
    $bc = Get-Color $n.BgColor '#1C1C1E'
    $fc = Get-Color $n.FgColor '#FFFFFF'
    $c.Root.Background  = New-Brush ([Math]::Max(2, 255 * $n.Bg)) $bc.R $bc.G $bc.B   # nie ganz 0, sonst klickt man durch
    $c.Root.BorderBrush = New-Brush (35 + 60 * $n.Bg) 150 150 150
    $fg     = New-Brush (255 * $n.Fg) $fc.R $fc.G $fc.B
    $chrome = New-Brush (255 * [Math]::Max($n.Fg, 0.6)) $fc.R $fc.G $fc.B
    $c.Txt.Foreground = $fg
    $c.Txt.CaretBrush = $chrome
    $c.Bar.SetValue([Windows.Documents.TextElement]::ForegroundProperty, $chrome)
    $c.GripMark.Stroke = $chrome
    $c.Panel.SetValue([Windows.Documents.TextElement]::ForegroundProperty, $chrome)
    $lum = (0.299 * $fc.R + 0.587 * $fc.G + 0.114 * $fc.B) / 255
    if ($lum -gt 0.5) { $c.Txt.Effect.Color = [Windows.Media.Colors]::Black } else { $c.Txt.Effect.Color = [Windows.Media.Colors]::White }
    $c.Txt.Effect.Opacity = 0.85 * $n.Fg
    $c.Pct.Text = "Deckkraft {0} %" -f [int]([double]$n.Bg * 100)
}

function Set-Alpha($c, $bg, $fg) {
    if ($null -ne $bg) { $c.Note.Bg = [Math]::Round((Clamp $bg 0 1), 3) }
    if ($null -ne $fg) { $c.Note.Fg = [Math]::Round((Clamp $fg 0 1), 3) }
    $c.Updating = $true
    $c.SAll.Value = $c.Note.Bg * 100; $c.SBg.Value = $c.Note.Bg * 100; $c.SFg.Value = $c.Note.Fg * 100
    $c.Updating = $false
    $c.V1.Text = '{0} %' -f [int]($c.Note.Bg * 100)
    $c.V3.Text = $c.V1.Text
    $c.V2.Text = '{0} %' -f [int]($c.Note.Fg * 100)
    Update-Look $c; Request-Save
}

# Ein Regler fuer beides: Hintergrund folgt direkt, Text bleibt immer gut lesbar
function Set-Combined($c, $v) { $v = Clamp $v 0 1; Set-Alpha $c $v ([Math]::Min(1, 0.6 + $v)) }

# Ebenen-Icon: zwei Karten uebereinander, die gefuellte ist diese Notiz (vorne oder hinten)
$LayerNs = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
$LayerFg = 'Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"'
$LayerFill = 'Fill="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"'
$script:LayerFront = @"
<Viewbox $LayerNs Width="13" Height="13"><Canvas Width="14" Height="14">
  <Rectangle Canvas.Left="0.65" Canvas.Top="0.65" Width="8.2" Height="8.2" RadiusX="2" RadiusY="2" StrokeThickness="1.05" $LayerFg/>
  <Rectangle Canvas.Left="5.15" Canvas.Top="5.15" Width="8.2" Height="8.2" RadiusX="2" RadiusY="2" StrokeThickness="1.05" $LayerFg $LayerFill/>
</Canvas></Viewbox>
"@
$script:LayerBack = @"
<Viewbox $LayerNs Width="13" Height="13"><Canvas Width="14" Height="14">
  <Path $LayerFill><Path.Data><CombinedGeometry GeometryCombineMode="Exclude">
    <CombinedGeometry.Geometry1><RectangleGeometry Rect="0,0,9.5,9.5" RadiusX="2.3" RadiusY="2.3"/></CombinedGeometry.Geometry1>
    <CombinedGeometry.Geometry2><RectangleGeometry Rect="3.6,3.6,10.4,10.4" RadiusX="3" RadiusY="3"/></CombinedGeometry.Geometry2>
  </CombinedGeometry></Path.Data></Path>
  <Rectangle Canvas.Left="5.15" Canvas.Top="5.15" Width="8.2" Height="8.2" RadiusX="2" RadiusY="2" StrokeThickness="1.05" $LayerFg/>
</Canvas></Viewbox>
"@

function Update-Pin($c) {
    if ($c.Note.OnTop) { $x = $script:LayerFront; $c.BtnPin.ToolTip = 'Liegt vorne. Klick schiebt sie nach hinten' }
    else               { $x = $script:LayerBack;  $c.BtnPin.ToolTip = 'Liegt hinten. Klick holt sie nach vorne' }
    $c.BtnPin.Content = [Windows.Markup.XamlReader]::Parse($x)
}

function Set-OnTop($c, [bool]$on) {
    $c.Note.OnTop = $on
    $c.Win.Topmost = $on
    if (-not $on) { [void][GN.Native]::SetWindowPos($c.Hwnd, [IntPtr]1, 0, 0, 0, 0, 0x13) }  # HWND_BOTTOM
    Update-Pin $c; Request-Save
}

function Hide-FromCapture($win) {
    if (-not $script:HideFromCapture) { return }
    $h = (New-Object Windows.Interop.WindowInteropHelper $win).EnsureHandle()
    if (-not [GN.Native]::SetWindowDisplayAffinity($h, 0x11)) { [void][GN.Native]::SetWindowDisplayAffinity($h, 1) }
}

# Menues und kleine Leisten sind eigene Fenster, auch die bei Bildschirmfreigabe verstecken
function Hide-PopupFromCapture($visual) {
    if (-not $script:HideFromCapture -or -not $visual) { return }
    $src = [Windows.PresentationSource]::FromVisual($visual)
    if (-not $src) { return }
    if (-not [GN.Native]::SetWindowDisplayAffinity($src.Handle, 0x11)) { [void][GN.Native]::SetWindowDisplayAffinity($src.Handle, 1) }
}

# ---------- Gemeinsame Styles ----------
$ResXaml = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <SolidColorBrush x:Key="Accent" Color="#0A84FF"/>
  <ExponentialEase x:Key="Out" EasingMode="EaseOut" Exponent="6"/>

  <Style TargetType="Button">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="Padding" Value="0"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid x:Name="G" RenderTransformOrigin="0.5,0.5" Background="Transparent">
            <Grid.RenderTransform><ScaleTransform/></Grid.RenderTransform>
            <Border CornerRadius="8" Background="{TemplateBinding Background}"/>
            <Border x:Name="HL" CornerRadius="8" Background="#808080" Opacity="0"/>
            <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Trigger.EnterActions><BeginStoryboard><Storyboard>
                <DoubleAnimation Storyboard.TargetName="HL" Storyboard.TargetProperty="Opacity" To="0.15" Duration="0:0:0.15"/>
              </Storyboard></BeginStoryboard></Trigger.EnterActions>
              <Trigger.ExitActions><BeginStoryboard><Storyboard>
                <DoubleAnimation Storyboard.TargetName="HL" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.25"/>
              </Storyboard></BeginStoryboard></Trigger.ExitActions>
            </Trigger>
            <Trigger Property="IsPressed" Value="True">
              <Trigger.EnterActions><BeginStoryboard><Storyboard>
                <DoubleAnimation Storyboard.TargetName="G" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" To="0.98" Duration="0:0:0.15" EasingFunction="{StaticResource Out}"/>
                <DoubleAnimation Storyboard.TargetName="G" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="0.98" Duration="0:0:0.15" EasingFunction="{StaticResource Out}"/>
              </Storyboard></BeginStoryboard></Trigger.EnterActions>
              <Trigger.ExitActions><BeginStoryboard><Storyboard>
                <DoubleAnimation Storyboard.TargetName="G" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" To="1" Duration="0:0:0.35" EasingFunction="{StaticResource Out}"/>
                <DoubleAnimation Storyboard.TargetName="G" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="1" Duration="0:0:0.35" EasingFunction="{StaticResource Out}"/>
              </Storyboard></BeginStoryboard></Trigger.ExitActions>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="Chrome" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
    <Setter Property="Width" Value="30"/>
    <Setter Property="Height" Value="26"/>
    <Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
    <Setter Property="FontSize" Value="10"/>
  </Style>

  <Style x:Key="TrackFill" TargetType="RepeatButton">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="IsTabStop" Value="False"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="RepeatButton">
          <Grid Background="Transparent"><Border Height="4" CornerRadius="2" Background="{StaticResource Accent}"/></Grid>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="TrackEmpty" TargetType="RepeatButton" BasedOn="{StaticResource TrackFill}">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="RepeatButton"><Grid Background="Transparent"/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="ScrollThumb" TargetType="Thumb">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Thumb">
          <Border x:Name="T" CornerRadius="3" Background="#8C8E8E93"/>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="#CC8E8E93"/></Trigger>
            <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="#E68E8E93"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="ScrollBar">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="Width" Value="10"/>
    <Setter Property="MinWidth" Value="10"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ScrollBar">
          <Grid Background="Transparent">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource TrackEmpty}" Command="{x:Static ScrollBar.PageUpCommand}"/></Track.DecreaseRepeatButton>
              <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource TrackEmpty}" Command="{x:Static ScrollBar.PageDownCommand}"/></Track.IncreaseRepeatButton>
              <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}" Margin="3,2"/></Track.Thumb>
            </Track>
          </Grid>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
    <Style.Triggers>
      <Trigger Property="Orientation" Value="Horizontal">
        <Setter Property="Width" Value="Auto"/>
        <Setter Property="MinWidth" Value="0"/>
        <Setter Property="Height" Value="10"/>
        <Setter Property="Template">
          <Setter.Value>
            <ControlTemplate TargetType="ScrollBar">
              <Grid Background="Transparent">
                <Track x:Name="PART_Track">
                  <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource TrackEmpty}" Command="{x:Static ScrollBar.PageLeftCommand}"/></Track.DecreaseRepeatButton>
                  <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource TrackEmpty}" Command="{x:Static ScrollBar.PageRightCommand}"/></Track.IncreaseRepeatButton>
                  <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}" Margin="2,3"/></Track.Thumb>
                </Track>
              </Grid>
            </ControlTemplate>
          </Setter.Value>
        </Setter>
      </Trigger>
    </Style.Triggers>
  </Style>

  <Style TargetType="Slider">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Minimum" Value="0"/>
    <Setter Property="Maximum" Value="100"/>
    <Setter Property="SmallChange" Value="1"/>
    <Setter Property="LargeChange" Value="10"/>
    <Setter Property="IsMoveToPointEnabled" Value="True"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Slider">
          <Grid Height="22" Background="Transparent">
            <Border Height="4" CornerRadius="2" Background="#4D8E8E93" VerticalAlignment="Center"/>
            <Track x:Name="PART_Track">
              <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource TrackFill}" Command="{x:Static Slider.DecreaseLarge}"/></Track.DecreaseRepeatButton>
              <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource TrackEmpty}" Command="{x:Static Slider.IncreaseLarge}"/></Track.IncreaseRepeatButton>
              <Track.Thumb>
                <Thumb Width="16" Height="16" OverridesDefaultStyle="True">
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb">
                      <Ellipse Fill="White" Stroke="#33000000" StrokeThickness="0.5">
                        <Ellipse.Effect><DropShadowEffect BlurRadius="5" ShadowDepth="1" Direction="270" Opacity="0.35"/></Ellipse.Effect>
                      </Ellipse>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </Grid>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="ContextMenu">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="HasDropShadow" Value="True"/>
    <Setter Property="Foreground" Value="White"/>
    <Setter Property="FontFamily" Value="Segoe UI Variable Text, Segoe UI"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ContextMenu">
          <Border x:Name="Card" Margin="12" Padding="5" CornerRadius="10" Background="#F02A2A2C"
                  BorderBrush="#33FFFFFF" BorderThickness="1" RenderTransformOrigin="0,0">
            <Border.RenderTransform><ScaleTransform/></Border.RenderTransform>
            <Border.Effect><DropShadowEffect BlurRadius="20" ShadowDepth="6" Direction="270" Opacity="0.4"/></Border.Effect>
            <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Cycle" MinWidth="200"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsOpen" Value="True">
              <Trigger.EnterActions><BeginStoryboard><Storyboard>
                <DoubleAnimation Storyboard.TargetName="Card" Storyboard.TargetProperty="Opacity" From="0" To="1" Duration="0:0:0.16"/>
                <DoubleAnimation Storyboard.TargetName="Card" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" From="0.95" To="1" Duration="0:0:0.32" EasingFunction="{StaticResource Out}"/>
                <DoubleAnimation Storyboard.TargetName="Card" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" From="0.95" To="1" Duration="0:0:0.32" EasingFunction="{StaticResource Out}"/>
              </Storyboard></BeginStoryboard></Trigger.EnterActions>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="MenuItem">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="MenuItem">
          <Border x:Name="Bd" CornerRadius="6" Padding="8,6,14,6" Background="Transparent">
            <DockPanel>
              <TextBlock x:Name="Chk" DockPanel.Dock="Left" Width="20" Text="&#xE73E;" FontSize="11" VerticalAlignment="Center"
                         FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Visibility="Hidden"/>
              <TextBlock DockPanel.Dock="Right" Text="{TemplateBinding InputGestureText}" Opacity="0.5" Margin="24,0,0,0" VerticalAlignment="Center"/>
              <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
            </DockPanel>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True"><Setter TargetName="Chk" Property="Visibility" Value="Visible"/></Trigger>
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="#FF0A84FF"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="FormatRow" TargetType="MenuItem">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="StaysOpenOnClick" Value="True"/>
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="MenuItem"><ContentPresenter ContentSource="Header" Margin="2,1,2,3"/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="{x:Static MenuItem.SeparatorStyleKey}" TargetType="Separator">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Separator"><Border Height="1" Margin="10,4" Background="#26FFFFFF"/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="ListBoxItem">
    <Setter Property="OverridesDefaultStyle" Value="True"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Foreground" Value="White"/>
    <Setter Property="Padding" Value="10,7"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ListBoxItem">
          <Border x:Name="Bd" CornerRadius="8" Margin="0,1" Padding="{TemplateBinding Padding}" Background="Transparent">
            <ContentPresenter/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#17FFFFFF"/></Trigger>
            <Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="#29FFFFFF"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
</ResourceDictionary>
'@

# ---------- Notizfenster ----------
$NoteXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="GhostNotes" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="CanResize" ShowInTaskbar="False" ShowActivated="False"
        MinWidth="180" MinHeight="90" WindowStartupLocation="Manual"
        FontFamily="Segoe UI Variable Text, Segoe UI">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="0" ResizeBorderThickness="8" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Border x:Name="Root" CornerRadius="12" BorderThickness="1">
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="30"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <!-- grosse Ecke unten rechts: Groesse diagonal aendern -->
      <Border x:Name="Grip" Grid.RowSpan="3" Width="26" Height="26" HorizontalAlignment="Right" VerticalAlignment="Bottom"
              Background="Transparent" Cursor="SizeNWSE" Panel.ZIndex="5" WindowChrome.ResizeGripDirection="BottomRight">
        <Path x:Name="GripMark" IsHitTestVisible="False" Data="M 19,10 L 10,19 M 19,14.5 L 14.5,19" StrokeThickness="1.3"
              StrokeStartLineCap="Round" StrokeEndLineCap="Round" Opacity="0"/>
      </Border>
      <DockPanel x:Name="Bar" Background="Transparent">
        <StackPanel x:Name="Btns" DockPanel.Dock="Right" Orientation="Horizontal" Margin="0,3,5,0" Opacity="0.4">
          <Button x:Name="BtnAdd" Style="{StaticResource Chrome}" Content="&#xE710;" ToolTip="Neue Notiz"/>
          <Button x:Name="BtnPin" Style="{StaticResource Chrome}"/>
          <Button x:Name="BtnClose" Style="{StaticResource Chrome}" Content="&#xE8BB;" ToolTip="Schließen, bleibt gespeichert"/>
        </StackPanel>
        <TextBlock x:Name="Pct" Margin="12,0,0,0" VerticalAlignment="Center" FontSize="12" FontWeight="SemiBold" Opacity="0"/>
      </DockPanel>
      <RichTextBox x:Name="Txt" Grid.Row="1" AcceptsTab="True" VerticalScrollBarVisibility="Auto"
                   Background="Transparent" BorderThickness="0" FontSize="16" Padding="6,0,6,10"
                   SelectionBrush="#0A84FF" IsInactiveSelectionHighlightEnabled="True">
        <RichTextBox.Resources>
          <Style TargetType="Paragraph"><Setter Property="Margin" Value="0"/></Style>
          <Style TargetType="List"><Setter Property="Margin" Value="0,2"/><Setter Property="Padding" Value="22,0,0,0"/></Style>
        </RichTextBox.Resources>
        <FlowDocument PagePadding="4,0"/>
      </RichTextBox>
      <StackPanel x:Name="Panel" Grid.Row="2" Visibility="Collapsed" Margin="12,0,12,10">
        <DockPanel>
          <TextBlock Text="Deckkraft" Width="82" VerticalAlignment="Center" FontSize="12"/>
          <TextBlock x:Name="V1" DockPanel.Dock="Right" Width="40" TextAlignment="Right" VerticalAlignment="Center" FontSize="12"/>
          <Slider x:Name="SAll" Minimum="0" Maximum="100" Margin="0,0,6,0"/>
        </DockPanel>
        <StackPanel x:Name="MoreBtn" Orientation="Horizontal" Margin="0,4,0,0" Background="Transparent" Cursor="Hand" HorizontalAlignment="Left">
          <TextBlock Text="Text und Hintergrund einzeln" FontSize="12" Opacity="0.8" VerticalAlignment="Center"/>
          <TextBlock x:Name="Chev" Text="&#xE76C;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="9" Margin="6,1,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <StackPanel x:Name="Sub" Visibility="Collapsed" Margin="0,2,0,0">
          <DockPanel>
            <TextBlock Text="Text" Width="82" VerticalAlignment="Center" FontSize="12"/>
            <TextBlock x:Name="V2" DockPanel.Dock="Right" Width="40" TextAlignment="Right" VerticalAlignment="Center" FontSize="12"/>
            <Slider x:Name="SFg" Minimum="0" Maximum="100" Margin="0,0,6,0"/>
          </DockPanel>
          <DockPanel>
            <TextBlock Text="Hintergrund" Width="82" VerticalAlignment="Center" FontSize="12"/>
            <TextBlock x:Name="V3" DockPanel.Dock="Right" Width="40" TextAlignment="Right" VerticalAlignment="Center" FontSize="12"/>
            <Slider x:Name="SBg" Minimum="0" Maximum="100" Margin="0,0,6,0"/>
          </DockPanel>
        </StackPanel>
      </StackPanel>
    </Grid>
  </Border>
</Window>
'@

function New-MI($header, $tag, [scriptblock]$onClick) {
    $m = New-Object Windows.Controls.MenuItem
    $m.Header = $header; $m.Tag = $tag
    if ($onClick) { $m.Add_Click($onClick) }
    return $m
}

function Request-Picker($c, $target) {
    # erst oeffnen, wenn das Kontextmenue zu ist (sonst klaut es sofort den Fokus)
    $script:PendingPicker = @($c, $target)
    [void]$c.Win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{ Show-Picker $script:PendingPicker[0] $script:PendingPicker[1] })
}

function New-NoteMenu($c) {
    $m = New-Object Windows.Controls.ContextMenu
    $m.Tag = $c
    [void]$m.Items.Add((New-FormatRow $c))
    [void]$m.Items.Add((New-Object Windows.Controls.Separator))
    foreach ($p in @(@('Ausschneiden', 'Cut'), @('Kopieren', 'Copy'), @('Einfügen', 'Paste'))) {
        $i = New-Object Windows.Controls.MenuItem
        $i.Header = $p[0]; $i.Command = [Windows.Input.ApplicationCommands]::($p[1]); $i.CommandTarget = $c.Txt
        [void]$m.Items.Add($i)
    }
    [void]$m.Items.Add((New-Object Windows.Controls.Separator))
    # ein Eintrag fuer alles Aussehen: das Fenster hat Hintergrund und Text, Farbe und Deckkraft
    [void]$m.Items.Add((New-MI 'Farbe und Transparenz …' $c { param($s, $e) Request-Picker $s.Tag 'Bg' }))
    $c.MiTop = New-MI 'Immer im Vordergrund' $c { param($s, $e) Set-OnTop $s.Tag (-not $s.Tag.Note.OnTop) }
    [void]$m.Items.Add($c.MiTop)
    [void]$m.Items.Add((New-Object Windows.Controls.Separator))
    [void]$m.Items.Add((New-MI 'Neue Notiz' $c { param($s, $e) New-Note -From $s.Tag }))
    [void]$m.Items.Add((New-MI 'Alle Notizen (Übersicht)' $c { Show-Overview }))
    [void]$m.Items.Add((New-Object Windows.Controls.Separator))
    [void]$m.Items.Add((New-MI 'Löschen' $c { param($s, $e) Remove-Note $s.Tag.Note }))
    $m.Add_Opened({
        param($s, $e)
        Hide-MiniBar $s.Tag
        Hide-PopupFromCapture $s
        Update-FormatRow $s.Tag
        $s.Tag.MiTop.IsChecked = [bool]$s.Tag.Note.OnTop
    })
    return $m
}

function Toggle-Panel($c) {
    if ($c.Panel.Visibility -eq 'Visible') {
        $pn = $c.Panel
        Animate $pn $script:OpacityDP 0 160 -Then ({ $pn.Visibility = 'Collapsed' }.GetNewClosure())
    } else {
        $c.Panel.Visibility = 'Visible'
        Animate $c.Panel $script:OpacityDP 1 260 -From 0
    }
}

function Toggle-Sub($c) {
    if ($c.Sub.Visibility -eq 'Visible') {
        $c.Sub.Visibility = 'Collapsed'
        Animate $c.ChevRot ([Windows.Media.RotateTransform]::AngleProperty) 0 300
    } else {
        $c.Sub.Visibility = 'Visible'
        Animate $c.Sub $script:OpacityDP 1 260 -From 0
        Animate $c.ChevRot ([Windows.Media.RotateTransform]::AngleProperty) 90 300
    }
}

# Was liegt unter der Maus? 'Text' (ein Zeichen), 'Control' (Knopf, Regler, Scrollleiste) oder 'Empty' (freie Flaeche)
function Get-NoteHit($c, $e) {
    $o = $e.OriginalSource
    while ($o -and $o -isnot [Windows.Window]) {
        if ($o -is [Windows.Controls.Primitives.ButtonBase] -or $o -is [Windows.Controls.Slider] -or
            $o -is [Windows.Controls.Primitives.ScrollBar] -or $o -eq $c.MoreBtn -or $o -eq $c.Panel) { return 'Control' }
        if ($o -is [Windows.Media.Visual] -or $o -is [Windows.Media.Media3D.Visual3D]) { $o = [Windows.Media.VisualTreeHelper]::GetParent($o) }
        else { $o = [Windows.LogicalTreeHelper]::GetParent($o) }
    }
    $pt = $e.GetPosition($c.Txt)
    if ($pt.X -lt 0 -or $pt.Y -lt 0 -or $pt.X -gt $c.Txt.ActualWidth -or $pt.Y -gt $c.Txt.ActualHeight) { return 'Empty' }
    if ($null -ne $c.Txt.GetPositionFromPoint($pt, $false)) { return 'Text' }
    return 'Empty'
}

# ---------- Formatierter Text ----------
function Get-DocRange($rtb) { New-Object Windows.Documents.TextRange $rtb.Document.ContentStart, $rtb.Document.ContentEnd }

function Get-RichXaml($rtb) {
    $ms = New-Object IO.MemoryStream
    (Get-DocRange $rtb).Save($ms, [Windows.DataFormats]::Xaml)
    return [Text.Encoding]::UTF8.GetString($ms.ToArray())
}

# Farben und Schrift kommen immer von der Notiz, nicht aus dem Text (z. B. nach Einfuegen aus Word)
# Die Groesse bleibt beim Laden erhalten, nur beim Einfuegen wird sie entfernt
function Clear-DocLook($el, [switch]$KeepSize) {
    $dps = @([Windows.Documents.TextElement]::ForegroundProperty, [Windows.Documents.TextElement]::BackgroundProperty, [Windows.Documents.TextElement]::FontFamilyProperty)
    if (-not $KeepSize) { $dps += [Windows.Documents.TextElement]::FontSizeProperty }
    # Abstaende aus Word und Webseiten weg, dann gelten die ruhigen Abstaende der Notiz
    if ($el -is [Windows.Documents.Block]) { $dps += [Windows.Documents.Block]::MarginProperty, [Windows.Documents.Block]::PaddingProperty, [Windows.Documents.Block]::LineHeightProperty }
    if ($el -is [Windows.Documents.Paragraph]) { $dps += [Windows.Documents.Paragraph]::TextIndentProperty }
    foreach ($dp in $dps) { $el.ClearValue($dp) }
    foreach ($ch in [Windows.LogicalTreeHelper]::GetChildren($el)) { if ($ch -is [Windows.Documents.TextElement]) { Clear-DocLook $ch -KeepSize:$KeepSize } }
}

# Schriftgroesse eine Stufe groesser (+1) oder kleiner (-1)
# Mit Markierung nur die Markierung, sonst die ganze Notiz. Gemischte Groessen springen jeweils zur naechsten Stufe
$script:FontSteps = 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 40, 48, 60, 72
function Step-FontSize($c, [int]$dir) {
    $rtb = $c.Txt
    $range = if ($rtb.Selection.IsEmpty) { Get-DocRange $rtb } else { $rtb.Selection }
    $parts = @()
    $p = $range.Start
    while ($p -and $p.CompareTo($range.End) -lt 0) {
        if ($p.GetPointerContext('Forward') -eq 'Text') {
            $end = $p.GetPositionAtOffset($p.GetTextRunLength('Forward'))
            if ($end.CompareTo($range.End) -gt 0) { $end = $range.End }
            $parts += , @($p, $end, [double]$p.Parent.FontSize)
            $p = $end
        } else { $p = $p.GetNextContextPosition('Forward') }
    }
    if ($parts.Count -eq 0) {   # leere Notiz: Groesse fuer den naechsten Text
        $parts += , @($range.Start, $range.End, [double]$rtb.Selection.GetPropertyValue([Windows.Documents.TextElement]::FontSizeProperty))
    }
    foreach ($x in $parts) {
        $size = $x[2]; if ([double]::IsNaN($size) -or $size -le 0) { $size = 16 }
        $new = if ($dir -gt 0) { @($script:FontSteps | Where-Object { $_ -gt $size + 0.1 })[0] } else { @($script:FontSteps | Where-Object { $_ -lt $size - 0.1 })[-1] }
        if (-not $new) { continue }
        if ($x[0].CompareTo($x[1]) -eq 0) { $rtb.Selection.ApplyPropertyValue([Windows.Documents.TextElement]::FontSizeProperty, [double]$new) }
        else { (New-Object Windows.Documents.TextRange $x[0], $x[1]).ApplyPropertyValue([Windows.Documents.TextElement]::FontSizeProperty, [double]$new) }
    }
}

# ---------- Einfuegen mit Formatierung ----------
# Relative Ueberschriftengroesse passend zur aktuellen Schriftgroesse der Notiz
function Get-HeadingSize([double]$baseSize, [int]$level) {
    if ($baseSize -le 0) { return 0.0 }
    $idx = 0
    for ($i = 0; $i -lt $script:FontSteps.Count; $i++) {
        $idx = $i
        if ($script:FontSteps[$i] -ge $baseSize - 0.1) { break }
    }
    $bump = if ($level -eq 1) { 2 } elseif ($level -eq 2) { 1 } else { 0 }
    return [double]$script:FontSteps[[Math]::Min($script:FontSteps.Count - 1, $idx + $bump)]
}

function Format-XamlRun([string]$text, [bool]$bold, [bool]$italic, [bool]$under, [bool]$strike, [double]$fontSize) {
    if ($text.Length -eq 0) { return '' }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append('<Run')
    if ($bold) { [void]$sb.Append(' FontWeight="Bold"') }
    if ($italic) { [void]$sb.Append(' FontStyle="Italic"') }
    if ($under -and $strike) { [void]$sb.Append(' TextDecorations="Underline,Strikethrough"') }
    elseif ($under) { [void]$sb.Append(' TextDecorations="Underline"') }
    elseif ($strike) { [void]$sb.Append(' TextDecorations="Strikethrough"') }
    if ($fontSize -gt 0) { [void]$sb.Append(' FontSize="').Append($fontSize.ToString([Globalization.CultureInfo]::InvariantCulture)).Append('"') }
    [void]$sb.Append('>').Append([Security.SecurityElement]::Escape($text)).Append('</Run>')
    return $sb.ToString()
}

# Webseiten, Teams, Outlook im Browser liefern oft HTML. Das wandeln wir in Notiz-Format um:
# fett, kursiv, unterstrichen, durchgestrichen, Ueberschriften, Aufzaehlungen, Nummerierungen, Absaetze
function ConvertFrom-Html([string]$html, [double]$baseSize = 0) {
    $a = $html.IndexOf('<!--StartFragment-->'); $b = $html.IndexOf('<!--EndFragment-->')
    if ($a -ge 0 -and $b -gt $a) { $html = $html.Substring($a + 20, $b - $a - 20) }
    else { $i = $html.IndexOf('<body', [StringComparison]::OrdinalIgnoreCase); if ($i -ge 0) { $html = $html.Substring($html.IndexOf('>', $i) + 1) } }
    $sb = New-Object Text.StringBuilder
    $para = New-Object Text.StringBuilder
    $lists = New-Object Collections.ArrayList
    $fmt = New-Object Collections.ArrayList
    $st = @{ HasText = $false; Skip = $null; Pre = $false }

    function Flush-Para {
        if ($st.HasText) {
            $wrap = $lists.Count -gt 0 -and -not $lists[$lists.Count - 1].LiOpen
            if ($wrap) { [void]$sb.Append('<ListItem>') }
            [void]$sb.Append('<Paragraph>').Append($para.ToString()).Append('</Paragraph>')
            if ($wrap) { [void]$sb.Append('</ListItem>') }
        }
        [void]$para.Clear(); $st.HasText = $false
    }
    function Pop-Fmt($tag) {
        for ($k = $fmt.Count - 1; $k -ge 0; $k--) { if ($fmt[$k].Tag -eq $tag) { $fmt.RemoveRange($k, $fmt.Count - $k); return } }
    }

    $rx = '<!--.*?-->|<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>|([^<]+)'
    foreach ($m in [regex]::Matches($html, $rx, 'Singleline')) {
        if ($m.Value.StartsWith('<!--')) { continue }
        if ($m.Groups[4].Success) {
            if ($st.Skip) { continue }
            $rawText = [Net.WebUtility]::HtmlDecode($m.Groups[4].Value)
            $bo = $false; $it = $false; $un = $false; $sr = $false; $sz = $baseSize
            foreach ($f in $fmt) {
                if ($f.B) { $bo = $true }
                if ($f.I) { $it = $true }
                if ($f.U) { $un = $true }
                if ($f.S) { $sr = $true }
                if ($f.Sz) { $sz = [double]$f.Sz }
            }
            if ($st.Pre) {
                $preLines = ($rawText -replace "`r`n", "`n" -replace "`r", "`n") -split "`n"
                for ($pi = 0; $pi -lt $preLines.Count; $pi++) {
                    if ($pi -gt 0) { [void]$para.Append('<LineBreak/>') }
                    if ($preLines[$pi].Length -gt 0) {
                        [void]$para.Append((Format-XamlRun $preLines[$pi] $bo $it $un $sr $sz))
                        $st.HasText = $true
                    }
                }
                continue
            }
            $t = $rawText -replace '[ \t\r\n]+', ' '
            if (-not $st.HasText) { $t = $t.TrimStart() }
            if ($t.Length -eq 0) { continue }
            [void]$para.Append((Format-XamlRun $t $bo $it $un $sr $sz))
            $st.HasText = $true
            continue
        }
        $close = $m.Groups[1].Value -eq '/'
        $tag = $m.Groups[2].Value.ToLowerInvariant()
        $attr = $m.Groups[3].Value
        if ($tag -in 'style', 'script', 'head', 'title') { if ($close) { $st.Skip = $null } else { $st.Skip = $tag }; continue }
        if ($st.Skip) { continue }
        switch -regex ($tag) {
            '^br$' { if ($st.HasText) { [void]$para.Append('<LineBreak/>') }; break }
            '^h([1-6])$' {
                Flush-Para
                if ($close) { Pop-Fmt $tag }
                else {
                    $lvl = [int]$matches[1]
                    $hSz = Get-HeadingSize $baseSize $lvl
                    [void]$fmt.Add(@{ Tag = $tag; B = $true; Sz = $hSz })
                }
                break
            }
            '^pre$' { Flush-Para; $st.Pre = -not $close; break }
            '^(p|div|tr|blockquote|table|section|article|header|footer|dt|dd)$' { Flush-Para; break }
            '^(ul|ol)$' {
                Flush-Para
                if ($close) {
                    if ($lists.Count -gt 0) {
                        if ($lists[$lists.Count - 1].LiOpen) { [void]$sb.Append('</ListItem>') }
                        [void]$sb.Append('</List>'); $lists.RemoveAt($lists.Count - 1)
                    }
                } else {
                    if ($lists.Count -gt 0 -and -not $lists[$lists.Count - 1].LiOpen) { [void]$sb.Append('<ListItem>'); $lists[$lists.Count - 1].LiOpen = $true }
                    $ms = if ($tag -eq 'ol') { 'Decimal' } else { 'Disc' }
                    [void]$sb.Append("<List MarkerStyle=`"$ms`">"); [void]$lists.Add(@{ LiOpen = $false })
                }
                break
            }
            '^li$' {
                Flush-Para
                if ($lists.Count -eq 0) { break }
                $top = $lists[$lists.Count - 1]
                if ($top.LiOpen) { [void]$sb.Append('</ListItem>'); $top.LiOpen = $false }
                if (-not $close) { [void]$sb.Append('<ListItem>'); $top.LiOpen = $true }
                break
            }
            '^(td|th)$' {
                if ($tag -eq 'th') {
                    if ($close) { Pop-Fmt $tag } else { [void]$fmt.Add(@{ Tag = $tag; B = $true }) }
                }
                if ($close -and $st.HasText) { [void]$para.Append((Format-XamlRun '   ' $false $false $false $false $baseSize)) }
                break
            }
            '^(b|strong|i|em|u|ins|s|del|strike|span|font|a|mark|small|sub|sup|cite|code)$' {
                if ($close) { Pop-Fmt $tag; break }
                if ($attr.TrimEnd().EndsWith('/')) { break }
                $f = @{ Tag = $tag }
                if ($tag -in 'b', 'strong') { $f.B = $true }
                if ($tag -in 'i', 'em', 'cite') { $f.I = $true }
                if ($tag -in 'u', 'ins') { $f.U = $true }
                if ($tag -in 's', 'del', 'strike') { $f.S = $true }
                if ($attr -match 'font-weight\s*:\s*(bold|bolder|[6-9]00)') { $f.B = $true }
                if ($attr -match 'font-style\s*:\s*italic') { $f.I = $true }
                if ($attr -match 'text-decoration[^;"]*underline') { $f.U = $true }
                if ($attr -match 'text-decoration[^;"]*line-through') { $f.S = $true }
                [void]$fmt.Add($f)
                break
            }
        }
    }
    Flush-Para
    for ($k = $lists.Count - 1; $k -ge 0; $k--) { if ($lists[$k].LiOpen) { [void]$sb.Append('</ListItem>') }; [void]$sb.Append('</List>') }
    if ($sb.Length -eq 0) { return $null }
    return '<Section xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xml:space="preserve">' + $sb.ToString() + '</Section>'
}

# ---------- Markdown beim Einfuegen in Formatierung umwandeln ----------
# Erzeugt aus kopiertem Markdown (z. B. aus Chat-Apps, Editoren, T3 Code) sauberen formatierten Text
$script:DeMonthsRx = '^(Januar|Februar|März|Maerz|April|Mai|Juni|Juli|August|September|Oktober|November|Dezember)\b'

function Test-IsMarkdown([string]$text) {
    if ([string]::IsNullOrWhiteSpace($text)) { return $false }
    $text = $text -replace "`r`n", "`n" -replace "`r", "`n"
    if ($text -match '\*\*[^\s*](?:[^\n]*?[^\s*])?\*\*') { return $true }
    if ($text -match '(?<!\w)__[^\s_](?:[^\r\n]*?[^\s_])?__(?!\w)') { return $true }
    if ($text -match '(?<!\*)\*[^\s*](?:[^*\r\n]*?[^\s*])?\*(?!\*)') { return $true }
    if ($text -match '(?<!\w)_[^\s_](?:[^_\r\n]*?[^\s_])?_(?!\w)') { return $true }
    if ($text -match '~~[^\s~](?:[^\r\n]*?[^\s~])?~~') { return $true }
    if ($text -match '`[^`\r\n]+`') { return $true }
    if ($text -match '!?\[[^\]\r\n]+\]\([^\s)\r\n]+\)') { return $true }
    if ($text -match '(?m)^[ \t]*#{1,6}[ \t]+\S') { return $true }
    if ($text -match '(?m)^[ \t]*[-*+][ \t]+\S') { return $true }
    if ($text -match '(?m)^[ \t]*>[ \t]+\S') { return $true }
    if ($text -match '(?m)^[ \t]*(?:```|~~~)') { return $true }
    if ($text -match '(?m)^[ \t]*\|?(?:[ \t]*:?-{3,}:?[ \t]*\|)+[ \t]*:?-{3,}:?[ \t]*\|?[ \t]*$') { return $true }
    $ordMatches = [regex]::Matches($text, '(?m)^[ \t]*(\d+)[.)][ \t]+(\S[^\r\n]*)')
    if ($ordMatches.Count -ge 2) { return $true }
    if ($ordMatches.Count -eq 1 -and $ordMatches[0].Groups[1].Value -eq '1' -and $ordMatches[0].Groups[2].Value -notmatch $script:DeMonthsRx) { return $true }
    return $false
}

function Find-MarkdownClose([string]$text, [int]$start, [string]$delim, [bool]$wordSafe) {
    $dLen = $delim.Length
    $len = $text.Length
    $pos = $start
    while ($pos -le $len - $dLen) {
        $ch = $text[$pos]
        if ($ch -eq '\' -and $pos + 1 -lt $len) { $pos += 2; continue }
        if ($ch -eq '`') {
            $endTick = $text.IndexOf('`', $pos + 1)
            if ($endTick -gt $pos) { $pos = $endTick + 1; continue }
        }
        # Bei einfachem * eingebettetes ** ueberspringen, damit *kursiv **und fett** hier* und *kursiv **und fett*** klappen
        if ($delim -eq '*' -and $pos + 1 -lt $len -and $text.Substring($pos, 2) -eq '**') {
            $pos += 2; continue
        }
        if ($text.Substring($pos, $dLen) -eq $delim) {
            # Bei ** am Ende von *** (z. B. **fett und *kursiv***) die hinteren beiden * nehmen, damit inneres * erhalten bleibt
            if ($delim -eq '**' -and $pos + 2 -lt $len -and $text[$pos + 2] -eq '*') { $pos++; continue }
            if ($pos -gt $start -and -not [char]::IsWhiteSpace($text[$pos - 1])) {
                $afterIdx = $pos + $dLen
                $okAfter = $true
                if ($wordSafe -and $afterIdx -lt $len -and $text[$afterIdx] -match '\w') { $okAfter = $false }
                if ($delim -eq '*' -and $afterIdx -lt $len -and $text[$afterIdx] -eq '*') { $okAfter = $false }
                if ($okAfter) { return $pos }
            }
        }
        $pos++
    }
    return -1
}

function ConvertTo-MarkdownRuns([string]$text, [bool]$bold = $false, [bool]$italic = $false, [bool]$under = $false, [bool]$strike = $false, [double]$fontSize = 0) {
    $out = New-Object Text.StringBuilder
    $buf = New-Object Text.StringBuilder
    $len = $text.Length
    $i = 0

    function Flush-Buf {
        if ($buf.Length -gt 0) {
            [void]$out.Append((Format-XamlRun $buf.ToString() $bold $italic $under $strike $fontSize))
            [void]$buf.Clear()
        }
    }

    while ($i -lt $len) {
        $ch = $text[$i]

        # Backslash-Escape
        if ($ch -eq '\' -and $i + 1 -lt $len -and '\*_~`[]()#+-!|'.IndexOf($text[$i + 1]) -ge 0) {
            [void]$buf.Append($text[$i + 1]); $i += 2; continue
        }

        # Inline-Code `...` oder ``...``
        if ($ch -eq '`') {
            $tLen = 1
            while ($i + $tLen -lt $len -and $text[$i + $tLen] -eq '`') { $tLen++ }
            $fence = $text.Substring($i, $tLen)
            $end = $text.IndexOf($fence, $i + $tLen)
            if ($end -gt $i + $tLen) {
                $code = $text.Substring($i + $tLen, $end - $i - $tLen)
                if ($code.Length -ge 2 -and $code.StartsWith(' ') -and $code.EndsWith(' ') -and $code.Trim().Length -gt 0) { $code = $code.Substring(1, $code.Length - 2) }
                Flush-Buf
                [void]$out.Append((Format-XamlRun $code $bold $italic $under $strike $fontSize))
                $i = $end + $tLen; continue
            }
        }

        # Bilder ![alt](url) und Links [text](url)
        if (($ch -eq '[' -or ($ch -eq '!' -and $i + 1 -lt $len -and $text[$i + 1] -eq '['))) {
            $rest = $text.Substring($i)
            $lm = [regex]::Match($rest, '^!?\[((?:[^\[\]]|\[[^\[\]]*\])+)\]\(([^)\r\n]+)\)')
            if ($lm.Success) {
                Flush-Buf
                [void]$out.Append((ConvertTo-MarkdownRuns $lm.Groups[1].Value $bold $italic $under $strike $fontSize))
                $i += $lm.Length; continue
            }
        }

        # Einfaches Inline-HTML in Markdown (<br>, <b>, <i>, <u>, <s>, <del>)
        if ($ch -eq '<') {
            $rest = $text.Substring($i)
            $bm = [regex]::Match($rest, '^<br\s*/?>', 'IgnoreCase')
            if ($bm.Success) {
                Flush-Buf
                [void]$out.Append('<LineBreak/>')
                $i += $bm.Length; continue
            }
            $hm = [regex]::Match($rest, '^<(b|strong|i|em|u|ins|s|del|strike)>(.*?)</\1>', 'IgnoreCase')
            if ($hm.Success) {
                Flush-Buf
                $ht = $hm.Groups[1].Value.ToLowerInvariant()
                $nb = $bold -or ($ht -in 'b', 'strong')
                $ni = $italic -or ($ht -in 'i', 'em')
                $nu = $under -or ($ht -in 'u', 'ins')
                $ns = $strike -or ($ht -in 's', 'del', 'strike')
                [void]$out.Append((ConvertTo-MarkdownRuns $hm.Groups[2].Value $nb $ni $nu $ns $fontSize))
                $i += $hm.Length; continue
            }
        }

        # ***fett+kursiv*** und ___fett+kursiv___
        if ($i + 3 -lt $len -and ($text.Substring($i, 3) -eq '***' -or $text.Substring($i, 3) -eq '___')) {
            $d = $text.Substring($i, 3)
            $ws = $d[0] -eq '_'
            $okBefore = (-not $ws) -or ($i -eq 0) -or ($text[$i - 1] -notmatch '\w')
            if ($okBefore -and -not [char]::IsWhiteSpace($text[$i + 3]) -and $text[$i + 3] -ne $d[0]) {
                $end = Find-MarkdownClose $text ($i + 3) $d $ws
                if ($end -gt $i + 3) {
                    Flush-Buf
                    [void]$out.Append((ConvertTo-MarkdownRuns $text.Substring($i + 3, $end - $i - 3) $true $true $under $strike $fontSize))
                    $i = $end + 3; continue
                }
            }
        }

        # **fett** und __fett__
        if ($i + 2 -lt $len -and ($text.Substring($i, 2) -eq '**' -or $text.Substring($i, 2) -eq '__')) {
            $d = $text.Substring($i, 2)
            $ws = $d[0] -eq '_'
            $okBefore = (-not $ws) -or ($i -eq 0) -or ($text[$i - 1] -notmatch '\w')
            if ($okBefore -and -not [char]::IsWhiteSpace($text[$i + 2]) -and $text[$i + 2] -ne $d[0]) {
                $end = Find-MarkdownClose $text ($i + 2) $d $ws
                if ($end -gt $i + 2) {
                    Flush-Buf
                    [void]$out.Append((ConvertTo-MarkdownRuns $text.Substring($i + 2, $end - $i - 2) $true $italic $under $strike $fontSize))
                    $i = $end + 2; continue
                }
            }
        }

        # ~~durchgestrichen~~
        if ($i + 2 -lt $len -and $text.Substring($i, 2) -eq '~~') {
            if (-not [char]::IsWhiteSpace($text[$i + 2]) -and $text[$i + 2] -ne '~') {
                $end = Find-MarkdownClose $text ($i + 2) '~~' $false
                if ($end -gt $i + 2) {
                    Flush-Buf
                    [void]$out.Append((ConvertTo-MarkdownRuns $text.Substring($i + 2, $end - $i - 2) $bold $italic $under $true $fontSize))
                    $i = $end + 2; continue
                }
            }
        }

        # *kursiv* und _kursiv_
        if ($i + 1 -lt $len -and ($ch -eq '*' -or $ch -eq '_')) {
            $ws = $ch -eq '_'
            $okBefore = (-not $ws) -or ($i -eq 0) -or ($text[$i - 1] -notmatch '\w')
            if ($okBefore -and -not [char]::IsWhiteSpace($text[$i + 1]) -and $text[$i + 1] -ne $ch) {
                $end = Find-MarkdownClose $text ($i + 1) ([string]$ch) $ws
                if ($end -gt $i + 1) {
                    Flush-Buf
                    [void]$out.Append((ConvertTo-MarkdownRuns $text.Substring($i + 1, $end - $i - 1) $bold $true $under $strike $fontSize))
                    $i = $end + 1; continue
                }
            }
        }

        [void]$buf.Append($ch)
        $i++
    }
    Flush-Buf
    return $out.ToString()
}

function ConvertFrom-Markdown([string]$md, [double]$baseSize = 0) {
    $lines = ($md -replace "`r`n", "`n" -replace "`r", "`n") -split "`n"
    $sb = New-Object Text.StringBuilder
    $lists = New-Object Collections.ArrayList
    $inCode = $false
    $codeFenceChar = ''
    $codeFenceLen = 0
    $hasBlock = $false
    $pendingBlank = $false
    $lastWasHeading = $false

    function Close-AllLists {
        for ($k = $lists.Count - 1; $k -ge 0; $k--) {
            if ($lists[$k].LiOpen) { [void]$sb.Append('</ListItem>') }
            [void]$sb.Append('</List>')
        }
        $lists.Clear()
    }

    function Open-ListItem([int]$indent, [string]$marker) {
        while ($lists.Count -gt 0 -and $indent -lt $lists[$lists.Count - 1].Indent) {
            $top = $lists[$lists.Count - 1]
            if ($top.LiOpen) { [void]$sb.Append('</ListItem>') }
            [void]$sb.Append('</List>')
            $lists.RemoveAt($lists.Count - 1)
        }
        if ($lists.Count -gt 0 -and $indent -eq $lists[$lists.Count - 1].Indent -and $lists[$lists.Count - 1].Marker -ne $marker) {
            $top = $lists[$lists.Count - 1]
            if ($top.LiOpen) { [void]$sb.Append('</ListItem>') }
            [void]$sb.Append('</List>')
            $lists.RemoveAt($lists.Count - 1)
        }
        if ($lists.Count -eq 0 -or $indent -gt $lists[$lists.Count - 1].Indent) {
            if ($lists.Count -gt 0 -and -not $lists[$lists.Count - 1].LiOpen) {
                [void]$sb.Append('<ListItem>'); $lists[$lists.Count - 1].LiOpen = $true
            }
            [void]$sb.Append("<List MarkerStyle=`"$marker`">")
            [void]$lists.Add(@{ Indent = $indent; Marker = $marker; LiOpen = $false })
        }
        $top = $lists[$lists.Count - 1]
        if ($top.LiOpen) { [void]$sb.Append('</ListItem>'); $top.LiOpen = $false }
        [void]$sb.Append('<ListItem>')
        $top.LiOpen = $true
    }

    function Split-TableCells([string]$row) {
        $t = $row.Trim()
        if ($t.StartsWith('|')) { $t = $t.Substring(1) }
        if ($t.EndsWith('|')) { $t = $t.Substring(0, $t.Length - 1) }
        return @($t -split '(?<!\\)\|' | ForEach-Object { ($_.Trim()) -replace '\\\|', '|' })
    }

    $tableSepRx = '^[ \t]*\|?(?:[ \t]*:?-{3,}:?[ \t]*\|)+[ \t]*:?-{3,}:?[ \t]*\|?[ \t]*$'

    for ($idx = 0; $idx -lt $lines.Count; $idx++) {
        $line = $lines[$idx]

        # Codeblock-Grenze ``` oder ~~~
        if ($line -match '^[ \t]*(`{3,}|~{3,})(.*)$') {
            $fc = $matches[1][0]; $fl = $matches[1].Length; $rest = $matches[2].Trim()
            if (-not $inCode) {
                Close-AllLists
                if ($pendingBlank -and $hasBlock -and -not $lastWasHeading) { [void]$sb.Append('<Paragraph/>') }
                $pendingBlank = $false; $lastWasHeading = $false
                $inCode = $true; $codeFenceChar = $fc; $codeFenceLen = $fl
                continue
            } elseif ($fc -eq $codeFenceChar -and $fl -ge $codeFenceLen -and $rest -eq '') {
                $inCode = $false; $hasBlock = $true
                continue
            }
        }
        if ($inCode) {
            if ($line.Length -eq 0) { [void]$sb.Append('<Paragraph/>') }
            else { [void]$sb.Append('<Paragraph>').Append((Format-XamlRun $line $false $false $false $false $baseSize)).Append('</Paragraph>') }
            $hasBlock = $true; $lastWasHeading = $false
            continue
        }

        # Leerzeile
        if ($line -match '^[ \t]*$') {
            if ($lists.Count -gt 0) {
                $nextIdx = $idx + 1
                while ($nextIdx -lt $lines.Count -and $lines[$nextIdx] -match '^[ \t]*$') { $nextIdx++ }
                if ($nextIdx -lt $lines.Count -and $lines[$nextIdx] -match '^[ \t]*(?:[-*+][ \t]+|\d+[.)][ \t]+)') { continue }
                Close-AllLists
            }
            if ($hasBlock) { $pendingBlank = $true }
            continue
        }

        # Ueberschrift (# .. ######)
        if ($line -match '^[ \t]*(#{1,6})[ \t]+(.+?)[ \t]*#*[ \t]*$') {
            $lvl = $matches[1].Length; $txt = $matches[2]
            Close-AllLists
            if ($pendingBlank -and $hasBlock) { [void]$sb.Append('<Paragraph/>') }
            $pendingBlank = $false
            $hSz = Get-HeadingSize $baseSize $lvl
            [void]$sb.Append('<Paragraph>').Append((ConvertTo-MarkdownRuns $txt $true $false $false $false $hSz)).Append('</Paragraph>')
            $hasBlock = $true; $lastWasHeading = $true
            continue
        }

        # Trennlinie (---, ***, ___)
        if ($lines.Count -gt 1 -and $line -match '^[ \t]*(?:-[ \t]*){3,}$|^[ \t]*(?:\*[ \t]*){3,}$|^[ \t]*(?:_[ \t]*){3,}$') {
            Close-AllLists
            [void]$sb.Append('<Paragraph>').Append((Format-XamlRun '──────────' $false $false $false $false $baseSize)).Append('</Paragraph>')
            $pendingBlank = $false; $hasBlock = $true; $lastWasHeading = $false
            continue
        }

        # Markdown-Tabelle
        if ($line.Contains('|') -and $idx + 1 -lt $lines.Count -and $lines[$idx + 1] -match $tableSepRx) {
            Close-AllLists
            if ($pendingBlank -and $hasBlock -and -not $lastWasHeading) { [void]$sb.Append('<Paragraph/>') }
            $pendingBlank = $false
            $hdrCells = Split-TableCells $line
            $rowSb = New-Object Text.StringBuilder
            for ($ci = 0; $ci -lt $hdrCells.Count; $ci++) {
                if ($ci -gt 0) { [void]$rowSb.Append((Format-XamlRun '   ' $false $false $false $false $baseSize)) }
                [void]$rowSb.Append((ConvertTo-MarkdownRuns $hdrCells[$ci] $true $false $false $false $baseSize))
            }
            [void]$sb.Append('<Paragraph>').Append($rowSb.ToString()).Append('</Paragraph>')
            $idx++   # Trennzeile ueberspringen
            while ($idx + 1 -lt $lines.Count -and $lines[$idx + 1].Contains('|') -and $lines[$idx + 1] -notmatch '^[ \t]*$') {
                $idx++
                $cells = Split-TableCells $lines[$idx]
                $rowSb = New-Object Text.StringBuilder
                for ($ci = 0; $ci -lt $cells.Count; $ci++) {
                    if ($ci -gt 0) { [void]$rowSb.Append((Format-XamlRun '   ' $false $false $false $false $baseSize)) }
                    [void]$rowSb.Append((ConvertTo-MarkdownRuns $cells[$ci] $false $false $false $false $baseSize))
                }
                [void]$sb.Append('<Paragraph>').Append($rowSb.ToString()).Append('</Paragraph>')
            }
            $hasBlock = $true; $lastWasHeading = $false
            continue
        }

        # Aufzaehlung (-, *, +) inkl. Checkboxen (- [ ] / - [x])
        if ($line -match '^([ \t]*)[-*+][ \t]+(.*)$') {
            $indent = ($matches[1] -replace "`t", '    ').Length
            $itemTxt = $matches[2]
            if ($itemTxt -match '^\[ \][ \t]+(.*)$') { $itemTxt = [string][char]0x2610 + ' ' + $matches[1] }
            elseif ($itemTxt -match '^\[[xX]\][ \t]+(.*)$') { $itemTxt = [string][char]0x2611 + ' ' + $matches[1] }
            if ($lists.Count -eq 0 -and $pendingBlank -and $hasBlock -and -not $lastWasHeading) { [void]$sb.Append('<Paragraph/>') }
            $pendingBlank = $false
            Open-ListItem $indent 'Disc'
            [void]$sb.Append('<Paragraph>').Append((ConvertTo-MarkdownRuns $itemTxt $false $false $false $false $baseSize)).Append('</Paragraph>')
            $hasBlock = $true; $lastWasHeading = $false
            continue
        }

        # Nummerierte Liste (1. / 1)) - deutsche Datumsangaben wie "12. Dezember" nicht verfaelschen
        if ($line -match '^([ \t]*)(\d+)[.)][ \t]+(.*)$') {
            $indent = ($matches[1] -replace "`t", '    ').Length
            $num = [int]$matches[2]; $itemTxt = $matches[3]
            $nextOrd = $false
            for ($ni = $idx + 1; $ni -lt $lines.Count; $ni++) {
                if ($lines[$ni] -match '^[ \t]*$') { continue }
                if ($lines[$ni] -match '^[ \t]*\d+[.)][ \t]+') { $nextOrd = $true }
                break
            }
            $isList = ($lists.Count -gt 0 -and $lists[$lists.Count - 1].Marker -eq 'Decimal') -or $nextOrd -or ($num -eq 1 -and $itemTxt -notmatch $script:DeMonthsRx)
            if ($isList) {
                if ($lists.Count -eq 0 -and $pendingBlank -and $hasBlock -and -not $lastWasHeading) { [void]$sb.Append('<Paragraph/>') }
                $pendingBlank = $false
                Open-ListItem $indent 'Decimal'
                [void]$sb.Append('<Paragraph>').Append((ConvertTo-MarkdownRuns $itemTxt $false $false $false $false $baseSize)).Append('</Paragraph>')
                $hasBlock = $true; $lastWasHeading = $false
                continue
            }
        }

        # Zitat (> ...)
        if ($line -match '^[ \t]*>[ \t]?(.*)$') {
            $qTxt = $matches[1]
            Close-AllLists
            if ($pendingBlank -and $hasBlock -and -not $lastWasHeading) { [void]$sb.Append('<Paragraph/>') }
            $pendingBlank = $false
            if ($qTxt.Trim().Length -eq 0) {
                [void]$sb.Append('<Paragraph/>')
            } else {
                [void]$sb.Append('<Paragraph>').Append((Format-XamlRun ([string][char]0x2502 + ' ') $false $false $false $false $baseSize)).Append((ConvertTo-MarkdownRuns $qTxt $false $true $false $false $baseSize)).Append('</Paragraph>')
            }
            $hasBlock = $true; $lastWasHeading = $false
            continue
        }

        # Normaler Absatz
        Close-AllLists
        if ($pendingBlank -and $hasBlock -and -not $lastWasHeading) { [void]$sb.Append('<Paragraph/>') }
        $pendingBlank = $false
        [void]$sb.Append('<Paragraph>').Append((ConvertTo-MarkdownRuns $line $false $false $false $false $baseSize)).Append('</Paragraph>')
        $hasBlock = $true; $lastWasHeading = $false
    }

    Close-AllLists
    if ($sb.Length -eq 0) { return $null }
    return '<Section xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xml:space="preserve">' + $sb.ToString() + '</Section>'
}

# Korrigiert fehlerhafte UTF-8-als-Windows-1252-Dekodierung in CF_HTML (bekanntes .NET-WPF-Verhalten)
function Repair-HtmlEncoding([string]$html, [string]$plain) {
    if (-not $html) { return $html }
    if ($html -match '\u00C3[\u00A4\u00B6\u00BC\u009F\u201E\u2013\u0153\u00A9]|\u00E2\u20AC[\u201C\u201D\u2013\u2014\u00A6]' -and ($plain -notmatch '\u00C3')) {
        try {
            $bytes = [Text.Encoding]::GetEncoding(1252).GetBytes($html)
            return [Text.Encoding]::UTF8.GetString($bytes)
        } catch {}
    }
    return $html
}

# vor dem Einfuegen: Stelle und Schriftgroesse merken, HTML oder Markdown umwandeln
function Start-Paste($c, $e) {
    $rtb = $c.Txt
    $c.PasteStart = $rtb.Selection.Start.GetPositionAtOffset(0, [Windows.Documents.LogicalDirection]::Backward)
    $p = $rtb.Selection.Start.Parent
    $c.PasteSize = if ($p -is [Windows.Documents.TextElement] -or $p -is [Windows.Documents.FlowDocument]) { [double]$p.FontSize } else { [double]$rtb.FontSize }
    $d = $e.DataObject
    $c.PasteKeepSize = $d.GetDataPresent([Windows.DataFormats]::Xaml)   # aus einer anderen Notiz: alles behalten, auch die Groesse
    if (-not $c.PasteKeepSize -and -not $d.GetDataPresent([Windows.DataFormats]::Rtf)) {
        $plain = ''
        if ($d.GetDataPresent([Windows.DataFormats]::UnicodeText)) { $plain = [string]$d.GetData([Windows.DataFormats]::UnicodeText) }
        elseif ($d.GetDataPresent([Windows.DataFormats]::Text))    { $plain = [string]$d.GetData([Windows.DataFormats]::Text) }

        $x = $null
        if ($d.GetDataPresent([Windows.DataFormats]::Html)) {
            try {
                $html = Repair-HtmlEncoding ([string]$d.GetData([Windows.DataFormats]::Html)) $plain
                $x = ConvertFrom-Html $html $c.PasteSize
                # Falls das HTML keine echte Formatierung enthaelt (z. B. aus einem Editor/Codefeld), aber der Klartext Markdown ist -> Markdown konvertieren
                if ($x -and $x -notmatch 'FontWeight=|FontStyle=|TextDecorations=|<List\b' -and (Test-IsMarkdown $plain)) {
                    $mx = ConvertFrom-Markdown $plain $c.PasteSize
                    if ($mx) { $x = $mx }
                }
            } catch { Write-Log $_ }
        } elseif ($plain -and (Test-IsMarkdown $plain)) {
            try { $x = ConvertFrom-Markdown $plain $c.PasteSize } catch { Write-Log $_ }
        }
        if ($x) {
            $e.DataObject = New-Object Windows.DataObject ([Windows.DataFormats]::Xaml, $x)
            $e.FormatToApply = [Windows.DataFormats]::Xaml
            $c.PasteKeepSize = $true   # Groessen wurden bereits relativ zu PasteSize gesetzt
        }
    }
    $c.Pasted = $true
}

# nach dem Einfuegen: Formatierung bleibt, Farben und Schrift kommen von der Notiz,
# die Groesse passt sich der Stelle an, an der eingefuegt wurde
function Complete-Paste($c) {
    $rtb = $c.Txt
    foreach ($b in @($rtb.Document.Blocks)) { Clear-DocLook $b -KeepSize }
    if (-not $c.PasteKeepSize -and $c.PasteStart) {
        $r = New-Object Windows.Documents.TextRange $c.PasteStart, $rtb.Selection.End
        if (-not $r.IsEmpty) { $r.ApplyPropertyValue([Windows.Documents.TextElement]::FontSizeProperty, [double]$c.PasteSize) }
    }
    $c.PasteStart = $null
}

function Set-RichContent($rtb, $xaml, $plain) {
    $r = Get-DocRange $rtb
    if ($xaml) {
        try {
            $r.Load([IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes([string]$xaml)), [Windows.DataFormats]::Xaml)
            foreach ($b in @($rtb.Document.Blocks)) { Clear-DocLook $b -KeepSize }
            return
        } catch { Write-Log $_ }
    }
    $r.Text = [string]$plain
}

$script:FormatDefs = @(
    @{ Key = 'B';   Cmd = 'ToggleBold';      Tip = 'Fett (Strg+B)';               Text = 'B'; Weight = 'Bold' },
    @{ Key = 'I';   Cmd = 'ToggleItalic';    Tip = 'Kursiv (Strg+I)';             Text = 'I'; Style = 'Italic' },
    @{ Key = 'U';   Cmd = 'ToggleUnderline'; Tip = 'Unterstrichen (Strg+U)';      Text = 'U'; Under = $true },
    'sep',
    @{ Key = 'L';   Cmd = 'AlignLeft';       Tip = 'Linksbündig (Strg+L)';        Glyph = 0xE8E4 },
    @{ Key = 'C';   Cmd = 'AlignCenter';     Tip = 'Zentriert (Strg+E)';          Glyph = 0xE8E3 },
    @{ Key = 'R';   Cmd = 'AlignRight';      Tip = 'Rechtsbündig (Strg+R)';       Glyph = 0xE8E2 },
    'sep',
    @{ Key = 'Bul'; Cmd = 'ToggleBullets';   Tip = 'Aufzählung (Strg+Umschalt+L)'; Glyph = 0xE8FD },
    @{ Key = 'Num'; Cmd = 'ToggleNumbering'; Tip = 'Nummerierung (Strg+Umschalt+N)'; Text = '1.'; Small = $true },
    'sep',
    @{ Key = 'Sm';  Step = -1; Tip = 'Kleiner (Strg+Minus)'; Text = 'A'; Size = 11 },
    @{ Key = 'Lg';  Step = 1;  Tip = 'Größer (Strg+Plus)';   Text = 'A'; Size = 17 }
)

# Knopfreihe fuer Formatierung. $store merkt sich die Knoepfe, damit aktive Formate hell werden
function New-FormatButtons($c, $defs, $store) {
    $row = New-Object Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'
    foreach ($d in $defs) {
        if ($d -eq 'sep') {
            $sep = New-Object Windows.Controls.Border
            $sep.Width = 1; $sep.Height = 18; $sep.Margin = '4,0'; $sep.Background = New-Brush 50 255 255 255
            [void]$row.Children.Add($sep); continue
        }
        $tb = New-Object Windows.Controls.TextBlock
        $tb.VerticalAlignment = 'Center'; $tb.HorizontalAlignment = 'Center'
        if ($d.Glyph) { $tb.Text = [string][char]$d.Glyph; $tb.FontFamily = 'Segoe Fluent Icons, Segoe MDL2 Assets'; $tb.FontSize = 13 }
        else {
            $tb.Text = $d.Text; $tb.FontFamily = 'Segoe UI'; $tb.FontSize = 14
            if ($d.Small) { $tb.FontSize = 12; $tb.FontWeight = 'SemiBold' }
            if ($d.Size) { $tb.FontSize = $d.Size }
            if ($d.Weight) { $tb.FontWeight = $d.Weight }
            if ($d.Style) { $tb.FontStyle = $d.Style; $tb.FontFamily = 'Georgia' }
            if ($d.Under) { $tb.TextDecorations = [Windows.TextDecorations]::Underline }
        }
        $b = New-Object Windows.Controls.Button
        $b.Style = $script:App.Resources['Chrome']
        $b.Width = 30; $b.Height = 28; $b.Foreground = [Windows.Media.Brushes]::White
        $b.Content = $tb; $b.ToolTip = $d.Tip; $b.Tag = $c
        if ($d.Step) {
            $b.Tag = @{ C = $c; Dir = $d.Step }
            $b.Add_Click({ param($s, $e) Step-FontSize $s.Tag.C $s.Tag.Dir; Request-FormatRefresh $s.Tag.C })
        } else {
            $b.Command = [Windows.Documents.EditingCommands]::($d.Cmd)
            $b.CommandTarget = $c.Txt
            $b.Add_Click({ param($s, $e) Request-FormatRefresh $s.Tag })
        }
        $store[$d.Key] = $b
        [void]$row.Children.Add($b)
    }
    return $row
}

# nach einem Klick: aktive Formate neu zeigen, kleine Leiste an die (evtl. groessere) Markierung anpassen
function Request-FormatRefresh($c) {
    $script:FmtRefresh = $c
    [void]$c.Win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{
        Update-FormatRow $script:FmtRefresh
        if ($script:FmtRefresh.Mini.IsOpen) { Show-MiniBar $script:FmtRefresh }
    })
}

function New-FormatRow($c) {
    $c.Fmt = @{}
    $row = New-FormatButtons $c $script:FormatDefs $c.Fmt
    $mi = New-Object Windows.Controls.MenuItem
    $mi.Style = $script:App.Resources['FormatRow']
    $mi.Header = $row
    return $mi
}

# zeigt, was an der Markierung gerade aktiv ist
function Update-FormatRow($c) {
    if (-not $c -or -not $c.Fmt) { return }
    $sel = $c.Txt.Selection
    $para = $sel.Start.Paragraph
    $list = $null
    if ($para -and $para.Parent -is [Windows.Documents.ListItem]) { $list = $para.Parent.Parent }
    $td = $sel.GetPropertyValue([Windows.Documents.Inline]::TextDecorationsProperty)
    $al = $sel.GetPropertyValue([Windows.Documents.Paragraph]::TextAlignmentProperty)
    $state = @{
        B   = $sel.GetPropertyValue([Windows.Documents.TextElement]::FontWeightProperty) -eq [Windows.FontWeights]::Bold
        I   = $sel.GetPropertyValue([Windows.Documents.TextElement]::FontStyleProperty) -eq [Windows.FontStyles]::Italic
        U   = ($td -is [Windows.TextDecorationCollection]) -and $td.Count -gt 0
        L   = "$al" -eq 'Left'
        C   = "$al" -eq 'Center'
        R   = "$al" -eq 'Right'
        Bul = $null -ne $list -and "$($list.MarkerStyle)" -ne 'Decimal'
        Num = $null -ne $list -and "$($list.MarkerStyle)" -eq 'Decimal'
    }
    foreach ($store in @($c.Fmt, $c.MiniFmt)) {
        if (-not $store) { continue }
        foreach ($k in $store.Keys) {
            if ($state[$k]) { $store[$k].Background = New-Brush 64 255 255 255 } else { $store[$k].Background = [Windows.Media.Brushes]::Transparent }
        }
    }
}

# ---------- Kleine Leiste ueber markiertem Text ----------
$script:MiniKeys = 'B', 'I', 'U', 'sep', 'Bul', 'Num', 'sep', 'Sm', 'Lg'

function New-MiniBar($c) {
    $defs = foreach ($k in $script:MiniKeys) { if ($k -eq 'sep') { 'sep' } else { $script:FormatDefs | Where-Object { $_ -is [hashtable] -and $_.Key -eq $k } } }
    $c.MiniFmt = @{}
    $card = New-Object Windows.Controls.Border
    $card.CornerRadius = 10; $card.Padding = 3; $card.Margin = 12
    $card.Background = New-Brush 240 42 42 44
    $card.BorderBrush = New-Brush 38 255 255 255; $card.BorderThickness = 1
    $card.Effect = New-Object Windows.Media.Effects.DropShadowEffect -Property @{ BlurRadius = 16; ShadowDepth = 3; Opacity = 0.35 }
    $card.Child = New-FormatButtons $c $defs $c.MiniFmt
    $c.MiniShift = New-Object Windows.Media.TranslateTransform 0, 0
    $card.RenderTransform = $c.MiniShift
    $pop = New-Object Windows.Controls.Primitives.Popup
    $pop.AllowsTransparency = $true; $pop.StaysOpen = $true; $pop.Focusable = $false
    $pop.Placement = 'Relative'; $pop.PlacementTarget = $c.Txt
    $pop.Child = $card
    $pop.Add_Opened({ param($s, $e) Hide-PopupFromCapture $s.Child })
    return $pop
}

function Request-MiniBar($c) {
    $script:MiniReq = $c
    [void]$c.Win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{ Show-MiniBar $script:MiniReq })
}

function Show-MiniBar($c) {
    if (-not $c -or -not $c.Mini) { return }
    $rtb = $c.Txt
    if ($rtb.Selection.IsEmpty -or -not $rtb.IsKeyboardFocusWithin -or $c.Menu.IsOpen -or [Windows.Input.Mouse]::LeftButton -eq 'Pressed') { Hide-MiniBar $c; return }
    $card = $c.Mini.Child
    $card.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
    $cw = $card.DesiredSize.Width; $ch = $card.DesiredSize.Height   # inkl. 12 Rand fuer den Schatten
    if ($c.MiniAt) {
        # mittig ueber dem Mauszeiger, knapp darueber
        $x = $c.MiniAt.X - $cw / 2
        $y = $c.MiniAt.Y - $ch + 12
    } else {
        $r = $rtb.Selection.Start.GetCharacterRect([Windows.Documents.LogicalDirection]::Forward)
        if ($r.IsEmpty) { return }
        $x = [Math]::Max(-12, $r.X - 24)
        $y = $r.Top - $ch + 8   # knapp ueber der ersten markierten Zeile
    }
    # Windows mit Rechtshaender-Einstellung (Tablet) klappt Popups nach links, das gleichen wir aus
    if ([Windows.SystemParameters]::MenuDropAlignment) { $x += $cw - 12 }   # gemessen: so sitzt die Leiste genau mittig
    $c.Mini.HorizontalOffset = $x
    $c.Mini.VerticalOffset = $y
    Update-FormatRow $c
    if (-not $c.Mini.IsOpen) {
        $c.Mini.IsOpen = $true
        Animate $card $script:OpacityDP 1 160 -From 0
        if ($script:Motion) { Animate $c.MiniShift ([Windows.Media.TranslateTransform]::YProperty) 0 260 -From 5 }
    }
}

function Hide-MiniBar($c) {
    if ($c -and $c.Mini -and $c.Mini.IsOpen) { $c.Mini.IsOpen = $false }
}

function Show-NoteAnimated($c) {
    Animate $c.Root $script:OpacityDP 1 240 -From 0
    Animate-Scale $c.Scale 1 380 -From 0.94
}

function Hide-NoteAnimated($c, [scriptblock]$then) {
    Animate-Scale $c.Scale 0.96 170
    Animate $c.Root $script:OpacityDP 0 170 -Then $then
}

function New-NoteWindow($n) {
    $w = [Windows.Markup.XamlReader]::Parse($NoteXaml)
    $c = @{ Note = $n; Win = $w; Updating = $true; RDown = $false; RDrag = $false; Suppress = $false; Deleting = $false; Animated = $false; RX = 0.0; RBg = 0.0 }
    foreach ($name in 'Root', 'Bar', 'Btns', 'Pct', 'BtnPin', 'BtnAdd', 'BtnClose', 'Txt', 'Grip', 'GripMark', 'Panel', 'SAll', 'SFg', 'SBg', 'V1', 'V2', 'V3', 'MoreBtn', 'Chev', 'Sub') { $c[$name] = $w.FindName($name) }
    $w.Tag = $c
    foreach ($k in 'Bar', 'BtnPin', 'BtnAdd', 'BtnClose', 'Txt', 'SAll', 'SFg', 'SBg', 'MoreBtn') { $c[$k].Tag = $c }
    $w.Icon = $script:Icon

    $c.Scale = New-Object Windows.Media.ScaleTransform 1, 1
    $c.Root.RenderTransform = $c.Scale
    $c.Root.RenderTransformOrigin = '0.5,0.5'
    $c.Root.Opacity = 0
    $c.ChevRot = New-Object Windows.Media.RotateTransform 0
    $c.Chev.RenderTransform = $c.ChevRot
    $c.Chev.RenderTransformOrigin = '0.5,0.5'

    # Position pruefen (z. B. wenn ein Monitor fehlt)
    $vl = [Windows.SystemParameters]::VirtualScreenLeft;  $vt = [Windows.SystemParameters]::VirtualScreenTop
    $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
    $l = [double]$n.Left; $t = [double]$n.Top
    if ([double]::IsNaN($l) -or [double]::IsNaN($t) -or $l -lt $vl - 50 -or $l -gt $vl + $vw - 60 -or $t -lt $vt - 10 -or $t -gt $vt + $vh - 40) {
        $wa = [Windows.SystemParameters]::WorkArea; $k = $script:Wins.Count
        $n.Left = $wa.Right - [double]$n.Width - 40 - 30 * $k
        $n.Top  = $wa.Top + 60 + 30 * $k
    }
    $w.Left = $n.Left; $w.Top = $n.Top; $w.Width = $n.Width; $w.Height = $n.Height
    $w.Topmost = [bool]$n.OnTop

    Set-RichContent $c.Txt $n.Rich $n.Text
    $c.Txt.Effect = New-Object Windows.Media.Effects.DropShadowEffect -Property @{ ShadowDepth = 0; BlurRadius = 4 }
    $c.Updating = $false
    Set-Alpha $c $n.Bg $n.Fg
    Update-Pin $c
    $c.Menu = New-NoteMenu $c
    $c.Txt.ContextMenu = $c.Menu

    # Bedienung
    $c.Bar.Add_MouseLeftButtonDown({ param($s, $e) if ($e.ButtonState -eq 'Pressed') { $s.Tag.Win.DragMove() } })
    $c.BtnClose.Add_Click({ param($s, $e) $s.Tag.Win.Close() })
    $c.BtnAdd.Add_Click({ param($s, $e) New-Note -From $s.Tag })
    $c.BtnPin.Add_Click({ param($s, $e) Set-OnTop $s.Tag (-not $s.Tag.Note.OnTop) })
    $c.MoreBtn.Add_MouseLeftButtonUp({ param($s, $e) Toggle-Sub $s.Tag })
    $c.Txt.Add_TextChanged({
        param($s, $e)
        $c = $s.Tag
        if ($c.Pasted) { $c.Pasted = $false; Complete-Paste $c }
        $c.Note.Text = (Get-DocRange $s).Text.TrimEnd()
        $c.Note.Rich = Get-RichXaml $s
        Request-Save
    })
    [Windows.DataObject]::AddPastingHandler($c.Txt, [Windows.DataObjectPastingEventHandler]{ param($s, $e) Start-Paste $s.Tag $e })
    $c.SAll.Add_ValueChanged({ param($s, $e) if (-not $s.Tag.Updating) { Set-Combined $s.Tag ($s.Value / 100) } })
    $c.SFg.Add_ValueChanged({ param($s, $e) if (-not $s.Tag.Updating) { Set-Alpha $s.Tag $null ($s.Value / 100) } })
    $c.SBg.Add_ValueChanged({ param($s, $e) if (-not $s.Tag.Updating) { Set-Alpha $s.Tag ($s.Value / 100) $null } })
    $w.Add_LocationChanged({ param($s, $e) $s.Tag.Note.Left = $s.Left; $s.Tag.Note.Top = $s.Top; Request-Save })
    $w.Add_SizeChanged({ param($s, $e) $s.Tag.Note.Width = $s.ActualWidth; $s.Tag.Note.Height = $s.ActualHeight; Request-Save })
    # Knoepfe und Ecke dezent, bei Mausberuehrung deutlich
    $w.Add_MouseEnter({ param($s, $e) Animate $s.Tag.Btns $script:OpacityDP 1 180; Animate $s.Tag.GripMark $script:OpacityDP 0.55 180 })
    $w.Add_MouseLeave({ param($s, $e) Animate $s.Tag.Btns $script:OpacityDP 0.4 400; Animate $s.Tag.GripMark $script:OpacityDP 0 400 })
    # Verschieben nur ueber die obere Leiste (normaler Mauszeiger), im Textfeld ganz normal klicken und markieren

    # Kleine Formatleiste ueber markiertem Text
    $c.Mini = New-MiniBar $c
    $c.Txt.Add_SelectionChanged({
        param($s, $e)
        if ($s.Selection.IsEmpty) { Hide-MiniBar $s.Tag }
        elseif ([Windows.Input.Mouse]::LeftButton -ne 'Pressed') { Request-MiniBar $s.Tag }
    })
    $c.Txt.Add_PreviewMouseLeftButtonDown({ param($s, $e) Hide-MiniBar $s.Tag })
    # mit der Maus markiert: Leiste erscheint dort, wo losgelassen wurde
    $c.Txt.Add_PreviewMouseLeftButtonUp({ param($s, $e) $s.Tag.MiniAt = $e.GetPosition($s); Request-MiniBar $s.Tag })
    # beim Scrollen mitwandern (Text groesser machen aendert auch die Hoehe, dann nicht schliessen)
    $c.Txt.AddHandler([Windows.Controls.ScrollViewer]::ScrollChangedEvent, [Windows.Controls.ScrollChangedEventHandler]{
        param($s, $e)
        if ($e.VerticalChange -ne 0) { $s.Tag.MiniAt = $null }
        if ($s.Tag.Mini.IsOpen) { Request-MiniBar $s.Tag }
    })
    $w.Add_Deactivated({ param($s, $e) Hide-MiniBar $s.Tag })
    $w.Add_LocationChanged({ param($s, $e) Hide-MiniBar $s.Tag })
    $w.Add_SizeChanged({ param($s, $e) Hide-MiniBar $s.Tag })

    # Rechte Maustaste: kurz klicken = Menue, gedrueckt halten + links/rechts ziehen = Transparenz
    $w.Add_PreviewMouseRightButtonDown({
        param($s, $e)
        $c = $s.Tag
        $c.RDown = $true; $c.RDrag = $false; $c.Suppress = $false
        $c.RX = $e.GetPosition($s).X; $c.RBg = [double]$c.Note.Bg
    })
    $w.Add_PreviewMouseMove({
        param($s, $e)
        $c = $s.Tag
        if (-not $c.RDown) { return }
        if ($e.RightButton -ne 'Pressed') { $c.RDown = $false; return }
        $dx = $e.GetPosition($s).X - $c.RX
        if (-not $c.RDrag -and [Math]::Abs($dx) -gt 10) {
            $c.RDrag = $true; [void]$s.CaptureMouse()
            $c.RX = $e.GetPosition($s).X                     # ohne Sprung starten
            Animate $c.Pct $script:OpacityDP 1 150
            $dx = 0
        }
        if ($c.RDrag) { Set-Combined $c ($c.RBg + $dx / 250) }
    })
    $w.Add_PreviewMouseRightButtonUp({
        param($s, $e)
        $c = $s.Tag
        $e.Handled = $true
        if ($c.RDrag) {
            $c.Suppress = $true; $s.ReleaseMouseCapture()
            Animate $c.Pct $script:OpacityDP 0 500
        } elseif ($c.RDown) {
            $c.Menu.PlacementTarget = $s; $c.Menu.Placement = 'MousePoint'; $c.Menu.IsOpen = $true
        }
        $c.RDown = $false; $c.RDrag = $false
    })
    $c.Txt.Add_ContextMenuOpening({ param($s, $e) if ($s.Tag.Suppress -or $s.Tag.Menu.IsOpen) { $e.Handled = $true } })

    # Strg+B, Strg+I, Strg+U fest belegen. WPF nutzt auf deutschem Windows sonst eigene Kuerzel (z. B. Strg+Umschalt+F)
    # Strg+Plus und Strg+Minus aendern die Schriftgroesse
    $c.Txt.Add_PreviewKeyDown({
        param($s, $e)
        # Tippen blendet die kleine Leiste aus (markieren mit Umschalt + Pfeil zeigt sie wieder)
        $ctrl = ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control) -ne 0
        if (-not $ctrl -and "$($e.Key)" -notin 'LeftShift', 'RightShift', 'LeftCtrl', 'RightCtrl', 'System') { Hide-MiniBar $s.Tag }
        if ("$($e.Key)" -notin 'LeftCtrl', 'RightCtrl', 'B', 'I', 'U', 'OemPlus', 'OemMinus', 'Add', 'Subtract') { $s.Tag.MiniAt = $null }   # mit Tastatur markiert: Leiste an der Markierung
        if ([Windows.Input.Keyboard]::Modifiers -ne [Windows.Input.ModifierKeys]::Control) { return }   # AltGr = Strg+Alt bleibt frei
        $k = "$($e.Key)"
        if ($k -in 'OemPlus', 'Add')       { Step-FontSize $s.Tag 1;  $e.Handled = $true; Request-FormatRefresh $s.Tag; return }
        if ($k -in 'OemMinus', 'Subtract') { Step-FontSize $s.Tag -1; $e.Handled = $true; Request-FormatRefresh $s.Tag; return }
        $cmd = switch ($k) {
            'B' { [Windows.Documents.EditingCommands]::ToggleBold }
            'I' { [Windows.Documents.EditingCommands]::ToggleItalic }
            'U' { [Windows.Documents.EditingCommands]::ToggleUnderline }
        }
        if ($cmd) { $cmd.Execute($null, $s); $e.Handled = $true; Update-FormatRow $s.Tag }
    })
    # Strg + Mausrad: Schrift groesser oder kleiner
    $c.Txt.Add_PreviewMouseWheel({
        param($s, $e)
        if ([Windows.Input.Keyboard]::Modifiers -ne [Windows.Input.ModifierKeys]::Control) { return }
        Step-FontSize $s.Tag ([Math]::Sign($e.Delta)); $e.Handled = $true
    })

    $w.Add_Closing({
        param($s, $e)
        $c = $s.Tag
        if (-not $script:Exiting -and -not $c.Animated) {
            # erst sanft ausblenden, dann wirklich schliessen
            $e.Cancel = $true; $c.Animated = $true
            $win = $s
            Hide-NoteAnimated $c ({ $win.Close() }.GetNewClosure())
            return
        }
        $script:Wins.Remove($c.Note.Id)
        if ($script:Picker -and $script:Picker.C -eq $c) { try { $script:Picker.Win.Close() } catch {}; $script:Picker = $null }
        if (-not $script:Exiting -and -not $c.Deleting) { $c.Note.Open = $false; try { Save-Now } catch { Write-Log $_ } }
    })
    $w.Add_Closed({ param($s, $e) Update-ListIfVisible; Test-Exit })

    # Unsichtbar bei Bildschirmfreigabe (Teams, Zoom, ...)
    $c.Hwnd = (New-Object Windows.Interop.WindowInteropHelper $w).EnsureHandle()
    Hide-FromCapture $w

    $script:Wins[$n.Id] = $c
    return $c
}

function Open-Note($n, [switch]$Activate, [switch]$Bottom) {
    if ($script:Wins.ContainsKey($n.Id)) {
        $c = $script:Wins[$n.Id]
        if (-not $c.Win.IsVisible) { $c.Win.Show(); Show-NoteAnimated $c }
    } else {
        $c = New-NoteWindow $n
        $n.Open = $true
        $c.Win.Show()
        Show-NoteAnimated $c
        if ($Bottom) { [void][GN.Native]::SetWindowPos($c.Hwnd, [IntPtr]1, 0, 0, 0, 0, 0x13) }
        Request-Save
    }
    if ($Activate) {
        if (-not $c.Note.OnTop) { $c.Win.Topmost = $true; $c.Win.Topmost = $false }
        [void]$c.Win.Activate(); [void]$c.Txt.Focus()
    }
    Update-ListIfVisible
}

function New-Note($From = $null) {
    $n = New-NoteObject $null
    if ($From) {
        # Plus in einer Notiz: neue Notiz leicht versetzt daneben, mit gleichem Aussehen
        $src = $From.Note
        foreach ($p in 'Bg', 'Fg', 'BgColor', 'FgColor', 'Width', 'Height', 'OnTop') { $n.$p = $src.$p }
        $wa = [Windows.SystemParameters]::WorkArea
        $n.Left = [Math]::Min($From.Win.Left + 28, $wa.Right - $n.Width)
        $n.Top  = [Math]::Min($From.Win.Top + 28, $wa.Bottom - $n.Height)
    }
    [void]$script:Notes.Add($n)
    Open-Note $n -Activate
}

# Rueckfrage im Stil der App (wie ein iPhone-Hinweis): Enter loescht, Esc bricht ab
$ConfirmXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="GhostNotes" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" ShowInTaskbar="False" Topmost="True" SizeToContent="WidthAndHeight"
        Foreground="White" FontFamily="Segoe UI Variable Text, Segoe UI">
  <Border x:Name="Card" Width="280" Margin="24" CornerRadius="16" Background="#D9161618" BorderBrush="#2EFFFFFF" BorderThickness="1"
          RenderTransformOrigin="0.5,0.5">
    <Border.RenderTransform><ScaleTransform x:Name="Scale"/></Border.RenderTransform>
    <Border.Effect><DropShadowEffect BlurRadius="28" ShadowDepth="6" Opacity="0.45"/></Border.Effect>
    <StackPanel>
      <TextBlock x:Name="Title" Margin="20,22,20,0" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="16" FontWeight="SemiBold"
                 TextAlignment="Center" TextWrapping="Wrap"/>
      <TextBlock x:Name="Msg" Margin="20,6,20,20" FontSize="13" Opacity="0.7" TextAlignment="Center" TextWrapping="Wrap"/>
      <Border Height="1" Background="#26FFFFFF"/>
      <Grid Height="50">
        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="1"/><ColumnDefinition/></Grid.ColumnDefinitions>
        <Button x:Name="BtnNo" Margin="6" Foreground="White" FontSize="15" Content="Abbrechen"/>
        <Border Grid.Column="1" Background="#26FFFFFF"/>
        <Button x:Name="BtnYes" Grid.Column="2" Margin="6" Foreground="#FF453A" FontSize="15" FontWeight="SemiBold"/>
      </Grid>
    </StackPanel>
  </Border>
</Window>
'@

function Show-Confirm($title, $msg, $yes) {
    $w = [Windows.Markup.XamlReader]::Parse($ConfirmXaml)
    $d = @{ Win = $w; Result = $false }
    foreach ($k in 'Card', 'Scale', 'Title', 'Msg', 'BtnNo', 'BtnYes') { $d[$k] = $w.FindName($k) }
    $d.Title.Text = $title; $d.Msg.Text = $msg; $d.BtnYes.Content = $yes
    $w.Icon = $script:Icon
    $w.Tag = $d; $d.BtnYes.Tag = $d; $d.BtnNo.Tag = $d
    $d.BtnYes.Add_Click({ param($s, $e) $s.Tag.Result = $true; $s.Tag.Win.Close() })
    $d.BtnNo.Add_Click({ param($s, $e) $s.Tag.Win.Close() })
    $w.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq 'Escape') { $s.Close() }
        elseif ($e.Key -eq 'Return') { $s.Tag.Result = $true; $s.Close() }
    })
    # mittig ueber dem aktiven GhostNotes-Fenster, sonst mittig auf dem Bildschirm
    $owner = @($script:App.Windows | Where-Object { $_.IsActive -and $_.IsVisible }) | Select-Object -First 1
    if ($owner) { $w.Owner = $owner; $w.WindowStartupLocation = 'CenterOwner' } else { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Add_SourceInitialized({ param($s, $e) Hide-FromCapture $s })
    $w.Add_ContentRendered({
        param($s, $e)
        $d = $s.Tag
        Animate $d.Card $script:OpacityDP 1 180 -From 0
        Animate-Scale $d.Scale 1 320 -From 1.08
    })
    $d.Card.Opacity = 0
    [void]$w.ShowDialog()
    return $d.Result
}

function Remove-Note($n) { Remove-Notes @($n) }

function Remove-Notes($list) {
    $list = @($list | Where-Object { $_ })
    if ($list.Count -eq 0) { return }
    $q = if ($list.Count -eq 1) { 'Notiz löschen?' } else { "$($list.Count) Notizen löschen?" }
    if (-not (Show-Confirm $q 'Das lässt sich nicht rückgängig machen.' 'Löschen')) { return }
    foreach ($n in $list) { [void]$script:Notes.Remove($n) }
    Save-Now
    foreach ($n in $list) {
        if ($script:Wins.ContainsKey($n.Id)) { $c = $script:Wins[$n.Id]; $c.Deleting = $true; $c.Win.Close() }
    }
    Update-ListIfVisible
}

function Show-AllNotes {
    foreach ($c in @($script:Wins.Values)) {
        if (-not $c.Win.IsVisible) { $c.Win.Show(); Show-NoteAnimated $c }
        if (-not $c.Note.OnTop) { $c.Win.Topmost = $true; $c.Win.Topmost = $false }   # nach vorne holen
    }
}

# ---------- Farbrad ----------
$PickerXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Farbe" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ShowInTaskbar="False" Topmost="True" ResizeMode="NoResize" SizeToContent="WidthAndHeight"
        Foreground="White" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="12">
  <Border x:Name="Card" Margin="18" CornerRadius="16" Background="#F21C1C1E" BorderBrush="#33FFFFFF" BorderThickness="1" Padding="16">
    <Border.Effect><DropShadowEffect BlurRadius="28" ShadowDepth="8" Direction="270" Opacity="0.45"/></Border.Effect>
    <StackPanel Width="224">
      <Border CornerRadius="9" Background="#1FFFFFFF" Padding="2">
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
          <Border x:Name="SegBg" CornerRadius="7" Padding="0,6" Cursor="Hand" Background="Transparent">
            <TextBlock Text="Hintergrund" HorizontalAlignment="Center" FontWeight="SemiBold"/>
          </Border>
          <Border x:Name="SegFg" Grid.Column="1" CornerRadius="7" Padding="0,6" Cursor="Hand" Background="Transparent">
            <TextBlock Text="Text" HorizontalAlignment="Center" FontWeight="SemiBold"/>
          </Border>
        </Grid>
      </Border>
      <Grid x:Name="WheelHost" Width="224" Height="28" Margin="0,18,0,0" Background="Transparent" Cursor="Hand">
        <Border Height="16" CornerRadius="8" VerticalAlignment="Center">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
              <GradientStop Color="#FF0000" Offset="0"/>
              <GradientStop Color="#FFFF00" Offset="0.1667"/>
              <GradientStop Color="#00FF00" Offset="0.3333"/>
              <GradientStop Color="#00FFFF" Offset="0.5"/>
              <GradientStop Color="#0000FF" Offset="0.6667"/>
              <GradientStop Color="#FF00FF" Offset="0.8333"/>
              <GradientStop Color="#FF0000" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
        <Canvas IsHitTestVisible="False">
          <Ellipse x:Name="Knob" Width="24" Height="24" Canvas.Top="2" Stroke="White" StrokeThickness="3">
            <Ellipse.Effect><DropShadowEffect BlurRadius="6" ShadowDepth="1" Direction="270" Opacity="0.5"/></Ellipse.Effect>
          </Ellipse>
        </Canvas>
      </Grid>
      <DockPanel Margin="0,16,0,0">
        <TextBlock Text="Sättigung" Width="72" VerticalAlignment="Center" Opacity="0.85"/>
        <TextBlock x:Name="VSat" DockPanel.Dock="Right" Width="38" TextAlignment="Right" VerticalAlignment="Center"/>
        <Slider x:Name="Sat" Minimum="0" Maximum="100" Margin="0,0,6,0"/>
      </DockPanel>
      <DockPanel Margin="0,4,0,0">
        <TextBlock Text="Helligkeit" Width="72" VerticalAlignment="Center" Opacity="0.85"/>
        <TextBlock x:Name="VVal" DockPanel.Dock="Right" Width="38" TextAlignment="Right" VerticalAlignment="Center"/>
        <Slider x:Name="Val" Minimum="0" Maximum="100" Margin="0,0,6,0"/>
      </DockPanel>
      <DockPanel Margin="0,4,0,0">
        <TextBlock Text="Deckkraft" Width="72" VerticalAlignment="Center" Opacity="0.85"/>
        <TextBlock x:Name="VAlpha" DockPanel.Dock="Right" Width="38" TextAlignment="Right" VerticalAlignment="Center"/>
        <Slider x:Name="Alpha" Minimum="0" Maximum="100" Margin="0,0,6,0"/>
      </DockPanel>
      <WrapPanel x:Name="Swatches" Margin="-3,12,-3,0"/>
    </StackPanel>
  </Border>
</Window>
'@

$script:SwatchColors = '#FFFFFF', '#8E8E93', '#1C1C1E', '#000000', '#A2845E', '#FF2D55', '#FF3B30',
                       '#FF9500', '#FFCC00', '#34C759', '#00C7BE', '#007AFF', '#5856D6', '#AF52DE'

function Get-PickerHex($p) { if ($p.Target -eq 'Bg') { $p.C.Note.BgColor } else { $p.C.Note.FgColor } }

function Update-PickerUI($p) {
    $hex = ([string](Get-PickerHex $p)).ToUpper()
    $on = New-Brush 77 255 255 255; $off = [Windows.Media.Brushes]::Transparent
    if ($p.Target -eq 'Bg') { $p.SegBg.Background = $on; $p.SegFg.Background = $off } else { $p.SegBg.Background = $off; $p.SegFg.Background = $on }
    [Windows.Controls.Canvas]::SetLeft($p.Knob, $p.H / 360 * 224 - 12)
    $p.Knob.Fill = New-Object Windows.Media.SolidColorBrush (Get-Color $hex '#FFFFFF')
    $p.VSat.Text = '{0} %' -f [int]($p.S * 100)
    $p.VVal.Text = '{0} %' -f [int]($p.V * 100)
    if ($p.Target -eq 'Bg') { $a = $p.C.Note.Bg } else { $a = $p.C.Note.Fg }
    $p.VAlpha.Text = '{0} %' -f [int]([double]$a * 100)
    foreach ($sw in $p.Swatches.Children) {
        if ($sw.Tag.Hex -eq $hex) { $sw.BorderBrush = [Windows.Media.Brushes]::White; $sw.BorderThickness = 2 }
        else { $sw.BorderBrush = New-Brush 60 255 255 255; $sw.BorderThickness = 1 }
    }
}

function Sync-Picker($p) {
    $col = Get-Color (Get-PickerHex $p) '#FFFFFF'
    $hsv = [GN.Wheel]::ToHsv($col.R, $col.G, $col.B)
    $p.H = $hsv[0]; $p.S = $hsv[1]; $p.V = $hsv[2]
    $p.Updating = $true
    $p.Sat.Value = $p.S * 100
    $p.Val.Value = $p.V * 100
    if ($p.Target -eq 'Bg') { $p.Alpha.Value = $p.C.Note.Bg * 100 } else { $p.Alpha.Value = $p.C.Note.Fg * 100 }
    $p.Updating = $false
    Update-PickerUI $p
}

function Set-PickerColor($p, $hex) {
    if ($p.Target -eq 'Bg') { $p.C.Note.BgColor = $hex } else { $p.C.Note.FgColor = $hex }
    Update-Look $p.C; Request-Save
    Update-PickerUI $p
}

function Set-PickerFromHsv($p) { Set-PickerColor $p ('#{0:X6}' -f [GN.Wheel]::Hsv($p.H, $p.S, $p.V)) }

function Set-PickerFromPoint($p, $pt) {
    $p.H = (Clamp ($pt.X / 224) 0 0.9999) * 360
    # bei Grau oder Schwarz haette die Farbleiste keine Wirkung, also kraeftig machen
    $p.Updating = $true
    if ($p.S -lt 0.15) { $p.S = 1; $p.Sat.Value = 100 }
    if ($p.V -lt 0.15) { $p.V = 1; $p.Val.Value = 100 }
    $p.Updating = $false
    Set-PickerFromHsv $p
}

function Close-Picker($p) {
    if ($p.Closing) { return }
    $p.Closing = $true
    if ($script:Picker -eq $p) { $script:Picker = $null }
    $win = $p.Win
    Animate-Scale $p.Scale 0.96 150
    Animate $p.Card $script:OpacityDP 0 150 -Then ({ $win.Close() }.GetNewClosure())
}

function Show-Picker($c, $target) {
    if ($script:Picker) { $old = $script:Picker; $old.Closing = $true; try { $old.Win.Close() } catch {}; $script:Picker = $null }
    if (-not $script:Wins.ContainsKey($c.Note.Id)) { return }
    $w = [Windows.Markup.XamlReader]::Parse($PickerXaml)
    $p = @{ Win = $w; C = $c; Target = $target; H = 0.0; S = 0.0; V = 1.0; Updating = $false; Closing = $false; Opened = [DateTime]::Now }
    foreach ($name in 'Card', 'SegBg', 'SegFg', 'WheelHost', 'Knob', 'Sat', 'VSat', 'Val', 'VVal', 'Alpha', 'VAlpha', 'Swatches') { $p[$name] = $w.FindName($name) }
    $w.Tag = $p
    foreach ($k in 'SegBg', 'SegFg', 'WheelHost', 'Sat', 'Val', 'Alpha') { $p[$k].Tag = $p }
    $p.Scale = New-Object Windows.Media.ScaleTransform 1, 1
    $p.Card.RenderTransform = $p.Scale

    foreach ($hex in $script:SwatchColors) {
        $sw = New-Object Windows.Controls.Border
        $sw.Width = 24; $sw.Height = 24; $sw.CornerRadius = 12; $sw.Margin = 3; $sw.Cursor = 'Hand'
        $sw.Background = New-Object Windows.Media.SolidColorBrush (Get-Color $hex '#FFFFFF')
        $st = New-Object Windows.Media.ScaleTransform 1, 1
        $sw.RenderTransform = $st; $sw.RenderTransformOrigin = '0.5,0.5'
        $sw.Tag = @{ P = $p; Hex = $hex; Scale = $st }
        $sw.ToolTip = $hex
        $sw.Add_MouseEnter({ param($s, $e) Animate-Scale $s.Tag.Scale 1.15 220 })
        $sw.Add_MouseLeave({ param($s, $e) Animate-Scale $s.Tag.Scale 1 300 })
        $sw.Add_MouseLeftButtonUp({ param($s, $e) $p = $s.Tag.P; $p.Updating = $true; Set-PickerColor $p $s.Tag.Hex; $p.Updating = $false; Sync-Picker $p })
        [void]$p.Swatches.Children.Add($sw)
    }

    $p.SegBg.Add_MouseLeftButtonUp({ param($s, $e) $s.Tag.Target = 'Bg'; Sync-Picker $s.Tag })
    $p.SegFg.Add_MouseLeftButtonUp({ param($s, $e) $s.Tag.Target = 'Fg'; Sync-Picker $s.Tag })
    $p.WheelHost.Add_MouseLeftButtonDown({ param($s, $e) [void]$s.CaptureMouse(); Set-PickerFromPoint $s.Tag $e.GetPosition($s) })
    $p.WheelHost.Add_MouseMove({ param($s, $e) if ($s.IsMouseCaptured) { Set-PickerFromPoint $s.Tag $e.GetPosition($s) } })
    $p.WheelHost.Add_MouseLeftButtonUp({ param($s, $e) $s.ReleaseMouseCapture() })
    $p.Sat.Add_ValueChanged({ param($s, $e) $p = $s.Tag; if (-not $p.Updating) { $p.S = $s.Value / 100; Set-PickerFromHsv $p } })
    $p.Val.Add_ValueChanged({ param($s, $e) $p = $s.Tag; if (-not $p.Updating) { $p.V = $s.Value / 100; Set-PickerFromHsv $p } })
    $p.Alpha.Add_ValueChanged({
        param($s, $e)
        $p = $s.Tag
        if ($p.Updating) { return }
        if ($p.Target -eq 'Bg') { Set-Alpha $p.C ($s.Value / 100) $null } else { Set-Alpha $p.C $null ($s.Value / 100) }
        Update-PickerUI $p
    })
    $w.Add_Deactivated({ param($s, $e) $p = $s.Tag; if (([DateTime]::Now - $p.Opened).TotalMilliseconds -gt 300) { Close-Picker $p } })
    $w.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Escape') { Close-Picker $s.Tag } })

    Sync-Picker $p

    # neben der Notiz platzieren, waechst von der Notiz-Seite her auf
    $wa = [Windows.SystemParameters]::WorkArea
    $pw = 296; $ph = 480
    $x = $c.Win.Left + $c.Win.ActualWidth - 10
    $p.Card.RenderTransformOrigin = '0,0'
    if ($x + $pw -gt $wa.Right) { $x = $c.Win.Left - $pw + 10; $p.Card.RenderTransformOrigin = '1,0' }
    $y = [Math]::Max($wa.Top, [Math]::Min($c.Win.Top - 18, $wa.Bottom - $ph))
    $w.Left = [Math]::Max($wa.Left, $x); $w.Top = $y

    Hide-FromCapture $w
    $p.Card.Opacity = 0
    $script:Picker = $p
    $w.Show(); [void]$w.Activate()
    Animate $p.Card $script:OpacityDP 1 200 -From 0
    Animate-Scale $p.Scale 1 360 -From 0.95
}

# ---------- Uebersicht ----------
$OvXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="GhostNotes" Width="380" Height="560" MinWidth="300" MinHeight="320"
        WindowStartupLocation="CenterScreen" WindowStyle="None" AllowsTransparency="True" ResizeMode="CanResize"
        Background="Transparent" Foreground="White"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14">
  <WindowChrome.WindowChrome>
    <WindowChrome GlassFrameThickness="0" CaptionHeight="56" ResizeBorderThickness="6" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Border x:Name="Tint" CornerRadius="16" Background="#C7161618" BorderBrush="#2EFFFFFF" BorderThickness="1">
    <DockPanel x:Name="Content">
      <DockPanel DockPanel.Dock="Top" Height="56" Margin="18,0,8,0">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnMinOv" Style="{StaticResource Chrome}" Content="&#xE921;" ToolTip="Minimieren" WindowChrome.IsHitTestVisibleInChrome="True"/>
          <Button x:Name="BtnCloseOv" Style="{StaticResource Chrome}" Content="&#xE8BB;" ToolTip="Schließen" WindowChrome.IsHitTestVisibleInChrome="True"/>
        </StackPanel>
        <Image x:Name="Logo" Width="24" Height="24" VerticalAlignment="Center"/>
        <TextBlock Text="GhostNotes" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="21" FontWeight="SemiBold"
                   Margin="10,0,0,1" VerticalAlignment="Center"/>
      </DockPanel>
      <Button x:Name="BtnNew" DockPanel.Dock="Top" Margin="16,2,16,12" Height="38" Background="White" Foreground="Black">
        <StackPanel Orientation="Horizontal">
          <TextBlock Text="&#xE710;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,1,8,0"/>
          <TextBlock Text="Neue Notiz" FontWeight="SemiBold" VerticalAlignment="Center"/>
        </StackPanel>
      </Button>
      <DockPanel DockPanel.Dock="Top" Margin="18,0,12,0" Height="34">
        <Button x:Name="BtnDel" DockPanel.Dock="Right" Style="{StaticResource Chrome}" Width="34" Height="30" FontSize="15"
                Content="&#xE74D;" ToolTip="Ausgewählte endgültig löschen" Opacity="0.3" IsHitTestVisible="False"/>
        <StackPanel x:Name="AllBox" Orientation="Horizontal" Background="Transparent" Cursor="Hand" HorizontalAlignment="Left"
                    ToolTip="Alle auswählen">
          <Border x:Name="AllCircle" Width="18" Height="18" CornerRadius="9" BorderThickness="1.5" VerticalAlignment="Center">
            <TextBlock x:Name="AllCheck" Text="&#xE73E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="10"
                       Foreground="Black" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <TextBlock x:Name="AllText" Text="Alle auswählen" FontSize="12" Opacity="0.7" Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
      </DockPanel>
      <TextBlock x:Name="VerText" DockPanel.Dock="Bottom" Margin="20,0,20,10" FontSize="10" Opacity="0.35"/>
      <TextBlock DockPanel.Dock="Bottom" Margin="20,8,20,10" FontSize="11" Opacity="0.6" TextWrapping="Wrap" LineHeight="17"
                 Text="Rechte Maustaste halten und ziehen ändert die Transparenz&#10;Win + Alt + Plus erstellt überall eine neue Notiz&#10;Rechtsklick zeigt mehr Optionen"/>
      <Border x:Name="UpdBar" DockPanel.Dock="Bottom" Margin="16,6,16,0" Padding="12,9" CornerRadius="8" Background="#26FFFFFF"
              Cursor="Hand" Visibility="Collapsed">
        <TextBlock x:Name="UpdText" FontSize="12" TextWrapping="Wrap"/>
      </Border>
      <ListBox x:Name="List" Margin="8,0" BorderThickness="0" Background="Transparent" Foreground="White" SelectionMode="Extended"
               ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
    </DockPanel>
  </Border>
</Window>
'@

function Update-ListIfVisible { if ($script:Ov -and $script:Ov.Win.IsVisible) { Update-List } }

# Auswahlkreis: leer mit Rand, ausgewaehlt weiss mit Haken
function Set-CheckCircle($circle, [bool]$on) {
    if ($on) { $circle.Background = [Windows.Media.Brushes]::White; $circle.BorderBrush = [Windows.Media.Brushes]::White; $circle.Child.Opacity = 1 }
    else { $circle.Background = [Windows.Media.Brushes]::Transparent; $circle.BorderBrush = New-Brush 110 255 255 255; $circle.Child.Opacity = 0 }
}

function New-CheckCircle {
    $tb = New-Object Windows.Controls.TextBlock
    $tb.Text = [string][char]0xE73E; $tb.FontFamily = 'Segoe Fluent Icons, Segoe MDL2 Assets'; $tb.FontSize = 10
    $tb.Foreground = [Windows.Media.Brushes]::Black; $tb.HorizontalAlignment = 'Center'; $tb.VerticalAlignment = 'Center'
    $b = New-Object Windows.Controls.Border
    $b.Width = 18; $b.Height = 18; $b.CornerRadius = 9; $b.BorderThickness = 1.5; $b.Margin = '0,0,12,0'; $b.VerticalAlignment = 'Center'
    $b.Child = $tb; $b.Cursor = 'Hand'
    Set-CheckCircle $b $false
    return $b
}

function Get-SelectedNotes { @($script:Ov.List.SelectedItems | Where-Object { $_.Tag } | ForEach-Object { $_.Tag }) }

function Update-SelBar {
    $o = $script:Ov
    $k = @(Get-SelectedNotes).Count
    $total = $script:Notes.Count
    $all = $k -gt 0 -and $k -eq $total
    Set-CheckCircle $o.AllCircle $all
    $o.AllText.Text = if ($k -gt 0) { "$k ausgewählt" } else { 'Alle auswählen' }
    $o.AllBox.ToolTip = if ($all) { 'Auswahl aufheben' } else { 'Alle auswählen' }
    $o.BtnDel.IsHitTestVisible = $k -gt 0
    Animate $o.BtnDel $script:OpacityDP $(if ($k -gt 0) { 1 } else { 0.3 }) 200
}

function Switch-SelectAll {
    $L = $script:Ov.List
    $items = @($L.Items | Where-Object { $_.Tag })
    $all = $items.Count -gt 0 -and @($items | Where-Object { -not $_.IsSelected }).Count -eq 0
    if ($all) { $L.UnselectAll() } else { foreach ($it in $items) { $it.IsSelected = $true } }
}

function Update-List {
    $L = $script:Ov.List
    $keep = @{}; foreach ($x in @(Get-SelectedNotes)) { $keep[$x.Id] = $true }
    $L.Items.Clear()
    $de = [Globalization.CultureInfo]'de-DE'
    $today = (Get-Date).Date
    $last = $null
    foreach ($n in ($script:Notes | Sort-Object Created -Descending)) {
        $d = $n.Created.Date
        if ($d -ne $last) {
            $last = $d
            if ($d -eq $today) { $lbl = 'Heute' } elseif ($d -eq $today.AddDays(-1)) { $lbl = 'Gestern' } else { $lbl = $d.ToString('dddd, dd. MMMM yyyy', $de) }
            $h = New-Object Windows.Controls.ListBoxItem
            $h.Content = $lbl; $h.FontSize = 12; $h.FontWeight = 'SemiBold'; $h.Foreground = '#A6FFFFFF'
            $h.Focusable = $false; $h.IsHitTestVisible = $false; $h.Padding = '10,14,10,4'
            [void]$L.Items.Add($h)
        }
        $first = $n.Text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1
        if (-not $first) { $first = '(leer)' }
        $first = $first.Trim()
        if ($first.Length -gt 60) { $first = $first.Substring(0, 60) + '…' }
        $open = $script:Wins.ContainsKey($n.Id)

        $dot = New-Object Windows.Controls.Border
        $dot.Width = 10; $dot.Height = 10; $dot.CornerRadius = 5; $dot.Margin = '0,0,10,0'; $dot.VerticalAlignment = 'Center'
        $dot.Background = New-Object Windows.Media.SolidColorBrush (Get-Color $n.BgColor '#1C1C1E')
        $dot.BorderBrush = New-Brush 90 255 255 255; $dot.BorderThickness = 1
        [Windows.Controls.DockPanel]::SetDock($dot, [Windows.Controls.Dock]::Left)
        $time = New-Object Windows.Controls.TextBlock
        $time.Text = $n.Created.ToString('HH:mm'); $time.Foreground = '#80FFFFFF'; $time.Margin = '10,0,0,0'; $time.FontSize = 12; $time.VerticalAlignment = 'Center'
        [Windows.Controls.DockPanel]::SetDock($time, [Windows.Controls.Dock]::Right)
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $first; $title.TextTrimming = 'CharacterEllipsis'; $title.VerticalAlignment = 'Center'
        if ($open) { $title.FontWeight = 'SemiBold' } else { $title.Opacity = 0.8 }
        $circle = New-CheckCircle
        [Windows.Controls.DockPanel]::SetDock($circle, [Windows.Controls.Dock]::Left)
        $dp = New-Object Windows.Controls.DockPanel
        [void]$dp.Children.Add($circle); [void]$dp.Children.Add($dot); [void]$dp.Children.Add($time); [void]$dp.Children.Add($title)

        $it = New-Object Windows.Controls.ListBoxItem
        $it.Content = $dp; $it.Tag = $n
        $circle.Tag = $it
        # Klick auf den Kreis waehlt dazu oder ab, ohne die anderen zu verlieren
        $circle.Add_PreviewMouseLeftButtonDown({ param($s, $e) $s.Tag.IsSelected = -not $s.Tag.IsSelected; $e.Handled = $true })
        $it.Add_Selected({ param($s, $e) Set-CheckCircle $s.Content.Children[0] $true })
        $it.Add_Unselected({ param($s, $e) Set-CheckCircle $s.Content.Children[0] $false })
        if ($open) { $it.ToolTip = 'Geöffnet' }
        $it.Add_MouseDoubleClick({ param($s, $e) Open-Note $s.Tag -Activate })
        $m = New-Object Windows.Controls.ContextMenu
        [void]$m.Items.Add((New-MI 'Öffnen' $n { param($s, $e) Open-Note $s.Tag -Activate }))
        [void]$m.Items.Add((New-Object Windows.Controls.Separator))
        # Ist die Notiz Teil der Auswahl, wird die ganze Auswahl geloescht
        [void]$m.Items.Add((New-MI 'Löschen' $it { param($s, $e) if ($s.Tag.IsSelected) { Remove-Notes (Get-SelectedNotes) } else { Remove-Note $s.Tag.Tag } }))
        $it.ContextMenu = $m
        [void]$L.Items.Add($it)
        if ($keep[$n.Id]) { $it.IsSelected = $true }
    }
    Update-SelBar
    Update-UpdateBar
    if ($script:Notes.Count -eq 0) {
        $e = New-Object Windows.Controls.ListBoxItem
        $e.Content = 'Noch keine Notizen.'; $e.Opacity = 0.6; $e.IsHitTestVisible = $false; $e.Padding = '10,14'
        [void]$L.Items.Add($e)
    }
}

function Show-OverviewAnimated {
    Animate $script:Ov.Content $script:OpacityDP 1 260 -From 0
    if ($script:Motion) { Animate $script:Ov.Shift ([Windows.Media.TranslateTransform]::YProperty) 0 420 -From 10 }
}

function Show-Overview {
    $w = $script:Ov.Win
    $wasHidden = (-not $w.IsVisible) -or $w.WindowState -eq 'Minimized'
    if (-not $w.IsVisible) { $w.Show() }
    if ($w.WindowState -eq 'Minimized') { $w.WindowState = 'Normal' }
    [void]$w.Activate()
    Update-List
    if ($wasHidden) { Show-OverviewAnimated }
}

# GhostNotes laeuft immer im Hintergrund weiter (fuer das Tastenkuerzel). Beenden nur ueber das Menue der Uebersicht
function Test-Exit { }

# Win + Alt + Plus (normale Plus-Taste und Ziffernblock) erstellt ueberall eine neue Notiz
function Register-NewNoteHotkey {
    $h = (New-Object Windows.Interop.WindowInteropHelper $script:Ov.Win).EnsureHandle()
    $mods = 0x0001 -bor 0x0008 -bor 0x4000   # Alt + Win, ohne Wiederholung
    $okMain = [GN.Native]::RegisterHotKey($h, 1, $mods, 0xBB)   # Plus-Taste
    $okPad  = [GN.Native]::RegisterHotKey($h, 2, $mods, 0x6B)   # Plus auf dem Ziffernblock
    if (-not ($okMain -or $okPad)) { Write-Log 'Tastenkuerzel Win+Alt+Plus ist schon belegt' }
    $script:HotkeyHook = [Windows.Interop.HwndSourceHook]{
        param([IntPtr]$hwnd, [int]$msg, [IntPtr]$wp, [IntPtr]$lp, [ref]$handled)
        if ($msg -eq 0x0312) { $handled.Value = $true; New-Note }
        return [IntPtr]::Zero
    }
    [Windows.Interop.HwndSource]::FromHwnd($h).AddHook($script:HotkeyHook)
}

# Beenden. Code 42 sagt dem Starter (GhostNotes.exe): gleich mit dem bereiten Update neu starten
function Exit-App($code = 0) {
    $script:Exiting = $true
    try { Save-Now } catch { Write-Log $_ }
    $script:App.Shutdown([int]$code)
}

# Der Starter legt update-ready.txt ab, sobald er ein neues Update aus dem Release-Ordner geladen hat
function Update-UpdateBar {
    $o = $script:Ov
    $f = Join-Path $AppDir 'update-ready.txt'
    $v = if (Test-Path $f) { (Get-Content $f -Raw).Trim() } else { '' }
    if ($v) {
        $o.UpdText.Text = "Version $v ist bereit. Klicken zum Neustart und Aktualisieren."
        $o.UpdBar.Visibility = 'Visible'
    } else { $o.UpdBar.Visibility = 'Collapsed' }
}

function New-Overview {
    $ovWin = [Windows.Markup.XamlReader]::Parse($OvXaml)
    $script:Ov = @{ Win = $ovWin; List = $ovWin.FindName('List'); Content = $ovWin.FindName('Content'); Tint = $ovWin.FindName('Tint') }
    foreach ($name in 'AllBox', 'AllCircle', 'AllText', 'BtnDel', 'UpdBar', 'UpdText', 'VerText') { $script:Ov[$name] = $ovWin.FindName($name) }
    if ($AppVersion) { $script:Ov.VerText.Text = "GhostNotes $AppVersion" }
    $script:Ov.UpdBar.Add_MouseLeftButtonUp({ Exit-App 42 })
    Set-CheckCircle $script:Ov.AllCircle $false
    $script:Ov.AllBox.Add_MouseLeftButtonUp({ Switch-SelectAll })
    $script:Ov.BtnDel.Add_Click({ Remove-Notes (Get-SelectedNotes) })
    $script:Ov.List.Add_SelectionChanged({
        param($s, $e)
        foreach ($x in @($e.AddedItems)) { if (-not $x.Tag) { $x.IsSelected = $false } }   # Tages-Ueberschriften nie auswaehlen
        Update-SelBar
    })
    $script:Ov.Shift = New-Object Windows.Media.TranslateTransform 0, 0
    $script:Ov.Content.RenderTransform = $script:Ov.Shift
    $ovWin.Icon = $script:Icon
    $ovWin.FindName('Logo').Source = $script:Icon
    $ovWin.FindName('BtnNew').Add_Click({ New-Note })
    $ovWin.FindName('BtnMinOv').Add_Click({ $script:Ov.Win.WindowState = 'Minimized' })
    $ovWin.FindName('BtnCloseOv').Add_Click({ $script:Ov.Win.Close() })
    $ovMenu = New-Object Windows.Controls.ContextMenu
    [void]$ovMenu.Items.Add((New-MI 'Neue Notiz' $null { New-Note }))
    [void]$ovMenu.Items.Add((New-Object Windows.Controls.Separator))
    [void]$ovMenu.Items.Add((New-MI 'GhostNotes beenden' $null { Exit-App }))
    $script:Ov.List.ContextMenu = $ovMenu
    $script:Ov.List.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq 'Return' -and $s.SelectedItem -and $s.SelectedItem.Tag) { Open-Note $s.SelectedItem.Tag -Activate }
        if ($e.Key -eq 'Delete') { Remove-Notes (Get-SelectedNotes); $e.Handled = $true }
    })
    $ovWin.Add_Activated({ Show-AllNotes })   # Klick in der Taskleiste holt alle Notizen nach vorne
    $ovWin.Add_StateChanged({ param($s, $e) if ($s.WindowState -eq 'Normal') { Show-OverviewAnimated } })
    $ovWin.Add_Closing({
        param($s, $e)
        if (-not $script:Exiting) {
            $e.Cancel = $true; $s.Hide()
            [void]$s.Dispatcher.BeginInvoke([Action]{ Test-Exit })
        }
    })

}

function Initialize-App {
    [void][GN.Native]::SetCurrentProcessExplicitAppUserModelID('GhostNotes.App')
    $script:App = New-Object Windows.Application
    $script:App.ShutdownMode = 'OnExplicitShutdown'
    $script:App.Resources = [Windows.Markup.XamlReader]::Parse($ResXaml)
    $script:App.Add_DispatcherUnhandledException({ param($s, $e) Write-Log $e.Exception; $e.Handled = $true })
    $script:App.Add_SessionEnding({ param($s, $e) $script:Exiting = $true; try { Save-Now } catch { Write-Log $_ } })
    $script:Icon = New-GhostBitmap 64
    New-Overview
}

if ($NoRun) { return }   # nur Funktionen laden (zum Testen)

# ---------- Nur eine Instanz ----------
$created = $false
$script:Mutex     = [System.Threading.Mutex]::new($true, 'Local\GhostNotes.Instance', [ref]$created)
$script:ShowEvent = [System.Threading.EventWaitHandle]::new($false, [System.Threading.EventResetMode]::AutoReset, 'Local\GhostNotes.Show')
if (-not $created) {
    if (-not $Autostart) { [void]$script:ShowEvent.Set() }   # laufende Instanz zeigt die Uebersicht
    return
}

# ---------- Start ----------
try {
    Initialize-App
    Register-NewNoteHotkey

    # Zweiter Start (z. B. Desktop-Verknuepfung) -> Uebersicht der laufenden Instanz zeigen
    $poll = New-Object Windows.Threading.DispatcherTimer
    $poll.Interval = [TimeSpan]::FromMilliseconds(400)
    $poll.Add_Tick({ if ($script:ShowEvent.WaitOne(0)) { Show-Overview } })
    $poll.Start()

    # Zuletzt offene Notizen wiederherstellen
    foreach ($n in @($script:Notes | Where-Object { $_.Open })) {
        if ($Autostart) { $n.OnTop = $false }   # nach dem Hochfahren: nur auf dem Desktop sichtbar
        Open-Note $n -Bottom:$Autostart
    }

    $ovWin = $script:Ov.Win
    if ($Autostart) { $ovWin.ShowActivated = $false; $ovWin.WindowState = 'Minimized' }
    $ovWin.Show()
    Update-List
    if (-not $Autostart) { Show-OverviewAnimated }
    $script:ExitCode = [int]$script:App.Run()   # 42 = "jetzt aktualisieren"
} catch {
    Write-Log $_
    $script:ExitCode = 1
    [void][Windows.MessageBox]::Show("GhostNotes konnte nicht starten:`n$($_.Exception.Message)`n`nDetails: $LogFile", 'GhostNotes')
} finally {
    try { $script:Mutex.ReleaseMutex() } catch {}
}
exit $script:ExitCode
