@echo off
title EdgeBar installer
set "DIR=%APPDATA%\EdgeBar"
if not exist "%DIR%" mkdir "%DIR%"
echo Installing EdgeBar, please wait...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText('%~f0'); $m=[string]::new([char]58,2)+'PSCODE_BEGIN'; $i=$t.IndexOf($m); if($i -lt 0){exit 1}; $c=$t.Substring($i+$m.Length); [IO.File]::WriteAllText('%DIR%\bar.ps1',$c,(New-Object Text.UTF8Encoding $true))"
if errorlevel 1 (
  echo Could not unpack EdgeBar.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%DIR%\bar.ps1" -Setup
echo.
echo Done! EdgeBar is running and will start with Windows.
echo Move your mouse to the RIGHT edge of the screen (middle part).
timeout /t 5 >nul
exit /b
::PSCODE_BEGIN
# =====================================================================
#  EdgeBar - slide-in right-edge app bar for Windows 10 / 11
#  Works fully offline. Pinned apps are saved in %APPDATA%\EdgeBar
# =====================================================================
param([switch]$Setup)

$ErrorActionPreference = 'Continue'

# ------------------------- SETTINGS (edit if you like) ----------------
$VisibleSlots  = 3            # icons you see at once
$MaxPinned     = 7            # total apps you can add
$TopColor      = '#C61F2430'  # bar color at the top   (AARRGGBB, first two = see-through amount)
$BottomColor   = '#C2141820'  # bar color at the bottom
$HoverColor    = '#26FFFFFF'  # soft glow behind an icon you hover
$SlotHeight    = 60
$BarWidth      = 56
$ShowMs        = 75           # slide-in time
$HideMs        = 50           # slide-out time
$HotHalfHeight = 110          # how far above/below screen center the edge trigger reaches
# ----------------------------------------------------------------------

$Dir      = Join-Path $env:APPDATA 'EdgeBar'
$BarPath  = Join-Path $Dir 'bar.ps1'
$VbsPath  = Join-Path $Dir 'launcher.vbs'
$RunKey   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if (-not (Test-Path $Dir)) { New-Item -ItemType Directory -Path $Dir | Out-Null }

# ---------------------------- SETUP MODE ------------------------------
if ($Setup) {
    # 1) stop any running copy (this version or the old EdgeDock)
    try {
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
            Where-Object {
                $_.ProcessId -ne $PID -and $_.CommandLine -notlike '*-Setup*' -and
                ($_.CommandLine -like '*EdgeBar*bar.ps1*' -or $_.CommandLine -like '*EdgeDock*dock.ps1*')
            } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    } catch {}
    Start-Sleep -Milliseconds 700

    # 2) bring your pinned apps over from the old EdgeDock and clean it up
    $Old = Join-Path $env:APPDATA 'EdgeDock'
    $OldPins = Join-Path $Old 'pinned.txt'
    $NewPins = Join-Path $Dir 'pinned.txt'
    try {
        if ((Test-Path $OldPins) -and -not (Test-Path $NewPins)) { Copy-Item $OldPins $NewPins }
        if (Test-Path $Old) { Remove-Item $Old -Recurse -Force -ErrorAction SilentlyContinue }
        Remove-ItemProperty -Path $RunKey -Name 'EdgeDock' -ErrorAction SilentlyContinue
    } catch {}

    # 3) hidden launcher + start with Windows
    $vbs = 'CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""' + $BarPath + '""", 0, False'
    [IO.File]::WriteAllText($VbsPath, $vbs, [Text.Encoding]::Default)
    Set-ItemProperty -Path $RunKey -Name 'EdgeBar' -Value ('wscript.exe "' + $VbsPath + '"')

    # 4) start it now
    Start-Process -FilePath 'wscript.exe' -ArgumentList ('"' + $VbsPath + '"')
    exit
}

# ----------------------------- LOGGING --------------------------------
$global:LogFile = Join-Path $Dir 'log.txt'
function global:Write-Log([string]$m) {
    try { Add-Content -Path $global:LogFile -Value ((Get-Date -Format 's') + '  ' + $m) } catch {}
}
try { if ((Test-Path $global:LogFile) -and ((Get-Item $global:LogFile).Length -gt 200KB)) { Remove-Item $global:LogFile -Force } } catch {}

# ------------------------- SINGLE INSTANCE ----------------------------
$created = $false
$global:Mutex = New-Object System.Threading.Mutex($true, 'Local\EdgeBar_SingleInstance', [ref]$created)
if (-not $created) { exit }

# --------------------- NATIVE HELPERS (C#, built in) -------------------
$cs = @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class BarNative
{
    [StructLayout(LayoutKind.Sequential)]
    public struct SIZE { public int cx; public int cy; }

    [ComImport]
    [Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IShellItemImageFactory
    {
        [PreserveSig]
        int GetImage(SIZE size, int flags, out IntPtr phbm);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(string path, IntPtr pbc, ref Guid riid,
        [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory ppv);

    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr h);
    [DllImport("user32.dll")] private static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] private static extern int SetWindowLong(IntPtr h, int i, int v);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int n);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();

    public static int PhysW() { return GetSystemMetrics(0); }
    public static int PhysH() { return GetSystemMetrics(1); }

    public static void ToolNoActivate(IntPtr h)
    {
        int ex = GetWindowLong(h, -20);
        SetWindowLong(h, -20, ex | 0x00000080 | 0x08000000);
    }

    public static byte[] GetIconPng(string path, int size)
    {
        IShellItemImageFactory f = null;
        IntPtr hbm = IntPtr.Zero;
        try
        {
            Guid iid = new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b");
            SHCreateItemFromParsingName(path, IntPtr.Zero, ref iid, out f);
            SIZE s = new SIZE();
            s.cx = size;
            s.cy = size;
            int hr = f.GetImage(s, 0x4, out hbm);
            if (hr != 0 || hbm == IntPtr.Zero) return null;
            using (Bitmap tmp = Image.FromHbitmap(hbm))
            {
                Rectangle r = new Rectangle(0, 0, tmp.Width, tmp.Height);
                BitmapData bd = tmp.LockBits(r, ImageLockMode.ReadOnly, tmp.PixelFormat);
                try
                {
                    bool anyAlpha = false;
                    bool straight = false;
                    for (int y = 0; y < bd.Height; y++)
                    {
                        for (int x = 0; x < bd.Width; x++)
                        {
                            int o = y * bd.Stride + x * 4;
                            byte b = Marshal.ReadByte(bd.Scan0, o);
                            byte g = Marshal.ReadByte(bd.Scan0, o + 1);
                            byte rr = Marshal.ReadByte(bd.Scan0, o + 2);
                            byte a = Marshal.ReadByte(bd.Scan0, o + 3);
                            if (a > 0) anyAlpha = true;
                            if (b > a || g > a || rr > a) straight = true;
                        }
                    }
                    if (!anyAlpha) return null;
                    PixelFormat pf = straight ? PixelFormat.Format32bppArgb : PixelFormat.Format32bppPArgb;
                    using (Bitmap src = new Bitmap(bd.Width, bd.Height, bd.Stride, pf, bd.Scan0))
                    using (Bitmap outb = new Bitmap(bd.Width, bd.Height, PixelFormat.Format32bppArgb))
                    using (MemoryStream ms = new MemoryStream())
                    {
                        using (Graphics gr = Graphics.FromImage(outb))
                        {
                            gr.CompositingMode = System.Drawing.Drawing2D.CompositingMode.SourceCopy;
                            gr.DrawImageUnscaled(src, 0, 0);
                        }
                        outb.Save(ms, ImageFormat.Png);
                        return ms.ToArray();
                    }
                }
                finally { tmp.UnlockBits(bd); }
            }
        }
        catch { return null; }
        finally
        {
            if (hbm != IntPtr.Zero) DeleteObject(hbm);
            if (f != null) { try { Marshal.ReleaseComObject(f); } catch { } }
        }
    }

    public static byte[] GetFallbackPng(string path)
    {
        try
        {
            using (Icon ic = Icon.ExtractAssociatedIcon(path))
            using (Bitmap b = ic.ToBitmap())
            using (MemoryStream ms = new MemoryStream())
            {
                b.Save(ms, ImageFormat.Png);
                return ms.ToArray();
            }
        }
        catch { return null; }
    }

    public static byte[] GenericPng()
    {
        using (Bitmap b = SystemIcons.Application.ToBitmap())
        using (MemoryStream ms = new MemoryStream())
        {
            b.Save(ms, ImageFormat.Png);
            return ms.ToArray();
        }
    }
}

public static class BarWatch
{
    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out POINT p);

    public static double Scale = 1.0;
    public static double ScreenW = 1920.0;
    public static double ScreenH = 1080.0;
    public static int ScreenPxW = 1920;
    public static double BarW = 56.0;
    public static double BarH = 200.0;
    public static double EdgeSize = 34.0;
    public static double Hot = 110.0;
    public static bool CanScroll = false;
    public static double ScrollDelta = 0.0;

    public static int Tick(bool visible, bool hold)
    {
        POINT p;
        ScrollDelta = 0.0;
        if (!GetCursorPos(out p)) return visible ? 1 : 0;
        double x = p.X / Scale;
        double y = p.Y / Scale;
        double mid = ScreenH / 2.0;
        double top = mid - BarH / 2.0;
        double bot = mid + BarH / 2.0;
        bool trigger = (p.X >= ScreenPxW - 2) && (y >= mid - Hot) && (y <= mid + Hot);
        bool inBar = visible && (x >= ScreenW - BarW - 16.0) && (y >= top - 12.0) && (y <= bot + 12.0);
        if (inBar && CanScroll && x >= ScreenW - BarW)
        {
            if (y < top + EdgeSize)
                ScrollDelta = -(1.5 + 4.0 * ((top + EdgeSize - y) / EdgeSize));
            else if (y > bot - EdgeSize)
                ScrollDelta = 1.5 + 4.0 * ((y - (bot - EdgeSize)) / EdgeSize);
        }
        return (trigger || inBar || hold) ? 1 : 0;
    }
}
'@

