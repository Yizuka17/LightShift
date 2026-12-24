using Microsoft.Win32;
using System.Runtime.InteropServices;
using System.ComponentModel;
namespace LightShift.Core;
public static class Personalization
{
    public const string ThemeKey = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
    const string CursorKey = @"Control Panel\Cursors";
    static readonly string[] Roles = ["Arrow","Help","AppStarting","Wait","Crosshair","IBeam","NWPen","No","SizeNS","SizeWE","SizeNWSE","SizeNESW","SizeAll","UpArrow","Hand","Pin","Person"];
    public record CursorScheme(string Name,string Paths,int Source);
    public static IReadOnlyList<CursorScheme> Schemes()
    {
        var list=new Dictionary<string,CursorScheme>(StringComparer.OrdinalIgnoreCase);
        foreach(var (root,path,source) in new[]{(Registry.LocalMachine,@"SOFTWARE\Microsoft\Windows\CurrentVersion\Control Panel\Cursors\Schemes",2),(Registry.CurrentUser,CursorKey+@"\Schemes",1)})
        { using var key=root.OpenSubKey(path); if(key is null)continue; foreach(var name in key.GetValueNames()) if(key.GetValue(name,null,RegistryValueOptions.DoNotExpandEnvironmentNames) is string paths && !string.IsNullOrWhiteSpace(name))list[name]=new(name,paths,source); }
        return list.Values.OrderBy(x=>x.Name).ToArray();
    }
    public static int? ThemeValue(ThemeMode mode,bool dark)=>mode switch {ThemeMode.Unchanged=>null,ThemeMode.Follow=>dark?0:1,ThemeMode.Reverse=>dark?1:0,ThemeMode.Light=>1,ThemeMode.Dark=>0,_=>null};
    public record ThemePlan(int? Windows, int? Apps, string Cursor, string Wallpaper = "", WallpaperPosition? WallpaperPosition = null);
    public static string SelectAsset(ThemeMode mode, bool dark, string light, string night) => ThemeValue(mode,dark) switch { 1 => light ?? "", 0 => night ?? "", _ => "" };
    // SystemUsesLightTheme describes Windows itself (taskbar/Start), not AppsUseLightTheme.
    public static bool? DecodeWindowsDark(object? value)=>value is int v ? v switch {0=>true,1=>false,_=>null}:null;
    public static bool? ReadWindowsDark()
    {
        using var key=Registry.CurrentUser.OpenSubKey(ThemeKey);
        return DecodeWindowsDark(key?.GetValue("SystemUsesLightTheme"));
    }
    static bool UsesSystemTheme(ThemeMode mode,string light,string dark) =>
        (mode is ThemeMode.Follow or ThemeMode.Reverse) && (!string.IsNullOrWhiteSpace(light)||!string.IsNullOrWhiteSpace(dark));
    public static bool NeedsSystemTheme(Settings s) =>
        UsesSystemTheme(s.CursorMode,s.LightCursor,s.DarkCursor)||UsesSystemTheme(s.WallpaperMode,s.LightWallpaper,s.DarkWallpaper);
    static string AssetForSystem(ThemeMode mode,bool? windowsDark,string light,string dark)
    {
        if((mode is ThemeMode.Follow or ThemeMode.Reverse)&&!windowsDark.HasValue)return "";
        return SelectAsset(mode,windowsDark??false,light,dark);
    }
    public static string CursorForSystem(Settings s,bool? windowsDark)=>AssetForSystem(s.CursorMode,windowsDark,s.LightCursor,s.DarkCursor);
    public record WallpaperPlan(string Path,WallpaperPosition? Position);
    public static WallpaperPlan WallpaperForSystem(Settings s,bool? windowsDark)
    {
        string path=AssetForSystem(s.WallpaperMode,windowsDark,s.LightWallpaper,s.DarkWallpaper);
        return new(path,string.IsNullOrWhiteSpace(path)?null:s.WallpaperPosition);
    }
    public static bool RequiresSchedule(ThemeMode windows,ThemeMode apps)
        => windows is ThemeMode.Follow or ThemeMode.Reverse || apps is ThemeMode.Follow or ThemeMode.Reverse;
    public static bool RequiresSchedule(Settings s)=>RequiresSchedule(s.WindowsTheme,s.AppsTheme);
    public static ThemePlan Plan(Settings s,bool dark,bool? windowsDark=null)
    {
        var wallpaper=WallpaperForSystem(s,windowsDark);
        return new(ThemeValue(s.WindowsTheme,dark),ThemeValue(s.AppsTheme,dark),
            CursorForSystem(s,windowsDark),wallpaper.Path,wallpaper.Position);
    }
    public static void Apply(Settings s,bool dark)
    {
        if(Settings.IsTest)throw new InvalidOperationException("Test isolation: real personalization prohibited");
        ApplyScheduled(s,dark);
        bool? windowsDark=NeedsSystemTheme(s)?ReadWindowsDark():null;
        try{ApplySystemCursor(CursorForSystem(s,windowsDark));}
        finally{ApplySystemWallpaper(WallpaperForSystem(s,windowsDark));}
    }
    public static void ApplyScheduled(Settings s,bool dark)
    {
        if(Settings.IsTest)throw new InvalidOperationException("Test isolation: real personalization prohibited");
        var plan=Plan(s,dark);
        bool changed=false;
        if(plan.Windows.HasValue || plan.Apps.HasValue) using(var key=Registry.CurrentUser.CreateSubKey(ThemeKey)){
            foreach(var (name,value) in new[]{("SystemUsesLightTheme",plan.Windows),("AppsUseLightTheme",plan.Apps)})
                if(value is int v && !Equals(key.GetValue(name),v)){key.SetValue(name,v,RegistryValueKind.DWord);changed=true;}
        }
        if(changed) SendMessageTimeout(new IntPtr(0xffff),0x001A,IntPtr.Zero,"ImmersiveColorSet",0x0002,100,out _);

    }
    public static void ApplySystemCursor(string name)
    {
        if(Settings.IsTest)throw new InvalidOperationException("Test isolation: real cursor prohibited");
        if(!string.IsNullOrWhiteSpace(name))ApplyCursor(name);
    }
    public static void ApplySystemWallpaper(WallpaperPlan plan)
    {
        if(Settings.IsTest)throw new InvalidOperationException("Test isolation: real wallpaper prohibited");
        if(plan.Position is {} position)DesktopWallpaper.Apply(plan.Path,position);
    }
    static void ApplyCursor(string name)
    {
        var scheme=Schemes().FirstOrDefault(x=>x.Name.Equals(name,StringComparison.OrdinalIgnoreCase))??throw new InvalidOperationException("找不到光标方案："+name);
        var values=scheme.Paths.Split(',').Select(x=>x.Trim().Trim('"')).ToArray();
        if(values.Length<15 || values.Length>Roles.Length)throw new InvalidDataException("不支持的光标方案格式");
        foreach(var v in values)if(v.Length>0&&!File.Exists(Environment.ExpandEnvironmentVariables(v)))throw new FileNotFoundException("光标文件不存在",v);
        using var key=Registry.CurrentUser.CreateSubKey(CursorKey);
        bool changed=!Equals(key.GetValue(""),scheme.Name)||!Equals(key.GetValue("Scheme Source"),scheme.Source);
        for(int i=0;i<values.Length;i++)if(!Equals(key.GetValue(Roles[i],null,RegistryValueOptions.DoNotExpandEnvironmentNames),values[i]))changed=true;
        if(!changed)return;
        for(int i=0;i<values.Length;i++)key.SetValue(Roles[i],values[i],RegistryValueKind.ExpandString);
        key.SetValue("",scheme.Name);key.SetValue("Scheme Source",scheme.Source,RegistryValueKind.DWord);
        if(!SystemParametersInfo(0x0057,0,IntPtr.Zero,0))throw new Win32Exception(Marshal.GetLastWin32Error());
    }
    [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)]static extern IntPtr SendMessageTimeout(IntPtr hwnd,uint msg,IntPtr wp,string lp,uint flags,uint timeout,out UIntPtr result);
    [DllImport("user32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]static extern bool SystemParametersInfo(uint action,uint param,IntPtr data,uint flags);
}
