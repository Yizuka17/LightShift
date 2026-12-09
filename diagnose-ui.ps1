$ErrorActionPreference='Continue'
$p=Get-AppxPackage -Name LightShift.Desktop
if(!$p){throw 'LightShift.Desktop is not registered for this user.'}
$p | Format-List Name,Version,PackageFamilyName,InstallLocation,Status
$logPaths=@("$env:LOCALAPPDATA\LightShift\startup.log", "$env:LOCALAPPDATA\Packages\$($p.PackageFamilyName)\LocalCache\Local\LightShift\startup.log")
$since=Get-Date
Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$($p.PackageFamilyName)!App"
Start-Sleep -Seconds 5
Get-Process LightShift -ErrorAction SilentlyContinue | Format-Table Id,ProcessName,MainWindowHandle,MainWindowTitle
foreach($path in $logPaths){if(Test-Path $path){Write-Host "--- $path";Get-Content $path -Tail 30}}
Get-WinEvent -FilterHashtable @{LogName='Application';StartTime=$since.AddSeconds(-2)} -ErrorAction SilentlyContinue | Where-Object {$_.Message -match 'LightShift'} | Format-List TimeCreated,Id,ProviderName,Message
Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-AppModel-Runtime/Admin';StartTime=$since.AddSeconds(-2)} -ErrorAction SilentlyContinue | Where-Object {$_.Message -match 'LightShift'} | Format-List TimeCreated,Id,ProviderName,Message
