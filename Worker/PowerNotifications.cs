using System.Runtime.InteropServices;
namespace LightShift.Worker;
// Native callbacks supplement SystemEvents, especially on Modern Standby machines.
internal sealed class PowerNotifications : IDisposable
{
    readonly Callback callback;
    IntPtr suspend,display;
    [UnmanagedFunctionPointer(CallingConvention.Winapi)]delegate uint Callback(IntPtr context,uint type,IntPtr setting);
    [StructLayout(LayoutKind.Sequential)]struct Subscription{public IntPtr Callback;public IntPtr Context;}
    public PowerNotifications(EventWaitHandle signal)
    {
        callback=(_,type,setting)=>{
            try{
                // Resume events or a session display turning on/dimming (not off).
                if(type is 7 or 18 || (type==0x8013 && setting!=IntPtr.Zero && Marshal.ReadInt32(setting,16)>=4 && Marshal.ReadInt32(setting,20)!=0))signal.Set();
            }catch(ObjectDisposedException){}
            return 0;
        };
        var subscription=new Subscription{Callback=Marshal.GetFunctionPointerForDelegate(callback)};
        if(PowerRegisterSuspendResumeNotification(2,ref subscription,out suspend)!=0)suspend=IntPtr.Zero;
        var guid=new Guid("2B84C20E-AD23-4DDF-93DB-05FFBD7EFCA5"); // GUID_SESSION_DISPLAY_STATUS
        if(PowerSettingRegisterNotification(ref guid,2,ref subscription,out display)!=0)display=IntPtr.Zero;
    }
    public void Dispose(){if(display!=IntPtr.Zero)PowerSettingUnregisterNotification(display);if(suspend!=IntPtr.Zero)PowerUnregisterSuspendResumeNotification(suspend);GC.KeepAlive(callback);}
    [DllImport("powrprof.dll")]static extern uint PowerRegisterSuspendResumeNotification(uint flags,ref Subscription recipient,out IntPtr registration);
    [DllImport("powrprof.dll")]static extern uint PowerUnregisterSuspendResumeNotification(IntPtr registration);
    [DllImport("powrprof.dll")]static extern uint PowerSettingRegisterNotification(ref Guid guid,uint flags,ref Subscription recipient,out IntPtr registration);
    [DllImport("powrprof.dll")]static extern uint PowerSettingUnregisterNotification(IntPtr registration);
}
