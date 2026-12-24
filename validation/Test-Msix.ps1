[CmdletBinding()]
param(
    [string]$SourceRoot,
    [string]$DarkWallpaper = (Join-Path $PSScriptRoot 'dark.png'),
    [string]$LightWallpaper = (Join-Path $PSScriptRoot 'light.png'),
    [ValidateRange(1,20)][int]$Rounds = 5,
    [ValidateRange(1,10)][int]$SmokeRounds = 3,
    [switch]$ProductionIdentity
)
$ErrorActionPreference = 'Stop'
$stamp = Get-Date -Format yyyyMMdd-HHmmss
$report = Join-Path $PSScriptRoot "msix-test-$stamp"
New-Item -ItemType Directory -Path $report | Out-Null
$pkg = $null; $cert = $null; $ownedUi = $null; $oldWall = $null; $liveStarted = $false; $settingsFile = $null
$originalTheme = $null; $originalCursor = $null; $event = $null; $testWorkerId = $null
$identity = if($ProductionIdentity){'LightShift.Desktop'}else{'LightShift.Desktop.WallpaperTest'}
$version = '0.3.2.0'
$work = Join-Path $env:TEMP "LightShift-msix-$([Guid]::NewGuid().ToString('N'))"
function Run-Native([string]$Tool,[string[]]$Arguments) {
    & $Tool @Arguments
    if($LASTEXITCODE -ne 0){throw "$Tool failed ($LASTEXITCODE)"}
}
function Wait-Until([scriptblock]$Predicate,[string]$Label,[int]$Seconds=30) {
    $deadline = [DateTime]::UtcNow.AddSeconds($Seconds)
    do { if(& $Predicate){return}; Start-Sleep -Milliseconds 200 } while([DateTime]::UtcNow -lt $deadline)
    throw "TIMEOUT: $Label"
}
function Stop-OwnedUI {
    if($script:ownedUi){
        $script:ownedUi.Refresh()
        if(!$script:ownedUi.HasExited){
            $null=$script:ownedUi.CloseMainWindow()
            if(!$script:ownedUi.WaitForExit(5000)){Stop-Process -Id $script:ownedUi.Id -Force}
        }
        $script:ownedUi=$null
    }
}
function Save-TestSettings($s) {
    $temp=$settingsFile+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
    [IO.File]::WriteAllText($temp,($s | ConvertTo-Json -Depth 4),[Text.UTF8Encoding]::new($false))
    [IO.File]::Move($temp,$settingsFile,$true)
}
function Theme-State {
    $key=Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    "$($key.SystemUsesLightTheme),$($key.AppsUseLightTheme)"
}
function Cursor-State { (Get-Item 'HKCU:\Control Panel\Cursors').GetValue('') }
function Read-Wallpaper {
    [LightShiftMsixNative]::Read()
}
function Wait-Wallpaper([string]$expected,[int]$round,[string]$phase) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    Wait-Until {
        $snapshot=Read-Wallpaper
        $snapshot.Monitors.Length -gt 0 -and $snapshot.Position -eq 4 -and @($snapshot.Paths|Where-Object {![string]::Equals($_,$expected,[StringComparison]::OrdinalIgnoreCase)}).Count -eq 0
    } "round $round $phase wallpaper" 30
    if($settings.CursorMode -eq 0 -and (Cursor-State) -ne $originalCursor){throw 'Wallpaper-only operation unexpectedly changed cursor'}
    if($testWorkerId -and !(Get-Process -Id $testWorkerId -ErrorAction SilentlyContinue)){throw 'Worker PID changed/exited'}
    Write-Host "PASS: live round $round $phase, wallpaper COM readback matched all monitors; actual Windows system theme, $($timer.ElapsedMilliseconds) ms"
}
function Set-Phase([bool]$Dark,[int]$round) {
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name SystemUsesLightTheme -Type DWord -Value $(if($Dark){0}else{1})
    if($Dark){Wait-Wallpaper $darkCopy $round 'dark'}else{Wait-Wallpaper $lightCopy $round 'light'}
}
Start-Transcript -Path (Join-Path $report 'transcript.txt') -Force | Out-Null
try {
    if(!$IsWindows){throw 'Windows PowerShell 7 on Windows 11 is required.'}
    $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Run PowerShell 7 as administrator for test certificate trust.'}
    if(Get-Process -Name 'LightShift','LightShift.Worker' -ErrorAction SilentlyContinue){throw 'Close LightShift and disable its installed Worker before this test. No existing processes were terminated.'}
    if(Get-AppxPackage -Name $identity){throw "Package $identity already exists; refusing to replace it."}
    foreach($img in @($DarkWallpaper,$LightWallpaper)){if(!(Test-Path -LiteralPath $img -PathType Leaf)){throw "Missing image: $img"}}
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class LightShiftMsixNative {
    [ComImport,Guid("2e941141-7f97-4756-ba1d-9decde894a3d"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IActivation {
        [PreserveSig] int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string id,[MarshalAs(UnmanagedType.LPWStr)] string args,uint options,out uint pid);
    }
    [ComImport,Guid("B92B56A9-8B55-4E14-9A89-0199BBB6F93B"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IWallpaper {
        void SetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string monitor,[MarshalAs(UnmanagedType.LPWStr)] string path);
        void GetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string monitor,[MarshalAs(UnmanagedType.LPWStr)] out string path);
        void GetMonitorDevicePathAt(uint index,[MarshalAs(UnmanagedType.LPWStr)] out string monitor);
        void GetMonitorDevicePathCount(out uint count);
        void GetMonitorRECT([MarshalAs(UnmanagedType.LPWStr)] string monitor,out Rect rect);
        void SetBackgroundColor(uint color);
        void GetBackgroundColor(out uint color);
        void SetPosition(int position);
        void GetPosition(out int position);
        void SetSlideshow(IntPtr items);
        void GetSlideshow(out IntPtr items);
        void SetSlideshowOptions(uint options,uint tick);
        void GetSlideshowOptions(out uint options,out uint tick);
        void AdvanceSlideshow([MarshalAs(UnmanagedType.LPWStr)] string monitor,int direction);
        void GetStatus(out uint state);
        void Enable([MarshalAs(UnmanagedType.Bool)] bool enable);
    }
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int X,Y,R,B; }
    public sealed class Snapshot { public int Position; public uint Status; public string[] Monitors, Paths; }
    static IWallpaper Shell(){return (IWallpaper)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("C2CF3110-460E-4FC1-B9D0-8A1C0C9CC4BD")));}
    public static Snapshot Read(){
        var w=Shell();
        try{
            w.GetPosition(out int pos);w.GetStatus(out uint state);w.GetMonitorDevicePathCount(out uint count);
            var monitors=new List<string>();var paths=new List<string>();
            for(uint i=0;i<count;i++){w.GetMonitorDevicePathAt(i,out string m);w.GetWallpaper(m,out string p);monitors.Add(m);paths.Add(p);}
            return new Snapshot{Position=pos,Status=state,Monitors=monitors.ToArray(),Paths=paths.ToArray()};
        }finally{Marshal.ReleaseComObject(w);}
    }
    public static void Restore(Snapshot s){
        var w=Shell();try{w.SetPosition(s.Position);for(int i=0;i<s.Monitors.Length;i++)w.SetWallpaper(s.Monitors[i],s.Paths[i]);}finally{Marshal.ReleaseComObject(w);}
    }
    public static int Activate(string id,string args){
        object o=Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")));
        try{int hr=((IActivation)o).ActivateApplication(id,args,0,out uint pid);Marshal.ThrowExceptionForHR(hr);return (int)pid;}finally{Marshal.ReleaseComObject(o);}
    }
}
'@
    if(!$ProductionIdentity){
        $pre=Read-Wallpaper
        if(($pre.Status -band 2) -or $pre.Monitors.Length -eq 0 -or @($pre.Paths|Where-Object {![IO.File]::Exists($_)}).Count){
            throw 'Set a static existing picture as desktop background first; slideshow/solid-color restoration is intentionally not attempted.'
        }
    }
    New-Item -ItemType Directory -Path $work | Out-Null
    if(!$SourceRoot){
        $SourceRoot=Join-Path $work 'source'
        Run-Native git @('clone','https://github.com/Yizuka17/LightShift.git',$SourceRoot)
        Run-Native git @('-C',$SourceRoot,'checkout','--detach','f551a597e111fbc081881b943b049b3d04ebf276')
    }
    $SourceRoot=(Resolve-Path -LiteralPath $SourceRoot).Path
    Run-Native git @('-C',$SourceRoot,'rev-parse','HEAD')
    Run-Native dotnet @('run','--project',(Join-Path $SourceRoot 'Tests\LightShift.Tests.csproj'),'-c','Release')
    $kit=Get-ChildItem (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin') -Directory | Where-Object {$_.Name -match '^10\.\d+\.\d+\.\d+$' -and (Test-Path (Join-Path $_.FullName 'x64\makeappx.exe')) -and (Test-Path (Join-Path $_.FullName 'x64\makepri.exe')) -and (Test-Path (Join-Path $_.FullName 'x64\signtool.exe'))} | Sort-Object {[version]$_.Name} -Descending | Select-Object -First 1
    if(!$kit){throw 'Windows SDK MakeAppx/MakePri/SignTool required'}
    $makeappx=Join-Path $kit.FullName 'x64\makeappx.exe';$makepri=Join-Path $kit.FullName 'x64\makepri.exe';$signtool=Join-Path $kit.FullName 'x64\signtool.exe'
    $ui=Join-Path $work 'UI';$core=Join-Path $work 'Core';$sdkOut=Join-Path $work 'Packages'
    $assets=Join-Path $ui 'Assets';$shell=Join-Path $ui 'ShellAssets';$worker=Join-Path $ui 'Worker';$notices=Join-Path $ui 'Notices'
    foreach($dir in @($ui,$core,$assets,$shell,$worker,$notices,$sdkOut)){New-Item -ItemType Directory -Force $dir | Out-Null}
    Get-ChildItem (Join-Path $SourceRoot 'UI') -File | Where-Object {$_.Extension -in '.cs','.xaml','.manifest'} | Copy-Item -Destination $ui
    Get-ChildItem (Join-Path $SourceRoot 'Core') -File | Copy-Item -Destination $core
    Copy-Item (Join-Path $SourceRoot 'Packaging\LightShift.Packaged.csproj') (Join-Path $ui 'LightShift.csproj')
    Copy-Item (Join-Path $SourceRoot 'UI\Assets\AutoDarkModeIcon.ico') $assets
    Copy-Item (Join-Path $SourceRoot 'UI\Assets\*.png') $shell
    foreach($file in @('Packaging\ADM-LICENSE.txt','Packaging\ADM-REVISION.txt','Packaging\ADM-ICON-SOURCE.txt','THIRD-PARTY-NOTICES.md','LICENSE')){Copy-Item (Join-Path $SourceRoot $file) $notices}
    $manifest=[xml](Get-Content (Join-Path $SourceRoot 'Packaging\AppxManifest.xml') -Raw)
    $manifest.Package.Identity.Name=$identity
    $manifest.Package.Identity.Version=$version
    if(!$ProductionIdentity){$manifest.Package.Properties.DisplayName='LightShift Wallpaper Test';$manifest.Package.Applications.Application.VisualElements.DisplayName='LightShift Wallpaper Test'}
    $manifest.Package.Applications.Application.Executable='$targetnametoken$.exe'
    $manifest.Package.Applications.Application.EntryPoint='$targetentrypoint$'
    $manifest.Save((Join-Path $ui 'Package.appxmanifest'))
    Run-Native dotnet @('publish',(Join-Path $SourceRoot 'Worker\LightShift.Worker.csproj'),'-c','Release','-r','win-x64','--self-contained','true','-o',$worker)
    $vswhere=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $msbuild=@(& $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -find 'MSBuild\Current\Bin\amd64\MSBuild.exe')|Select-Object -First 1
    if(!$msbuild){throw 'Visual Studio MSBuild x64 with WinUI/MSIX tooling required.'}
    Run-Native $msbuild @((Join-Path $ui 'LightShift.csproj'),'/restore','/t:Build','/p:Configuration=Release','/p:Platform=x64','/p:RuntimeIdentifier=win-x64','/p:GenerateAppxPackageOnBuild=true','/p:UapAppxPackageBuildMode=SideloadOnly','/p:AppxBundle=Never','/p:AppxPackageSigningEnabled=false','/p:AppxAutoIncrementPackageRevision=false','/p:AppxSymbolPackageEnabled=false','/p:GenerateAppInstallerFile=false',('/p:AppxPackageDir='+$sdkOut.Replace('\','/')+'/'))
    $packages=@(Get-ChildItem $sdkOut -Recurse -File|Where-Object {$_.Extension -in '.msix','.appx' -and $_.FullName -notmatch '[\\/]Dependencies[\\/]'})
    if($packages.Count -ne 1){throw "Expected one SDK-generated package, got $($packages.Count)"}
    $candidate=Join-Path $report "LightShift_MSIX_Test_$version.msix"
    Copy-Item $packages[0].FullName $candidate
    $verify=Join-Path $work 'Verify'
    Run-Native $makeappx @('unpack','/p',$candidate,'/d',$verify,'/o')
    foreach($file in @('LightShift.exe','LightShift.dll','resources.pri','Worker\LightShift.Worker.exe','Worker\LightShift.Worker.dll')){if(!(Test-Path (Join-Path $verify $file))){throw "Missing packaged $file"}}
    $priDump=Join-Path $report 'resources.xml'
    Run-Native $makepri @('dump','/if',(Join-Path $verify 'resources.pri'),'/of',$priDump,'/dt','detailed','/o')
    $resourceXml=[IO.File]::ReadAllText($priDump)
    if($resourceXml -notmatch 'App\.xbf' -or $resourceXml -notmatch [regex]::Escape($identity)){throw 'Package app PRI resource map or App.xbf missing'}
    $cert=New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=LightShift' -CertStoreLocation Cert:\CurrentUser\My -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -NotAfter (Get-Date).AddDays(7)
    $cer=Join-Path $report 'LightShift-Test.cer'
    Export-Certificate -Cert $cert -FilePath $cer | Out-Null
    Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
    Run-Native $signtool @('sign','/fd','SHA256','/sha1',$cert.Thumbprint,$candidate)
    Add-AppxPackage -Path $candidate -ErrorAction Stop
    $pkg=Get-AppxPackage -Name $identity | Where-Object {$_.Version -eq [version]$version} | Select-Object -First 1
    if(!$pkg){throw 'Package not installed'}
    foreach($file in @('LightShift.exe','LightShift.dll','resources.pri','Worker\LightShift.Worker.exe')){
        if((Get-FileHash (Join-Path $verify $file)).Hash -ne (Get-FileHash (Join-Path $pkg.InstallLocation $file)).Hash){throw "Installed payload mismatch: $file"}
    }
    Write-Host "PASS: installed MSIX $($pkg.PackageFullName), SDK PRI and payload verified"
    $familyRoot=Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)"
    $cache=Join-Path $familyRoot 'LocalCache'
    $data=Join-Path $cache 'Local\LightShift'
    $smoke=Join-Path $data 'Smoke'
    $appId=$pkg.PackageFamilyName+'!App'
    for($i=1;$i -le $SmokeRounds;$i++){
        $existingLogs=@(Get-ChildItem $smoke -Filter startup.log -Recurse -ErrorAction SilentlyContinue | ForEach-Object FullName)
        $started=Get-Date
        $pidNew=[LightShiftMsixNative]::Activate($appId,'--smoke-test')
        $ownedUi=Get-Process -Id $pidNew
        try {
            Wait-Until {
                $ownedUi.Refresh()
                if($ownedUi.HasExited){throw 'Installed UI exited before SMOKE PASS'}
                $log=Get-ChildItem $smoke -Filter startup.log -Recurse -ErrorAction SilentlyContinue | Where-Object {$_.FullName -notin $existingLogs -and $_.LastWriteTime -ge $started.AddSeconds(-1)} | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if($log){
                    $body=Get-Content $log.FullName -Raw
                    if($body -match 'SMOKE FAIL'){Write-Host $body;throw 'Installed smoke FAILED'}
                    if($body -match 'SMOKE PASS'){Copy-Item $log.FullName (Join-Path $report "smoke-$i.log");Write-Host $body;return $true}
                }
                return $false
            } "MSIX smoke $i" 120
            Write-Host "PASS: installed isolated smoke round $i"
        }finally{Stop-OwnedUI}
        Wait-Until {!(Get-Process -Name 'LightShift.Worker' -ErrorAction SilentlyContinue)} 'isolated worker exit' 15
    }
    $oldWall=Read-Wallpaper
    if($oldWall.Monitors.Length -eq 0){throw 'No interactive desktop monitor available for real wallpaper test.'}
    if(!$ProductionIdentity -and (($oldWall.Status -band 2) -or @($oldWall.Paths|Where-Object {![IO.File]::Exists($_)}).Count)){throw 'Desktop changed to non-static background during build; live test aborted.'}
    $originalTheme=Theme-State;$originalCursor=Cursor-State
    $privatePhotos=Join-Path $cache 'LightShiftWallpapers'
    New-Item -ItemType Directory -Path $privatePhotos,$data -Force | Out-Null
    $darkCopy=Join-Path $privatePhotos ('dark'+[IO.Path]::GetExtension($DarkWallpaper))
    $lightCopy=Join-Path $privatePhotos ('light'+[IO.Path]::GetExtension($LightWallpaper))
    Copy-Item -LiteralPath $DarkWallpaper -Destination $darkCopy
    Copy-Item -LiteralPath $LightWallpaper -Destination $lightCopy
    if((Get-FileHash $darkCopy).Hash -ne (Get-FileHash $DarkWallpaper).Hash -or (Get-FileHash $lightCopy).Hash -ne (Get-FileHash $LightWallpaper).Hash){throw 'Imported photo bytes differed'}
    $settingsFile=Join-Path $data 'settings.json'
    $settings=[ordered]@{Enabled=$true;Schedule=1;Latitude=$null;Longitude=$null;WindowsTheme=0;AppsTheme=0;CursorMode=0;WallpaperMode=1;LightWallpaper=$lightCopy;DarkWallpaper=$darkCopy;WallpaperPosition=4;LightCursor='';DarkCursor='';StartAtLogin=$false}
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name SystemUsesLightTheme -Type DWord -Value 1
    Save-TestSettings $settings
    $liveStarted=$true
    $pidNew=[LightShiftMsixNative]::Activate($appId,'')
    $ownedUi=Get-Process -Id $pidNew
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $eventName="Local\LightShift.$sid.Reload"
    Wait-Until { try {$script:event=[Threading.EventWaitHandle]::OpenExisting($eventName);return $true} catch{return $false} } 'packaged Worker reload event' 30
    $workers=@(Get-Process -Name LightShift.Worker -ErrorAction SilentlyContinue)
    if($workers.Count -ne 1){throw 'Expected exactly one test Worker'}
    $testWorkerId=$workers[0].Id
    Wait-Wallpaper $lightCopy 0 'initial light'
    Stop-OwnedUI
    for($i=1;$i -le $Rounds;$i++){Set-Phase $true $i;Start-Sleep -Milliseconds 350;Set-Phase $false $i;Start-Sleep -Milliseconds 350}
    Write-Host "LIVE PASS: $($Rounds*2) actual system-theme wallpaper transitions, Worker PID $testWorkerId unchanged"
    # Real cursor verification, on the disposable Windows CI desktop only.
    # Read installed cursor schemes without expanding registry strings until checking files.
    # CI Windows Server images may contain .cur files but no registered schemes.
    # Register two explicit test schemes from actual system cursor files in this disposable runner.
    $files=@(Get-ChildItem "$env:WINDIR\Cursors" -Filter '*.cur' -File -Force | Sort-Object Name)
    if($files.Count -lt 2){throw 'No two physical .cur files on this runner'}
    $cursorDir=Join-Path $env:RUNNER_TEMP 'LightShiftCursorFixtures'
    New-Item -ItemType Directory -Path $cursorDir -Force | Out-Null
    $a=@{Name='LightShift CI Light';Arrow=$files[0].FullName}
    $b=@{Name='LightShift CI Dark';Arrow=$files[1].FullName}
    $schemeKey='HKCU:\Control Panel\Cursors\Schemes'
    New-Item -Path $schemeKey -Force | Out-Null
    foreach($scheme in @($a,$b)){
        $values=(@($scheme.Arrow)*17) -join ','
        New-ItemProperty -Path $schemeKey -Name $scheme.Name -PropertyType String -Value $values -Force|Out-Null
        Write-Host "Registered temporary CI scheme: $($scheme.Name): $($scheme.Arrow)"
    }
    $themeKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $settings.WallpaperMode=1;$settings.CursorMode=1;$settings.LightCursor=$a.Name;$settings.DarkCursor=$b.Name;$settings.Latitude=$null;$settings.Longitude=$null
    Save-TestSettings $settings;$null=$event.Set()
    function Wait-Cursor($scheme,$label){
        $sw=[Diagnostics.Stopwatch]::StartNew()
        Wait-Until {
            $k=Get-Item 'HKCU:\Control Panel\Cursors'
            ($k.GetValue('') -eq $scheme.Name) -and ([Environment]::ExpandEnvironmentVariables([string]$k.GetValue('Arrow')) -eq $scheme.Arrow)
        } $label 15
        if(!(Get-Process -Id $testWorkerId -ErrorAction SilentlyContinue)){throw 'Cursor worker restarted'}
        Write-Host "PASS: ${label}: $($scheme.Name), $($sw.ElapsedMilliseconds) ms"
    }
    for($i=1;$i -le 3;$i++){
        Set-ItemProperty $themeKey -Name SystemUsesLightTheme -Type DWord -Value 0
        Wait-Cursor $b "system dark $i, real cursor scheme";Wait-Wallpaper $darkCopy $i "system dark; both assets"
        Set-ItemProperty $themeKey -Name AppsUseLightTheme -Type DWord -Value 1
        Start-Sleep -Milliseconds 600
        Wait-Cursor $b "apps light only $i, cursor stays dark";Wait-Wallpaper $darkCopy $i "apps light only; wallpaper stays dark"
        Set-ItemProperty $themeKey -Name SystemUsesLightTheme -Type DWord -Value 1
        Wait-Cursor $a "system light $i, real cursor scheme";Wait-Wallpaper $lightCopy $i "system light; both assets"
        Set-ItemProperty $themeKey -Name AppsUseLightTheme -Type DWord -Value 0
        Start-Sleep -Milliseconds 600
        Wait-Cursor $a "apps dark only $i, cursor stays light";Wait-Wallpaper $lightCopy $i "apps dark only; wallpaper stays light"
    }
    $settings.CursorMode=4;$settings.WallpaperMode=4;Save-TestSettings $settings;$null=$event.Set()
    Wait-Cursor $b 'reverse follows system light';Wait-Wallpaper $darkCopy 4 'reverse follows system light'
    Set-ItemProperty $themeKey -Name SystemUsesLightTheme -Type DWord -Value 0
    Wait-Cursor $a 'reverse follows system dark';Wait-Wallpaper $lightCopy 4 'reverse follows system dark'
    $wlog=Get-Content (Join-Path $data 'worker.log') -Raw
    if($wlog -notmatch 'wake=system theme notification'){throw 'No native theme registry watch wake recorded'}
    Write-Host 'PASS: observed actual Windows theme registry notification, both assets without clock or location, app theme independent'
    Write-Host 'ALL PASS'
} catch {
    Write-Host "FAIL: $_"
    if($pkg){Get-WinEvent -FilterHashtable @{LogName='Application';StartTime=(Get-Date).AddMinutes(-10)} -ErrorAction SilentlyContinue | Where-Object {$_.Message -match 'LightShift'} | Select-Object -First 5 | Format-List TimeCreated,ProviderName,Message}
    throw
} finally {
    try {
        if($liveStarted -and $settingsFile -and (Test-Path $settingsFile)){
            $settings.Enabled=$false;Save-TestSettings $settings
            if($event){$null=$event.Set()}
            if($testWorkerId){Wait-Until {!(Get-Process -Id $testWorkerId -ErrorAction SilentlyContinue)} 'test Worker stopped' 20}
        }
    } catch {Write-Warning "Worker cleanup: $_";if($testWorkerId){Stop-Process -Id $testWorkerId -ErrorAction SilentlyContinue}}
    if($event){$event.Dispose()}
    try{Stop-OwnedUI}catch{Write-Warning $_}
    if($pkg){
        try { if($data -and (Test-Path (Join-Path $data 'worker.log'))){Copy-Item (Join-Path $data 'worker.log') (Join-Path $report 'worker.log')} } catch {Write-Warning $_}
        if($liveStarted -and $oldWall -and !$ProductionIdentity){try{[LightShiftMsixNative]::Restore($oldWall);Write-Host 'PASS: original wallpaper restored'}catch{Write-Warning "Wallpaper restore failed: $_"}}
        try{Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop}catch{Write-Warning "Package cleanup: $_"}
    }
    if($cert){
        foreach($certPath in @("Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)","Cert:\CurrentUser\My\$($cert.Thumbprint)")){try{if(Test-Path $certPath){Remove-Item $certPath -Force}}catch{Write-Warning "Certificate cleanup: $_"}}
    }
    Write-Host "Test report: $report"
    Stop-Transcript | Out-Null
}
