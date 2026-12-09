[CmdletBinding()]
param(
    [ValidateSet('x64','ARM64')][string]$Platform='x64',
    [switch]$SkipBuild,[switch]$Installed,[switch]$ExistingBinary,[switch]$SafeUi,
    [ValidateRange(20,300)][int]$TimeoutSeconds=120,
    [ValidateRange(5,120)][int]$StableSeconds=15,
    [switch]$NoScreenshot
)
$ErrorActionPreference='Stop'
$root=if(Test-Path (Join-Path $PSScriptRoot "UI")){$PSScriptRoot}else{Split-Path $PSScriptRoot -Parent}
$report=Join-Path $root ('dist\test-reports\'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,6))
New-Item -ItemType Directory -Force $report | Out-Null
$since=Get-Date
$process=$null;$owned=$false;$failed=$false;$transcript=$false;$pkg=$null
function Stage([string]$msg){Write-Host ('[{0:HH:mm:ss}] {1}' -f (Get-Date),$msg)}
function Snapshot {
    if($NoScreenshot -or !$process){return}
    try{
        $process.Refresh();if($process.HasExited -or !$process.MainWindowHandle){return}
        $r=New-Object LightShiftSmokeNative+RECT
        if(![LightShiftSmokeNative]::GetWindowRect($process.MainWindowHandle,[ref]$r)){return}
        $w=$r.Right-$r.Left;$h=$r.Bottom-$r.Top
        if($w -lt 1 -or $h -lt 1 -or $w -gt 10000 -or $h -gt 10000){return}
        Add-Type -AssemblyName System.Drawing
        $bmp=New-Object System.Drawing.Bitmap($w,$h);$g=[System.Drawing.Graphics]::FromImage($bmp)
        try{$g.CopyFromScreen($r.Left,$r.Top,0,0,$bmp.Size);$bmp.Save((Join-Path $report 'window.png'),[System.Drawing.Imaging.ImageFormat]::Png)}finally{$g.Dispose();$bmp.Dispose()}
    }catch{Stage ('Screenshot unavailable: '+$_.Exception.Message)}
}
function Collect-Logs {
    $roots=@("$env:LOCALAPPDATA\LightShift")
    if($pkg){$roots+=@("$env:LOCALAPPDATA\Packages\$($pkg.PackageFamilyName)\LocalCache\Local\LightShift","$env:LOCALAPPDATA\Packages\$($pkg.PackageFamilyName)\LocalState\LightShift")}
    $i=0
    foreach($folder in ($roots|Select-Object -Unique)){
        if(!(Test-Path $folder)){continue}
        $logs=@(Get-Item (Join-Path $folder 'startup.log') -ErrorAction SilentlyContinue)
        $smoke=Join-Path $folder 'Smoke'
        if(Test-Path $smoke){$logs+=@(Get-ChildItem $smoke -Filter startup.log -Recurse -File -ErrorAction SilentlyContinue|Where-Object {$_.LastWriteTime -ge $since.AddSeconds(-3)})}
        foreach($log in $logs){if(!$log -or $log.LastWriteTime -lt $since.AddSeconds(-3)){continue};$i++;Copy-Item $log.FullName (Join-Path $report "startup-$i.log") -Force; if($log.DirectoryName -like "*\Smoke\*"){foreach($f in @('status.txt','decision.json')){$item=Join-Path $log.DirectoryName $f;if(Test-Path $item){Copy-Item $item (Join-Path $report "smoke-$i-$f") -Force}}};Stage "Collected $($log.FullName)"}
    }
    foreach($name in @('Application','Microsoft-Windows-AppModel-Runtime/Admin','Microsoft-Windows-AppXDeploymentServer/Operational')){
        $filename=($name -replace '[^A-Za-z0-9-]','_')+'.log'
        try{Get-WinEvent -FilterHashtable @{LogName=$name;StartTime=$since.AddSeconds(-2)} -ErrorAction Stop | Where-Object {$_.Message -match 'LightShift'} | Format-List TimeCreated,Id,ProviderName,LevelDisplayName,Message | Out-File (Join-Path $report $filename) -Encoding utf8 -Width 240}catch{if($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*'){ 'No matching events.' | Out-File (Join-Path $report $filename) -Encoding utf8 }else{$_|Out-String|Out-File (Join-Path $report $filename) -Encoding utf8}}
    }
}
try{
    Start-Transcript -Path (Join-Path $report 'transcript.txt') -Force | Out-Null;$transcript=$true
    Stage "OS: $([Environment]::OSVersion.VersionString) | PS: $($PSVersionTable.PSVersion) | Platform: $Platform"
    if(!$Installed -and !$SkipBuild -and !$ExistingBinary){
        Stage 'Build + core tests'; & (Join-Path $root 'build.ps1') -Platform $Platform
    }
    if($SkipBuild -and !$ExistingBinary -and !$Installed){Stage 'Core tests (reuse UI/worker binaries)'; & dotnet run --project (Join-Path $root 'Tests\LightShift.Tests.csproj') -c Release; if($LASTEXITCODE -ne 0){throw 'Core tests failed'}}
    if($ExistingBinary){Stage 'Existing binary mode: no in-app functional tests; normal app startup may use your existing settings.'}
    if(Get-Process -Name LightShift -ErrorAction SilentlyContinue){throw 'Close all LightShift UI windows/processes before testing; the script will not terminate unrelated instances.'}
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LightShiftSmokeNative {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out RECT rect);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [ComImport,Guid("2e941141-7f97-4756-ba1d-9decde894a3d"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IApplicationActivationManager {
        [PreserveSig] int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string app,[MarshalAs(UnmanagedType.LPWStr)] string args,uint options,out uint pid);
    }
    public static int Activate(string app,string args) {
        var o=Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")));
        try{uint pid;int hr=((IApplicationActivationManager)o).ActivateApplication(app,args,0,out pid);Marshal.ThrowExceptionForHR(hr);return (int)pid;}
        finally{Marshal.ReleaseComObject(o);}
    }
}
'@
    $launchArgs=if($ExistingBinary){''}else{'--smoke-test'}
    if($SafeUi){$launchArgs=($launchArgs+' --safe-ui').Trim()}
    if($Installed){
        $pkg=Get-AppxPackage -Name LightShift.Desktop | Sort-Object Version -Descending | Select-Object -First 1
        if(!$pkg){throw 'LightShift.Desktop not installed.'}
        Stage "Installed package: $($pkg.PackageFullName)"
        $pidNew=[LightShiftSmokeNative]::Activate(($pkg.PackageFamilyName+'!App'),$launchArgs)
        $process=Get-Process -Id $pidNew -ErrorAction Stop;$owned=$true
    }else{
        $exe=Join-Path $root ('dist\win-'+$Platform.ToLowerInvariant()+'\LightShift.exe')
        if(!(Test-Path $exe)){throw "Missing executable: $exe"}
        Stage "Launching $exe"
        if($launchArgs){$process=Start-Process -FilePath $exe -ArgumentList $launchArgs -WorkingDirectory (Split-Path $exe) -PassThru}else{$process=Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru}
        $owned=$true
    }
    Stage "PID $($process.Id)"
    # Acquire the process handle before exit so ExitCode can be retrieved.
    try{$null=$process.Handle}catch{Stage ('Cannot open process handle: '+$_.Exception.Message)}
    $binaryRoot=if($Installed){$pkg.InstallLocation}else{Split-Path $exe}
    try{
        Get-ChildItem -LiteralPath $binaryRoot -File | Where-Object {$_.Extension -in '.pri','.xbf' -or $_.Name -in 'Microsoft.UI.Xaml.dll','Microsoft.WinUI.dll','Microsoft.WindowsAppRuntime.Bootstrap.dll','LightShift.exe'} | ForEach-Object { [pscustomobject]@{Name=$_.Name;Length=$_.Length;Version=$_.VersionInfo.FileVersion;SHA256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash} } | Format-Table -AutoSize | Out-String -Width 220 | Set-Content (Join-Path $report 'publish-inventory.txt') -Encoding utf8
    }catch{Stage ('Publish inventory unavailable: '+$_.Exception.Message)}
    $deadline=(Get-Date).AddSeconds($TimeoutSeconds);$stableSince=$null;$lastTitle='';$uiaOk=$false;$verified=$false
    while((Get-Date) -lt $deadline){
        $process.Refresh()
        if($process.HasExited){
            $code=$null
            try{$code=$process.ExitCode}catch{}
            if($null -eq $code){throw 'Process exited early. ExitCode unavailable; inspect Application Error/WER events.'}
            $hex='{0:X8}' -f [int]$code
            throw "Process crashed/exited early. ExitCode=$code (0x$hex)"
        }
        $title=$process.MainWindowTitle
        if($title -ne $lastTitle){Stage "Window title: $title";$lastTitle=$title}
        if($title -match 'startup error|SMOKE FAIL'){Snapshot;throw "UI reported failure: $title"}
        if($process.MainWindowHandle -ne [IntPtr]::Zero -and [LightShiftSmokeNative]::IsWindowVisible($process.MainWindowHandle) -and $process.Responding){
            if(!$uiaOk -and ($ExistingBinary -or $title -match 'SMOKE PASS')){
                try{
                    $window=[System.Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
                    $nodes=$window.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)
                    $names=@(foreach($node in $nodes){try{if(!$node.Current.IsOffscreen -and $node.Current.Name){$node.Current.Name}}catch{}})
                    $names|Out-File (Join-Path $report 'uia-visible-names.txt') -Encoding utf8
                    # Visible expected controls, not just a nonzero HWND or crash dialog.
                    $uiaOk=($names -contains '时间') -and ($names -contains '个性化') -and (@($names|Where-Object {$_ -match '自动切换|开机自启动|保存并应用'}).Count -ge 1)
                    if($uiaOk){Stage 'PASS: UI Automation sees expected visible controls';Snapshot}
                }catch{Stage ('UIA retry: '+$_.Exception.Message)}
            }
            if($uiaOk -and ($ExistingBinary -or $title -match 'SMOKE PASS')){
                if(!$stableSince){$stableSince=Get-Date;Stage "Keeping UI alive for $StableSeconds seconds"}
                if(((Get-Date)-$stableSince).TotalSeconds -ge $StableSeconds){Stage 'PASS: live UI remained responsive';$verified=$true;break}
            }else{$stableSince=$null}
        }else{$stableSince=$null}
        Start-Sleep -Milliseconds 350
    }
    if(!$verified){Snapshot;throw 'Timeout: no verified responsive UI / self-test PASS.'}
    if($ExistingBinary){Stage 'SKIP: in-app functional tests, older executable.'}else{Stage 'PASS: in-app isolated UI + worker regression.'}
    Stage 'SKIP: live location consent, Windows Night Light CloudStore watcher, actual theme/cursor writes, real startup registration and physical sleep/wake. See TESTING.md.'
    Stage 'REGRESSION PASS'
}catch{$failed=$true;Stage ('REGRESSION FAIL: '+($_|Out-String));Snapshot}
finally{
    if($owned -and $process){try{if(!$process.HasExited){[void]$process.CloseMainWindow();if(!$process.WaitForExit(3000)){$process.Kill();[void]$process.WaitForExit(3000)}}}catch{Stage ('Cleanup: '+$_.Exception.Message)}}
    # Give WER a brief opportunity to finish recording application failures.
    if($failed){Start-Sleep -Seconds 2}
    Collect-Logs
    if($failed){
        foreach($log in @(Get-ChildItem -LiteralPath $report -Filter 'startup-*.log' -File -ErrorAction SilentlyContinue)){
            Stage "Last startup stages ($($log.Name)):";Get-Content -LiteralPath $log.FullName -Encoding UTF8 -Tail 30 | ForEach-Object {Write-Host $_}
        }
        $inventory=Join-Path $report 'publish-inventory.txt'
        if(Test-Path $inventory){Stage 'Published resource and runtime inventory:';Get-Content -LiteralPath $inventory | ForEach-Object {Write-Host $_}}
        $events=Join-Path $report 'Application.log'
        if(Test-Path $events){Stage 'Application event log:';Get-Content -LiteralPath $events -Tail 65 | ForEach-Object {Write-Host $_}}
    }
    if($transcript){Stop-Transcript | Out-Null}
    @{pass=(!$failed);existingBinary=[bool]$ExistingBinary;installed=[bool]$Installed;report=$report}|ConvertTo-Json|Set-Content (Join-Path $report 'result.json') -Encoding utf8
    Write-Host "Report: $report"
}
if($failed){exit 1}else{exit 0}
