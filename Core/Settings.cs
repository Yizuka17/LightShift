using System.Text.Json;
using System.Security.Principal;
namespace LightShift.Core;
public enum ScheduleMode { Location, Coordinates, NightLight }
public enum ThemeMode { Unchanged, Follow, Light, Dark, Reverse }
// These values match DESKTOP_WALLPAPER_POSITION.
public enum WallpaperPosition { Center, Tile, Stretch, Fit, Fill, Span }
public sealed class Settings
{
    public bool Enabled { get; set; }
    public ScheduleMode Schedule { get; set; }
    public double? LocationLatitude { get; set; }
    public double? LocationLongitude { get; set; }
    public double? Latitude { get; set; }
    public double? Longitude { get; set; }
    public ThemeMode WindowsTheme { get; set; } = ThemeMode.Follow;
    public ThemeMode AppsTheme { get; set; } = ThemeMode.Follow;
    public ThemeMode CursorMode { get; set; } = ThemeMode.Follow;
    public ThemeMode WallpaperMode { get; set; } = ThemeMode.Unchanged;
    public string LightWallpaper { get; set; } = "";
    public string DarkWallpaper { get; set; } = "";
    public WallpaperPosition WallpaperPosition { get; set; } = WallpaperPosition.Fill;
    public string LightCursor { get; set; } = "";
    public string DarkCursor { get; set; } = "";
    public bool StartAtLogin { get; set; } = false;
    public static string? TestRoot => Environment.GetEnvironmentVariable("LIGHTSHIFT_TEST_ROOT");
    public static bool IsTest => !string.IsNullOrWhiteSpace(TestRoot);
    public static string Folder => IsTest ? TestRoot! : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LightShift");
    public static string FilePath => Path.Combine(Folder, "settings.json");
    public static string StatusPath => Path.Combine(Folder, "status.txt");
    public static string Channel => "Local\\LightShift." + WindowsIdentity.GetCurrent().User!.Value + (IsTest ? ".Test." + Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(Folder)))[..16] : "");
    public static Settings Load() => File.Exists(FilePath) ? JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath)) ?? throw new InvalidDataException("配置为空") : new();
    public void Save() { Directory.CreateDirectory(Folder); var temp = FilePath + "." + Guid.NewGuid().ToString("N") + ".tmp"; File.WriteAllText(temp, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true })); File.Move(temp, FilePath, true); }
    public (double? lat, double? lon) Position => Schedule == ScheduleMode.Location ? (LocationLatitude, LocationLongitude) : (Latitude, Longitude);
    public static bool Valid(double? lat, double? lon) => lat is >= -90 and <= 90 && lon is >= -180 and <= 180;
}
