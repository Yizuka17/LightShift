$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$assets=Join-Path $root 'UI\Assets'
New-Item -ItemType Directory -Force $assets | Out-Null
$ico=Join-Path $assets 'AutoDarkModeIcon.ico'
$license=Join-Path $root 'Packaging\ADM-LICENSE.txt'
$revision=Join-Path $root 'Packaging\ADM-REVISION.txt'
$sourceMarker=Join-Path $root 'Packaging\ADM-ICON-SOURCE.txt'
$iconPath='AutoDarkModeApp/Assets/AutoDarkModeIcon.ico'
if(!(Test-Path $ico) -or !(Test-Path $license) -or !(Test-Path $revision) -or !(Test-Path $sourceMarker) -or ((Get-Content $sourceMarker -Raw).Trim() -ne $iconPath)){
    $sha=(Invoke-RestMethod 'https://api.github.com/repos/AutoDarkMode/Windows-Auto-Night-Mode/commits/master').sha
    if($sha -notmatch '^[0-9a-f]{40}$'){throw 'Invalid ADM revision'}
    $base="https://raw.githubusercontent.com/AutoDarkMode/Windows-Auto-Night-Mode/$sha"
    Invoke-WebRequest "$base/$iconPath" -UseBasicParsing -OutFile "$ico.tmp"
    Move-Item "$ico.tmp" $ico -Force
    Invoke-WebRequest "$base/LICENSE" -UseBasicParsing -OutFile $license
    Set-Content $revision $sha -Encoding ascii
    Set-Content $sourceMarker $iconPath -Encoding ascii
}
Add-Type -AssemblyName System.Drawing
# Prefer the original PNG frame stored inside the ICO to avoid GDI icon alpha conversion.
$bytes=[IO.File]::ReadAllBytes($ico)
$count=[BitConverter]::ToUInt16($bytes,4)
$best=$null
for($i=0;$i -lt $count;$i++){
    $pos=6+16*$i
    if($pos+16 -gt $bytes.Length){break}
    $w=if($bytes[$pos] -eq 0){256}else{[int]$bytes[$pos]}
    $h=if($bytes[$pos+1] -eq 0){256}else{[int]$bytes[$pos+1]}
    $len=[BitConverter]::ToUInt32($bytes,$pos+8)
    $off=[BitConverter]::ToUInt32($bytes,$pos+12)
    if($len -lt 8 -or ([long]$off+$len) -gt $bytes.Length){continue}
    if([BitConverter]::ToString($bytes,[int]$off,8) -ne '89-50-4E-47-0D-0A-1A-0A'){continue}
    if(!$best -or $w*$h -gt $best.Area){$best=@{Area=$w*$h;Offset=[int]$off;Length=[int]$len}}
}
$stream=$null;$icon=$null
if($best){
    $frame=New-Object byte[] $best.Length
    [Array]::Copy($bytes,$best.Offset,$frame,0,$best.Length)
    $stream=[IO.MemoryStream]::new($frame,$false)
    $source=[System.Drawing.Bitmap]::new($stream)
}else{
    $icon=[System.Drawing.Icon]::new($ico,256,256)
    $source=$icon.ToBitmap()
}
function Save-IconPng([string]$Name,[int]$Size){
    $bmp=[System.Drawing.Bitmap]::new($Size,$Size,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g=[System.Drawing.Graphics]::FromImage($bmp)
    try{
        $g.Clear([System.Drawing.Color]::Transparent)
        $g.CompositingMode=[System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $g.InterpolationMode=[System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode=[System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $attrs=[System.Drawing.Imaging.ImageAttributes]::new()
        try{
            $attrs.SetWrapMode([System.Drawing.Drawing2D.WrapMode]::TileFlipXY)
            $rect=[System.Drawing.Rectangle]::new(0,0,$Size,$Size)
            $g.DrawImage($source,$rect,0,0,$source.Width,$source.Height,[System.Drawing.GraphicsUnit]::Pixel,$attrs)
        }finally{$attrs.Dispose()}
        $target=Join-Path $assets ($Name+'.png')
        if(Test-Path $target){Remove-Item $target -Force}
        $bmp.Save($target,[System.Drawing.Imaging.ImageFormat]::Png)
        # Check the actual generated bitmap, not only the source ICO.
        $hasAlpha=$false
        for($yy=0;$yy -lt $Size -and !$hasAlpha;$yy++){
            for($xx=0;$xx -lt $Size;$xx++){
                if($bmp.GetPixel($xx,$yy).A -eq 0){$hasAlpha=$true;break}
            }
        }
        if(!$hasAlpha){throw "No fully transparent pixel in $target"}
    }finally{$g.Dispose();$bmp.Dispose()}
}
try{
    $transparent=$false
    for($y=0;$y -lt $source.Height -and !$transparent;$y++){
        for($x=0;$x -lt $source.Width;$x++){if($source.GetPixel($x,$y).A -lt 255){$transparent=$true;break}}
    }
    if(!$transparent){throw 'ADM source frame has no alpha pixels. Refusing to generate opaque shell icons.'}
    Save-IconPng 'StoreLogo' 50
    Save-IconPng 'Square150x150Logo' 150
    Save-IconPng 'Square44x44Logo' 44
    foreach($size in @(16,20,24,30,32,36,40,44,48,60,64,72,80,96,256)){
        Save-IconPng "Square44x44Logo.targetsize-$size" $size
        Save-IconPng "Square44x44Logo.targetsize-${size}_altform-unplated" $size
        Save-IconPng "Square44x44Logo.targetsize-${size}_altform-lightunplated" $size
    }
    Write-Host "ADM icon alpha detected: $transparent; targetsize/unplated PNGs generated."
}finally{$source.Dispose();if($icon){$icon.Dispose()};if($stream){$stream.Dispose()}}
