[CmdletBinding()]
param([string]$LiveScript)
$ErrorActionPreference='Stop'
# Resolve paths after parameter binding, including Windows PowerShell 5.1.
$root=$PSScriptRoot
if([string]::IsNullOrWhiteSpace($root)){
    $scriptPath=$MyInvocation.MyCommand.Path
    if([string]::IsNullOrWhiteSpace($scriptPath)){throw 'Run this file as a .ps1 script, not as pasted code.'}
    $root=Split-Path -LiteralPath $scriptPath
}
if([string]::IsNullOrWhiteSpace($LiveScript)){
    $LiveScript=Join-Path $root 'integration-full-live-auto.ps1'
}
if(!(Test-Path -LiteralPath $LiveScript -PathType Leaf)){throw "Missing test script: $LiveScript"}
$LiveScript=(Resolve-Path -LiteralPath $LiveScript).ProviderPath
$report=Join-Path $root ('dist\test-reports\nightlight-notify-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,6))
New-Item -ItemType Directory -Path $report -Force|Out-Null
$log=Join-Path $report 'outside-notify.log'
if(-not ('LightShiftNotifyProbe' -as [type])){
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Threading;
using System.Runtime.InteropServices;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;
public sealed class LightShiftNotifyProbe : IDisposable {
    const string Parent = @"Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate";
    const string Leaf = Parent + @"\windows.data.bluelightreduction.bluelightreductionstate";
    [DllImport("advapi32.dll")]
    static extern int RegNotifyChangeKeyValue(SafeRegistryHandle key, [MarshalAs(UnmanagedType.Bool)] bool subtree, uint filter, SafeWaitHandle evt, [MarshalAs(UnmanagedType.Bool)] bool async);
    readonly ManualResetEvent stop = new ManualResetEvent(false);
    readonly CountdownEvent ready = new CountdownEvent(2);
    readonly Thread[] threads = new Thread[2];
    readonly object gate = new object();
    readonly string log;
    public LightShiftNotifyProbe(string file) {
        log=file;
        threads[0]=new Thread(delegate(){Run("parent", Parent,true);});
        threads[1]=new Thread(delegate(){Run("leaf",Leaf,false);});
        foreach(Thread t in threads){t.IsBackground=true;t.Start();}
    }
    public bool WaitReady(int ms){return ready.Wait(ms);}
    void Write(string text){lock(gate){File.AppendAllText(log,DateTimeOffset.Now.ToString("O")+" "+text+Environment.NewLine);}}
    string Read(){try{using(var key=Registry.CurrentUser.OpenSubKey(Leaf)){var bytes=key==null?null:key.GetValue("Data") as byte[];return bytes==null?"missing":BitConverter.ToString(bytes);}}catch(Exception e){return "read error: "+e.Message;}}
    void Run(string name,string path,bool subtree){
        bool initial=true;
        try {
            while(!stop.WaitOne(0)){
                using(var key=Registry.CurrentUser.OpenSubKey(path))
                using(var evt=new AutoResetEvent(false)){
                    if(key==null){Write(name+" key missing");break;}
                    int rc=RegNotifyChangeKeyValue(key.Handle,subtree,0x1|0x4|0x10000000,evt.SafeWaitHandle,true);
                    Write(name+" armed rc="+rc+" data="+Read());
                    if(initial){initial=false;ready.Signal();}
                    if(rc!=0)break;
                    if(WaitHandle.WaitAny(new WaitHandle[]{stop,evt})==0)break;
                    Write(name+" NOTIFIED data="+Read());
                }
            }
        }catch(Exception e){Write(name+" error: "+e.ToString());}
        finally{if(initial)ready.Signal();Write(name+" stopped");}
    }
    public void Dispose(){stop.Set();foreach(var t in threads)t.Join();ready.Dispose();stop.Dispose();}
}
'@
}
$probe=New-Object LightShiftNotifyProbe -ArgumentList $log
try{
    if(-not $probe.WaitReady(10000)){throw 'Registry probe startup timed out.'}
    Write-Host "Outside-package watchers armed. Running the existing Night Light automation."
    $exe=Join-Path $PSHOME 'powershell.exe'
    if(!(Test-Path $exe)){$exe=Join-Path $PSHOME 'pwsh.exe'}
    & $exe -NoProfile -ExecutionPolicy Bypass -File $LiveScript -NightLightOnly
    $code=$LASTEXITCODE
}finally{
    $probe.Dispose()
    $pkg=Get-AppxPackage -Name LightShift.Desktop|Sort-Object Version -Descending|Select-Object -First 1
    if($pkg){$workerLog=Join-Path $env:LOCALAPPDATA ("Packages\"+$pkg.PackageFamilyName+"\LocalCache\Local\LightShift\worker.log");if(Test-Path -LiteralPath $workerLog){Get-Content -LiteralPath $workerLog -Tail 120|Set-Content -LiteralPath (Join-Path $report 'worker-tail.log') -Encoding UTF8}}
    Write-Host "`n=== Outside package notifications ==="
    Get-Content -LiteralPath $log
    Write-Host "Report: $report"
}
if($code -ne 0){Write-Warning "Existing live script exited with code $code"}