try {
    Add-Type -TypeDefinition $cs -ReferencedAssemblies 'System.Drawing' -ErrorAction Stop
} catch {
    Write-Log ('Compile failed: ' + $_.Exception.Message)
    exit 1
}
[void][BarNative]::SetProcessDPIAware()
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Drawing, System.Windows.Forms

# ------------------------------ STATE ----------------------------------
$global:G = @{}
$G.Dir = $Dir
$G.Vbs = $VbsPath
$G.RunKey = $RunKey
$G.PinFile = Join-Path $Dir 'pinned.txt'
$G.IconDir = Join-Path $Dir 'icons'
if (-not (Test-Path $G.IconDir)) { New-Item -ItemType Directory -Path $G.IconDir | Out-Null }
$G.VisibleSlots = $VisibleSlots
$G.MaxPinned = $MaxPinned
$G.SlotH = $SlotHeight
$G.BarW = $BarWidth
$G.ShowMs = $ShowMs
$G.HideMs = $HideMs
$G.State = 'hidden'
$G.Hold = $false
$G.Drag = $null
$G.Still = 0
$G.Items = New-Object System.Collections.ArrayList
$G.SlotG = New-Object System.Collections.ArrayList

$bc = New-Object System.Windows.Media.BrushConverter
$G.HoverBrush = $bc.ConvertFromString($HoverColor); $G.HoverBrush.Freeze()

