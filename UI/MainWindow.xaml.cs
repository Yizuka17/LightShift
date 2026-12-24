using LightShift.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.Win32;
using System.Diagnostics;
using System.Globalization;
using Windows.Devices.Geolocation;
using Microsoft.UI.Dispatching;
using Windows.ApplicationModel;

namespace LightShift;
public sealed partial class MainWindow : Window
{
    Settings config=new();
    bool ready;
    bool locating;
    bool saving;
    readonly DispatcherQueueTimer statusTimer;
    readonly string[] themeLabels=["不更改","跟随时段","始终浅色","始终深色","反向切换"];
    const string RunKey=@"Software\Microsoft\Windows\CurrentVersion\Run";
    public MainWindow()
    {
        BuildUi();
        App.Log("MainWindow native WinUI controls built");
        try{if(!App.SafeUi)SystemBackdrop=new MicaBackdrop();}catch(Exception ex){App.Log("Mica backdrop",ex);}
        App.Log("Window resize");
        var dpi=GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this));
        double scale=dpi==0?1:dpi/96.0;
        AppWindow.Resize(new Windows.Graphics.SizeInt32((int)(860*scale),(int)(690*scale)));
        try{config=Settings.Load();}catch(Exception ex){Show("读取配置失败："+ex.Message,InfoBarSeverity.Error);}
        App.Log("Binding theme controls");
        WindowsMode.ItemsSource=themeLabels;AppsMode.ItemsSource=themeLabels;
        BindWallpaperControls();
        var schemes=new List<string>{"不更改"};
        try{schemes.AddRange(Personalization.Schemes().Select(x=>x.Name));}catch(Exception ex){Show("读取光标方案失败："+ex.Message,InfoBarSeverity.Warning);}
        App.Log("Binding cursor controls");
        LightCursor.ItemsSource=schemes;DarkCursor.ItemsSource=schemes;
        WindowsMode.SelectedIndex=(int)config.WindowsTheme;AppsMode.SelectedIndex=(int)config.AppsTheme;
        LightCursor.SelectedIndex=Math.Max(0,schemes.IndexOf(config.LightCursor));DarkCursor.SelectedIndex=Math.Max(0,schemes.IndexOf(config.DarkCursor));
        EnabledSwitch.IsOn=config.Enabled;LoginSwitch.IsOn=config.StartAtLogin;
        LatitudeBox.Text=config.Latitude?.ToString(CultureInfo.InvariantCulture)??"";LongitudeBox.Text=config.Longitude?.ToString(CultureInfo.InvariantCulture)??"";
        LocationRadio.IsChecked=config.Schedule==ScheduleMode.Location;CoordinateRadio.IsChecked=config.Schedule==ScheduleMode.Coordinates;NightRadio.IsChecked=config.Schedule==ScheduleMode.NightLight;
        App.Log("Config binding complete");
        ready=true;Navigate(false);UpdatePanels();UpdateLocation();ReadStatus();
        App.Log("Initial page ready");
        statusTimer=DispatcherQueue.CreateTimer();statusTimer.Interval=TimeSpan.FromSeconds(3);statusTimer.Tick+=(_,_)=>ReadStatus();statusTimer.Start();
        Closed+=(_,_)=>statusTimer.Stop();
        var icon=Path.Combine(AppContext.BaseDirectory,"Assets","AutoDarkModeIcon.ico");
        try{if(File.Exists(icon))AppWindow.SetIcon(icon);}catch(Exception ex){App.Log("SetIcon",ex);}
        if(config.Enabled)try{StartWorker();}catch(Exception ex){Show(ex.Message,InfoBarSeverity.Error);}
        if(!App.TestMode)_=RefreshStartup();
    }
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr hwnd);
    void Navigate(bool personal)
    {
        SchedulePage.Visibility=personal?Visibility.Collapsed:Visibility.Visible;
        PersonalPage.Visibility=personal?Visibility.Visible:Visibility.Collapsed;
        if(personal&&!wallpaperPreviewsLoaded){wallpaperPreviewsLoaded=true;_=LoadWallpaperPreviewsAsync();}
    }
    void ModeChanged(object sender,RoutedEventArgs args){if(ready)UpdatePanels();}
    void UpdatePanels(){LocationPanel.Visibility=LocationRadio.IsChecked==true?Visibility.Visible:Visibility.Collapsed;CoordinatePanel.Visibility=CoordinateRadio.IsChecked==true?Visibility.Visible:Visibility.Collapsed;NightHint.Visibility=NightRadio.IsChecked==true?Visibility.Visible:Visibility.Collapsed;}
    void UpdateLocation(){LocationText.Text=Settings.Valid(config.LocationLatitude,config.LocationLongitude)?$"已缓存位置：{config.LocationLatitude:F4}, {config.LocationLongitude:F4}（仅存储在本机）":"尚未获取位置";}
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    // A one-shot location request belongs to the visible settings UI, never the Worker.
    // The receipt deliberately contains no coordinates; the existing settings file is their only persistent home.
    async void Locate(object sender,RoutedEventArgs e)
    {
        if(locating||saving||pickingWallpaper)return;
        locating=true;SaveButton.IsEnabled=false;if(sender is Button b)b.IsEnabled=false;
        var request=Guid.NewGuid().ToString("N");
        var elapsed=Stopwatch.StartNew();
        string access="NotRequested", provider="Unknown", stage="Foreground";
        Geolocator? locator=null;
        void Receipt(string state,string detail,int? hr=null)
        {
            var record=new {RequestId=request,ProcessId=Environment.ProcessId,State=state,Stage=stage,
                Access=access,ProviderStatus=provider,HResult=hr.HasValue?$"0x{unchecked((uint)hr.Value):X8}":null,
                ElapsedMs=elapsed.ElapsedMilliseconds,Utc=DateTimeOffset.UtcNow,Detail=detail};
            try{
                Directory.CreateDirectory(Settings.Folder);
                var path=Path.Combine(Settings.Folder,"location-result.json");
                var temp=path+"."+request+".tmp";
                try{File.WriteAllText(temp,System.Text.Json.JsonSerializer.Serialize(record));File.Move(temp,path,true);}
                finally{if(File.Exists(temp))File.Delete(temp);}
            }catch(Exception ex){App.Log("Location receipt write failed",ex);}
            App.Log($"Location {request}: {state}; stage={stage}; access={access}; provider={provider}; hr={record.HResult}; elapsed={record.ElapsedMs}ms");
        }
        try{
            Message.IsOpen=false;
            LocationText.Text="正在请求 Windows 位置权限…";
            Receipt("Running","Preparing location request");
            // RequestAccessAsync requires the foreground UI thread. UIA can invoke a background window.
            if(GetForegroundWindow()!=WinRT.Interop.WindowNative.GetWindowHandle(this))
            {
                Activate();
                await Task.Delay(150);
                if(GetForegroundWindow()!=WinRT.Interop.WindowNative.GetWindowHandle(this))
                    throw new InvalidOperationException("请将 LightShift 切换到前台，然后重新获取位置。");
            }
            stage="Permission";Receipt("Running","Waiting for Windows location consent");
            var permission=await Geolocator.RequestAccessAsync();access=permission.ToString();
            if(permission!=GeolocationAccessStatus.Allowed)
                throw new UnauthorizedAccessException(permission==GeolocationAccessStatus.Denied
                    ?"位置访问被拒绝。请在 Windows 位置设置中开启位置服务并允许应用/桌面应用访问位置。"
                    :"Windows 未返回有效的位置授权。请检查位置服务和权限后重试。");
            stage="Acquisition";
            LocationText.Text="已获授权，正在获取位置（最长约 45 秒）…";
            locator=new Geolocator{DesiredAccuracy=PositionAccuracy.Default};
            provider=locator.LocationStatus.ToString();Receipt("Running","Requesting one-time Windows position");
            var position=await locator.GetGeopositionAsync(TimeSpan.FromMinutes(5),TimeSpan.FromSeconds(45));
            provider=locator.LocationStatus.ToString();
            stage="Validation";
            var p=position.Coordinate.Point.Position;
            if(!Settings.Valid(p.Latitude,p.Longitude))throw new InvalidDataException("Windows 返回了无效的经纬度。");
            config.LocationLatitude=p.Latitude;config.LocationLongitude=p.Longitude;
            UpdateLocation();Show("已获取位置；点击保存并应用后生效。",InfoBarSeverity.Success);
            stage="Complete";Receipt("Succeeded","Windows returned valid coordinates; save is still required");
        }catch(Exception ex){
            if(locator is not null)try{provider=locator.LocationStatus.ToString();}catch{}
            string detail=stage=="Acquisition"
                ?$"获取位置失败（{provider}，0x{unchecked((uint)ex.HResult):X8}）：{ex.Message}。请检查 Windows 位置服务后重试，或使用手动坐标。"
                :ex.Message;
            UpdateLocation();Show(detail,InfoBarSeverity.Warning);
            Receipt("Failed",detail,ex.HResult);
        }
        finally{locating=false;SaveButton.IsEnabled=true;if(sender is Button button)button.IsEnabled=true;}
    }
    static bool Number(string text,out double result)=>double.TryParse(text,NumberStyles.Float,CultureInfo.InvariantCulture,out result)||double.TryParse(text,NumberStyles.Float,CultureInfo.CurrentCulture,out result);
    async void Save(object sender,RoutedEventArgs e)=>await SaveAsync();
    async Task SaveAsync()
    {
        if(saving||locating||pickingWallpaper)return;
        saving=true; SaveButton.IsEnabled=false;
        try{
            var mode=NightRadio.IsChecked==true?ScheduleMode.NightLight:CoordinateRadio.IsChecked==true?ScheduleMode.Coordinates:ScheduleMode.Location;
            var enabled=EnabledSwitch.IsOn;
            bool requiresSchedule=Personalization.RequiresSchedule((ThemeMode)Math.Max(0,WindowsMode.SelectedIndex),(ThemeMode)Math.Max(0,AppsMode.SelectedIndex),(ThemeMode)Math.Max(0,WallpaperMode.SelectedIndex));
            bool valid=Number(LatitudeBox.Text,out double lat)&Number(LongitudeBox.Text,out double lon);valid=valid&&Settings.Valid(lat,lon);
            if(enabled&&requiresSchedule&&mode==ScheduleMode.Coordinates&&!valid)throw new InvalidOperationException("请输入有效的纬度和经度。");
            if(enabled&&requiresSchedule&&mode==ScheduleMode.Location&&!Settings.Valid(config.LocationLatitude,config.LocationLongitude))throw new InvalidOperationException("请先获取位置，或选择手动地理坐标。");
            var next=new Settings{Enabled=enabled,Schedule=mode,LocationLatitude=config.LocationLatitude,LocationLongitude=config.LocationLongitude,Latitude=valid?lat:config.Latitude,Longitude=valid?lon:config.Longitude,WindowsTheme=(ThemeMode)Math.Max(0,WindowsMode.SelectedIndex),AppsTheme=(ThemeMode)Math.Max(0,AppsMode.SelectedIndex),LightCursor=LightCursor.SelectedIndex>0?(string)LightCursor.SelectedItem:"",DarkCursor=DarkCursor.SelectedIndex>0?(string)DarkCursor.SelectedItem:"",StartAtLogin=LoginSwitch.IsOn==true,CursorMode=(ThemeMode)Math.Max(0,CursorMode.SelectedIndex),WallpaperMode=(ThemeMode)Math.Max(0,WallpaperMode.SelectedIndex),LightWallpaper=lightWallpaperPath,DarkWallpaper=darkWallpaperPath,WallpaperPosition=(WallpaperPosition)Math.Max(0,WallpaperFit.SelectedIndex)};
            if(enabled&&!File.Exists(WorkerPath))throw new FileNotFoundException("缺少后台程序，请运行 build.ps1 生成完整目录。",WorkerPath);
            var startup=App.TestMode?(enabled:next.Enabled&&next.StartAtLogin,warning:(string?)null):await SetStartup(next.Enabled&&next.StartAtLogin);
            next.StartAtLogin=startup.enabled;LoginSwitch.IsOn=startup.enabled;
            next.Save();config=next;
            if(config.Enabled)StartWorker();else SignalWorker();
            StatusText.Text=config.Enabled?"已请求后台应用设置…":"自动切换已关闭（保留当前主题）";
            Show(startup.warning??"设置已保存。",startup.warning is null?InfoBarSeverity.Success:InfoBarSeverity.Warning);
        }catch(Exception ex){Show(ex.Message,InfoBarSeverity.Error);if(App.TestMode)throw;}
        finally{saving=false;SaveButton.IsEnabled=true;}
    }
    static bool Packaged { get { try { _=Package.Current.Id.Name;return true; }catch(InvalidOperationException){return false;}catch(System.Runtime.InteropServices.COMException ex) when((uint)ex.HResult==0x80073D54){return false;} } }
    const string StartupId="LightShiftWorker";
    static bool IsEnabled(StartupTaskState s)=>s is StartupTaskState.Enabled or StartupTaskState.EnabledByPolicy;
    async Task RefreshStartup(){
        try{
            if(Packaged){var task=await StartupTask.GetAsync(StartupId);if(!saving)LoginSwitch.IsOn=IsEnabled(task.State);}
            else {using var key=Registry.CurrentUser.OpenSubKey(RunKey);if(!saving)LoginSwitch.IsOn=key?.GetValue("LightShift") is string;}
        }catch(Exception ex){Show("无法读取启动状态："+ex.Message,InfoBarSeverity.Warning);}
    }
    static async Task<(bool enabled,string? warning)> SetStartup(bool requested){
        if(!Packaged){using var key=Registry.CurrentUser.CreateSubKey(RunKey);if(requested)key.SetValue("LightShift",$"\"{WorkerPath}\"",RegistryValueKind.String);else key.DeleteValue("LightShift",false);return(requested,null);}
        var task=await StartupTask.GetAsync(StartupId);
        var state=task.State;
        if(requested&&state==StartupTaskState.Disabled)state=await task.RequestEnableAsync();
        if(!requested&&state==StartupTaskState.Enabled){task.Disable();state=task.State;}
        var actual=IsEnabled(state);
        return(actual,actual==requested?null:"系统启动项未能更改，请在 Windows 设置 → 应用 → 启动中检查权限或策略。");
    }
    static string WorkerPath=>Path.Combine(AppContext.BaseDirectory,"Worker","LightShift.Worker.exe");
    static bool SignalWorker(){if(!EventWaitHandle.TryOpenExisting(Settings.Channel+".Reload",out var handle))return false;using(handle){handle.Set();return true;}}
    static void StartWorker(){if(SignalWorker())return;if(!File.Exists(WorkerPath))throw new FileNotFoundException("找不到后台程序，请运行 build.ps1。",WorkerPath);Process.Start(new ProcessStartInfo(WorkerPath){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=Path.GetDirectoryName(WorkerPath)!})?.Dispose();}
    void Show(string message,InfoBarSeverity severity){Message.Message=message;Message.Severity=severity;Message.IsOpen=true;}
    void ReadStatus(){if(!config.Enabled){StatusText.Text="自动切换已关闭";return;}try{StatusText.Text=File.Exists(Settings.StatusPath)?File.ReadAllText(Settings.StatusPath):"等待后台首次运行";}catch{}}
}
