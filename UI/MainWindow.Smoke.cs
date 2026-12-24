using LightShift.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using System.Text.Json;

namespace LightShift;
public sealed partial class MainWindow
{
    int smokeFrames;
    bool smokeStarted;
    void OnSmokeFrame(object? sender,object args)
    {
        smokeFrames++;
        if(smokeFrames<=2) App.Log("Render callback #"+smokeFrames);
    }
    internal void BeginSmoke()
    {
        if(smokeStarted)return;
        smokeStarted=true;
        Title="LightShift [SMOKE RUNNING]";
        App.Log("Smoke: subscribing to CompositionTarget.Rendering");
        CompositionTarget.Rendering+=OnSmokeFrame;
        App.Log("Smoke: waiting for first layout/render");
        _=RunSmokeAsync();
    }
    static void CheckSmoke(bool ok,string label)
    {
        if(!ok)throw new InvalidOperationException("FAIL: "+label);
        App.Log("PASS: "+label);
    }
    static async Task WaitSmoke(Func<bool> predicate,string label,int seconds=12)
    {
        var end=DateTime.UtcNow.AddSeconds(seconds);
        while(DateTime.UtcNow<end){if(predicate()){App.Log("PASS: "+label);return;}await Task.Delay(150);}
        throw new TimeoutException("FAIL: "+label);
    }
    static bool Decision(bool dark,int? windows,int? apps,string cursor,string wallpaper="",WallpaperPosition? fit=null)
    {
        try{
            using var json=JsonDocument.Parse(File.ReadAllText(Path.Combine(Settings.Folder,"decision.json")));
            var r=json.RootElement;var p=r.GetProperty("Plan");
            int? V(string name)=>p.GetProperty(name).ValueKind==JsonValueKind.Null?null:p.GetProperty(name).GetInt32();
            return r.GetProperty("Dark").GetBoolean()==dark&&V("Windows")==windows&&V("Apps")==apps&&p.GetProperty("Cursor").GetString()==cursor&&p.GetProperty("Wallpaper").GetString()==wallpaper&&V("WallpaperPosition")== (int?)fit;
        }catch{return false;}
    }
    static bool PreviewHasOriginalRatio(Microsoft.UI.Xaml.Controls.Image image)
    {
        if(image.Source is not Microsoft.UI.Xaml.Media.Imaging.BitmapImage bitmap || bitmap.PixelWidth<=0 || bitmap.PixelHeight<=0 ||
            image.Visibility!=Visibility.Visible || image.Stretch!=Stretch.Uniform || image.ActualWidth<=0 || image.ActualHeight<=0)
            return false;
        double ratio=(double)bitmap.PixelWidth/bitmap.PixelHeight;
        var preview=(FrameworkElement)VisualTreeHelper.GetParent(image);
        App.Log($"Preview: {bitmap.PixelWidth}x{bitmap.PixelHeight} -> {image.ActualWidth:F1}x{image.ActualHeight:F1}; frame content {preview.ActualWidth:F1}x{preview.ActualHeight:F1}");
        return Math.Abs(image.ActualWidth/image.ActualHeight/ratio-1)<0.02 &&
            Math.Abs(preview.ActualWidth-image.ActualWidth)<2 && Math.Abs(preview.ActualHeight-image.ActualHeight)<2 &&
            image.ActualWidth<=288.5 && image.ActualHeight<=220.5;
    }
    async Task RunSmokeAsync()
    {
        try{
            await WaitSmoke(()=>smokeFrames>=2 && Content is FrameworkElement f && f.IsLoaded && f.ActualWidth>0 && f.ActualHeight>0,"window loaded, nonzero layout, >=2 render callbacks");
            CheckSmoke(SchedulePage.Visibility==Visibility.Visible && ((Nav.SelectedItem as Microsoft.UI.Xaml.Controls.NavigationViewItem)?.Tag as string == "schedule"),"initial schedule page and NavigationView selection");
            App.Log("Smoke: navigating to personalization");Nav.SelectedItem=personalButton;await Task.Delay(250);
            CheckSmoke(((Nav.SelectedItem as Microsoft.UI.Xaml.Controls.NavigationViewItem)?.Tag as string == "personal")&&PersonalPage.Visibility==Visibility.Visible&&SchedulePage.Visibility==Visibility.Collapsed&&PersonalPage.ActualWidth>0,"personalization navigation and layout");
            // Opening native controls exercises their templates, not just construction.
            App.Log("Smoke: opening Windows theme dropdown");WindowsMode.IsDropDownOpen=true;await Task.Delay(350);CheckSmoke(WindowsMode.IsDropDownOpen,"Windows theme dropdown");WindowsMode.IsDropDownOpen=false;
            App.Log("Smoke: opening app theme dropdown");AppsMode.IsDropDownOpen=true;await Task.Delay(350);CheckSmoke(AppsMode.IsDropDownOpen,"app theme dropdown");AppsMode.IsDropDownOpen=false;
            WindowsMode.SelectedIndex=(int)ThemeMode.Follow;AppsMode.SelectedIndex=(int)ThemeMode.Reverse;
            App.Log("Smoke: opening cursor dropdown");LightCursor.IsDropDownOpen=true;await Task.Delay(250);CheckSmoke(LightCursor.IsDropDownOpen,"cursor dropdown");LightCursor.IsDropDownOpen=false;
            if(LightCursor.Items.Count>1)LightCursor.SelectedIndex=1;
            if(DarkCursor.Items.Count>1)DarkCursor.SelectedIndex=Math.Min(2,DarkCursor.Items.Count-1);
            string light=LightCursor.SelectedIndex>0?(string)LightCursor.SelectedItem:"",dark=DarkCursor.SelectedIndex>0?(string)DarkCursor.SelectedItem:"";
            CursorMode.SelectedIndex=(int)ThemeMode.Follow;
            WallpaperMode.SelectedIndex=(int)ThemeMode.Follow;WallpaperFit.SelectedIndex=(int)WallpaperPosition.Fill;
            // Real image decode and preview, with isolated files and no shell wallpaper changes.
            string dayWallpaper=Path.Combine(Settings.Folder,"day.png"),nightWallpaper=Path.Combine(Settings.Folder,"night.png");
            File.WriteAllBytes(dayWallpaper,Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAASwAAADICAIAAADdvUsCAAABsUlEQVR42u3TQQ0AAAjEsJODWCQiBhk8aFIFS5bqAQ5FAjAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQMCGYEDAhmBAwIZgQTKgCmBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAiYEEwImBBMCJgQTAgmVAFMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBEwIJgRMCCYETAgmBBMCJgQTAiaEnxY1w0tz5a30OAAAAABJRU5ErkJggg=="));
            File.WriteAllBytes(nightWallpaper,Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAUAAAAC0CAIAAABqhmJGAAABk0lEQVR42u3TAQkAAAzDsMm52Eu8mOsYBKKg0MweUCoSgIEBAwMGBgMDBgYMDBgYDAwYGDAwGBgwMGBgwMBgYMDAgIEBA4OBAQMDBgYDAwYGDAwYGAwMGBgwMGBgMDBgYMDAYGDAwICBAQODgQEDAwYGA6sABgYMDBgYDAwYGDAwYGAwMGBgwMBgYMDAgIEBA4OBAQMDBgYMDAYGDAwYGAwMGBgwMGBgMDBgYMDAgIHBwICBAQODgQEDAwYGDAwGBgwMGBgMDBgYMDBgYDAwYGDAwICBwcCAgQEDg4EBAwMGBgwMBgYMDBgYMDAYGDAwYGAwMGBgwMCAgcHAgIEBAwMGBgMDBgYMDAYGDAwYGDAwGBgwMGBgMDBgYMDAgIHBwICBAQMDBgYDAwYGDAwGBgwMGBgwMBgYMDBgYMDAYGDAwICBwcCAgQEDAwYGAwMGBgwMBlYBDAwYGDAwGBgwMGBgwMBgYMDAgIHBwICBAQMDBgYDAwYGDAwYGAwMGBgwMBgYMDBgYMDAYGDAwICBAQNDtwcljqSSEwteSAAAAABJRU5ErkJggg=="));
            SetWallpaperPath(false,dayWallpaper);SetWallpaperPath(true,nightWallpaper);
            await LoadWallpaperPreviewsAsync();
            CheckSmoke(lightWallpaperImage.Source is Microsoft.UI.Xaml.Media.Imaging.BitmapImage dayImage&&dayImage.PixelWidth>0&&darkWallpaperImage.Source is Microsoft.UI.Xaml.Media.Imaging.BitmapImage nightImage&&nightImage.PixelWidth>0,"real wallpaper thumbnails decoded");
            await Task.Delay(250);
            CheckSmoke(PreviewHasOriginalRatio(lightWallpaperImage),"3:2 wallpaper preview uses original aspect ratio and tight frame");
            CheckSmoke(PreviewHasOriginalRatio(darkWallpaperImage),"16:9 wallpaper preview uses original aspect ratio and tight frame");
            string portraitWallpaper=Path.Combine(Settings.Folder,"portrait.png");
            File.WriteAllBytes(portraitWallpaper,Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAMgAAAEsCAIAAAAJmGvpAAACI0lEQVR42u3SQQkAAAgEwYtjWCMaxhKCn4FJsGyqB85FAoyFsTAWGAtjYSwwFsbCWGAsjIWxwFgYC2OBsTAWxgJjYSyMBcbCWBgLjIWxMBYYC2NhLDAWxsJYYCyMhbHAWBgLY4GxMBbGAmNhLIwFxsJYGAuMhbEwFhgLY2EsMBbGwlhgLIyFscBYGAtjgbEwFsYCY2EsjAXGwlgYC4yFsTAWGAtjYSwwFsbCWGAsjIWxwFgYC2NhLBUwFsbCWGAsjIWxwFgYC2OBsTAWxgJjYSyMBcbCWBgLjIWxMBYYC2NhLDAWxsJYYCyMhbHAWBgLY4GxMBbGAmNhLIwFxsJYGAuMhbEwFhgLY2EsMBbGwlhgLIyFscBYGAtjgbEwFsYCY2EsjAXGwlgYC4yFsTAWGAtjYSwwFsbCWGAsjIWxwFgYC2OBsTAWxsJYKmAsjIWxwFgYC2OBsTAWxgJjYSyMBcbCWBgLjIWxMBYYC2NhLDAWxsJYYCyMhbHAWBgLY4GxMBbGAmNhLIwFxsJYGAuMhbEwFhgLY2EsMBbGwlhgLIyFscBYGAtjgbEwFsYCY2EsjAXGwlgYC4yFsTAWGAtjYSwwFsbCWGAsjIWxwFgYC2OBsTAWxgJjYSyMhbEkwFgYC2OBsTAWxgJjYSyMBcbCWBgLjIWxMBYYC2NhLDAWxsJYYCyMhbHAWBgLY4GxMBbGAmNhLIwFxsJYGAuMhbEwFhiLfwvzPUtzXhsliAAAAABJRU5ErkJggg=="));
            SetWallpaperPath(false,portraitWallpaper);await LoadWallpaperPreviewAsync(false);await Task.Delay(250);
            CheckSmoke(PreviewHasOriginalRatio(lightWallpaperImage),"2:3 portrait wallpaper preview fits without cropping");
            SetWallpaperPath(false,"");RenderWallpaper(false,null,"");await Task.Delay(100);
            CheckSmoke(lightWallpaperImage.Visibility==Visibility.Collapsed&&lightWallpaperHint.Visibility==Visibility.Visible,"empty wallpaper preview restores placeholder");
            SetWallpaperPath(false,dayWallpaper);await LoadWallpaperPreviewAsync(false);await Task.Delay(150);
            CheckSmoke(PreviewHasOriginalRatio(lightWallpaperImage),"wallpaper preview updates its aspect ratio again");
            Nav.SelectedItem=scheduleButton;await Task.Delay(250);CheckSmoke(SchedulePage.Visibility==Visibility.Visible && ((Nav.SelectedItem as Microsoft.UI.Xaml.Controls.NavigationViewItem)?.Tag as string == "schedule"),"return to schedule");
            EnabledSwitch.IsOn=true;LoginSwitch.IsOn=true;
            CoordinateRadio.IsChecked=true;CheckSmoke(CoordinatePanel.Visibility==Visibility.Visible&&LocationPanel.Visibility==Visibility.Collapsed,"coordinate mode UI");
            LatitudeBox.Text="invalid";LongitudeBox.Text="121.47";
            bool rejected=false;try{await SaveAsync();}catch(InvalidOperationException){rejected=true;}
            CheckSmoke(rejected&&!File.Exists(Settings.FilePath),"invalid coordinate rejected without saving");
            LatitudeBox.Text="31.23";
            File.WriteAllText(Path.Combine(Settings.Folder,"clock.txt"),"2026-12-09T12:00:00+08:00");
            await SaveAsync();var saved=Settings.Load();CheckSmoke(saved.Enabled&&saved.StartAtLogin&&saved.Schedule==ScheduleMode.Coordinates&&saved.Latitude==31.23&&saved.Longitude==121.47&&saved.WindowsTheme==ThemeMode.Follow&&saved.AppsTheme==ThemeMode.Reverse&&saved.LightCursor==light&&saved.DarkCursor==dark&&saved.CursorMode==ThemeMode.Follow&&saved.WallpaperMode==ThemeMode.Follow&&saved.LightWallpaper==dayWallpaper&&saved.DarkWallpaper==nightWallpaper&&saved.WallpaperPosition==WallpaperPosition.Fill,"UI save and settings round-trip (isolated; startup simulated)");
            await WaitSmoke(()=>Decision(false,1,0,light,dayWallpaper,WallpaperPosition.Fill),"worker day theme and cursor decision");
            File.WriteAllText(Path.Combine(Settings.Folder,"clock.txt"),"2026-12-09T22:00:00+08:00");
            CheckSmoke(SignalWorker(),"worker reload event available");await WaitSmoke(()=>Decision(true,0,1,dark,nightWallpaper,WallpaperPosition.Fill),"worker night theme and cursor decision");
            LocationRadio.IsChecked=true;CheckSmoke(LocationPanel.Visibility==Visibility.Visible&&CoordinatePanel.Visibility==Visibility.Collapsed,"location mode UI");
            config.LocationLatitude=31.23;config.LocationLongitude=121.47;
            await SaveAsync();CheckSmoke(Settings.Load().Schedule==ScheduleMode.Location&&Settings.Load().Position.lat==31.23&&Settings.Load().Position.lon==121.47,"cached location selection and persistence (fixture)");
            File.WriteAllText(Path.Combine(Settings.Folder,"clock.txt"),"2026-12-09T12:00:00+08:00");SignalWorker();await WaitSmoke(()=>Decision(false,1,0,light,dayWallpaper,WallpaperPosition.Fill),"worker location mode");
            NightRadio.IsChecked=true;CheckSmoke(NightHint.Visibility==Visibility.Visible&&LocationPanel.Visibility==Visibility.Collapsed,"night light mode UI");
            File.WriteAllText(Path.Combine(Settings.Folder,"night.txt"),"on");await SaveAsync();await WaitSmoke(()=>Decision(true,0,1,dark,nightWallpaper,WallpaperPosition.Fill),"night light on fixture");
            File.WriteAllText(Path.Combine(Settings.Folder,"night.txt"),"off");SignalWorker();await WaitSmoke(()=>Decision(false,1,0,light,dayWallpaper,WallpaperPosition.Fill),"night light off fixture");
            WindowsMode.SelectedIndex=(int)ThemeMode.Unchanged;AppsMode.SelectedIndex=(int)ThemeMode.Unchanged;
            CursorMode.SelectedIndex=(int)ThemeMode.Dark;WallpaperMode.SelectedIndex=(int)ThemeMode.Reverse;
            WallpaperFit.SelectedIndex=(int)WallpaperPosition.Span;
            File.WriteAllText(Path.Combine(Settings.Folder,"system-theme.txt"),"light");
            await SaveAsync();await WaitSmoke(()=>Decision(false,null,null,dark,nightWallpaper,WallpaperPosition.Span),"cursor and reverse wallpaper independent of unchanged themes");
            // Hold Night Light off (day); change only the simulated Windows system theme.
            CursorMode.SelectedIndex=(int)ThemeMode.Follow;
            File.WriteAllText(Path.Combine(Settings.Folder,"system-theme.txt"),"dark");
            await SaveAsync();await WaitSmoke(()=>Decision(false,null,null,dark,dayWallpaper,WallpaperPosition.Span),"cursor follows system dark and reverse wallpaper turns light irrespective of schedule");
            File.WriteAllText(Path.Combine(Settings.Folder,"system-theme.txt"),"light");SignalWorker();
            await WaitSmoke(()=>Decision(false,null,null,light,nightWallpaper,WallpaperPosition.Span),"external Windows light theme changes both observed assets");
            CursorMode.SelectedIndex=(int)ThemeMode.Reverse;
            await SaveAsync();await WaitSmoke(()=>Decision(false,null,null,dark,nightWallpaper,WallpaperPosition.Span),"reverse cursor follows observed system theme");
            WallpaperMode.SelectedIndex=(int)ThemeMode.Follow;CursorMode.SelectedIndex=(int)ThemeMode.Follow;
            // Both assets work without a valid coordinate/location schedule.
            CoordinateRadio.IsChecked=true;config.Latitude=null;config.Longitude=null;LatitudeBox.Text="invalid";LongitudeBox.Text="invalid";
            File.WriteAllText(Path.Combine(Settings.Folder,"system-theme.txt"),"dark");
            await SaveAsync();CheckSmoke(Settings.Load().Latitude is null&&Settings.Load().Longitude is null,"system assets saved without coordinates");await WaitSmoke(()=>Decision(false,null,null,dark,nightWallpaper,WallpaperPosition.Span),"both assets follow system dark without schedule");
            File.WriteAllText(Path.Combine(Settings.Folder,"system-theme.txt"),"light");SignalWorker();await WaitSmoke(()=>Decision(false,null,null,light,dayWallpaper,WallpaperPosition.Span),"both assets follow external system light without schedule");
            CursorMode.SelectedIndex=(int)ThemeMode.Unchanged;
            await SaveAsync();await WaitSmoke(()=>Decision(false,null,null,"",dayWallpaper,WallpaperPosition.Span),"wallpaper-only follows actual system theme");
            WallpaperMode.SelectedIndex=(int)ThemeMode.Unchanged;
            await SaveAsync();await WaitSmoke(()=>Decision(false,null,null,""),"disabled personalization outputs no asset changes");
            EnabledSwitch.IsOn=false;await SaveAsync();await WaitSmoke(()=>!System.Threading.EventWaitHandle.TryOpenExisting(Settings.Channel+".Reload",out var h)||DisposeFalse(h),"disable stops isolated worker");
            CheckSmoke(!Settings.Load().Enabled,"disabled persisted");
            CheckSmoke(SaveButton.IsLoaded && SaveButton.ActualHeight>0 && SaveButton.ActualWidth>0,"fixed footer rendered");
            Title="LightShift [SMOKE PASS]";App.Log("SMOKE PASS");
        }catch(Exception ex){Title="LightShift [SMOKE FAIL]";App.Log("SMOKE FAIL",ex);Show(ex.ToString(),Microsoft.UI.Xaml.Controls.InfoBarSeverity.Error);}
        finally{
            CompositionTarget.Rendering-=OnSmokeFrame;
            try{if(File.Exists(Settings.FilePath)){var s=Settings.Load();s.Enabled=false;s.Save();SignalWorker();}}catch(Exception ex){App.Log("Smoke cleanup",ex);}
        }
    }
    static bool DisposeFalse(EventWaitHandle? h){h?.Dispose();return false;}
}