function global:New-VBrush([string]$c1, [string]$c2) {
    $x = '<LinearGradientBrush xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" StartPoint="0,0" EndPoint="0,1"><GradientStop Color="' + $c1 + '" Offset="0"/><GradientStop Color="' + $c2 + '" Offset="1"/></LinearGradientBrush>'
    $b = [System.Windows.Markup.XamlReader]::Parse($x)
    $b.Freeze()
    return $b
}
$divXaml = '<LinearGradientBrush xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#00FFFFFF" Offset="0"/><GradientStop Color="#3CFFFFFF" Offset="0.5"/><GradientStop Color="#00FFFFFF" Offset="1"/></LinearGradientBrush>'
$G.DivBrush = [System.Windows.Markup.XamlReader]::Parse($divXaml)
$G.DivBrush.Freeze()

# screen size (DIPs and real pixels)
$physW = [BarNative]::PhysW()
$dipW = [System.Windows.SystemParameters]::PrimaryScreenWidth
$dipH = [System.Windows.SystemParameters]::PrimaryScreenHeight
$G.ScreenW = $dipW
$G.ScreenH = $dipH
[BarWatch]::Scale = $physW / $dipW
[BarWatch]::ScreenW = $dipW
[BarWatch]::ScreenH = $dipH
[BarWatch]::ScreenPxW = $physW
[BarWatch]::BarW = $BarWidth
[BarWatch]::Hot = $HotHalfHeight

