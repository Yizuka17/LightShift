[CmdletBinding()]
param([string]$SettingsPath,[ValidateRange(15,180)][int]$TimeoutSeconds=45,[ValidateRange(10,300)][int]$IdleSeconds=60,[switch]$AfterLogin)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$report=Join-Path $root ('dist\test-reports\full-live-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,6))
New-Item -ItemType Directory -Force $report|Out-Null
$results=New-Object 'System.Collections.Generic.List[object]'
function Record([string]$name,[string]$result,[string]$detail){
    $results.Add([pscustomobject]@{test=$name;result=$result;detail=$detail;time=(Get-Date).ToString('o')})
    Write-Host "$result : $name - $detail"
}
function Ask([string]$prompt){ (Read-Host "$prompt [Enter=continue, S=skip]") -notmatch '^s$' }
function Visual([string]$name,[string]$prompt){
    $answer=Read-Host "$prompt [Y=correct, N=wrong, S=skip]"
    switch -Regex ($answer){ '^y$'{Record $name 'MANUAL PASS' 'User confirmed.';break} '^n$'{Record $name 'FAIL' 'User reported incorrect appearance/behavior.';break} default{Record $name 'SKIP' 'Not confirmed.'} }
}
function Workers {
    @(Get-Process -Name 'LightShift.Worker' -ErrorAction SilentlyContinue|Where-Object {try{$_.Path -and [string]::Equals($_.Path,$workerPath,[StringComparison]::OrdinalIgnoreCase)}catch{$false}})
}
function Config {Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8|ConvertFrom-Json}
function Probe {
    $raw=& dotnet $probeDll $SettingsPath
    if($LASTEXITCODE -ne 0){throw 'Live probe failed.'}
    $raw|Out-String|ConvertFrom-Json
}
function Match($p){
    ($null -ne $p.Dark -and $null -ne $p.Plan -and ($null -eq $p.Plan.Windows -or $p.Windows -eq $p.Plan.Windows) -and ($null -eq $p.Plan.Apps -or $p.Apps -eq $p.Plan.Apps) -and ([string]::IsNullOrEmpty($p.Plan.Cursor) -or $p.Cursor -eq $p.Plan.Cursor))
}
function Observe([string]$name,[int]$mode,[bool]$targetRequired,[bool]$target){
    $timer=[Diagnostics.Stopwatch]::StartNew();$seen=$null;$last=$null
    while($timer.Elapsed.TotalSeconds -lt $TimeoutSeconds){
        $last=Probe
        if($last.Enabled -and $last.Schedule -eq $mode -and $last.WindowsMode -eq 1 -and $last.AppsMode -eq 4 -and $null -ne $last.Dark -and (!$targetRequired -or $last.Dark -eq $target)){
            if($null -eq $seen){$seen=$timer.Elapsed.TotalMilliseconds}
            $w=@(Workers)
            if($w.Count -eq 1 -and (Match $last)){
                $ms=[math]::Round($timer.Elapsed.TotalMilliseconds-$seen)
                Record $name 'PASS' "Expected Windows=$($last.Plan.Windows), Apps=$($last.Plan.Apps), cursor=$($last.Plan.Cursor); actual matches; PID=$($w[0].Id); ${ms}ms from first eligible observation (not exact transition latency)."
                return $last
            }
        }
        Start-Sleep -Milliseconds 500
    }
    $summary=if($last){"enabled=$($last.Enabled), mode=$($last.Schedule), dark=$($last.Dark), Windows=$($last.Windows), Apps=$($last.Apps), cursor=$($last.Cursor), plan=$($last.Plan|ConvertTo-Json -Compress)"}else{'No sample'}
    Record $name 'FAIL' $summary
    return $null
}
function Section([string]$name,[scriptblock]$action){try{& $action}catch{Record $name 'FAIL' $_.Exception.Message}}
try {
    $pkg=Get-AppxPackage -Name LightShift.Desktop|Sort-Object Version -Descending|Select-Object -First 1
    if(!$pkg){throw 'Installed LightShift.Desktop package not found.'}
    $workerPath=Join-Path $pkg.InstallLocation 'Worker\LightShift.Worker.exe'
    Write-Host "Installed: $($pkg.PackageFullName)"
    if(Get-Process -Name 'AutoDarkModeSvc','AutoDarkModeApp','AutoDarkMode' -ErrorAction SilentlyContinue){throw 'Exit Auto Dark Mode before testing.'}
    if(!$SettingsPath){
        $candidates=@((Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalCache\Local\LightShift\settings.json"),(Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalState\LightShift\settings.json"),(Join-Path $env:LOCALAPPDATA 'LightShift\settings.json'))
        $found=@($candidates|Where-Object {Test-Path -LiteralPath $_})
        if($found.Count -eq 0){throw 'No saved configuration. Open LightShift and save settings first.'}
        if($found.Count -gt 1){for($i=0;$i -lt $found.Count;$i++){Write-Host "[$i] $($found[$i])  $((Get-Item -LiteralPath $found[$i]).LastWriteTime)"};$pick=Read-Host 'Select the active installed settings file (usually most recently saved)';if($pick -notmatch '^\d+$' -or [int]$pick -ge $found.Count){throw 'Invalid selection.'};$SettingsPath=$found[[int]$pick]}else{$SettingsPath=$found[0]}
    }
    $SettingsPath=(Resolve-Path -LiteralPath $SettingsPath).Path
    $initial=Config
    if($AfterLogin){
        $w=@(Workers);$ui=@(Get-Process -Name 'LightShift' -ErrorAction SilentlyContinue)
        if($initial.Enabled -and $initial.StartAtLogin -and $w.Count -eq 1 -and $ui.Count -eq 0){Record 'Login worker' 'OBSERVED' "Worker PID=$($w[0].Id), started $($w[0].StartTime); UI not running. Valid only if run immediately after sign-in without opening LightShift."}
        else{Record 'Login worker' 'FAIL' "Enabled=$($initial.Enabled); StartAtLogin=$($initial.StartAtLogin); workers=$($w.Count); UI processes=$($ui.Count)"}
    } else {
        $core=Join-Path $root 'Core\LightShift.Core.csproj'
        if(!(Test-Path -LiteralPath $core)){throw 'Place this script at the root of the working LightShift source tree.'}
        $probeDir=Join-Path $report 'probe';New-Item -ItemType Directory -Force $probeDir|Out-Null
        $xmlCore=[Security.SecurityElement]::Escape($core)
        @"
<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net8.0</TargetFramework><ImplicitUsings>enable</ImplicitUsings><Nullable>enable</Nullable></PropertyGroup><ItemGroup><ProjectReference Include="$xmlCore"/></ItemGroup></Project>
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
        $probeDll=Join-Path $probeDir 'bin\Release\net8.0\LiveProbe.dll'
        Write-Host 'The script only reads system state. Your manual UI changes WILL change the actual theme/cursors. Record original settings and Night Light state first; restore them at the end.'
        Write-Host 'For all mode tests choose Windows theme Follow (跟随时段), Apps Reverse (反向切换), and two distinct cursor schemes if desired. Enable automatic switching.'
        Section 'Night Light' {
            if(!(Ask 'In LightShift select Follow Windows Night Light, save, close UI')){Record 'Night Light' 'SKIP' 'Skipped';return}
            $first=Probe
            if($null -eq $first.Dark){Record 'Night Light decode' 'FAIL' 'CloudStore decoder returned unknown';return}
            $originalNight=[bool]$first.Dark
            $cfg=Config
            $cursorTest=![string]::IsNullOrEmpty($cfg.LightCursor) -and ![string]::IsNullOrEmpty($cfg.DarkCursor) -and $cfg.LightCursor -ne $cfg.DarkCursor
            Start-Process 'ms-settings:nightlight'
            Write-Host "Initial Night Light: $originalNight. Toggle to $(!$originalNight) now."
            $a=Observe 'Night Light transition 1' 2 $true (!$originalNight)
            if($a){Visual 'Theme and pointer appearance 1' 'Does actual Windows shell/app/pointer appearance match your selection?'}
            Write-Host "Restore Night Light to $originalNight now."
            $b=Observe 'Night Light transition 2' 2 $true $originalNight
            if($b){Visual 'Theme and pointer appearance 2' 'Does actual appearance match the second selection?'}
            if($a -and $b -and $cursorTest){Record 'Real cursor registry transition' 'PASS' 'Two distinct configured scheme names matched the real registry.'}else{Record 'Real cursor registry transition' 'SKIP' 'Two distinct successful cursor transitions were not established.'}
        }
        Section 'Manual coordinates' {
            # Approximate longitude of local solar noon (equation-of-time error is immaterial near noon).
            $utc=[DateTime]::UtcNow.TimeOfDay.TotalHours
            $dayLon=[math]::Round((12-$utc)*15,2)
            $nightLon=if($dayLon -ge 0){$dayLon-180}else{$dayLon+180}
            if(!(Ask "Select manual coordinates mode, enable auto, set latitude 0 and longitude $dayLon; save and close UI")){Record 'Coordinates' 'SKIP' 'Skipped';return}
            $a=Observe 'Coordinates daytime' 1 $true $false
            if(!(Ask "Keep latitude 0, set longitude $nightLon; save and close UI")){Record 'Coordinates nighttime' 'SKIP' 'Skipped';return}
            $b=Observe 'Coordinates nighttime' 1 $true $true
            if($a -and $b){Record 'Coordinates mode actual theme switching' 'PASS' 'Both solar states matched real registry.'}
        }
        Section 'Location' {
            if(!(Ask 'Select location service, click get/update location, allow Windows permission if prompted, save and close UI')){Record 'Location' 'SKIP' 'Skipped';return}
            $p=Observe 'Location mode actual theme' 0 $false $false
            if($p -and $p.PositionValid){Visual 'Fresh location consent' 'Did Get/update location actually succeed (not merely show a previously cached location)?'}
        }
        Section 'Idle and resume' {
            if(!(Ask 'Leave LightShift auto enabled in any working mode, close UI; idle sample and sleep test')){Record 'Idle and resume' 'SKIP' 'Skipped';return}
            $w=@(Workers);if($w.Count -ne 1){throw 'Expected exactly one installed worker.'}
            $before=$w[0];$cpu0=$before.CPU;$workerId=$before.Id;$clock=[Diagnostics.Stopwatch]::StartNew()
            Start-Sleep -Seconds $IdleSeconds
            $w=@(Workers);if($w.Count -ne 1 -or $w[0].Id -ne $workerId){throw 'Worker changed during sample.'}
            $cpu=[math]::Round(100*($w[0].CPU-$cpu0)/$clock.Elapsed.TotalSeconds/[Environment]::ProcessorCount,4)
            Record 'Idle resources' 'OBSERVED' "CPU=$cpu% of total logical CPU capacity; WS=$([math]::Round($w[0].WorkingSet64/1MB,2)) MiB; private=$([math]::Round($w[0].PrivateMemorySize64/1MB,2)) MiB. Not a power measurement."
            if(Ask 'Put PC to sleep, wake it, then press Enter'){
                $w=@(Workers);$p=Probe
                if($w.Count -eq 1 -and $w[0].Id -eq $workerId -and (Match $p)){Record 'Sleep/wake' 'OBSERVED' 'Same worker and expected state after wake; does not prove a missed scheduled transition was handled.'}else{Record 'Sleep/wake' 'FAIL' 'Worker or actual theme state did not match after wake.'}
            }else{Record 'Sleep/wake' 'SKIP' 'Skipped'}
        }
        Section 'Disabled state' {
            if(!(Ask 'Turn auto switching OFF, save and close UI')){Record 'Disable worker' 'SKIP' 'Skipped';return}
            $deadline=(Get-Date).AddSeconds(15)
            do{$w=@(Workers);if($w.Count -eq 0){break};Start-Sleep -Milliseconds 500}while((Get-Date) -lt $deadline)
            if($w.Count -eq 0 -and !((Config).Enabled)){Record 'Disable worker' 'PASS' 'Installed worker exited and disabled setting persisted.'}else{Record 'Disable worker' 'FAIL' 'Worker still running or config not disabled.'}
        }
        Section 'Login and shell' {
            if(Ask 'Re-enable automatic switching, set login startup ON, save, and open Windows Settings > Apps > Startup'){
                if((Config).StartAtLogin){Visual 'Startup registration' 'Is LightShift enabled in Windows Startup Apps?'}else{Record 'Startup registration' 'FAIL' 'Config StartAtLogin is false.'}
                Record 'Actual login launch' 'SKIP' 'Sign out and sign in manually, without opening LightShift; run this script -AfterLogin.'
            }else{Record 'Startup registration' 'SKIP' 'Skipped'}
            Visual 'Shell icon' 'Are LightShift Start and taskbar icons correct and without a colored backplate?'
        }
        Write-Host 'Restore your original LightShift configuration and Night Light state manually after tests (or after -AfterLogin if testing startup).'
    }
}catch{Record 'Test harness' 'FAIL' $_.Exception.Message}
finally{
    ConvertTo-Json -InputObject @($results.ToArray()) -Depth 5|Set-Content -LiteralPath (Join-Path $report 'live-results.json') -Encoding UTF8
    Write-Host "Report: $report"
}
if(@($results|Where-Object {$_.result -eq 'FAIL'}).Count){exit 1}else{exit 0}
