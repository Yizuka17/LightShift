[CmdletBinding()]
param([string]$SettingsPath,[ValidateRange(15,180)][int]$TimeoutSeconds=45,[ValidateRange(10,300)][int]$IdleSeconds=60,[ValidateRange(30,300)][int]$LoginWaitSeconds=120,[switch]$AfterLogin,[switch]$SampleResume,[switch]$FreshLocation,[switch]$VisualChecks,[switch]$ManualNightLight,[switch]$NightLightOnly,[switch]$LocationOnly,[ValidateRange(60,300)][int]$LocationTimeoutSeconds=120,[ValidateRange(1,100)][int]$Rounds=5,[ValidateRange(0,60)][int]$RoundPauseSeconds=2,[ValidateRange(0,900)][int]$NightLightIdleSeconds=0)
$ErrorActionPreference='Stop'
if($NightLightIdleSeconds -gt 0 -and ($Rounds -lt 2 -or $LocationOnly -or $AfterLogin)){throw "-NightLightIdleSeconds requires at least two Night Light rounds."}
if($LocationOnly -and ($NightLightOnly -or $AfterLogin)){throw '-LocationOnly cannot be combined with -NightLightOnly or -AfterLogin.'}
$root=$PSScriptRoot
$report=Join-Path $root ('dist\test-reports\full-live-auto-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,6))
New-Item -ItemType Directory -Force $report|Out-Null
$results=New-Object 'System.Collections.Generic.List[object]'
$mutated=$false; $nightTouched=$false; $originalNight=$null; $initialBytes=$null; $initial=$null; $snapshot=$null
$themeKey='Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; $cursorKey='Control Panel\Cursors'
$themeNames=@('SystemUsesLightTheme','AppsUseLightTheme')
$cursorNames=@('','Scheme Source','Arrow','Help','AppStarting','Wait','Crosshair','IBeam','NWPen','No','SizeNS','SizeWE','SizeNWSE','SizeNESW','SizeAll','UpArrow','Hand','Pin','Person')
function Record([string]$name,[string]$result,[string]$detail){
    $results.Add([pscustomobject]@{test=$name;result=$result;detail=$detail;time=(Get-Date).ToString('o')})
    ConvertTo-Json -InputObject @($results.ToArray()) -Depth 8 | Set-Content -LiteralPath (Join-Path $report 'live-results.json') -Encoding UTF8
    Write-Host "$result : $name - $detail"
}
function Section([string]$name,[scriptblock]$action){try{& $action}catch{Record $name 'FAIL' $_.Exception.Message}}
function Workers { @(Get-Process -Name 'LightShift.Worker' -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq $sessionId}) }
function Uis { @(Get-Process -Name 'LightShift' -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq $sessionId}) }
function Config {Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8|ConvertFrom-Json}
function Probe {
    $raw=& dotnet $probeDll $SettingsPath
    if($LASTEXITCODE -ne 0){throw 'Live probe failed.'}
    $raw|Out-String|ConvertFrom-Json
}
function Match($p){
    ($null -ne $p.Dark -and $null -ne $p.Plan -and ($null -eq $p.Plan.Windows -or $p.Windows -eq $p.Plan.Windows) -and ($null -eq $p.Plan.Apps -or $p.Apps -eq $p.Plan.Apps) -and ([string]::IsNullOrEmpty($p.Plan.Cursor) -or $p.Cursor -eq $p.Plan.Cursor))
}
function Signal-Worker {
    $handle=$null
    if([Threading.EventWaitHandle]::TryOpenExisting($channel,[ref]$handle)){try{[void]$handle.Set();return $true}finally{$handle.Dispose()}}
    return $false
}
function Write-ConfigBytes([byte[]]$bytes){
    $tmp=$SettingsPath+'.live-'+[Guid]::NewGuid().ToString('N')+'.tmp';$bak=$tmp+'.bak'
    try{[IO.File]::WriteAllBytes($tmp,$bytes);[IO.File]::Replace($tmp,$SettingsPath,$bak)}finally{if(Test-Path -LiteralPath $tmp){Remove-Item -LiteralPath $tmp -Force};if(Test-Path -LiteralPath $bak){Remove-Item -LiteralPath $bak -Force}}
}
function Set-Config($cfg){
    $script:mutated=$true
    Write-ConfigBytes ([Text.UTF8Encoding]::new($false).GetBytes(($cfg|ConvertTo-Json -Depth 12)))
    [void](Signal-Worker)
}
function Wait-Workers([int]$count,[int]$seconds){
    $sw=[Diagnostics.Stopwatch]::StartNew()
    do{$w=@(Workers);if($w.Count -eq $count){return $true};Start-Sleep -Milliseconds 250}while($sw.Elapsed.TotalSeconds -lt $seconds)
    return $false
}
function Close-TestUi {
    foreach($u in @(Uis)){[void]$u.CloseMainWindow()}
    $sw=[Diagnostics.Stopwatch]::StartNew();while(@(Uis).Count -gt 0 -and $sw.Elapsed.TotalSeconds -lt 10){Start-Sleep -Milliseconds 250}
    if(@(Uis).Count -gt 0){throw 'LightShift UI did not close; close it before continuing.'}
}
function Open-TestUi {
    if(@(Uis).Count -gt 0){throw 'LightShift UI must be closed before activation.'}
    Start-Process explorer.exe "shell:AppsFolder\$($pkg.PackageFamilyName)!App"
    $sw=[Diagnostics.Stopwatch]::StartNew()
    do{foreach($u in @(Uis)){if($u.MainWindowHandle -ne [IntPtr]::Zero){return [System.Windows.Automation.AutomationElement]::FromHandle($u.MainWindowHandle)}};Start-Sleep -Milliseconds 300}while($sw.Elapsed.TotalSeconds -lt 20)
    throw 'Installed UI did not open.'
}
function Ensure-Worker {
    if(@(Workers).Count -eq 1){[void](Signal-Worker);return}
    if(@(Workers).Count -gt 1){throw 'Multiple workers in this session.'}
    try{[void](Open-TestUi);if(!(Wait-Workers 1 20)){throw 'Installed UI did not launch worker.'}}finally{Close-TestUi}
    [void](Signal-Worker)
}
function Observe([string]$name,[int]$mode,[bool]$targetRequired,[bool]$target,[Diagnostics.Stopwatch]$timer=$null){
    if($null -eq $timer){$timer=[Diagnostics.Stopwatch]::StartNew()};$last=$null;$stable=0
    while($timer.Elapsed.TotalSeconds -lt $TimeoutSeconds){
        $last=Probe
        if($last.Enabled -and $last.Schedule -eq $mode -and $last.WindowsMode -eq 1 -and $last.AppsMode -eq 4 -and $null -ne $last.Dark -and (!$targetRequired -or $last.Dark -eq $target) -and @(Workers).Count -eq 1 -and (Match $last)){
            $stable++;if($stable -ge 2){Record $name 'PASS' "Windows=$($last.Windows), Apps=$($last.Apps), cursor=$($last.Cursor); confirmed after $([math]::Round($timer.Elapsed.TotalMilliseconds))ms (includes observation overhead).";return $last}
        }else{$stable=0}
        Start-Sleep -Milliseconds 250
    }
    if($mode -eq 2){@{Probe=$last;Raw=@(Night-Raw)}|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $report ($name.Replace(' ','-')+'.timeout.json')) -Encoding UTF8}
    $status=Join-Path (Split-Path $SettingsPath) 'status.txt';$st=if(Test-Path $status){Get-Content $status -Raw -Encoding UTF8}else{'(missing)'}
    $workerLog=Join-Path (Split-Path $SettingsPath) 'worker.log'
    if(Test-Path -LiteralPath $workerLog){Copy-Item -LiteralPath $workerLog -Destination (Join-Path $report ($name.Replace(' ','-')+'.worker.log')) -Force;Write-Host ((Get-Content -LiteralPath $workerLog -Encoding UTF8 -Tail 12) -join "`n")}
    Record $name 'FAIL' "Last probe: $($last|ConvertTo-Json -Compress -Depth 6); Worker status: $st"
    return $null
}
# Functional success alone is not proof of event delivery. Require fresh, target-specific Worker evidence.
function Check-NightWake([string]$name,[bool]$target,[DateTimeOffset]$since,[bool]$functionalPass){
    if(!$functionalPass){Record $name 'FAIL' 'Functional transition did not complete.';return}
    $log=Join-Path (Split-Path $SettingsPath) 'worker.log'
    $old=$log+'.old'
    $lines=@(foreach($file in @($old,$log)){if(Test-Path -LiteralPath $file){Get-Content -LiteralPath $file -Encoding UTF8}})
    $matched=@(foreach($line in $lines){
        if($line -match '^([^ ]+) state changed: dark=(True|False); mode=NightLight; wake=(.+)$'){
            $stamp=[DateTimeOffset]::MinValue
            if([DateTimeOffset]::TryParse($Matches[1],[ref]$stamp) -and $stamp -ge $since -and [bool]::Parse($Matches[2]) -eq $target){[pscustomobject]@{Time=$stamp;Wake=$Matches[3];Line=$line}}
        }
    })
    $entry=$matched|Sort-Object Time|Select-Object -Last 1
    if(!$entry){Record $name 'FAIL' 'No fresh Worker state-change evidence.';return}
    if($entry.Wake -ne 'registry notification'){Record $name 'FAIL' ("Functional transition succeeded via "+$entry.Wake+"; "+$entry.Line);return}
    if([version]$pkg.Version -ge [version]'0.2.14.0'){
        # State change is logged before the cycle receipt; allow bounded log flush time.
        $policyEntry=$null;$sw=[Diagnostics.Stopwatch]::StartNew()
        do{
            $lines=@(foreach($file in @($old,$log)){if(Test-Path -LiteralPath $file){Get-Content -LiteralPath $file -Encoding UTF8}})
            $policyEntry=@(foreach($line in $lines){
                if($line -match '^([^ ]+) cycle: mode=NightLight; wake=registry notification; source=(modern|legacy); policy=healthy; waitMs=300000; outcome=reconciled; evalMs=\d+$'){
                    $stamp=[DateTimeOffset]::MinValue
                    if([DateTimeOffset]::TryParse($Matches[1],[ref]$stamp) -and $stamp -ge $entry.Time){$line}
                }
            })|Select-Object -First 1
            if(!$policyEntry){Start-Sleep -Milliseconds 150}
        }while(!$policyEntry -and $sw.Elapsed.TotalSeconds -lt 3)
        if(!$policyEntry){Record $name 'FAIL' ($entry.Line+'; missing healthy 300-second wait receipt');return}
        Record "$name wait policy" 'PASS' $policyEntry
    }
    Record $name 'PASS' $entry.Line
}
function Snapshot-Key([string]$path,[string[]]$names){
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($path)
    try{foreach($n in $names){$exists=$null -ne $key -and $key.GetValueNames() -contains $n;[pscustomobject]@{Path=$path;Name=$n;Exists=$exists;Kind=if($exists){[string]$key.GetValueKind($n)}else{''};Value=if($exists){$key.GetValue($n,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)}else{$null}}}}finally{if($key){$key.Dispose()}}
}
function Restore-Registry($items){
    foreach($i in $items){$key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($i.Path);try{if($i.Exists){$value=$i.Value;switch($i.Kind){'DWord'{$value=[int]$value};'QWord'{$value=[long]$value};'Binary'{$value=[byte[]]$value};'MultiString'{$value=[string[]]$value}};$key.SetValue([string]$i.Name,$value,[Microsoft.Win32.RegistryValueKind]$i.Kind)}else{$key.DeleteValue([string]$i.Name,$false)}}finally{$key.Dispose()}}
    if(![LightShiftLiveNative]::Refresh()){throw 'Registry restored, but Windows cursor refresh failed.'}
}
function Elements($element){$element.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)}
function Invoke-Element($e){
    $p=$null
    if($e.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$p)){$p.Invoke();return}
    if($e.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern,[ref]$p)){$p.Toggle();return}
    if($e.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern,[ref]$p)){$p.Select();return}
    throw 'Control has no supported automation pattern.'
}
function Find-UiControl($element,[string]$pattern,[int]$seconds=10){
    $sw=[Diagnostics.Stopwatch]::StartNew()
    do{foreach($e in (Elements $element)){try{if($e.Current.IsEnabled -and !$e.Current.IsOffscreen -and ($e.Current.Name -match $pattern -or $e.Current.AutomationId -match $pattern) -and ($e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -or $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::RadioButton)){return $e}}catch{}};Start-Sleep -Milliseconds 250}while($sw.Elapsed.TotalSeconds -lt $seconds)
    throw "UI control not found: $pattern"
}
function Read-LocationReceipt([string]$path){
    if(Test-Path -LiteralPath $path){try{return (Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json)}catch{}}
    return $null
}
function Focus-LocationUi([int]$uiPid){
    if([LightShiftLiveNative]::ForegroundPid() -eq $uiPid){return}
    $shell=New-Object -ComObject WScript.Shell
    try{[void]$shell.AppActivate($uiPid)}finally{[void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell)}
    $sw=[Diagnostics.Stopwatch]::StartNew()
    do{if([LightShiftLiveNative]::ForegroundPid() -eq $uiPid){return};Start-Sleep -Milliseconds 250}while($sw.Elapsed.TotalSeconds -lt 10)
    Write-Host 'Windows refused programmatic foreground activation. Click the LightShift window within 15 seconds.'
    $sw.Restart();do{if([LightShiftLiveNative]::ForegroundPid() -eq $uiPid){return};Start-Sleep -Milliseconds 250}while($sw.Elapsed.TotalSeconds -lt 15)
    throw 'LightShift is not in the foreground; Windows location authorization was not requested.'
}
# Use the actual Settings action button, never write CloudStore. Its action label is independent of our decoder.
$onAction='^(Turn on now|立即打开|立即开启|立即启用|立即打开夜间模式|立即开启夜间模式|现在打开|现在开启|现在启用)$'
$offAction='^(Turn off now|立即关闭|立即禁用|立即关闭夜间模式|现在关闭|现在禁用)$'
function Night-Control([int]$seconds=15){
    $sw=[Diagnostics.Stopwatch]::StartNew()
    do{
        $ids=@(Get-Process SystemSettings -ErrorAction SilentlyContinue|ForEach-Object {$_.Id})
        $windows=[System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children,[System.Windows.Automation.Condition]::TrueCondition)
        $nightCandidates=@();$inventory=@()
        foreach($win in $windows){try{
            if($win.Current.ProcessId -notin $ids -and $win.Current.Name -notmatch '^(设置|Settings)$'){continue}
            foreach($e in (Elements $win)){try{
                if($e.Current.ControlType -ne [System.Windows.Automation.ControlType]::Button -or $e.Current.IsOffscreen){continue}
                $name=$e.Current.Name;$id=$e.Current.AutomationId;$inventory+= "$name | $id"
                $on=($name -match $onAction) -or ($id -match '(?i)bluelight|nightlight' -and $name -match '^(Turn on|打开|开启|启用)$')
                $off=($name -match $offAction) -or ($id -match '(?i)bluelight|nightlight' -and $name -match '^(Turn off|关闭|禁用)$')
                if($e.Current.IsEnabled -and $e.Current.ProcessId -in $ids -and ($on -or $off)){$nightCandidates+= [pscustomobject]@{Element=$e;State=$off;Name=$name}}
            }catch{}}
        }catch{}}
        @($inventory)|Set-Content -LiteralPath (Join-Path $report 'nightlight-uia-buttons.txt') -Encoding UTF8
        if($nightCandidates.Count -eq 1){return $nightCandidates[0]}
        Start-Sleep -Milliseconds 300
    }while($sw.Elapsed.TotalSeconds -lt $seconds)
    throw 'Cannot uniquely identify the Night Light action button. See nightlight-uia-buttons.txt. Use -ManualNightLight only if necessary.'
}
function Night-Raw {
    $paths=@('Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate','Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\Cache\DefaultAccount\$$windows.data.bluelightreduction.bluelightreductionstate\Current')
    foreach($path in $paths){$k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($path);if($k){try{$data=$k.GetValue('Data');if($data -is [byte[]]){[pscustomobject]@{Path=$path;Hex=[BitConverter]::ToString($data)}}}finally{$k.Dispose()}}}
}
function Set-Night([bool]$target,[string]$label,[bool]$requireChange=$false){
    Start-Process 'ms-settings:nightlight';Start-Sleep -Milliseconds 800
    $before=@(Night-Raw)
    if($ManualNightLight){[void](Read-Host "Set Night Light to $target in Settings, then press Enter");$timer=[Diagnostics.Stopwatch]::StartNew();Record "$label UI action" 'MANUAL' 'User operated Windows settings; independent UI state not automatically verified.'}
    else{
        $button=Night-Control
        if($requireChange -and $button.State -eq $target){throw "Night Light already equals $target before requested transition; no real transition can be verified."}
        $timer=[Diagnostics.Stopwatch]::StartNew()
        if($button.State -ne $target){Invoke-Element $button.Element}
        $sw=[Diagnostics.Stopwatch]::StartNew();do{$current=Night-Control 3;if($current.State -eq $target){break};Start-Sleep -Milliseconds 250}while($sw.Elapsed.TotalSeconds -lt 10)
        if($current.State -ne $target){throw "Settings UI did not reach Night Light=$target"}
        Record "$label UI action" 'PASS' "Actual Settings action label: $($current.Name); Night Light=$target."
    }
    [pscustomobject]@{Before=$before;After=@(Night-Raw);Target=$target}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $report ($label.Replace(' ','-')+'.cloudstore.json')) -Encoding UTF8
    return $timer
}
function Choose-Cursors($cfg){
    $valid=@();foreach($source in @(@{Root=[Microsoft.Win32.Registry]::CurrentUser;Path='Control Panel\Cursors\Schemes'},@{Root=[Microsoft.Win32.Registry]::LocalMachine;Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Control Panel\Cursors\Schemes'})){
        $k=$source.Root.OpenSubKey($source.Path);if(!$k){continue};try{foreach($n in $k.GetValueNames()){
            if(!$n -or $valid -contains $n){continue};$v=$k.GetValue($n,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames);if($v -isnot [string]){continue};$parts=@($v.Split(',')|ForEach-Object {$_.Trim().Trim('"')});if($parts.Count -lt 15 -or $parts.Count -gt 17){continue};$bad=@($parts|Where-Object {$_ -and !(Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($_)) -PathType Leaf)});if(!$bad.Count){$valid+=$n}
        }}finally{$k.Dispose()}
    }
    if($cfg.LightCursor -ne $cfg.DarkCursor -and $valid -contains $cfg.LightCursor -and $valid -contains $cfg.DarkCursor){return @($cfg.LightCursor,$cfg.DarkCursor)}
    return @($valid|Select-Object -First 2)
}
try{
    $sessionId=(Get-Process -Id $PID).SessionId
    $channel='Local\LightShift.'+[Security.Principal.WindowsIdentity]::GetCurrent().User.Value+'.Reload'
    $pkg=Get-AppxPackage -Name LightShift.Desktop|Sort-Object Version -Descending|Select-Object -First 1
    if(!$pkg){throw 'Installed LightShift.Desktop package not found.'}
    if($ManualNightLight -and !$AfterLogin){throw 'Repeated event verification requires automatic Night Light UI actions; omit -ManualNightLight.'}
    $workerPath=Join-Path $pkg.InstallLocation 'Worker\LightShift.Worker.exe'
    Write-Host "Installed: $($pkg.PackageFullName)"
    if(Get-Process -Name 'AutoDarkModeSvc','AutoDarkModeApp','AutoDarkMode' -ErrorAction SilentlyContinue){throw 'Exit Auto Dark Mode before testing.'}
    if(!$SettingsPath){
        $candidates=@((Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalCache\Local\LightShift\settings.json"),(Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalState\LightShift\settings.json"),(Join-Path $env:LOCALAPPDATA 'LightShift\settings.json'))
        $found=@($candidates|Where-Object {Test-Path -LiteralPath $_}|Sort-Object { (Get-Item -LiteralPath $_).LastWriteTime } -Descending)
        if(!$found.Count){throw 'No saved configuration. Save once in the installed UI.'}
        if($found.Count -gt 1){throw ('Multiple settings files. Run with -SettingsPath and the installed active file: '+($found -join '; '))};$SettingsPath=$found[0]
    }
    $SettingsPath=(Resolve-Path -LiteralPath $SettingsPath).Path;$initial=Config
    if($AfterLogin){
        $sw=[Diagnostics.Stopwatch]::StartNew();do{$w=@(Workers);$ui=@(Uis);if($w.Count -eq 1 -and $ui.Count -eq 0){break};Start-Sleep -Seconds 1}while($sw.Elapsed.TotalSeconds -lt $LoginWaitSeconds)
        if($initial.Enabled -and $initial.StartAtLogin -and $w.Count -eq 1 -and $ui.Count -eq 0){$actualPath=$null;try{$actualPath=$w[0].Path}catch{};if($actualPath -and $actualPath -ne $workerPath){Record 'Login worker' 'FAIL' "Wrong path: $actualPath"}else{Record 'Login worker' 'OBSERVED' "PID=$($w[0].Id); Start=$($w[0].StartTime); Path=$actualPath; UI absent. Valid after sign-in without opening UI."}}else{Record 'Login worker' 'FAIL' "After ${LoginWaitSeconds}s: enabled=$($initial.Enabled), startup=$($initial.StartAtLogin), workers=$($w.Count), UI=$($ui.Count)"}
    }else{
        if(@(Uis).Count){throw 'Close LightShift UI (worker may remain running), then rerun.'}
        $w=@(Workers);if($w.Count -gt 1){throw 'Multiple workers. Stop other LightShift instances.'};if($w.Count -eq 1){$actualPath=$null;try{$actualPath=$w[0].Path}catch{};if($actualPath -and $actualPath -ne $workerPath){throw 'A non-installed worker is running; stop it first.'}}
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LightShiftLiveNative {
 [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 public static int ForegroundPid(){uint pid;GetWindowThreadProcessId(GetForegroundWindow(),out pid);return (int)pid;}
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr h,uint m,IntPtr w,string l,uint f,uint t,out UIntPtr r);
 [DllImport("user32.dll",SetLastError=true)] static extern bool SystemParametersInfo(uint a,uint p,IntPtr d,uint f);
 public static bool Refresh(){UIntPtr r;SendMessageTimeout(new IntPtr(65535),0x1A,IntPtr.Zero,"ImmersiveColorSet",2,100,out r);return SystemParametersInfo(0x57,0,IntPtr.Zero,0);}
}
'@
        $core=Join-Path $root 'Core\LightShift.Core.csproj'
        if(!(Test-Path -LiteralPath $core)){throw 'Place this script at the root of the working LightShift source tree.'}
        $probeDir=Join-Path $report 'probe';New-Item -ItemType Directory -Force $probeDir|Out-Null
        $xmlCore=[Security.SecurityElement]::Escape($core)
        @"
<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net8.0-windows</TargetFramework><ImplicitUsings>enable</ImplicitUsings><Nullable>enable</Nullable></PropertyGroup><ItemGroup><ProjectReference Include="$xmlCore"/></ItemGroup></Project>
"@|Set-Content (Join-Path $probeDir 'LiveProbe.csproj') -Encoding UTF8
        @'
using LightShift.Core;
using Microsoft.Win32;
using System.Text.Json;
var s=JsonSerializer.Deserialize<Settings>(File.ReadAllText(args[0])) ?? throw new InvalidDataException("Missing settings");
bool? dark=null;
if(s.Schedule==ScheduleMode.NightLight) dark=NightLight.Read();
else if(Settings.Valid(s.Position.lat,s.Position.lon)) dark=Solar.Decide(DateTimeOffset.Now,s.Position.lat!.Value,s.Position.lon!.Value,TimeZoneInfo.Local).Dark;
using var theme=Registry.CurrentUser.OpenSubKey(Personalization.ThemeKey);
using var cursors=Registry.CurrentUser.OpenSubKey(@"Control Panel\Cursors");
Console.WriteLine(JsonSerializer.Serialize(new {s.Enabled, Schedule=(int)s.Schedule, WindowsMode=(int)s.WindowsTheme, AppsMode=(int)s.AppsTheme, s.StartAtLogin, PositionValid=Settings.Valid(s.Position.lat,s.Position.lon), Dark=dark, Plan=dark.HasValue?Personalization.Plan(s,dark.Value):null, Windows=theme?.GetValue("SystemUsesLightTheme"), Apps=theme?.GetValue("AppsUseLightTheme"), Cursor=cursors?.GetValue("")}));
'@|Set-Content (Join-Path $probeDir 'Program.cs') -Encoding UTF8
        & dotnet build (Join-Path $probeDir 'LiveProbe.csproj') -c Release --nologo
        if($LASTEXITCODE -ne 0){throw 'Probe build failed.'}
        $probeDll=Join-Path $probeDir 'bin\Release\net8.0-windows\LiveProbe.dll'
        # Save original bytes and only the registry values LightShift can modify.
        $initialBytes=[IO.File]::ReadAllBytes($SettingsPath)
        [IO.File]::WriteAllBytes((Join-Path $report 'original-settings.json'),$initialBytes)
        $snapshot=@(Snapshot-Key $themeKey $themeNames)+@(Snapshot-Key $cursorKey $cursorNames)
        $snapshot|Export-Clixml -LiteralPath (Join-Path $report 'original-personalization.clixml')
        $cfg=Config;$cfg.Enabled=$true;$cfg.WindowsTheme=1;$cfg.AppsTheme=4
        $schemes=@(Choose-Cursors $cfg)
        if($schemes.Count -eq 2){$cfg.LightCursor=$schemes[0];$cfg.DarkCursor=$schemes[1];Record 'Cursor test setup' 'PASS' "Light=$($schemes[0]); Dark=$($schemes[1])"}else{$cfg.LightCursor='';$cfg.DarkCursor='';Record 'Cursor test setup' 'SKIP' 'Fewer than two valid installed schemes.'}
        # Start with a known coordinate mode so the worker can start even if Night Light decoder fails.
        $cfg.Schedule=1;$cfg.Latitude=0;$cfg.Longitude=[math]::Round((12-[DateTime]::UtcNow.TimeOfDay.TotalHours)*15,2)
        Set-Config $cfg;Ensure-Worker
        if(!$LocationOnly){
        Section 'Night Light' {
            Start-Process 'ms-settings:nightlight';Start-Sleep -Milliseconds 800
            if($ManualNightLight){$cfg.Schedule=2;Set-Config $cfg;$first=Probe;if($null -eq $first.Dark){throw 'Cannot read initial Night Light with decoder.'};$script:originalNight=[bool]$first.Dark}
            else{$script:originalNight=[bool]((Night-Control).State)}
            [pscustomobject]@{NightLight=$originalNight;SettingsPath=$SettingsPath}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $report 'original-nightlight.json') -Encoding UTF8
            $cfg.Schedule=2;Set-Config $cfg;Ensure-Worker
            $initialState=Observe 'Night Light baseline' 2 $true $originalNight
            if($null -eq $initialState){throw 'Baseline failed; repeated transitions cannot be verified.'}
            $script:nightTouched=$true
            $baselineWorker=@(Workers)
            if($baselineWorker.Count -ne 1){throw 'Expected exactly one installed Worker at baseline.'}
            $baselinePid=$baselineWorker[0].Id
            $baselineStart=$baselineWorker[0].StartTime
            $passedTransitions=0; $passedRounds=0
            for($round=1;$round -le $Rounds;$round++){
                Write-Host "=== Night Light round $round/$Rounds ==="
                $roundPassed=0
                for($step=1;$step -le 2;$step++){
                    $target=if($step -eq 1){!$originalNight}else{$originalNight}
                    $label="Night Light round $round transition $step"
                    $eventLabel="Night Light round $round event delivery $step"
                    $continuityLabel="Night Light round $round worker continuity $step"
                    $beforeWorkers=@(Workers)
                    $beforeSame=($beforeWorkers.Count -eq 1 -and $beforeWorkers[0].Id -eq $baselinePid -and $beforeWorkers[0].StartTime -eq $baselineStart)
                    $transitionStart=[DateTimeOffset]::Now
                    $functional=$null
                    try{
                        $timer=Set-Night $target $label $true
                        $functional=Observe $label 2 $true $target $timer
                        Check-NightWake $eventLabel $target $transitionStart ($null -ne $functional)
                    }catch{
                        Record $label 'FAIL' $_.Exception.Message
                        Record $eventLabel 'FAIL' 'Transition was not verified.'
                    }
                    $afterWorkers=@(Workers)
                    $sameWorker=($beforeSame -and $afterWorkers.Count -eq 1 -and $afterWorkers[0].Id -eq $baselinePid -and $afterWorkers[0].StartTime -eq $baselineStart)
                    if($sameWorker){Record $continuityLabel 'PASS' "Same Worker PID=$baselinePid"}else{Record $continuityLabel 'FAIL' "Expected original Worker PID=$baselinePid without restart."}
                    $eventResult=$results|Where-Object {$_.test -eq $eventLabel}|Select-Object -Last 1
                    $uiResult=$results|Where-Object {$_.test -eq "$label UI action"}|Select-Object -Last 1
                    if($null -ne $functional -and $sameWorker -and $eventResult.result -eq 'PASS' -and $uiResult.result -eq 'PASS'){$passedTransitions++;$roundPassed++}
                    if($RoundPauseSeconds -gt 0){Start-Sleep -Seconds $RoundPauseSeconds}
                }
                if($roundPassed -eq 2){$passedRounds++;Record "Night Light round $round round trip" 'PASS' 'Both transitions delivered by registry notification on the same Worker.'}
                else{Record "Night Light round $round round trip" 'FAIL' "$roundPassed/2 verified event-driven transitions."}
                if($round -eq 1 -and $NightLightIdleSeconds -gt 0){
                    $idleStart=[DateTimeOffset]::Now
                    $idleWorkers=@(Workers);if($idleWorkers.Count -ne 1){throw 'Expected one Worker before Night Light idle interval.'}
                    $cpu0=$idleWorkers[0].CPU;$idleClock=[Diagnostics.Stopwatch]::StartNew()
                    Write-Host "Night Light idle observation: $NightLightIdleSeconds seconds; no reload or configuration changes. Keep PC awake."
                    Start-Sleep -Seconds $NightLightIdleSeconds
                    $idleWorkers=@(Workers)
                    if($idleWorkers.Count -ne 1 -or $idleWorkers[0].Id -ne $baselinePid -or $idleWorkers[0].StartTime -ne $baselineStart){Record 'Night Light idle continuity' 'FAIL' 'Worker restarted or exited during idle.'}
                    else{
                        Record 'Night Light idle continuity' 'PASS' "Same Worker PID=$baselinePid"
                        $cpu=[math]::Round(100*($idleWorkers[0].CPU-$cpu0)/$idleClock.Elapsed.TotalSeconds/[Environment]::ProcessorCount,4)
                        Record 'Night Light idle resources' 'OBSERVED' "CPU=$cpu% total logical CPU capacity; WS=$([math]::Round($idleWorkers[0].WorkingSet64/1MB,2)) MiB; private=$([math]::Round($idleWorkers[0].PrivateMemorySize64/1MB,2)) MiB. Not a power measurement."
                    }
                    if([version]$pkg.Version -ge [version]'0.2.14.0'){
                        $log=Join-Path (Split-Path $SettingsPath) 'worker.log'
                        $cycles=@(foreach($file in @(($log+'.old'),$log)){if(Test-Path -LiteralPath $file){foreach($line in (Get-Content -LiteralPath $file -Encoding UTF8)){
                            if($line -match '^([^ ]+) cycle: mode=NightLight; wake='){
                                $stamp=[DateTimeOffset]::MinValue
                                if([DateTimeOffset]::TryParse($Matches[1],[ref]$stamp) -and $stamp -ge $idleStart){$line}
                            }
                        }}})
                        $bad=@($cycles|Where-Object {$_ -notmatch '; policy=healthy; waitMs=300000; outcome=(reconciled|unchanged);'})
                        $timeouts=@($cycles|Where-Object {$_ -match '; wake=timeout;'})
                        if($bad.Count -gt 0){Record 'Night Light idle wait policy' 'FAIL' "Unexpected retry/error cycles: $($bad -join ' | ')"}
                        elseif($timeouts.Count -gt 0){Record 'Night Light idle wait policy' 'PASS' "Healthy cycles=$($cycles.Count); timeout cycles=$($timeouts.Count). Next round verifies re-armed watcher."}
                        else{Record 'Night Light idle wait policy' 'OBSERVED' "Healthy cycles=$($cycles.Count); no timeout observed (events can reset the wait). Next round verifies watcher."}
                    }
                }
            }
            $expectedTransitions=2*$Rounds
            $summary=[pscustomobject]@{Rounds=$Rounds;PassedRounds=$passedRounds;Transitions=$expectedTransitions;PassedTransitions=$passedTransitions;WorkerPid=$baselinePid;WorkerStart=$baselineStart.ToString('o')}
            $summary|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $report 'nightlight-repeat-summary.json') -Encoding UTF8
            if($passedRounds -eq $Rounds -and $passedTransitions -eq $expectedTransitions){Record 'Night Light repeat summary' 'PASS' "$passedRounds/$Rounds rounds; $passedTransitions/$expectedTransitions actual event-driven transitions; same Worker PID=$baselinePid."}
            else{Record 'Night Light repeat summary' 'FAIL' "$passedRounds/$Rounds rounds; $passedTransitions/$expectedTransitions actual event-driven transitions; expected Worker PID=$baselinePid."}
        }
        }
        if(!$NightLightOnly){
        if(!$LocationOnly){
        Section 'Coordinates' {
            $cfg.Schedule=1;$cfg.Latitude=0;$dayLon=[math]::Round((12-[DateTime]::UtcNow.TimeOfDay.TotalHours)*15,2);$nightLon=if($dayLon -ge 0){$dayLon-180}else{$dayLon+180}
            $cfg.Longitude=$dayLon;$timer=[Diagnostics.Stopwatch]::StartNew();Set-Config $cfg;Ensure-Worker;$a=Observe 'Coordinates daytime' 1 $true $false $timer
            $cfg.Longitude=$nightLon;$timer=[Diagnostics.Stopwatch]::StartNew();Set-Config $cfg;$b=Observe 'Coordinates nighttime' 1 $true $true $timer
            if($a -and $b){Record 'Coordinate round trip' 'PASS' 'Actual system and app themes independently switched; cursor scheme name checked if configured.';if($schemes.Count -eq 2){Record 'Real cursor registry transition' 'PASS' 'Both distinct scheme names matched.'}}else{Record 'Coordinate round trip' 'FAIL' 'Expected opposite solar states did not both match.'}
        }
        }
        Section 'Location' {
            $valid=$null -ne $cfg.LocationLatitude -and $null -ne $cfg.LocationLongitude -and [double]$cfg.LocationLatitude -ge -90 -and [double]$cfg.LocationLatitude -le 90 -and [double]$cfg.LocationLongitude -ge -180 -and [double]$cfg.LocationLongitude -le 180
            if($LocationOnly -or $FreshLocation -or !$valid){
                if([version]$pkg.Version -lt [version]'0.2.13.0'){throw 'Location receipt test requires LightShift 0.2.13 or later.'}
                # Clear only the temporary test copy of cached coordinates. Restoration uses the original bytes.
                $cfg.LocationLatitude=$null;$cfg.LocationLongitude=$null;$cfg.Schedule=1;Set-Config $cfg;Ensure-Worker
                $receiptPath=Join-Path (Split-Path $SettingsPath) 'location-result.json'
                $previous=Read-LocationReceipt $receiptPath
                $previousId=if($previous){[string]$previous.RequestId}else{''}
                $attempt=$null;$ui=$null
                Write-Host 'Requesting real Windows location. Approve permission if prompted; keep LightShift in the foreground.'
                try{
                    $ui=Open-TestUi
                    $uiPid=$ui.Current.ProcessId
                    Focus-LocationUi $uiPid
                    Invoke-Element (Find-UiControl $ui '^LightShiftLocationMode$')
                    $locate=Find-UiControl $ui '^LightShiftLocate$'
                    Focus-LocationUi $uiPid
                    $requestStart=[DateTimeOffset]::UtcNow
                    Invoke-Element $locate
                    $sw=[Diagnostics.Stopwatch]::StartNew()
                    do{
                        $receipt=Read-LocationReceipt $receiptPath
                        if($receipt -and $receipt.RequestId -and $receipt.RequestId -ne $previousId -and [int]$receipt.ProcessId -eq $uiPid -and ([DateTimeOffset]$receipt.Utc) -ge $requestStart.AddSeconds(-1)){
                            if(!$attempt -or $attempt.State -ne $receipt.State -or $attempt.Stage -ne $receipt.Stage){Write-Host "Location: $($receipt.State); stage=$($receipt.Stage); access=$($receipt.Access); provider=$($receipt.ProviderStatus)"}
                            $attempt=$receipt
                            if($attempt.State -in 'Succeeded','Failed'){break}
                        }
                        Start-Sleep -Milliseconds 400
                    }while($sw.Elapsed.TotalSeconds -lt $LocationTimeoutSeconds)
                    if(!$attempt){throw 'No fresh location receipt: button invocation, UI thread or file path not verified.'}
                    if($attempt.State -eq 'Failed'){throw "Location API failed: stage=$($attempt.Stage); access=$($attempt.Access); provider=$($attempt.ProviderStatus); HRESULT=$($attempt.HResult); $($attempt.Detail)"}
                    if($attempt.State -ne 'Succeeded'){throw "Location timed out: stage=$($attempt.Stage); access=$($attempt.Access); provider=$($attempt.ProviderStatus)."}
                    Record 'Fresh Windows location acquisition' 'PASS' "API returned valid coordinates in $($attempt.ElapsedMs)ms; access=$($attempt.Access); provider=$($attempt.ProviderStatus)."
                    Invoke-Element (Find-UiControl $ui '^LightShiftSave$' 15)
                    $sw=[Diagnostics.Stopwatch]::StartNew();$saved=$false
                    do{
                        $fresh=Config
                        $saved=$fresh.Schedule -eq 0 -and $null -ne $fresh.LocationLatitude -and $null -ne $fresh.LocationLongitude -and [double]$fresh.LocationLatitude -ge -90 -and [double]$fresh.LocationLatitude -le 90 -and [double]$fresh.LocationLongitude -ge -180 -and [double]$fresh.LocationLongitude -le 180
                        if($saved){break};Start-Sleep -Milliseconds 300
                    }while($sw.Elapsed.TotalSeconds -lt 20)
                    if(!$saved){throw 'Location acquired, but UI Save did not persist valid coordinates and Location mode.'}
                    $cfg.LocationLatitude=$fresh.LocationLatitude;$cfg.LocationLongitude=$fresh.LocationLongitude;$cfg.Schedule=0
                    Record 'Fresh Windows location persistence' 'PASS' 'New valid coordinates and Location schedule persisted; no cached-coordinate false positive.'
                }finally{
                    if($attempt){$attempt|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $report 'location-result.json') -Encoding UTF8}
                    $startupLog=Join-Path (Split-Path $SettingsPath) 'startup.log'
                    if(Test-Path -LiteralPath $startupLog){Get-Content -LiteralPath $startupLog -Encoding UTF8 -Tail 100|Set-Content -LiteralPath (Join-Path $report 'location-startup-tail.log') -Encoding UTF8}
                    Close-TestUi
                }
                # Do not rewrite the newly saved settings or signal a diagnostic reload to hide a Save failure.
            }else{
                Record 'Fresh Windows location' 'SKIP' 'Using previously saved location; rerun -FreshLocation for real permission/acquisition.'
                $cfg.Schedule=0;Set-Config $cfg;Ensure-Worker
            }
            [void](Observe 'Location mode actual theme' 0 $false $false)
        }
        if(!$LocationOnly){
        Section 'Idle and resume' {
            Ensure-Worker;$w=@(Workers);$before=$w[0];$cpu0=$before.CPU;$workerId=$before.Id;$clock=[Diagnostics.Stopwatch]::StartNew()
            Write-Host "Sampling idle worker for $IdleSeconds seconds...";Start-Sleep -Seconds $IdleSeconds
            $w=@(Workers);if($w.Count -ne 1 -or $w[0].Id -ne $workerId){throw 'Worker changed during sample.'}
            $cpu=[math]::Round(100*($w[0].CPU-$cpu0)/$clock.Elapsed.TotalSeconds/[Environment]::ProcessorCount,4)
            Record 'Idle resources' 'OBSERVED' "CPU=$cpu% total logical CPU capacity; WS=$([math]::Round($w[0].WorkingSet64/1MB,2)) MiB; private=$([math]::Round($w[0].PrivateMemorySize64/1MB,2)) MiB. Not a power measurement."
            if($SampleResume){[void](Read-Host 'Put PC to sleep, wake it, then press Enter');$w=@(Workers);$p=Probe;if($w.Count -eq 1 -and $w[0].Id -eq $workerId -and (Match $p)){Record 'Sleep/wake' 'OBSERVED' 'Worker survived and expected state matched; does not prove transition during sleep.'}else{Record 'Sleep/wake' 'FAIL' 'Worker or theme state mismatched.'}}else{Record 'Sleep/wake' 'SKIP' 'Physical sleep/wake requires -SampleResume.'}
        }
        Section 'Disable/re-enable' {
            $cfg.Enabled=$false;Set-Config $cfg
            if(Wait-Workers 0 20){Record 'Disable worker' 'PASS' 'Worker exited after reload.'}else{Record 'Disable worker' 'FAIL' 'Worker did not exit.'}
            $cfg.Enabled=$true;Set-Config $cfg;Ensure-Worker;Record 'Re-enable worker' 'PASS' 'Installed worker is running again.'
        }
        }
        }
        $workerLog=Join-Path (Split-Path $SettingsPath) 'worker.log'
        if(Test-Path -LiteralPath $workerLog){Copy-Item -LiteralPath $workerLog -Destination (Join-Path $report 'worker.log') -Force}
        Record 'Login startup' 'SKIP' 'Run -AfterLogin immediately after signing in without opening UI. Existing startup setting was not intentionally changed.'
        if($VisualChecks){$answer=Read-Host 'Are actual theme/cursor and shell icon visually correct? [Y/N/S]';if($answer -match '^y$'){Record 'Visual check' 'MANUAL PASS' 'User confirmed.'}elseif($answer -match '^n$'){Record 'Visual check' 'FAIL' 'User reported mismatch.'}else{Record 'Visual check' 'SKIP' 'Not confirmed.'}}else{Record 'Visual check' 'SKIP' 'Actual pointer appearance and shell icon require human review; use -VisualChecks.'}
    }
}catch{Record 'Test harness' 'FAIL' $_.Exception.Message}
finally{
    if($mutated -and $null -ne $initialBytes){
        # Stop the worker before restoring registry; then restore original configuration and original running policy.
        $stopped=$false
        try{Close-TestUi;$off=Config;$off.Enabled=$false;Set-Config $off;$stopped=Wait-Workers 0 20;if(!$stopped){Record 'Restore worker stop' 'FAIL' 'Worker did not stop; restoring config but skipping direct registry restore to avoid a race.'}}catch{Record 'Restore worker stop' 'FAIL' $_.Exception.Message}
        if($nightTouched -and $null -ne $originalNight){try{[void](Set-Night $originalNight 'Restore Night Light');Record 'Restore Night Light' 'OBSERVED' "Requested original state $originalNight; schedule untouched."}catch{Record 'Restore Night Light' 'FAIL' $_.Exception.Message}}
        if($stopped -and $null -ne $snapshot){try{Restore-Registry $snapshot;Record 'Restore theme/cursor' 'PASS' 'Original registry values restored; original enabled worker may reapply its policy.'}catch{Record 'Restore theme/cursor' 'FAIL' $_.Exception.Message}}
        try{Write-ConfigBytes $initialBytes;[void](Signal-Worker);if($initial.Enabled){Ensure-Worker};Record 'Restore config' 'PASS' 'Original settings bytes restored. Original startup configuration retained; actual StartupTask is not altered directly by this script.'}catch{Record 'Restore config' 'FAIL' $_.Exception.Message}
    }
    ConvertTo-Json -InputObject @($results.ToArray()) -Depth 8|Set-Content -LiteralPath (Join-Path $report 'live-results.json') -Encoding UTF8
    Write-Host "Report: $report"
}
if(@($results|Where-Object {$_.result -eq 'FAIL'}).Count){exit 1}else{exit 0}
