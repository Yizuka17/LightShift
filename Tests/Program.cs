using LightShift.Core;
using Microsoft.Win32;
using System.Text.Json;
if(args.Length>0 && args[0]=="--live-probe") {
    if(!OperatingSystem.IsWindows() || args.Length!=2) { Console.Error.WriteLine("Use --live-probe <settings.json> on Windows"); Environment.ExitCode=2; return; }
    var settings=JsonSerializer.Deserialize<Settings>(File.ReadAllText(args[1])) ?? throw new InvalidDataException("settings.json empty");
    bool? dark=NightLight.Read();
    var plan=dark.HasValue ? Personalization.Plan(settings,dark.Value,Personalization.ReadWindowsDark()) : null;
    using var theme=Registry.CurrentUser.OpenSubKey(Personalization.ThemeKey);
    using var cursors=Registry.CurrentUser.OpenSubKey(@"Control Panel\Cursors");
    var windows=theme?.GetValue("SystemUsesLightTheme") as int?;
    var apps=theme?.GetValue("AppsUseLightTheme") as int?;
    var cursor=cursors?.GetValue("") as string;
    Console.WriteLine(JsonSerializer.Serialize(new { Dark=dark, Windows=windows, Apps=apps, Cursor=cursor, Plan=plan, Enabled=settings.Enabled, Schedule=(int)settings.Schedule }));
    return;
}

static void Check(bool ok,string label){if(!ok)throw new Exception("FAIL: "+label);Console.WriteLine("PASS: "+label);}
var china=TimeZoneInfo.CreateCustomTimeZone("UTC+8",TimeSpan.FromHours(8),"UTC+8","UTC+8");
var day=new DateTime(2026,12,9);
var sh=Solar.Calculate(day,31.23,121.47,china);
var rise=TimeZoneInfo.ConvertTime(sh.Sunrise!.Value,china);var set=TimeZoneInfo.ConvertTime(sh.Sunset!.Value,china);
Check(rise.Hour==6 && rise.Minute>=35 && rise.Minute<=55,"Shanghai winter sunrise");Check(set.Hour==16 && set.Minute>=40,"Shanghai winter sunset");
Check(!Solar.Decide(new DateTimeOffset(2026,12,9,12,0,0,TimeSpan.FromHours(8)),31.23,121.47,china).Dark,"day is light");
Check(Solar.Decide(new DateTimeOffset(2026,12,9,22,0,0,TimeSpan.FromHours(8)),31.23,121.47,china).Dark,"night is dark");
Check(Solar.Decide(set,31.23,121.47,china).Dark,"sunset boundary");Check(!Solar.Decide(rise,31.23,121.47,china).Dark,"sunrise boundary");
Check(Solar.Calculate(new DateTime(2026,12,21),80,20,TimeZoneInfo.Utc).PolarDark,"polar night");Check(!Solar.Calculate(new DateTime(2026,6,21),80,20,TimeZoneInfo.Utc).PolarDark,"polar day");
Check(Personalization.ThemeValue(ThemeMode.Follow,true)==0&&Personalization.ThemeValue(ThemeMode.Reverse,true)==1&&Personalization.ThemeValue(ThemeMode.Unchanged,true)==null,"theme mapping");
byte[] Envelope(string inner){var data=Convert.FromHexString(inner);return [0x43,0x42,1,0,0x0A,2,1,0,0x2A,6,1,0x2A,0x2B,0x0E,(byte)data.Length,..data,0,0,0];}
Check(NightLight.Decode(Envelope("43420100100000"))==true,"Night Light on");Check(NightLight.Decode(Envelope("43420100D00A02C6140100"))==false,"Night Light off");Check(NightLight.Decode([1,2,3])==null,"invalid state rejected");Check(NightLight.Decode(Envelope("43420100100100"))==null,"unknown status rejected");
foreach(var (mode,dayValue,nightValue) in new (ThemeMode,int?,int?)[]{(ThemeMode.Unchanged,null,null),(ThemeMode.Follow,1,0),(ThemeMode.Light,1,1),(ThemeMode.Dark,0,0),(ThemeMode.Reverse,0,1)})
    Check(Personalization.ThemeValue(mode,false)==dayValue&&Personalization.ThemeValue(mode,true)==nightValue,"theme matrix: "+mode);
