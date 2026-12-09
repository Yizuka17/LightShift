using Microsoft.UI.Xaml;
using System.Runtime.InteropServices;
namespace LightShift;
public partial class App : Application
{
    Window? window;
    internal static bool TestMode {get;private set;}
    internal static bool SafeUi {get;private set;}
    public App()
    {
        AppDomain.CurrentDomain.UnhandledException+=(_,e)=>Log("Unhandled domain exception",e.ExceptionObject as Exception);
        UnhandledException+=(_,e)=>Log("Unhandled XAML exception",e.Exception);
        try{InitializeComponent();}catch(Exception ex){Log("App.InitializeComponent",ex);throw;}
    }
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        try{
            var commandLine=string.Join(" ",Environment.GetCommandLineArgs())+" "+args.Arguments;
            try{if(Microsoft.Windows.AppLifecycle.AppInstance.GetCurrent().GetActivatedEventArgs().Data is Windows.ApplicationModel.Activation.ILaunchActivatedEventArgs launch)commandLine+=" "+launch.Arguments;}catch(Exception ex){Log("Activation arguments fallback",ex);}
            TestMode=commandLine.Contains("--smoke-test",StringComparison.Ordinal);
            SafeUi=commandLine.Contains("--safe-ui",StringComparison.Ordinal);
            if(TestMode){
                var testFolder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"LightShift","Smoke",Guid.NewGuid().ToString("N"));
                Environment.SetEnvironmentVariable("LIGHTSHIFT_TEST_ROOT",testFolder);
                Environment.SetEnvironmentVariable("LIGHTSHIFT_TEST_OWNER",Environment.ProcessId.ToString());
                Directory.CreateDirectory(testFolder); Log("Smoke folder: "+testFolder);
            }
            Log("OnLaunched; SafeUi="+SafeUi+"; base="+AppContext.BaseDirectory);var main=new MainWindow();window=main;window.Activate();Log("Window activated");
            if(TestMode)main.BeginSmoke();
        }
        catch(Exception ex){Log("Window startup",ex);MessageBoxW(IntPtr.Zero,ex.ToString(),"LightShift startup error",0x10);throw;}
    }
    internal static void Log(string stage,Exception? error=null)
    {
        try{var folder=LightShift.Core.Settings.Folder;Directory.CreateDirectory(folder);File.AppendAllText(Path.Combine(folder,"startup.log"),$"{DateTimeOffset.Now:O} {stage} {error}\r\n");}catch{}
    }
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern int MessageBoxW(IntPtr hwnd,string text,string caption,uint type);
}