# ------------------------- SAVE / LOAD PINS ----------------------------
function global:Save-Items {
    try {
        [IO.File]::WriteAllLines($G.PinFile, [string[]]$G.Items.ToArray(), (New-Object System.Text.UTF8Encoding $false))
    } catch { Write-Log ('Save failed: ' + $_.Exception.Message) }
}

$firstRun = -not (Test-Path $G.PinFile)
if ($firstRun) {
    $seed = @(
        (Join-Path $env:WINDIR 'explorer.exe'),
        (Join-Path $env:WINDIR 'System32\notepad.exe'),
        (Join-Path $env:WINDIR 'System32\calc.exe')
    )
    foreach ($s in $seed) { if (Test-Path -LiteralPath $s) { [void]$G.Items.Add($s) } }
    Save-Items
} else {
    try {
        foreach ($line in [IO.File]::ReadAllLines($G.PinFile, [System.Text.Encoding]::UTF8)) {
            if ($line.Trim().Length -gt 0 -and $G.Items.Count -lt $G.MaxPinned) { [void]$G.Items.Add($line.Trim()) }
        }
    } catch { Write-Log ('Load failed: ' + $_.Exception.Message) }
}

# ------------------------------ ICONS -----------------------------------
function global:Get-IconSource([string]$path) {
    $png = $null
    try {
        $src = $path
        if ($path -match '\.lnk$') {
            try {
                $t = (New-Object -ComObject WScript.Shell).CreateShortcut($path).TargetPath
                if ($t -and (Test-Path -LiteralPath $t)) { $src = $t }
            } catch {}
        }
        $png = [BarNative]::GetIconPng($src, 64)
        if (-not $png -and $src -ne $path) { $png = [BarNative]::GetIconPng($path, 64) }
        if (-not $png) { $png = [BarNative]::GetFallbackPng($src) }
        $key = [BitConverter]::ToString([System.Security.Cryptography.MD5]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($path.ToLowerInvariant()))).Replace('-', '')
        $cf = Join-Path $G.IconDir ($key + '.png')
        if ($png) {
            try { [IO.File]::WriteAllBytes($cf, $png) } catch {}
        } elseif (Test-Path $cf) {
            $png = [IO.File]::ReadAllBytes($cf)
        }
    } catch { Write-Log ('Icon error: ' + $_.Exception.Message) }
    if (-not $png) { $png = [BarNative]::GenericPng() }
    $ms = New-Object System.IO.MemoryStream(, $png)
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit()
    $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
    $bi.StreamSource = $ms
    $bi.EndInit()
    $bi.Freeze()
    $ms.Dispose()
    return $bi
}

# ----------------------------- HELPERS ----------------------------------
function global:Animate-Prop($target, $prop, [double]$to, [int]$ms) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = $to
    $a.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($ms))
    $ez = New-Object System.Windows.Media.Animation.CubicEase
    $ez.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
    $a.EasingFunction = $ez
    $target.BeginAnimation($prop, $a)
}

function global:Set-Scale($st, [double]$v, [int]$ms) {
    Animate-Prop $st ([System.Windows.Media.ScaleTransform]::ScaleXProperty) $v $ms
    Animate-Prop $st ([System.Windows.Media.ScaleTransform]::ScaleYProperty) $v $ms
}

