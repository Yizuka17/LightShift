param([ValidateSet('x64','ARM64')][string]$Platform='x64', [switch]$FrameworkDependent)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$rid='win-'+$Platform.ToLowerInvariant()
$out=Join-Path $root "dist\$rid"
$stage=Join-Path $root "dist\.$rid-build"
if(Test-Path $stage){Remove-Item $stage -Recurse -Force}
$selfContained=if($FrameworkDependent){'false'}else{'true'}
function Run-Dotnet { & dotnet @args; if($LASTEXITCODE -ne 0){throw "dotnet failed ($LASTEXITCODE): $args"} }
Run-Dotnet run --project "$root\Tests\LightShift.Tests.csproj" -c Release
# Avoid stale generated WinUI resources even when invoked outside the MSIX script.
foreach($dir in @('bin','obj')){ $old=Join-Path $root "UI\$dir"; if(Test-Path $old){Remove-Item $old -Recurse -Force} }
Run-Dotnet publish "$root\UI\LightShift.csproj" -c Release -r $rid -p:Platform=$Platform --self-contained $selfContained -o $stage
# Copy the exact app PRI from the clean SDK build. dotnet publish can omit it.
$buildPri=Join-Path $root "UI\bin\$Platform\Release\net8.0-windows10.0.19041.0\$rid\LightShift.pri"
if(!(Test-Path -LiteralPath $buildPri)){
    $candidates=@(Get-ChildItem -LiteralPath "$root\UI\bin" -Recurse -File -Filter 'LightShift.pri' | Where-Object {$_.Directory.Name -eq $rid})
    if($candidates.Count -ne 1){throw "Expected exactly one SDK-built LightShift.pri, found $($candidates.Count)."}
    $buildPri=$candidates[0].FullName
}
$publishPri=Join-Path $stage 'LightShift.pri'
Copy-Item -LiteralPath $buildPri -Destination $publishPri -Force
if((Get-FileHash -LiteralPath $buildPri -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $publishPri -Algorithm SHA256).Hash){throw 'Application PRI copy differs from SDK output.'}
Write-Host "PASS: SDK-generated LightShift.pri copied and SHA256 verified"
Run-Dotnet publish "$root\Worker\LightShift.Worker.csproj" -c Release -r $rid --self-contained $selfContained -o "$stage\Worker"
if(Test-Path $out){Remove-Item $out -Recurse -Force}
Move-Item $stage $out
Write-Host "Ready: $out\LightShift.exe"
