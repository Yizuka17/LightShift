using Microsoft.Win32;
namespace LightShift.Core;
public static class NightLight
{
    public const string StatePath = @"Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate";
    public const string LegacyPath = @"Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\Cache\DefaultAccount\$$windows.data.bluelightreduction.bluelightreductionstate\Current";
    public static bool? Read() => Read(out _);
    public static bool? Read(out string? sourcePath)
    {
        sourcePath=null;
        foreach (var path in new[]{StatePath,LegacyPath}) {
            using var key=Registry.CurrentUser.OpenSubKey(path);
            if(key?.GetValue("Data") is byte[] data && Decode(data) is bool result) { sourcePath=path; return result; }
        }
        return null;
    }
    // Read-only, validated Bond CompactBinary v1 envelope. Unknown format returns null.
    public static bool? Decode(byte[] data)
    {
        try {
            var r=new Reader(data); r.Header(); r.Expect(0x0A); r.Expect(0x02); r.Expect(1); r.Expect(0);
            r.Expect(0x2A); r.Expect(0x06); r.Var(); r.Expect(0x2A); r.Expect(0x2B); r.Expect(0x0E);
            var count=checked((int)r.Var()); var inner=new Reader(r.Bytes(count)); r.Expect(0);r.Expect(0);r.Expect(0); if(!r.End)return null;
            inner.Header(); bool on=false; int previous=-1;
            while(true){ int h=inner.Byte(); if(h==0)break; int type=h&31, id=h>>5; if(id==6)id=inner.Byte();else if(id==7)id=inner.Byte()|(inner.Byte()<<8); if(id<=previous)return null;previous=id;
                switch(id){case 0: if(type!=16||inner.Var()!=0)return null; on=true;break;case 10:if(type!=16)return null;inner.Var();break;case 20:if(type!=6)return null;inner.Var();break;case 30:if(type!=2||inner.Byte()>1)return null;break;default:return null;}
            } return inner.End?on:null;
        } catch(Exception ex) when(ex is InvalidDataException or OverflowException){return null;}
    }
    sealed class Reader(byte[] bytes){int p;public bool End=>p==bytes.Length;public int Byte()=>p<bytes.Length?bytes[p++]:throw new InvalidDataException(); public void Expect(int b){if(Byte()!=b)throw new InvalidDataException();}public void Header(){Expect(0x43);Expect(0x42);Expect(1);Expect(0);}public ulong Var(){ulong v=0;for(int i=0;i<10;i++){int b=Byte();if(i==9&&b>1)throw new InvalidDataException();v|=(ulong)(b&127)<<(7*i);if((b&128)==0)return v;}throw new InvalidDataException();}public byte[] Bytes(int n){if(n<0||n>bytes.Length-p)throw new InvalidDataException();var result=bytes.AsSpan(p,n).ToArray();p+=n;return result;}}
}
