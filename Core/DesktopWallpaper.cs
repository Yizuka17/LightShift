using System.Runtime.InteropServices;

namespace LightShift.Core;

// The Worker alone calls the shell COM interface; no image decoding or new timer.
internal static class DesktopWallpaper
{
    public static void Apply(string path, WallpaperPosition position)
    {
        if(Settings.IsTest)throw new InvalidOperationException("Test isolation: real wallpaper prohibited");
        if(!Enum.IsDefined(position))throw new ArgumentOutOfRangeException(nameof(position));
        if(!File.Exists(path))throw new FileNotFoundException("壁纸文件不存在，请重新选择图片。");
        var fullPath=Path.GetFullPath(path);
        var shell=(IDesktopWallpaper)Activator.CreateInstance(
            Type.GetTypeFromCLSID(new Guid("C2CF3110-460E-4FC1-B9D0-8A1C0C9CC4BD"),throwOnError:true)!)!;
        try{
            shell.GetMonitorDevicePathCount(out uint count);
            // Null sets the same image on every monitor. Compare each monitor first,
            // including after resume or connecting/disconnecting an external display.
            bool different=count==0;
            for(uint i=0;i<count&&!different;i++){
                shell.GetMonitorDevicePathAt(i,out var monitor);
                shell.GetWallpaper(monitor,out var current);
                different=!string.Equals(current,fullPath,StringComparison.OrdinalIgnoreCase);
            }
            shell.GetPosition(out var currentPosition);
            if(currentPosition!=position)shell.SetPosition(position);
            if(different)shell.SetWallpaper(null,fullPath);
        }finally{Marshal.FinalReleaseComObject(shell);}
    }

    [ComImport, Guid("B92B56A9-8B55-4E14-9A89-0199BBB6F93B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDesktopWallpaper
    {
        void SetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string? monitorId,[MarshalAs(UnmanagedType.LPWStr)] string wallpaper);
        void GetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string? monitorId,[MarshalAs(UnmanagedType.LPWStr)] out string wallpaper);
        void GetMonitorDevicePathAt(uint monitorIndex,[MarshalAs(UnmanagedType.LPWStr)] out string monitorId);
        void GetMonitorDevicePathCount(out uint count);
        void GetMonitorRECT([MarshalAs(UnmanagedType.LPWStr)] string monitorId,out Rect displayRect);
        void SetBackgroundColor(uint color);
        void GetBackgroundColor(out uint color);
        void SetPosition(WallpaperPosition position);
        void GetPosition(out WallpaperPosition position);
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public int Left, Top, Right, Bottom; }
}