var sample=new Settings{WindowsTheme=ThemeMode.Follow,AppsTheme=ThemeMode.Reverse,LightCursor="light",DarkCursor="dark",Latitude=31.23,Longitude=121.47,LocationLatitude=35.68,LocationLongitude=139.69};
Check(Personalization.Plan(sample,false,false)==new Personalization.ThemePlan(1,0,"light"),"day plan independent Windows/apps/cursor");
Check(Personalization.Plan(sample,true,true)==new Personalization.ThemePlan(0,1,"dark"),"night plan independent Windows/apps/cursor");
var legacy=JsonSerializer.Deserialize<Settings>("""{"WindowsTheme":0,"AppsTheme":0,"LightCursor":"light","DarkCursor":"dark"}""")!;
Check(legacy.CursorMode==ThemeMode.Follow&&legacy.WallpaperMode==ThemeMode.Unchanged&&legacy.WallpaperPosition==WallpaperPosition.Fill,"v0.2.15 settings migration defaults");
Check(Personalization.Plan(legacy,true,false).Cursor=="light"&&Personalization.Plan(legacy,true,false).Wallpaper=="","legacy cursor follows observed Windows theme even when scheduled night");
var assets=new Settings{WindowsTheme=ThemeMode.Unchanged,AppsTheme=ThemeMode.Unchanged,LightCursor="light",DarkCursor="dark",LightWallpaper="day.jpg",DarkWallpaper="night.png",WallpaperPosition=WallpaperPosition.Span};
foreach(var (mode,dayValue,nightValue) in new (ThemeMode,string,string)[]{(ThemeMode.Unchanged,"",""),(ThemeMode.Follow,"day.jpg","night.png"),(ThemeMode.Light,"day.jpg","day.jpg"),(ThemeMode.Dark,"night.png","night.png"),(ThemeMode.Reverse,"night.png","day.jpg")}){
    assets.WallpaperMode=mode;assets.CursorMode=mode;
    foreach(var (dark,expected) in new[]{(false,nightValue),(true,dayValue)}){
        var plan=Personalization.Plan(assets,dark,!dark);
        Check(plan.Windows is null&&plan.Apps is null&&plan.Wallpaper==expected&&plan.WallpaperPosition==(expected==""?(WallpaperPosition?)null:WallpaperPosition.Span)&&plan.Cursor==Personalization.SelectAsset(mode,!dark,"light","dark"),"independent assets: "+mode+" dark="+dark);
    }
}
assets.WallpaperMode=ThemeMode.Follow;assets.LightWallpaper="";assets.CursorMode=ThemeMode.Dark;
Check(Personalization.Plan(assets,true,false).WallpaperPosition is null&&Personalization.Plan(assets,true,false).Cursor=="dark","unselected wallpaper does not change fit or cursor");
assets.WindowsTheme=ThemeMode.Dark;assets.AppsTheme=ThemeMode.Light;assets.WallpaperMode=ThemeMode.Reverse;assets.CursorMode=ThemeMode.Reverse;
Check(Personalization.Plan(assets,false,true)==new Personalization.ThemePlan(0,1,"light","",null),"pinned theme plan, both assets reverse observed system theme only");
assets.LightWallpaper="day.jpg";
Check(Personalization.DecodeWindowsDark(0)==true&&Personalization.DecodeWindowsDark(1)==false&&Personalization.DecodeWindowsDark(null)==null&&Personalization.DecodeWindowsDark("0")==null&&Personalization.DecodeWindowsDark(2)==null,"Windows SystemUsesLightTheme decode");
assets.CursorMode=ThemeMode.Follow;
assets.WindowsTheme=ThemeMode.Unchanged;assets.AppsTheme=ThemeMode.Reverse;assets.WallpaperMode=ThemeMode.Follow;
Check(Personalization.Plan(assets,false,true).Cursor=="dark"&&Personalization.Plan(assets,false,true).Wallpaper=="night.png"&&Personalization.Plan(assets,true,false).Cursor=="light"&&Personalization.Plan(assets,true,false).Wallpaper=="day.jpg","both assets ignore application theme and opposite schedule state");
Check(Personalization.CursorForSystem(assets,null)==""&&Personalization.WallpaperForSystem(assets,null).Position is null,"unreadable Windows theme retains cursor and wallpaper");
assets.AppsTheme=ThemeMode.Unchanged;assets.WallpaperMode=ThemeMode.Unchanged;
Check(!Personalization.RequiresSchedule(assets)&&Personalization.NeedsSystemTheme(assets),"cursor-only operation does not require schedule or location");
assets.WallpaperMode=ThemeMode.Dark;assets.WindowsTheme=ThemeMode.Light;
Check(!Personalization.RequiresSchedule(assets),"fixed personalization does not require schedule");
assets.WallpaperMode=ThemeMode.Reverse;Check(!Personalization.RequiresSchedule(assets)&&Personalization.NeedsSystemTheme(assets),"reverse wallpaper uses system theme only");
assets.CursorMode=ThemeMode.Unchanged;assets.WallpaperMode=ThemeMode.Follow;Check(!Personalization.RequiresSchedule(assets)&&Personalization.NeedsSystemTheme(assets),"wallpaper-only needs system watch not schedule");
assets.CursorMode=ThemeMode.Reverse;Check(Personalization.CursorForSystem(assets,true)=="light"&&Personalization.CursorForSystem(assets,false)=="dark","reverse follows Windows actual theme");
Check(sample.Position.lat==35.68&&sample.Position.lon==139.69,"cached position selected");sample.Schedule=ScheduleMode.Coordinates;
Check(sample.Position.lat==31.23&&sample.Position.lon==121.47,"manual position selected");
Check(!Settings.Valid(double.NaN,0)&&!Settings.Valid(91,0)&&!Settings.Valid(0,-181)&&!Settings.Valid(null,0)&&Settings.Valid(-90,180),"coordinate validation");
Check(Solar.Decide(set.AddSeconds(-1),31.23,121.47,china).Dark==false,"just before sunset");
Check(Solar.Decide(rise.AddSeconds(-1),31.23,121.47,china).Dark,"just before sunrise");
Check(Solar.Decide(set.AddSeconds(1),31.23,121.47,china).Next>set,"next event after sunset");
var summer=Solar.Calculate(new DateTime(2026,6,21),31.23,121.47,china);
Check(summer.Sunset!.Value-summer.Sunrise!.Value>sh.Sunset!.Value-sh.Sunrise!.Value,"summer day longer than winter");
var ny=TimeZoneInfo.FindSystemTimeZoneById(OperatingSystem.IsWindows()?"Eastern Standard Time":"America/New_York");
var dst=Solar.Calculate(new DateTime(2026,3,8),40.71,-74.0,ny);
Check(TimeZoneInfo.ConvertTime(dst.Sunrise!.Value,ny).Offset==TimeSpan.FromHours(-4),"DST spring transition");
var fixture=Envelope("43420100100000");for(int i=0;i<fixture.Length;i++)Check(NightLight.Decode(fixture[..i])==null,"truncated night-light fixture length "+i);
var oldTestRoot=Environment.GetEnvironmentVariable("LIGHTSHIFT_TEST_ROOT");var testDir=Path.Combine(Path.GetTempPath(),"LightShift.CoreTest."+Guid.NewGuid().ToString("N"));
try{Environment.SetEnvironmentVariable("LIGHTSHIFT_TEST_ROOT",testDir);sample.Enabled=true;sample.StartAtLogin=true;sample.CursorMode=ThemeMode.Dark;sample.WallpaperMode=ThemeMode.Reverse;sample.LightWallpaper="day.jpg";sample.DarkWallpaper="night.png";sample.WallpaperPosition=WallpaperPosition.Fit;sample.Save();var reload=Settings.Load();Check(reload.Enabled&&reload.StartAtLogin&&reload.Schedule==sample.Schedule&&reload.Position==sample.Position&&reload.DarkCursor==sample.DarkCursor&&reload.AppsTheme==sample.AppsTheme&&reload.CursorMode==sample.CursorMode&&reload.WallpaperMode==sample.WallpaperMode&&reload.LightWallpaper==sample.LightWallpaper&&reload.DarkWallpaper==sample.DarkWallpaper&&reload.WallpaperPosition==sample.WallpaperPosition,"isolated settings round trip");Check(Directory.GetFiles(testDir,"*.tmp").Length==0,"atomic save cleanup");
    bool blocked=false;try{Personalization.Apply(sample,true);}catch(InvalidOperationException){blocked=true;}Check(blocked,"test guard blocks live personalization");
}finally{Environment.SetEnvironmentVariable("LIGHTSHIFT_TEST_ROOT",oldTestRoot);if(Directory.Exists(testDir))Directory.Delete(testDir,true);}

