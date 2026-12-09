using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;
using System.Runtime.InteropServices;

namespace LightShift.Core;

// A registration owns its event and key. Closing a registry key can signal its event;
// never reuse that event for another registration. Register before reading the state.
public sealed class RegistryWatch : IDisposable
{
    readonly RegistryKey key;
    public AutoResetEvent Changed { get; }
    public string Path { get; }
    RegistryWatch(RegistryKey key, AutoResetEvent changed, string path)
    { this.key=key; Changed=changed; Path=path; }
    public static RegistryWatch? Open(string path, out string diagnostic)
    {
        RegistryKey? key=null;
        AutoResetEvent? changed=null;
        try {
            key=Registry.CurrentUser.OpenSubKey(path);
            if(key is null){diagnostic="key missing: "+path;return null;}
            changed=new AutoResetEvent(false);
            int rc=RegNotifyChangeKeyValue(key.Handle,true,0x1|0x4|0x10000000,changed.SafeWaitHandle,true);
            if(rc!=0){diagnostic=$"RegNotifyChangeKeyValue={rc}: {path}";return null;}
            var result=new RegistryWatch(key,changed,path);
            key=null;changed=null;diagnostic="watch armed: "+path;return result;
        }catch(Exception ex){diagnostic=$"watch failed: {path}: {ex.Message}";return null;}
        finally{key?.Dispose();changed?.Dispose();}
    }
    public void Dispose(){key.Dispose();Changed.Dispose();}
    [DllImport("advapi32.dll")]
    static extern int RegNotifyChangeKeyValue(SafeRegistryHandle key,[MarshalAs(UnmanagedType.Bool)]bool subtree,uint filter,SafeWaitHandle evt,[MarshalAs(UnmanagedType.Bool)]bool async);
}
