[CmdletBinding()]
param([string]$ReportPath,[ValidateSet('x64','ARM64')][string]$Platform='x64')
$ErrorActionPreference='Stop'
if(!$ReportPath){$latest=Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'dist\test-reports') -Directory | Sort-Object LastWriteTime -Descending | Select-Object -First 1;if(!$latest){throw 'No test reports.'};$ReportPath=$latest.FullName}
Write-Host "Report: $ReportPath"
$files=Get-ChildItem -LiteralPath $ReportPath -File | Where-Object {$_.Name -match '^(startup-.*\.log|Application\.log|result\.json|publish-inventory\.txt)$'}
foreach($file in $files){Write-Host "`n=== $($file.Name) ===";Get-Content -LiteralPath $file.FullName -Encoding UTF8 -Tail 100}
$arch=$Platform.ToLowerInvariant()
foreach($dir in @("dist\win-$arch",'UI\bin','UI\obj')){
    $path=Join-Path $PSScriptRoot $dir
    if(Test-Path $path){Write-Host "`n=== PRI inventory: $dir ===";Get-ChildItem -LiteralPath $path -Recurse -File -Filter '*.pri' | Select-Object FullName,Length | Format-Table -AutoSize | Out-String -Width 240 | Write-Host}
}