function global:Start-Pinned([string]$p) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $p
        $psi.UseShellExecute = $true
        if (Test-Path -LiteralPath $p -PathType Leaf) { $psi.WorkingDirectory = Split-Path -Parent $p }
        [void][System.Diagnostics.Process]::Start($psi)
    } catch {
        Write-Log ('Launch failed: ' + $p + ' - ' + $_.Exception.Message)
        try { $G.Tray.ShowBalloonTip(2500, 'EdgeBar', 'Could not open this app. Maybe it was moved or deleted?', [System.Windows.Forms.ToolTipIcon]::Warning) } catch {}
    }
}

# returns: added / duplicate / full / missing
function global:Add-Pinned([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return 'missing' }
    if (-not (Test-Path -LiteralPath $p)) { return 'missing' }
    foreach ($x in $G.Items) { if ($x -ieq $p) { return 'duplicate' } }
    if ($G.Items.Count -ge $G.MaxPinned) { return 'full' }
    [void]$G.Items.Add($p)
    return 'added'
}

function global:Update-BarLater {
    [void]$G.Win.Dispatcher.BeginInvoke([System.Action]{ Update-Bar })
}

# ------------------------------ UI PARTS --------------------------------
function global:New-EmptySlot {
    $g = New-Object System.Windows.Controls.Grid
    $g.Height = $G.SlotH
    $g.Background = [System.Windows.Media.Brushes]::Transparent
    $g.AllowDrop = $true
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = '+'
    $tb.FontSize = 26
    $tb.Foreground = [System.Windows.Media.Brushes]::Gray
    $tb.HorizontalAlignment = 'Center'
    $tb.VerticalAlignment = 'Center'
    [void]$g.Children.Add($tb)
    return $g
}

