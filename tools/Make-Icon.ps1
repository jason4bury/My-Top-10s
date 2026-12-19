<#
.SYNOPSIS
    Draws My Top 10s' icon: a bold white "10" over a white winners' podium on a solid emerald tile.

.DESCRIPTION
    Writes assets\My-Top-10s.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own size so
    small ones stay sharp) and assets\My-Top-10s.png (256 pixels, for the README and About box). The tile
    fills the whole square, so the taskbar icon is full size and solid. Small sizes show just the "10",
    as big as it fits. The colour is read from $script:AccentColour in src\My-Top-10s.ps1 unless -Colour is given.

.EXAMPLE
    .\tools\Make-Icon.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $OutDir) { $OutDir = Join-Path $root 'assets' }
if (-not $Colour) {
    $text = [IO.File]::ReadAllText((Join-Path $root 'src\My-Top-10s.ps1'))
    if ($text -match "AccentColour\s*=\s*'(#[0-9A-Fa-f]{6})'") { $Colour = $Matches[1] } else { $Colour = '#0E8A4F' }
}
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    if ($R -le 0.5) { $p.AddRectangle((New-Object Drawing.RectangleF $X, $Y, $W, $H)); return $p }
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function Add-FittedText {
    <# Fills text into a box, scaled so its ink just fits (not the font's line box), centred. #>
    param([Drawing.Graphics]$G, [string]$Text, [Drawing.RectangleF]$Box, [Drawing.Brush]$Brush)
    $fam = New-Object Drawing.FontFamily 'Segoe UI Black'
    $path = New-Object Drawing.Drawing2D.GraphicsPath
    $fmt = [Drawing.StringFormat]::GenericTypographic
    $path.AddString($Text, $fam, [int][Drawing.FontStyle]::Regular, [single]100, (New-Object Drawing.PointF 0, 0), $fmt)
    $b = $path.GetBounds()
    $scale = [Math]::Min($Box.Width / $b.Width, $Box.Height / $b.Height)
    $m = New-Object Drawing.Drawing2D.Matrix
    $m.Translate([single]($Box.X + ($Box.Width - $b.Width * $scale) / 2), [single]($Box.Y + ($Box.Height - $b.Height * $scale) / 2))
    $m.Scale([single]$scale, [single]$scale)
    $m.Translate([single](-$b.X), [single](-$b.Y))
    $path.Transform($m)
    $G.FillPath($Brush, $path)
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 30), [Math]::Min(255, $base.G + 38), [Math]::Min(255, $base.B + 26))
    $deep = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.72), [int]($base.G * 0.72), [int]($base.B * 0.72))
    $small = $Size -le 24

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($small) { $s * 0.16 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $deep, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))
    $white = [Drawing.Brushes]::White

    if ($small) {
        # Just the "10", as big as it fits.
        Add-FittedText $g '10' (New-Object Drawing.RectangleF ($s * 0.10), ($s * 0.22), ($s * 0.80), ($s * 0.56)) $white
    } else {
        # "10" above a three-step podium (2nd, 1st, 3rd), all in white.
        Add-FittedText $g '10' (New-Object Drawing.RectangleF ($s * 0.17), ($s * 0.13), ($s * 0.66), ($s * 0.40)) $white
        $baseY = $s * 0.86
        $w = $s * 0.22; $gap = $s * 0.015
        $x1 = $s * 0.5 - $w / 2
        $steps = @(
            @{ X = $x1 - $w - $gap; H = $s * 0.17 },
            @{ X = $x1; H = $s * 0.26 },
            @{ X = $x1 + $w + $gap; H = $s * 0.12 }
        )
        foreach ($st in $steps) {
            $g.FillPath($white, (New-RoundRect ([single]$st.X) ([single]($baseY - $st.H)) ([single]$w) ([single]$st.H) ([single]($s * 0.025))))
        }
        # A star on the top step, in the tile's colour.
        if ($Size -ge 40) {
            $cx = $s * 0.5; $cy = $baseY - $s * 0.26 + $s * 0.115; $ro = $s * 0.075; $ri = $ro * 0.42
            $pts = for ($i = 0; $i -lt 10; $i++) {
                $a = [Math]::PI / 5 * $i - [Math]::PI / 2
                $rr = if ($i % 2) { $ri } else { $ro }
                New-Object Drawing.PointF ([single]($cx + $rr * [Math]::Cos($a))), ([single]($cy + $rr * [Math]::Sin($a)))
            }
            $g.FillPolygon((New-Object Drawing.SolidBrush $base), [Drawing.PointF[]]$pts)
        }
    }
    $g.Dispose()
    return $bmp
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$pngs = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    $ms = New-Object IO.MemoryStream
    $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
    if ($sz -eq 256) { $img.Save((Join-Path $OutDir 'My-Top-10s.png'), [Drawing.Imaging.ImageFormat]::Png) }
    $img.Dispose()
    , $ms.ToArray()
}
# An .ico with a PNG for every size (Windows Vista and later read these).
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $pngs[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($pn in $pngs) { $bw.Write($pn) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'My-Top-10s.ico'), $out.ToArray())
Write-Output "My-Top-10s.ico ($($sizes -join ', ') px) and My-Top-10s.png in $OutDir, colour $Colour"
