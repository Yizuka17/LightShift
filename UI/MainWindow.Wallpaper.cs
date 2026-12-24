using LightShift.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Automation;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.Storage.Streams;

namespace LightShift;

public sealed partial class MainWindow
{
    Image lightWallpaperImage = null!, darkWallpaperImage = null!;
    TextBlock lightWallpaperHint = null!, darkWallpaperHint = null!;
    string lightWallpaperPath = "", darkWallpaperPath = "";
    bool pickingWallpaper, wallpaperPreviewsLoaded;
    static readonly string[] fitLabels=["居中","平铺","拉伸","适应","填充","跨区"];
    void BindWallpaperControls()
    {
        var actualThemeLabels=new[]{"不更改","跟随 Windows 系统主题","始终浅色","始终深色","反向跟随 Windows 系统主题"};
        CursorMode.ItemsSource=actualThemeLabels; WallpaperMode.ItemsSource=actualThemeLabels; WallpaperFit.ItemsSource=fitLabels;
        CursorMode.SelectedIndex=Enum.IsDefined(config.CursorMode)?(int)config.CursorMode:(int)ThemeMode.Follow;
        WallpaperMode.SelectedIndex=Enum.IsDefined(config.WallpaperMode)?(int)config.WallpaperMode:0;
        WallpaperFit.SelectedIndex=Enum.IsDefined(config.WallpaperPosition)?(int)config.WallpaperPosition:(int)WallpaperPosition.Fill;
        lightWallpaperPath=config.LightWallpaper??""; darkWallpaperPath=config.DarkWallpaper??"";
    }
    UIElement BuildWallpaperCard(bool dark)
    {
        string label=dark?"深色壁纸":"浅色壁纸";
        var image=new Image { Stretch=Stretch.Uniform, MaxWidth=288, MaxHeight=220,
            HorizontalAlignment=HorizontalAlignment.Left, VerticalAlignment=VerticalAlignment.Top, Visibility=Visibility.Collapsed };
        AutomationProperties.SetName(image,label+"预览");
        AutomationProperties.SetAutomationId(image,dark?"LightShiftDarkWallpaperPreview":"LightShiftLightWallpaperPreview");
        var hint=Text("未选择图片");
        hint.HorizontalAlignment=HorizontalAlignment.Center; hint.VerticalAlignment=VerticalAlignment.Center;
        hint.Margin=new Thickness(24);
        // Only bound the image size; the preview's desired size follows its intrinsic aspect ratio.
        // No forced aspect ratio, minimum width or fixed height can crop a chosen image.
        var preview=new Grid();
        preview.Children.Add(image); preview.Children.Add(hint);
        var frame=new Border { Child=preview, CornerRadius=new CornerRadius(8), BorderThickness=new Thickness(1),
            BorderBrush=new SolidColorBrush(Microsoft.UI.Colors.Gray), HorizontalAlignment=HorizontalAlignment.Left };
        var browse=new Button { Content="浏览照片" };
        AutomationProperties.SetName(browse,"浏览"+label);
        browse.Click+=async (_,_)=>await PickWallpaperAsync(dark);
        var clear=new Button { Content="清除" };
        AutomationProperties.SetName(clear,"清除"+label);
        clear.Click+=(_,_)=>{if(!saving&&!pickingWallpaper){SetWallpaperPath(dark,"");RenderWallpaper(dark,null,"未选择图片");}};
        var actions=new StackPanel { Orientation=Orientation.Horizontal, Spacing=8 };
        Add(actions,browse,clear);
        var panel=Stack(6);Add(panel,Text(label),frame,actions);
        if(dark){darkWallpaperImage=image;darkWallpaperHint=hint;}else{lightWallpaperImage=image;lightWallpaperHint=hint;}
        return panel;
    }
    string WallpaperPath(bool dark)=>dark?darkWallpaperPath:lightWallpaperPath;
    void SetWallpaperPath(bool dark,string path){if(dark)darkWallpaperPath=path;else lightWallpaperPath=path;}
    void RenderWallpaper(bool dark,BitmapImage? bitmap,string hint)
    {
        var image=dark?darkWallpaperImage:lightWallpaperImage;
        var note=dark?darkWallpaperHint:lightWallpaperHint;
        image.Source=bitmap;
        image.Visibility=bitmap is null?Visibility.Collapsed:Visibility.Visible;
        note.Text=hint;note.Visibility=bitmap is null?Visibility.Visible:Visibility.Collapsed;
    }
    static async Task<BitmapImage> DecodeWallpaperAsync(IRandomAccessStream stream)
    {
        var bitmap=new BitmapImage { DecodePixelWidth=480 };
        await bitmap.SetSourceAsync(stream);
        if(bitmap.PixelWidth<=0 || bitmap.PixelHeight<=0)throw new InvalidDataException("无法读取图片。");
        return bitmap;
    }
    async Task LoadWallpaperPreviewAsync(bool dark)
    {
        string path=WallpaperPath(dark);
        if(string.IsNullOrWhiteSpace(path)){RenderWallpaper(dark,null,"未选择图片");return;}
        try{
            using var file=File.OpenRead(path);
            using var stream=file.AsRandomAccessStream();
            var bitmap=await DecodeWallpaperAsync(stream);
            if(WallpaperPath(dark)==path)RenderWallpaper(dark,bitmap,"");
        }catch(Exception ex){
            App.Log("Wallpaper preview failed",ex);
            if(WallpaperPath(dark)==path)RenderWallpaper(dark,null,"图片不可用，请重新选择");
        }
    }
    async Task LoadWallpaperPreviewsAsync()
    {
        await LoadWallpaperPreviewAsync(false);await LoadWallpaperPreviewAsync(true);
    }
    async Task PickWallpaperAsync(bool dark)
    {
        if(saving||locating||pickingWallpaper)return;
        pickingWallpaper=true;SaveButton.IsEnabled=false;
        try{
            var picker=new FileOpenPicker { SuggestedStartLocation=PickerLocationId.PicturesLibrary, ViewMode=PickerViewMode.Thumbnail };
            foreach(var extension in new[]{".jpg",".jpeg",".png",".bmp"})picker.FileTypeFilter.Add(extension);
            WinRT.Interop.InitializeWithWindow.Initialize(picker,WinRT.Interop.WindowNative.GetWindowHandle(this));
            var file=await picker.PickSingleFileAsync();
            if(file is null)return;
            // Keep a stable real filesystem path for Explorer/the out-of-process shell.
            // LocalCacheFolder avoids handing COM a virtualized LocalAppData alias in MSIX.
            string root=Packaged&&!Settings.IsTest?ApplicationData.Current.LocalCacheFolder.Path:Settings.Folder;
            string folder=Path.Combine(root,"LightShiftWallpapers");
            Directory.CreateDirectory(folder);
            var target=await StorageFolder.GetFolderFromPathAsync(folder);
            using var stream=await file.OpenReadAsync();
            var bitmap=await DecodeWallpaperAsync(stream);
            var copied=await file.CopyAsync(target,Guid.NewGuid().ToString("N")+file.FileType,NameCollisionOption.FailIfExists);
            SetWallpaperPath(dark,copied.Path); RenderWallpaper(dark,bitmap,"");
            Show("已选择照片；保存并应用后生效。",InfoBarSeverity.Success);
        }catch(Exception ex){Show("选择壁纸失败："+ex.Message,InfoBarSeverity.Error);}
        finally{pickingWallpaper=false;SaveButton.IsEnabled=true;}
    }
}