function global:New-Slot([string]$path, [int]$idx, [bool]$last) {
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Height = $G.SlotH
    $grid.Background = [System.Windows.Media.Brushes]::Transparent
    $grid.AllowDrop = $true
    $grid.Cursor = [System.Windows.Input.Cursors]::Hand
    $slotT = New-Object System.Windows.Media.TranslateTransform(0, 0)
    $grid.RenderTransform = $slotT

    # soft glow behind the icon (fades in on hover)
    $hl = New-Object System.Windows.Controls.Border
    $hl.Margin = New-Object System.Windows.Thickness(7, 8, 7, 8)
    $hl.CornerRadius = New-Object System.Windows.CornerRadius(13)
    $hl.Background = $G.HoverBrush
    $hl.Opacity = 0
    $hl.AllowDrop = $true
    [void]$grid.Children.Add($hl)

    $img = New-Object System.Windows.Controls.Image
    $img.Width = 32
    $img.Height = 32
    $img.Source = Get-IconSource $path
    $img.HorizontalAlignment = 'Center'
    $img.VerticalAlignment = 'Center'
    $img.IsHitTestVisible = $false
    $img.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5)
    $st = New-Object System.Windows.Media.ScaleTransform(1, 1)
    $img.RenderTransform = $st
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [System.Windows.Media.BitmapScalingMode]::HighQuality)
    [void]$grid.Children.Add($img)

    if (-not $last) {
        $div = New-Object System.Windows.Shapes.Rectangle
        $div.Height = 1
        $div.Width = 30
        $div.Fill = $G.DivBrush
        $div.VerticalAlignment = 'Bottom'
        $div.HorizontalAlignment = 'Center'
        $div.IsHitTestVisible = $false
        [void]$grid.Children.Add($div)
    }

    # hover
    $grid.Add_MouseEnter({
        Animate-Prop $hl ([System.Windows.UIElement]::OpacityProperty) 1 130
        Set-Scale $st 1.1 130
    }.GetNewClosure())
    $grid.Add_MouseLeave({
        $d = $G.Drag
        if ($null -ne $d -and $d.Index -eq $idx -and $d.Moved) { return }
        Animate-Prop $hl ([System.Windows.UIElement]::OpacityProperty) 0 160
        Set-Scale $st 1.0 160
    }.GetNewClosure())

    # press: click to open, or hold + drag to move
    $grid.Add_MouseLeftButtonDown({
        param($s, $e)
        Set-Scale $st 0.92 80
        $G.Drag = @{ Index = $idx; Y0 = $e.GetPosition($G.Stack).Y; Moved = $false; Target = $idx }
        [void]$grid.CaptureMouse()
    }.GetNewClosure())

    $grid.Add_MouseMove({
        param($s, $e)
        $d = $G.Drag
        if ($null -eq $d -or $d.Index -ne $idx) { return }
        if (-not $grid.IsMouseCaptured) { return }
        $dy = $e.GetPosition($G.Stack).Y - $d.Y0
        if (-not $d.Moved) {
            if ([Math]::Abs($dy) -lt 6) { return }
            $d.Moved = $true
            $G.Hold = $true
            [System.Windows.Controls.Panel]::SetZIndex($grid, 50)
            Animate-Prop $hl ([System.Windows.UIElement]::OpacityProperty) 1 100
            Set-Scale $st 1.14 100
        }
        $n = $G.Items.Count
        $P = $G.SlotH
        $lo = -$idx * $P
        $hi = ($n - 1 - $idx) * $P
        $dyc = [Math]::Max($lo, [Math]::Min($hi, $dy))
        $slotT.Y = $dyc
        $t = [int][Math]::Round($idx + ($dyc / $P))
        $t = [Math]::Max(0, [Math]::Min(($n - 1), $t))
        if ($t -ne $d.Target) {
            $d.Target = $t
            for ($j = 0; $j -lt $n; $j++) {
                if ($j -eq $idx) { continue }
                $sh = 0
                if ($idx -lt $t -and $j -gt $idx -and $j -le $t) { $sh = -$P }
                elseif ($idx -gt $t -and $j -lt $idx -and $j -ge $t) { $sh = $P }
                Animate-Prop $G.SlotG[$j].RenderTransform ([System.Windows.Media.TranslateTransform]::YProperty) $sh 130
            }
        }
    }.GetNewClosure())

    $grid.Add_MouseLeftButtonUp({
        param($s, $e)
        $d = $G.Drag
        $G.Drag = $null
        $grid.ReleaseMouseCapture()
        if ($null -eq $d) { return }
        if ($d.Moved) {
            $G.Hold = $false
            $t = $d.Target
            if ($t -ne $idx) {
                $it = $G.Items[$idx]
                $G.Items.RemoveAt($idx)
                $G.Items.Insert($t, $it)
                Save-Items
            }
            Update-BarLater
        } else {
            Set-Scale $st 1.1 100
            Start-Pinned $path
        }
    }.GetNewClosure())

    $grid.Add_LostMouseCapture({
        $d = $G.Drag
        if ($null -ne $d -and $d.Index -eq $idx) {
            $G.Drag = $null
            $G.Hold = $false
            Update-BarLater
        }
    }.GetNewClosure())

    # right-click = remove from the bar
    $grid.Add_MouseRightButtonUp({
        if ($null -ne $G.Drag) { return }
        $G.Items.Remove($path)
        Save-Items
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation
        $a.To = 0
        $a.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(120))
        $a.Add_Completed({ Update-Bar })
        Set-Scale $st 0.5 120
        $grid.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
    }.GetNewClosure())

    return $grid
}

function global:Update-Bar {
    $off = 0
    try { $off = $G.SV.VerticalOffset } catch {}
    $G.Drag = $null
    $G.Stack.Children.Clear()
    $G.SlotG = New-Object System.Collections.ArrayList
    $n = $G.Items.Count
    if ($n -eq 0) {
        [void]$G.Stack.Children.Add((New-EmptySlot))
    } else {
        for ($i = 0; $i -lt $n; $i++) {
            $p = [string]$G.Items[$i]
            $isLast = ($i -eq ($n - 1))
            $slot = New-Slot $p $i $isLast
            [void]$G.SlotG.Add($slot)
            [void]$G.Stack.Children.Add($slot)
        }
    }
    $vis = [Math]::Max(1, [Math]::Min($n, $G.VisibleSlots))
    $h = ($vis * $G.SlotH) + 14
    $G.BarH = $h
    $G.Win.Height = $h
    $G.Win.Top = ($G.ScreenH - $h) / 2
    $G.Win.Left = $G.ScreenW - $G.BarW
    [BarWatch]::BarH = $h
    [BarWatch]::CanScroll = ($n -gt $G.VisibleSlots)
    $G.SV.UpdateLayout()
    $G.SV.ScrollToVerticalOffset($off)
}

