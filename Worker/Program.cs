using LightShift.Core;
using Microsoft.Win32;
using System.Globalization;

namespace LightShift.Worker;
internal static class Program
{
    [MTAThread] static void Main()
    {
        using var mutex=new Mutex(true,Settings.Channel+".Worker",out bool owner);
        if(!owner)return;
        using var signal=new EventWaitHandle(false,EventResetMode.AutoReset,Settings.Channel+".Reload");
        PowerModeChangedEventHandler resume=(_,e)=>{if(e.Mode==PowerModes.Resume)signal.Set();};
        EventHandler time=(_,_)=>signal.Set();
        SystemEvents.PowerModeChanged+=resume;SystemEvents.TimeChanged+=time;
        using var power=new PowerNotifications(signal);
        string wake="startup", previousWatch="", previousThemeWatch="";
        string? appliedCursor=null;
        DateTime lastCursorApply=DateTime.MinValue;
        Personalization.WallpaperPlan? appliedWallpaper=null;
        DateTime lastWallpaperApply=DateTime.MinValue;
        bool? previousDark=null;
        Personalization.ThemePlan? appliedPlan=null;
        DateTime lastApply=DateTime.MinValue;
        Log($"worker start; version={typeof(Program).Assembly.GetName().Version}; pid={Environment.ProcessId}");
        try{
            while(true){
                if(Settings.IsTest&&!TestOwnerAlive())break;
                Settings s;
                try{s=Settings.Load();}catch(Exception ex){Status("配置读取失败："+ex.Message);Log($"settings read failed: {ex.GetType().Name}; hr=0x{ex.HResult:X8}");wake=signal.WaitOne(Settings.IsTest?TimeSpan.FromSeconds(1):TimeSpan.FromMinutes(1))?"reload/resume":"timeout";continue;}
                if(!s.Enabled){Status("自动切换已关闭");Log("worker disabled by configuration");break;}
                bool needsSchedule=Personalization.RequiresSchedule(s);
                bool followsSystem=Personalization.NeedsSystemTheme(s);
                bool nightMode=!Settings.IsTest&&needsSchedule&&s.Schedule==ScheduleMode.NightLight;
                string themeInfo="no asset follows system";
                using var themeWatch=!Settings.IsTest&&followsSystem?WatchParent(Personalization.ThemeKey+@"\Value",true,out themeInfo):null;
                if(themeInfo!=previousThemeWatch){Log("system asset theme watcher: "+themeInfo);previousThemeWatch=themeInfo;}
                string modernInfo="not in Night Light mode",legacyInfo=modernInfo;
                using var modern=nightMode?WatchParent(NightLight.StatePath,true,out modernInfo):null;
                using var legacy=nightMode?WatchParent(NightLight.LegacyPath,modern is null,out legacyInfo):null;
                if(nightMode){
                    string watchState=$"modern={modernInfo}; legacy={legacyInfo}";
                    if(watchState!=previousWatch){Log(watchState);previousWatch=watchState;}
                }else previousWatch="";
                TimeSpan delay;
                string policy="solar",source="none",outcome="unchanged";
                var evaluation=System.Diagnostics.Stopwatch.StartNew();
                try{
                    bool dark; string description;
                    if(!needsSchedule){
                        dark=false;description="无需时段计划；光标和壁纸可独立跟随 Windows 系统主题";
                        policy="system-theme";delay=TimeSpan.FromMinutes(5);
                    }else if(s.Schedule==ScheduleMode.NightLight){
                        string? sourcePath=null;
                        dark=(Settings.IsTest?ReadTestNight():NightLight.Read(out sourcePath))??throw new InvalidOperationException("无法读取 Windows 夜间模式状态；暂不切换。请先在系统设置中打开或关闭一次夜间模式。");
                        source=Settings.IsTest?"test":sourcePath==NightLight.StatePath?"modern":"legacy";
                        bool covered=WorkerWaitPolicy.Covers(modern?.Path,sourcePath)||WorkerWaitPolicy.Covers(legacy?.Path,sourcePath);
                        policy=Settings.IsTest?"test":covered?"healthy":"retry-watch";
                        description="跟随 Windows 夜间模式"; delay=WorkerWaitPolicy.NightLightDelay(covered,Settings.IsTest);
                    }else{
                        var (lat,lon)=s.Position;if(!Settings.Valid(lat,lon))throw new InvalidOperationException("尚未设置有效地理坐标");
                        TimeZoneInfo.ClearCachedData();var now=Settings.IsTest?DateTimeOffset.Parse(File.ReadAllText(Path.Combine(Settings.Folder,"clock.txt")),CultureInfo.InvariantCulture):DateTimeOffset.Now;var zone=Settings.IsTest?TimeZoneInfo.CreateCustomTimeZone("Test UTC+8",TimeSpan.FromHours(8),"Test UTC+8","Test UTC+8"):TimeZoneInfo.Local;var result=Solar.Decide(now,lat!.Value,lon!.Value,zone);dark=result.Dark;
                        string F(DateTimeOffset? t)=>t is {} v?TimeZoneInfo.ConvertTime(v,zone).ToString("HH:mm",CultureInfo.InvariantCulture):"—";
                        description=$"日出 {F(result.Today.Sunrise)} · 日落 {F(result.Today.Sunset)} · 下次检查 {TimeZoneInfo.ConvertTime(result.Next,zone):MM-dd HH:mm}";
                        delay=result.Next-now;
                    }
                    if(Settings.IsTest){
                        // A scheduled Windows theme write would update the simulated OS theme.
                        // When Windows mode is unchanged, the fixture represents external system changes.
                        int? target=Personalization.ThemeValue(s.WindowsTheme,dark);
                        bool? systemDark=target.HasValue?target.Value==0:ReadTestSystemDark();
                        var json=System.Text.Json.JsonSerializer.Serialize(new { Dark=dark, SystemDark=systemDark, Plan=Personalization.Plan(s,dark,systemDark) });
                        var path=Path.Combine(Settings.Folder,"decision.json"); File.WriteAllText(path+".tmp",json); File.Move(path+".tmp",path,true);
                    }else{
                        var plan=Personalization.Plan(s,dark) with { Cursor="", Wallpaper="", WallpaperPosition=null };
                        // Keep ordinary checks read-only unless a policy
                        // changes, an explicit reload/resume happens, or periodic reconciliation is due.
                        if(plan!=appliedPlan || wake=="reload/resume" || DateTime.UtcNow-lastApply>=TimeSpan.FromMinutes(5)){
                            Personalization.ApplyScheduled(s,dark);appliedPlan=plan;lastApply=DateTime.UtcNow;outcome="reconciled";
                            Log($"applied: dark={dark}; mode={s.Schedule}; wake={wake}");
                        }
                    }
                    if(previousDark!=dark){Log($"state changed: dark={dark}; mode={s.Schedule}; wake={wake}");previousDark=dark;}
                    Status(needsSchedule?(dark?"当前时段：深色":"当前时段：浅色")+"\n"+description:description);
                }catch(Exception ex){Status(ex.Message);Log($"apply/read failed: {ex.GetType().Name}; hr=0x{ex.HResult:X8}");appliedPlan=null;outcome="failed";policy="retry-error";delay=nightMode?WorkerWaitPolicy.NightLightDelay(false):TimeSpan.FromMinutes(1);}
                // Both assets read the same actual system theme after scheduled theme writes.
                // A failed schedule, cursor or wallpaper must not suppress the other asset.
                if(!Settings.IsTest){
                    bool? systemDark=null;
                    try{if(followsSystem)systemDark=Personalization.ReadWindowsDark();}
                    catch(Exception ex){
                        Log($"system theme read failed: {ex.GetType().Name}; hr=0x{ex.HResult:X8}");
                        if(delay>TimeSpan.FromMinutes(1))delay=TimeSpan.FromMinutes(1);
                    }
                    try{
                        string cursor=Personalization.CursorForSystem(s,systemDark);
                        if(string.IsNullOrWhiteSpace(cursor))appliedCursor=cursor;
                        else if(cursor!=appliedCursor||wake=="reload/resume"||DateTime.UtcNow-lastCursorApply>=TimeSpan.FromMinutes(5)){
                            Personalization.ApplySystemCursor(cursor);appliedCursor=cursor;lastCursorApply=DateTime.UtcNow;
                            Log($"cursor reconciled: systemDark={systemDark}; mode={s.CursorMode}; wake={wake}");
                        }
                    }catch(Exception ex){
                        appliedCursor=null;Status("光标切换失败："+ex.Message);
                        Log($"cursor apply failed: {ex.GetType().Name}; hr=0x{ex.HResult:X8}");
                        if(delay>TimeSpan.FromMinutes(1))delay=TimeSpan.FromMinutes(1);
                    }
                    try{
                        var wallpaper=Personalization.WallpaperForSystem(s,systemDark);
                        if(wallpaper.Position is null)appliedWallpaper=wallpaper;
                        else if(wallpaper!=appliedWallpaper||wake=="reload/resume"||DateTime.UtcNow-lastWallpaperApply>=TimeSpan.FromMinutes(5)){
                            Personalization.ApplySystemWallpaper(wallpaper);appliedWallpaper=wallpaper;lastWallpaperApply=DateTime.UtcNow;
                            Log($"wallpaper reconciled: systemDark={systemDark}; mode={s.WallpaperMode}; wake={wake}");
                        }
                    }catch(Exception ex){
                        appliedWallpaper=null;Status("壁纸切换失败："+ex.Message);
                        Log($"wallpaper apply failed: {ex.GetType().Name}; hr=0x{ex.HResult:X8}");
                        if(delay>TimeSpan.FromMinutes(1))delay=TimeSpan.FromMinutes(1);
                    }
                }
                if(!Settings.IsTest&&followsSystem&&(themeWatch is null||themeWatch.Path!=Personalization.ThemeKey)&&delay>TimeSpan.FromSeconds(10))
                    delay=TimeSpan.FromSeconds(10);
                // A five-minute awake-time fallback covers missed Modern Standby callbacks.
                int ms=(int)Math.Clamp(delay.TotalMilliseconds,1000,TimeSpan.FromMinutes(5).TotalMilliseconds);
                if(Settings.IsTest)ms=Math.Min(ms,1000);
                Log($"cycle: mode={s.Schedule}; wake={wake}; source={source}; policy={policy}; waitMs={ms}; outcome={outcome}; evalMs={evaluation.ElapsedMilliseconds}");
                var handles=new List<WaitHandle>{signal};
                if(modern is not null)handles.Add(modern.Changed);
                if(legacy is not null)handles.Add(legacy.Changed);
                int themeIndex=-1;
                if(themeWatch is not null){themeIndex=handles.Count;handles.Add(themeWatch.Changed);}
                int index=WaitHandle.WaitAny(handles.ToArray(),ms);
                wake=index==WaitHandle.WaitTimeout?"timeout":index==0?"reload/resume":index==themeIndex?"system theme notification":"registry notification";
            }
        }finally{Log("worker exit");SystemEvents.PowerModeChanged-=resume;SystemEvents.TimeChanged-=time;mutex.ReleaseMutex();}
    }
    static bool TestOwnerAlive(){
        if(!int.TryParse(Environment.GetEnvironmentVariable("LIGHTSHIFT_TEST_OWNER"),out int id))return false;
        try{using var p=System.Diagnostics.Process.GetProcessById(id);return !p.HasExited;}catch{return false;}
    }
    static bool? ReadTestNight()=>File.ReadAllText(Path.Combine(Settings.Folder,"night.txt")).Trim() switch {"on"=>true,"off"=>false,_=>null};
    static bool? ReadTestSystemDark(){
        var path=Path.Combine(Settings.Folder,"system-theme.txt");
        return File.Exists(path)?File.ReadAllText(path).Trim() switch {"dark"=>true,"light"=>false,_=>(bool?)null}:null;
    }
    static string? lastStatus;
    static void Status(string value){if(lastStatus==value)return;try{Directory.CreateDirectory(Settings.Folder);File.WriteAllText(Settings.StatusPath,value);lastStatus=value;}catch{}}
    static RegistryWatch? WatchParent(string statePath,bool allowAncestor,out string diagnostic)
    {
        // Watch parent (including state key recreation); if absent, watch one stable
        // ancestor. Re-open each cycle so CloudStore replacement cannot strand a handle.
        string parent=statePath[..statePath.LastIndexOf('\\')];
        var watch=RegistryWatch.Open(parent,out diagnostic);
        if(watch is not null || !allowAncestor)return watch;
        string first=diagnostic;
        watch=RegistryWatch.Open(parent[..parent.LastIndexOf('\\')],out diagnostic);
        diagnostic=first+"; fallback: "+diagnostic;return watch;
    }
    static void Log(string value){
        try{
            Directory.CreateDirectory(Settings.Folder);
            string path=Path.Combine(Settings.Folder,"worker.log");
            string line=$"{DateTimeOffset.Now:O} {value}\n";
            const int maxBytes=256*1024;
            if(File.Exists(path)&&new FileInfo(path).Length+System.Text.Encoding.UTF8.GetByteCount(line)>maxBytes)File.Move(path,path+".old",true);
            File.AppendAllText(path,line);
        }catch{}
    }
}