// Regression fixtures from actual Windows CloudStore state transitions (2026-12-09).
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06A89FE5D8062A2B0E12434201001000C614E8D5E692C8FBE1EE0100000000"))==true,"real Night Light fixture: before off");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06DAB3E5D8062A2B0E1343420100D00A02C614C8C9F0B2A9FCE1EE0100000000"))==false,"real Night Light fixture: after off");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A0688B4E5D8062A2B0E15434201001000D00A02C61493D6858EABFCE1EE0100000000"))==true,"real Night Light fixture: after on");
// Exercise the real Win32 change notification using a temporary, unrelated key.
if(OperatingSystem.IsWindows()){
    string watchPath=@"Software\LightShift.Tests\"+Guid.NewGuid().ToString("N");
    try{
        using var parent=Registry.CurrentUser.CreateSubKey(watchPath);
        using(var child=parent.CreateSubKey("State")){child.SetValue("Data",0);}
        for(int i=1;i<=2;i++){
            using var watch=RegistryWatch.Open(watchPath,out var diagnostic);
            Check(watch is not null,"registry watcher armed: "+diagnostic);
            using(var child=parent.OpenSubKey("State",true)!){child.SetValue("Data",i);}
            Check(watch!.Changed.WaitOne(3000),"registry value notification #"+i);
        }
        using(var watch=RegistryWatch.Open(watchPath,out var diagnostic)){
            Check(watch is not null,"registry watcher armed before replacement: "+diagnostic);
            parent.DeleteSubKeyTree("State");using(var child=parent.CreateSubKey("State")){child.SetValue("Data",3);}
            Check(watch!.Changed.WaitOne(3000),"registry child replacement notification");
        }
    }finally{Registry.CurrentUser.DeleteSubKeyTree(watchPath,false);}
}else Console.WriteLine("SKIP: native Windows registry notification test");