# --------------------------- SLIDE IN / OUT -----------------------------
function global:Show-Bar {
    if ($G.State -eq 'in' -or $G.State -eq 'shown') { return }
    $G.State = 'in'
    if (-not $G.Win.IsVisible) { $G.Win.Show() }
    $G.Win.Topmost = $false
    $G.Win.Topmost = $true
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = 0
    $a.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($G.ShowMs))
    $ez = New-Object System.Windows.Media.Animation.CubicEase
    $ez.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
    $a.EasingFunction = $ez
    $a.Add_Completed({ if ($G.State -eq 'in') { $G.State = 'shown' } })
    $G.TT.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $a)
}

function global:Hide-Bar {
    if ($G.State -eq 'hidden' -or $G.State -eq 'out') { return }
    $G.State = 'out'
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = $G.BarW + 6
    $a.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($G.HideMs))
    $ez = New-Object System.Windows.Media.Animation.CubicEase
    $ez.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseIn
    $a.EasingFunction = $ez
    $a.Add_Completed({
        if ($G.State -eq 'out') { $G.Win.Hide(); $G.State = 'hidden' }
    })
    $G.TT.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $a)
}

function global:Set-Autostart([bool]$on) {
    try {
        if ($on) { Set-ItemProperty -Path $G.RunKey -Name 'EdgeBar' -Value ('wscript.exe "' + $G.Vbs + '"') }
        else { Remove-ItemProperty -Path $G.RunKey -Name 'EdgeBar' -ErrorAction SilentlyContinue }
    } catch { Write-Log ('Autostart change failed: ' + $_.Exception.Message) }
}

# ------------------------------ WINDOW ---------------------------------
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ShowInTaskbar="False" Topmost="True" ShowActivated="False" ResizeMode="NoResize"
        Focusable="False" WindowStartupLocation="Manual"
        SnapsToDevicePixels="True" UseLayoutRounding="True"
        Width="56" Height="200" Title="EdgeBar">
  <Border x:Name="Bar" CornerRadius="20,0,0,20" BorderThickness="1,1,0,1"
          Padding="0,6,0,6" AllowDrop="True">
    <Border.RenderTransform>
      <TranslateTransform x:Name="TT" X="62"/>
    </Border.RenderTransform>
    <ScrollViewer x:Name="SV" VerticalScrollBarVisibility="Hidden"
                  HorizontalScrollBarVisibility="Disabled" Focusable="False" AllowDrop="True">
      <StackPanel x:Name="Stack" AllowDrop="True"/>
    </ScrollViewer>
  </Border>
</Window>
'@

