[CmdletBinding()]
param([ValidateSet('x64','ARM64')][string]$Platform='x64',[switch]$Installed,[string]$SettingsPath,[ValidateRange(10,180)][int]$TimeoutSeconds=45,[switch]$SampleResume,[ValidateRange(1,60)][int]$IdleSeconds=10)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$report=Join-Path $root ('dist\test-reports\live-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,6))
New-Item -ItemType Directory -Force $report | Out-Null
$results=New-Object 'System.Collections.Generic.List[object]'
function Record([string]$test,[string]$result,[string]$details){
    $results.Add([pscustomobject]@{test=$test;result=$result;details=$details})
    Write-Host "$result : $test - $details"
}
function Probe {
    $raw=& dotnet $probeDll --live-probe $SettingsPath
    if($LASTEXITCODE -ne 0){throw 'Live probe failed'}
    return ($raw | Out-String | ConvertFrom-Json)
}
function GetWorker {
    $workers=@(Get-Process -Name 'LightShift.Worker' -ErrorAction SilentlyContinue | Where-Object {try{$_.Path -and $_.Path.StartsWith($workerRoot,[StringComparison]::OrdinalIgnoreCase)}catch{$false}})
    if($workers.Count -ne 1){throw "Expected one worker from $workerRoot, found $($workers.Count). Enable LightShift, save and close its UI."}
    return $workers[0]
}
function SamePlan($p){
    if($null -eq $p.Dark -or $null -eq $p.Plan){return $false}
    return (($null -eq $p.Plan.Windows -or $p.Windows -eq $p.Plan.Windows) -and ($null -eq $p.Plan.Apps -or $p.Apps -eq $p.Plan.Apps) -and ([string]::IsNullOrEmpty($p.Plan.Cursor) -or $p.Cursor -eq $p.Plan.Cursor))
}
function Transition([bool]$target){
    $label=if($target){'Night Light ON'}else{'Night Light OFF'}
    Write-Host "Toggle Windows Night Light to $label now. Waiting for real CloudStore state and actual registry values..."
    $watch=[Diagnostics.Stopwatch]::StartNew();$observed=$null;$p=$null
    while($watch.Elapsed.TotalSeconds -lt $TimeoutSeconds){
        [void](GetWorker)
        $p=Probe
        if($null -ne $p.Dark -and $p.Dark -eq $target){
            if($null -eq $observed){$observed=$watch.Elapsed.TotalMilliseconds}
            if(SamePlan $p){
                $elapsed=[math]::Round($watch.Elapsed.TotalMilliseconds-$observed)
                Record $label 'PASS' "Actual theme/cursor registry matches plan; ${elapsed}ms after first decoded observation (sampling overhead included, not exact click latency)."
                $p|ConvertTo-Json -Depth 6|Set-Content (Join-Path $report $(if($target){'night-on.json'}else{'night-off.json'})) -Encoding utf8
                return
            }
        }
        Start-Sleep -Milliseconds 250
    }
    if($null -eq $observed){Record $label 'FAIL' 'Expected live Night Light state not decoded; check manual toggle/CloudStore compatibility.'}
    else{Record $label 'FAIL' 'Live Night Light state observed, but actual registry did not match expected plan.'}
    $p|ConvertTo-Json -Depth 6|Set-Content (Join-Path $report $(if($target){'night-on.json'}else{'night-off.json'})) -Encoding utf8
}
try{
    if(Get-Process -Name 'AutoDarkModeSvc','AutoDarkModeApp','AutoDarkMode' -ErrorAction SilentlyContinue){throw 'Exit Auto Dark Mode before integration testing to avoid competing theme writes.'}
    if($Installed){
        $pkg=Get-AppxPackage -Name LightShift.Desktop | Sort-Object Version -Descending | Select-Object -First 1
        if(!$pkg){throw 'LightShift.Desktop not installed.'}
        $workerRoot=Join-Path $pkg.InstallLocation 'Worker\'
        if(!$SettingsPath){
            $localCache=Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalCache\Local\LightShift\settings.json"
            $localState=Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalState\LightShift\settings.json"
            $plain=Join-Path $env:LOCALAPPDATA 'LightShift\settings.json'
            $found=@(@($localCache,$localState,$plain)|Where-Object {Test-Path -LiteralPath $_})
            if($found.Count -ne 1){throw 'Cannot select one installed settings file safely. Supply -SettingsPath explicitly.'}
            $SettingsPath=$found[0]
        }
    }else{
        $workerRoot=Join-Path $root ('dist\win-'+$Platform.ToLowerInvariant()+'\Worker\')
        if(!$SettingsPath){$SettingsPath=Join-Path $env:LOCALAPPDATA 'LightShift\settings.json'}
    }
    if(!(Test-Path -LiteralPath $SettingsPath)){throw 'Settings file missing. Configure and save LightShift first.'}
    & dotnet build (Join-Path $root 'Tests\LightShift.Tests.csproj') -c Release
    if($LASTEXITCODE -ne 0){throw 'Live probe build failed'}
    $probeDll=Join-Path $root 'Tests\bin\Release\net8.0\LightShift.Tests.dll'
    $cfg=Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8|ConvertFrom-Json
    if(!$cfg.Enabled -or $cfg.Schedule -ne 2 -or $cfg.WindowsTheme -ne 1 -or $cfg.AppsTheme -ne 4){throw 'Configure enabled + follow Night Light + Windows Follow + Apps Reverse, then save. Cursor modes optional.'}
    $worker=GetWorker
    $p=Probe
    if($null -eq $p.Dark){throw 'Production Night Light decoder cannot read current live CloudStore format.'}
    $original=[bool]$p.Dark
    $p|ConvertTo-Json -Depth 6|Set-Content (Join-Path $report 'baseline.json') -Encoding utf8
    Record 'Live Night Light read' 'PASS' "Decoded initial state: $original"
    if(!(SamePlan $p)){throw 'Initial live theme/cursor registry does not match the selected plan. Check the Worker status before transitions.'}
    Write-Host 'Opening Windows Night Light settings. Toggle only when prompted. The script never writes your registry or settings.'
    Start-Process 'ms-settings:nightlight'
    Transition (!$original)
    Transition $original
    if([string]::IsNullOrEmpty($cfg.LightCursor) -or [string]::IsNullOrEmpty($cfg.DarkCursor) -or $cfg.LightCursor -eq $cfg.DarkCursor){Record 'Cursor change' 'SKIP' 'Select two distinct installed cursor schemes for a real cursor scheme transition.'}
    elseif(@($results|Where-Object {$_.result -eq 'FAIL'}).Count -eq 0){Record 'Cursor scheme registry' 'PASS' 'Both configured scheme names matched; actual displayed pointer still requires visual check.'}
    $before=GetWorker;$cpu0=$before.CPU;$id=$before.Id;$watch=[Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Seconds $IdleSeconds
    $after=GetWorker
    if($id -ne $after.Id){Record 'Idle worker' 'FAIL' 'Worker PID changed during sample.'}
    else{$cpu=[math]::Round(100*($after.CPU-$cpu0)/$watch.Elapsed.TotalSeconds/[Environment]::ProcessorCount,3);Record 'Idle worker' 'OBSERVED' "CPU average ${cpu}% of total logical CPU capacity; working set $([math]::Round($after.WorkingSet64/1MB,2)) MiB; private bytes $([math]::Round($after.PrivateMemorySize64/1MB,2)) MiB. Not a power measurement."}
    if($SampleResume){
        $pidBefore=(GetWorker).Id
        $null=Read-Host 'Physically sleep and wake the device, then press Enter. Do not close this console'
        $after=GetWorker;$p=Probe
        if($after.Id -eq $pidBefore -and (SamePlan $p)){Record 'Resume sample' 'OBSERVED' 'Same worker alive and state matches after wake; no proof of a transition during sleep.'}
        else{Record 'Resume sample' 'FAIL' 'Worker changed or current registry does not match.'}
    }else{Record 'Resume sample' 'SKIP' 'Use -SampleResume for physical sleep/wake observation.'}
    Record 'Location consent / login startup / shell icon / actual pointer appearance' 'SKIP' 'Manual integration checks; not proven by registry or worker sampling.'
}catch{Record 'Live integration' 'FAIL' $_.Exception.Message}
finally{
    @($results.ToArray())|ConvertTo-Json -Depth 6|Set-Content (Join-Path $report 'live-results.json') -Encoding utf8
    Write-Host "Report: $report"
    Write-Host 'Restore your previous LightShift settings and Windows Night Light state if necessary.'
}
if(@($results|Where-Object {$_.result -eq 'FAIL'}).Count -gt 0){exit 1}else{exit 0}