// Healthy source coverage is required, not merely an armed unrelated key.
string modernParent=NightLight.StatePath[..NightLight.StatePath.LastIndexOf('\\')];
string legacyParent=NightLight.LegacyPath[..NightLight.LegacyPath.LastIndexOf('\\')];
Check(WorkerWaitPolicy.Covers(modernParent,NightLight.StatePath),"modern source covered");
Check(WorkerWaitPolicy.Covers(legacyParent,NightLight.LegacyPath),"legacy source covered");
Check(!WorkerWaitPolicy.Covers(legacyParent,NightLight.StatePath),"unrelated watch not healthy");
Check(!WorkerWaitPolicy.Covers(null,NightLight.StatePath)&&!WorkerWaitPolicy.Covers(modernParent,null),"missing watch or source retries");
Check(!WorkerWaitPolicy.Covers(modernParent[..modernParent.LastIndexOf('\\')],NightLight.StatePath),"broad ancestor watch uses retry");
Check(WorkerWaitPolicy.NightLightDelay(true)==TimeSpan.FromMinutes(5),"healthy 300-second fallback");
Check(WorkerWaitPolicy.NightLightDelay(false)==TimeSpan.FromSeconds(10),"uncovered source 10-second recovery");
Check(WorkerWaitPolicy.NightLightDelay(true,true)==TimeSpan.FromSeconds(1),"isolated test fast wait");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A0697EEE5D8062A2B0E1343420100D00A02C61480C79E9EC0FEE1EE0100000000"))==false,"live fixture round 1 step 1");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A069DEEE5D8062A2B0E15434201001000D00A02C614EDD5C2B8C0FEE1EE0100000000"))==true,"live fixture round 1 step 2");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06A2EEE5D8062A2B0E1343420100D00A02C61486B4C7D1C0FEE1EE0100000000"))==false,"live fixture round 2 step 1");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06A7EEE5D8062A2B0E15434201001000D00A02C614CAF4D9EAC0FEE1EE0100000000"))==true,"live fixture round 2 step 2");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06ADEEE5D8062A2B0E1343420100D00A02C614BC87A984C1FEE1EE0100000000"))==false,"live fixture round 3 step 1");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06B2EEE5D8062A2B0E15434201001000D00A02C614B0ECC09DC1FEE1EE0100000000"))==true,"live fixture round 3 step 2");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06B7EEE5D8062A2B0E1343420100D00A02C6148884FBB6C1FEE1EE0100000000"))==false,"live fixture round 4 step 1");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06BDEEE5D8062A2B0E15434201001000D00A02C6148CF1D0D0C1FEE1EE0100000000"))==true,"live fixture round 4 step 2");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06C2EEE5D8062A2B0E1343420100D00A02C6148D86AEE8C1FEE1EE0100000000"))==false,"live fixture round 5 step 1");
Check(NightLight.Decode(Convert.FromHexString("434201000A0201002A06C7EEE5D8062A2B0E15434201001000D00A02C614F1C0C281C2FEE1EE0100000000"))==true,"live fixture round 5 step 2");