try {
    $win = [System.Windows.Markup.XamlReader]::Parse($xaml)
    $G.Win = $win
    $G.Bar = $win.FindName('Bar')
    $G.SV = $win.FindName('SV')
    $G.Stack = $win.FindName('Stack')
    $G.TT = $win.FindName('TT')
    $G.Bar.Background = New-VBrush $TopColor $BottomColor
    $G.Bar.BorderBrush = New-VBrush '#4CFFFFFF' '#16FFFFFF'
    $win.Width = $BarWidth
    $G.TT.X = $BarWidth + 6

    # drag & drop from outside: programs, shortcuts, folders, files
    $G.Bar.Add_DragOver({
        param($s, $e)
        if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) { $e.Effects = [System.Windows.DragDropEffects]::Copy }
        else { $e.Effects = [System.Windows.DragDropEffects]::None }
        $e.Handled = $true
    })
    $G.Bar.Add_Drop({
        param($s, $e)
        try {
            $e.Handled = $true
            if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
                $files = $e.Data.GetData([System.Windows.DataFormats]::FileDrop)
                $added = $false
                $full = $false
                foreach ($f in $files) {
                    $r = Add-Pinned $f
                    if ($r -eq 'added') { $added = $true }
                    if ($r -eq 'full') { $full = $true }
                }
                if ($added) {
                    Save-Items
                    Update-Bar
                    $G.SV.ScrollToEnd()
                }
                if ($full) {
                    try { $G.Tray.ShowBalloonTip(3000, 'EdgeBar is full', 'You can have 7 apps. Right-click an app on the bar to remove one first.', [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
                }
            }
        } catch { Write-Log ('Drop failed: ' + $_.Exception.Message) }
    })

    Update-Bar

    # no taskbar entry, no focus stealing
    $helper = New-Object System.Windows.Interop.WindowInteropHelper($win)
    $hwnd = $helper.EnsureHandle()
    [BarNative]::ToolNoActivate($hwnd)
} catch {
    Write-Log ('Window build failed: ' + $_.Exception.Message)
    exit 1
}

# ------------------------------ TRAY ICON -------------------------------
$ni = New-Object System.Windows.Forms.NotifyIcon
$ni.Icon = [System.Drawing.SystemIcons]::Application
$ni.Text = 'EdgeBar'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miAuto = New-Object System.Windows.Forms.ToolStripMenuItem('Start with Windows')
$miAuto.CheckOnClick = $true
$miAuto.Checked = [bool](Get-ItemProperty -Path $RunKey -Name 'EdgeBar' -ErrorAction SilentlyContinue)
$miAuto.Add_Click({ param($s, $e) Set-Autostart $s.Checked })
$miFolder = New-Object System.Windows.Forms.ToolStripMenuItem('Open EdgeBar folder')
$miFolder.Add_Click({ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $G.Dir + '"') })
$miExit = New-Object System.Windows.Forms.ToolStripMenuItem('Exit EdgeBar')
$miExit.Add_Click({
    try { $G.Timer.Stop() } catch {}
    try { $G.Tray.Visible = $false; $G.Tray.Dispose() } catch {}
    $G.App.Shutdown()
})
[void]$menu.Items.Add($miAuto)
[void]$menu.Items.Add($miFolder)
[void]$menu.Items.Add($miExit)
$ni.ContextMenuStrip = $menu
$ni.Visible = $true
$G.Tray = $ni

# --------------------------- MOUSE WATCHER ------------------------------
$timer = [System.Windows.Threading.DispatcherTimer]::new([System.Windows.Threading.DispatcherPriority]::Normal)
$timer.Interval = [TimeSpan]::FromMilliseconds(12)
$timer.Add_Tick({
    try {
        $vis = ($G.State -ne 'hidden')
        $want = [BarWatch]::Tick($vis, $G.Hold)
        if ($want -eq 1) {
            if ($G.State -eq 'hidden' -or $G.State -eq 'out') { Show-Bar }
            $d = [BarWatch]::ScrollDelta
            if ($d -ne 0) {
                $G.Still = 0
                $G.SV.ScrollToVerticalOffset($G.SV.VerticalOffset + $d)
            } else {
                $G.Still = $G.Still + 1
                # after scrolling, glide to the nearest icon so nothing stays half cut
                if ($G.Still -gt 6 -and [BarWatch]::CanScroll -and $null -eq $G.Drag) {
                    $P = $G.SlotH
                    $off = $G.SV.VerticalOffset
                    $tgt = [Math]::Round($off / $P) * $P
                    $diff = $tgt - $off
                    if ([Math]::Abs($diff) -gt 0.4) { $G.SV.ScrollToVerticalOffset($off + ($diff * 0.35)) }
                    elseif ($diff -ne 0) { $G.SV.ScrollToVerticalOffset($tgt) }
                }
            }
        } else {
            if ($G.State -eq 'in' -or $G.State -eq 'shown') { Hide-Bar }
        }
    } catch { Write-Log ('Tick error: ' + $_.Exception.Message) }
})
$G.Timer = $timer

# ------------------------------- RUN ------------------------------------
$app = New-Object System.Windows.Application
$app.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown
$app.add_DispatcherUnhandledException({
    param($s, $e)
    Write-Log ('Unhandled: ' + $e.Exception.Message)
    $e.Handled = $true
})
$G.App = $app
$timer.Start()

if ($firstRun) {
    try { $ni.ShowBalloonTip(5000, 'EdgeBar is running', 'Move your mouse to the right edge (middle of the screen). Drag apps onto the bar to add them.', [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
}

[void]$app.Run()
try { $global:Mutex.ReleaseMutex() } catch {}
