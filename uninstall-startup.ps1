$ErrorActionPreference='Stop'
Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name LightShift -ErrorAction SilentlyContinue
# Stop only this application, leaving the current Windows theme and cursor in place.
Get-Process -Name LightShift.Worker -ErrorAction SilentlyContinue | Stop-Process
$p=Join-Path $env:LOCALAPPDATA 'LightShift\settings.json'
if(Test-Path $p){$s=Get-Content -Raw $p | ConvertFrom-Json;$s.Enabled=$false;$s.StartAtLogin=$false;$s|ConvertTo-Json|Set-Content -Encoding utf8 $p}
