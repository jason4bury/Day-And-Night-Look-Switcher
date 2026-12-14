<#
.SYNOPSIS
    Draws Day and Night Look Switcher's icon: a half-sun, half-night disc on a solid rounded tile in the app's colour.

.DESCRIPTION
    Writes assets\Day-And-Night-Look-Switcher.ico (16, 20, 24, 32, 40, 48 and 64 pixels as bitmaps, each drawn at its own
    size so small ones stay sharp, and 256 pixels as PNG) and assets\Day-And-Night-Look-Switcher.png (256 pixels, for the
    README and About box). The tile fills the whole square, so the taskbar icon is full size and solid. Run it
    again with -Colour when the app's colour changes ($script:AccentColour in src\Day-And-Night-Look-Switcher.ps1).

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#2E7D4F'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#2E7D4F',
    [string]$OutDir = '',   # empty: the repo's assets folder
    [string]$Name = 'Day-And-Night-Look-Switcher'
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName System.Drawing

function New-RoundRect([float]$X, [float]$Y, [float]$W, [float]$H, [float]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 26), [Math]::Min(255, $base.G + 26), [Math]::Min(255, $base.B + 26))
    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($Size -le 24) { $Size * 0.16 } else { $Size * 0.2 }
    $tile = New-RoundRect 0 0 $Size $Size $r
    $g.FillPath((New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $Size, $Size), $top, $base, 90.0), $tile)
    # A round half-sun, half-night disc: the left half warm yellow with rays, the right half deep night with a white moon.
    $c = $Size / 2; $rad = $Size * $(if ($Size -le 20) { 0.36 } else { 0.30 })
    $night = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.35), [int]($base.G * 0.35), [int]($base.B * 0.35))
    $sun = [Drawing.Color]::FromArgb(255, 255, 204, 64)
    if ($Size -ge 32) {
        # Rays on the day side.
        $pen = New-Object Drawing.Pen $sun, ([float][Math]::Max(2.0, $Size * 0.045))
        $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
        foreach ($a in 100, 135, 180, 225, 260) {
            $t = $a * [Math]::PI / 180
            $g.DrawLine($pen, [float]($c + [Math]::Cos($t) * $rad * 1.22), [float]($c - [Math]::Sin($t) * $rad * 1.22), [float]($c + [Math]::Cos($t) * $rad * 1.45), [float]($c - [Math]::Sin($t) * $rad * 1.45))
        }
    }
    $box = New-Object Drawing.RectangleF ([float]($c - $rad)), ([float]($c - $rad)), ([float](2 * $rad)), ([float](2 * $rad))
    $g.FillPie((New-Object Drawing.SolidBrush $sun), $box.X, $box.Y, $box.Width, $box.Height, 90, 180)
    $g.FillPie((New-Object Drawing.SolidBrush $night), $box.X, $box.Y, $box.Width, $box.Height, 270, 180)
    # A crescent moon on the night half.
    $mr = $rad * 0.38; $mx0 = $c + $rad * 0.46; $my0 = $c
    $disc = New-Object Drawing.Drawing2D.GraphicsPath; $disc.AddEllipse([float]($mx0 - $mr), [float]($my0 - $mr), [float](2 * $mr), [float](2 * $mr))
    $moon = New-Object Drawing.Region $disc
    $cut = New-Object Drawing.Drawing2D.GraphicsPath; $cut.AddEllipse([float]($mx0 - $mr + $mr * 0.5), [float]($my0 - $mr - $mr * 0.2), [float](2 * $mr), [float](2 * $mr))
    $moon.Exclude($cut)
    $g.FillRegion([Drawing.Brushes]::White, $moon)
    # A white ring round the disc, so it stands out on any colour.
    $ring = New-Object Drawing.Pen ([Drawing.Color]::White), ([float][Math]::Max(1.0, $Size * 0.035))
    $g.DrawEllipse($ring, $box)
    $g.Dispose()
    return $bmp
}

function Get-DibBytes([Drawing.Bitmap]$Bmp) {
    <# A 32-bit bitmap .ico entry (BITMAPINFOHEADER, bottom-up BGRA rows, then the AND mask). #>
    $s = $Bmp.Width
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$s); $w.Write([int32]($s * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $s - 1; $y -ge 0; $y--) { for ($x = 0; $x -lt $s; $x++) { $c = $Bmp.GetPixel($x, $y); $w.Write([byte]$c.B); $w.Write([byte]$c.G); $w.Write([byte]$c.R); $w.Write([byte]$c.A) } }
    $rowBytes = [int]([Math]::Ceiling($s / 32.0) * 4)
    for ($y = $s - 1; $y -ge 0; $y--) {
        $row = New-Object byte[] $rowBytes
        for ($x = 0; $x -lt $s; $x++) { if ($Bmp.GetPixel($x, $y).A -eq 0) { $row[[int][Math]::Floor($x / 8)] = $row[[int][Math]::Floor($x / 8)] -bor (0x80 -shr ($x % 8)) } }
        $w.Write($row)
    }
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$parts = foreach ($s in $sizes) {
    $img = New-IconImage $s
    if ($s -eq 256) {
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $img.Save((Join-Path $OutDir "$Name.png"), [Drawing.Imaging.ImageFormat]::Png)
        , $ms.ToArray()
    } else { , (Get-DibBytes $img) }
    $img.Dispose()
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $parts[$i].Length
    $bw.Write([byte]($s % 256)); $bw.Write([byte]($s % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($p in $parts) { $bw.Write($p) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir "$Name.ico"), $out.ToArray())
Write-Output "$Name.ico ($($sizes -join ', ') px) and $Name.png in $OutDir, colour $Colour"
