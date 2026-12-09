[CmdletBinding()]
param(
    [ValidateSet('x64','ARM64')][string]$Platform='x64',
    [string]$CertificateThumbprint,
    [switch]$InstallAndTest,
    [switch]$TestCandidate
)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$arch=$Platform.ToLowerInvariant()
$version='0.2.15.0'
$rid="win-$arch"
$dest=Join-Path $root 'dist\msix'
$candidateDir=Join-Path $dest 'candidate'
$candidate=Join-Path $candidateDir "LightShift_${version}_${arch}.msix"
$final=Join-Path $dest "LightShift_${version}_${arch}.msix"
$work=Join-Path $root "dist\.native-msix-$arch"
$kitRoot=Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$kit=Get-ChildItem $kitRoot -Directory | Where-Object {
    $_.Name -match '^10\.\d+\.\d+\.\d+$' -and
    (Test-Path (Join-Path $_.FullName 'x64\makeappx.exe')) -and
    (Test-Path (Join-Path $_.FullName 'x64\makepri.exe')) -and
    (Test-Path (Join-Path $_.FullName 'x64\signtool.exe'))
} | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if(!$kit){throw 'Windows SDK with MakeAppx, MakePri and SignTool required.'}
$makeappx=Join-Path $kit.FullName 'x64\makeappx.exe'
$makepri=Join-Path $kit.FullName 'x64\makepri.exe'
$signtool=Join-Path $kit.FullName 'x64\signtool.exe'
function Run-Native([string]$Tool,[string[]]$Arguments){
    & $Tool @Arguments
    if($LASTEXITCODE -ne 0){throw "$Tool failed (exit $LASTEXITCODE). See preceding output."}
}
function Verify-Package([string]$File){
    if(!(Test-Path -LiteralPath $File)){throw "Missing package: $File"}
    $verify=Join-Path $work 'verify'
    if(Test-Path $verify){Remove-Item -LiteralPath $verify -Recurse -Force}
    New-Item -ItemType Directory -Force $verify | Out-Null
    Run-Native $makeappx @('unpack','/p',$File,'/d',$verify,'/o')
    $manifest=New-Object System.Xml.XmlDocument
    $manifest.Load((Join-Path $verify 'AppxManifest.xml'))
    $id=$manifest.Package.Identity
    if($id.Name -ne 'LightShift.Desktop' -or $id.Publisher -ne 'CN=LightShift' -or $id.Version -ne $version -or $id.ProcessorArchitecture -ne $arch){throw "Unexpected package identity: $($id.OuterXml)"}
    $excluded=@($manifest.SelectNodes("//*[local-name()='ExcludedKey']") | ForEach-Object {$_.InnerText})
    foreach($path in @(
        'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate',
        'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate',
        'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\Cache\DefaultAccount\$$windows.data.bluelightreduction.bluelightreductionstate',
        'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\Cache\DefaultAccount\$$windows.data.bluelightreduction.bluelightreductionstate\Current'
    )){if($excluded -notcontains $path){throw "Package missing Night Light registry exclusion: $path"}}
    $app=$manifest.SelectSingleNode("//*[local-name()='Application' and @Id='App']")
    if(!$app -or $app.Executable -ne 'LightShift.exe'){throw 'Missing UI application entry point.'}
    $startup=$manifest.SelectSingleNode("//*[local-name()='Extension' and @Category='windows.startupTask']")
    if(!$startup -or $startup.Executable -ne 'Worker\LightShift.Worker.exe'){throw 'Missing Worker startup task executable declaration.'}
    foreach($required in @('LightShift.exe','LightShift.dll','resources.pri','Worker\LightShift.Worker.exe','Worker\LightShift.Worker.dll','Worker\LightShift.Worker.runtimeconfig.json','Assets\AutoDarkModeIcon.ico','ShellAssets\StoreLogo.png','ShellAssets\Square150x150Logo.png','ShellAssets\Square44x44Logo.png')){
        if(!(Test-Path -LiteralPath (Join-Path $verify $required))){throw "SDK package missing $required"}
    }
    $dump=Join-Path $work 'package-resources.xml'
    Run-Native $makepri @('dump','/if',(Join-Path $verify 'resources.pri'),'/of',$dump,'/dt','detailed','/o')
    $dumpText=[IO.File]::ReadAllText($dump)
    $index=New-Object System.Xml.XmlDocument
    $index.Load($dump)
    $map=@($index.SelectNodes("//*[local-name()='ResourceMap']") | Where-Object {$_.GetAttribute('name') -eq 'LightShift.Desktop'})
    if($map.Count -eq 0){throw 'Package PRI lacks the LightShift.Desktop resource map. Inspect package-resources.xml.'}
    if($dumpText.IndexOf('App.xbf',[StringComparison]::OrdinalIgnoreCase) -lt 0){throw 'Package PRI lacks App.xbf; refusing to ship a shell-only resource index.'}
    Add-Type -AssemblyName System.Drawing
    foreach($size in @(16,20,24,30,32,36,40,44,48,60,64,72,80,96,256)){
        foreach($form in @('unplated','lightunplated')){
            $name="Square44x44Logo.targetsize-${size}_altform-$form.png"
            $path=Join-Path $verify "ShellAssets\$name"
            if(!(Test-Path -LiteralPath $path)){throw "Missing packaged icon $name"}
            if($dumpText.IndexOf($name,[StringComparison]::OrdinalIgnoreCase) -lt 0){throw "Package PRI does not index $name"}
            $image=[System.Drawing.Bitmap]::new($path)
            try{
                $alpha=$false
                if($image.Width -ne $size -or $image.Height -ne $size){throw "Wrong icon dimensions: $name"}
                for($y=0;$y -lt $size -and !$alpha;$y++){for($x=0;$x -lt $size;$x++){if($image.GetPixel($x,$y).A -eq 0){$alpha=$true;break}}}
                if(!$alpha){throw "Packaged icon is opaque: $name"}
            }finally{$image.Dispose()}
        }
    }
    Write-Host 'PASS: package identity, app resource map, App.xbf, worker payload, startup entry and all 28 transparent unplated icon variants.'
    Write-Host "PRI dump: $dump"
}
function Find-MSBuild {
    $cmd=Get-Command msbuild.exe -ErrorAction SilentlyContinue
    if($cmd){return $cmd.Source}
    $vswhere=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if(Test-Path -LiteralPath $vswhere){
        $found=@(& $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -find 'MSBuild\Current\Bin\amd64\MSBuild.exe')
        if($found.Count -gt 0){return $found[0]}
        $found=@(& $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -find 'MSBuild\Current\Bin\MSBuild.exe')
        if($found.Count -gt 0){return $found[0]}
    }
    return $null
}
New-Item -ItemType Directory -Force $candidateDir | Out-Null
if(!$TestCandidate){
    # Do not publish a stale final package after a failed rebuild.
    foreach($old in @($final,$candidate)){if(Test-Path -LiteralPath $old){Remove-Item -LiteralPath $old -Force}}
    Run-Native 'dotnet' @('run','--project',(Join-Path $root 'Tests\LightShift.Tests.csproj'),'-c','Release')
    & (Join-Path $root 'Packaging\Get-AdmAssets.ps1')
    if(Test-Path -LiteralPath $work){Remove-Item -LiteralPath $work -Recurse -Force}
    $ui=Join-Path $work 'UI'
    $core=Join-Path $work 'Core'
    $assets=Join-Path $ui 'Assets'
    $shell=Join-Path $ui 'ShellAssets'
    $worker=Join-Path $ui 'Worker'
    $notices=Join-Path $ui 'Notices'
    $sdkOut=Join-Path $work 'Packages'
    foreach($dir in @($ui,$core,$assets,$shell,$worker,$notices,$sdkOut)){New-Item -ItemType Directory -Force $dir|Out-Null}
    # Fresh native MSIX project. Never alter the tested unpackaged project/output.
    Get-ChildItem -LiteralPath (Join-Path $root 'UI') -File | Where-Object {$_.Extension -in '.cs','.xaml','.manifest'} | Copy-Item -Destination $ui
    Get-ChildItem -LiteralPath (Join-Path $root 'Core') -File | Copy-Item -Destination $core
    Copy-Item (Join-Path $root 'Packaging\LightShift.Packaged.csproj') (Join-Path $ui 'LightShift.csproj')
    Copy-Item (Join-Path $root 'UI\Assets\AutoDarkModeIcon.ico') $assets
    Copy-Item (Join-Path $root 'UI\Assets\*.png') $shell
    foreach($file in @('Packaging\ADM-LICENSE.txt','Packaging\ADM-REVISION.txt','Packaging\ADM-ICON-SOURCE.txt','THIRD-PARTY-NOTICES.md','LICENSE')){Copy-Item (Join-Path $root $file) $notices}
    $manifest=New-Object System.Xml.XmlDocument
    $manifest.Load((Join-Path $root 'Packaging\AppxManifest.xml'))
    $manifest.Package.Identity.ProcessorArchitecture=$arch
    $manifest.Package.Identity.Version=$version
    # Standard SDK manifest tokens resolve to the main application executable and entry point.
    $manifest.Package.Applications.Application.Executable='$targetnametoken$.exe'
    $manifest.Package.Applications.Application.EntryPoint='$targetentrypoint$'
    $manifest.Save((Join-Path $ui 'Package.appxmanifest'))
    Run-Native 'dotnet' @('publish',(Join-Path $root 'Worker\LightShift.Worker.csproj'),'-c','Release','-r',$rid,'--self-contained','true','-o',$worker)
    if(!(Test-Path (Join-Path $worker 'LightShift.Worker.exe'))){throw 'Worker publish missing executable.'}
    $project=Join-Path $ui 'LightShift.csproj'
    $argsBuild=@($project,'/restore','/t:Build','/p:Configuration=Release',"/p:Platform=$Platform","/p:RuntimeIdentifier=$rid",'/p:GenerateAppxPackageOnBuild=true','/p:UapAppxPackageBuildMode=SideloadOnly','/p:AppxBundle=Never','/p:AppxPackageSigningEnabled=false','/p:AppxAutoIncrementPackageRevision=false','/p:AppxSymbolPackageEnabled=false','/p:GenerateAppInstallerFile=false',('/p:AppxPackageDir='+($sdkOut.Replace('\','/'))+'/'),('/bl:'+(Join-Path $work 'native-msix.binlog')))
    $msbuild=Find-MSBuild
    if($msbuild){Write-Host "Native packaging MSBuild: $msbuild";Run-Native $msbuild $argsBuild}
    else{Write-Warning 'Visual Studio MSBuild not found. Trying dotnet msbuild; if SDK packaging tasks fail, install VS Build Tools with WinUI/MSIX and Windows SDK components.';Run-Native 'dotnet' (@('msbuild')+$argsBuild)}
    $packages=@(Get-ChildItem -LiteralPath $sdkOut -Recurse -File | Where-Object {$_.Extension -in '.msix','.appx' -and $_.FullName -notmatch '[\\/]Dependencies[\\/]'})
    if($packages.Count -ne 1){$packages|ForEach-Object{Write-Host $_.FullName};throw "Expected one SDK-generated main package; found $($packages.Count)."}
    # Verify SDK output as-built. No manual MakePri new, no replacement of the SDK PRI.
    Verify-Package $packages[0].FullName
    Copy-Item -LiteralPath $packages[0].FullName -Destination $candidate -Force
    if($CertificateThumbprint){$cert=Get-Item "Cert:\CurrentUser\My\$CertificateThumbprint"}else{
        $cert=Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.Subject -eq 'CN=LightShift' -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date).AddDays(7) -and ($_.EnhancedKeyUsageList.ObjectId -contains '1.3.6.1.5.5.7.3.3') } | Sort-Object NotAfter -Descending | Select-Object -First 1
        if(!$cert){$cert=New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=LightShift' -CertStoreLocation Cert:\CurrentUser\My -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(3)}
    }
    if($cert.Subject -ne 'CN=LightShift' -or !$cert.HasPrivateKey){throw 'Signing certificate must have subject CN=LightShift and a private key.'}
    Run-Native $signtool @('sign','/fd','SHA256','/sha1',$cert.Thumbprint,$candidate)
    Export-Certificate -Cert $cert -FilePath (Join-Path $dest 'LightShift.cer') -Force|Out-Null
    Write-Host "Signed candidate: $candidate"
}else{
    Verify-Package $candidate
    $InstallAndTest=$true
}
if(!$InstallAndTest){
    Write-Host 'NOT runtime-verified. To install this exact candidate and run packaged smoke: .\build-msix.ps1 -TestCandidate'
    exit 0
}
if(Test-Path -LiteralPath $final){Remove-Item -LiteralPath $final -Force}
if(Get-Process -Name 'LightShift','LightShift.Worker' -ErrorAction SilentlyContinue){throw 'Close existing LightShift UI and Worker before upgrading. The script will not terminate unrelated running instances.'}
$prior=Get-AppxPackage -Name LightShift.Desktop | Sort-Object Version -Descending | Select-Object -First 1
if($prior -and [version]$prior.Version -gt [version]$version){throw "Newer package already installed: $($prior.PackageFullName)"}
try{Add-AppxPackage -Path $candidate -ErrorAction Stop}catch{throw "Candidate install failed. Check certificate trust and dependencies; original error: $_"}
$pkg=Get-AppxPackage -Name LightShift.Desktop|Where-Object {$_.Version -eq [version]$version -and $_.Architecture.ToString().ToLowerInvariant() -eq $arch}|Select-Object -First 1
if(!$pkg){throw "Expected candidate package $version ($arch) not installed."}
# Verify that the installed main PRI and EXE are the same files from the candidate.
foreach($name in @('resources.pri','LightShift.exe','LightShift.dll','Worker\LightShift.Worker.exe')){
    $expected=Get-FileHash -LiteralPath (Join-Path (Join-Path $work 'verify') $name) -Algorithm SHA256
    $actual=Get-FileHash -LiteralPath (Join-Path $pkg.InstallLocation $name) -Algorithm SHA256
    if($expected.Hash -ne $actual.Hash){throw "Installed payload mismatch: $name"}
}
Write-Host "Testing installed package $($pkg.PackageFullName)"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'regression-smoke.ps1') -Platform $Platform -Installed
if($LASTEXITCODE -ne 0){throw 'Installed regression failed. Candidate remains installed for diagnostics; no verified MSIX promoted. See dist\test-reports.'}
Copy-Item -LiteralPath $candidate -Destination $final -Force
Write-Host "VERIFIED (packaged isolated smoke): $final"
Write-Host 'Real system writes, location permission, login startup, physical sleep/wake, and visual shell icon appearance still require live checks.'
