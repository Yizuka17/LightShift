namespace LightShift.Core;
public record SolarDay(DateTimeOffset? Sunrise, DateTimeOffset? Sunset, bool PolarDark);
public record SolarDecision(bool Dark, DateTimeOffset Next, SolarDay Today);
public static class Solar
{
    static double Rad(double x) => x * Math.PI / 180;
    static double Deg(double x) => x * 180 / Math.PI;
    // NOAA approximate solar coordinates; longitude east-positive. UTC instants avoid DST ambiguity.
    public static SolarDay Calculate(DateTime date, double lat, double lon, TimeZoneInfo zone)
    {
        if (!Settings.Valid(lat, lon)) throw new ArgumentOutOfRangeException(nameof(lat));
        var localNoon = DateTime.SpecifyKind(date.Date.AddHours(12), DateTimeKind.Unspecified);
        var utcNoon = TimeZoneInfo.ConvertTimeToUtc(localNoon, zone);
        var anchor = new DateTimeOffset(DateTime.SpecifyKind(date.Date, DateTimeKind.Utc));
        var approximateNoon = anchor.AddMinutes(720 - 4 * lon);
        approximateNoon = approximateNoon.AddDays(Math.Round((utcNoon - approximateNoon.UtcDateTime).TotalDays));
        double t = (approximateNoon.ToUnixTimeSeconds() / 86400.0 + 2440587.5 - 2451545) / 36525;
        double l = (280.46646 + t * (36000.76983 + t * .0003032)) % 360;
        double m = Rad(357.52911 + t * (35999.05029 - .0001537 * t));
        double e = .016708634 - t * (.000042037 + .0000001267 * t);
        double c = Math.Sin(m) * (1.914602 - t * (.004817 + .000014 * t)) + Math.Sin(2*m) * (.019993 - .000101*t) + Math.Sin(3*m)*.000289;
        double omega = Rad(125.04 - 1934.136*t);
        double lambda = Rad(l + c - .00569 - .00478*Math.Sin(omega));
        double epsilon = Rad(23 + (26 + (21.448 - t*(46.815+t*(.00059-.001813*t)))/60)/60 + .00256*Math.Cos(omega));
        double dec = Math.Asin(Math.Sin(epsilon)*Math.Sin(lambda));
        double y = Math.Pow(Math.Tan(epsilon/2),2), lr = Rad(l);
        double eq = 4*Deg(y*Math.Sin(2*lr)-2*e*Math.Sin(m)+4*e*y*Math.Sin(m)*Math.Cos(2*lr)-.5*y*y*Math.Sin(4*lr)-1.25*e*e*Math.Sin(2*m));
        var noon = approximateNoon.AddMinutes(-eq);
        double cosH = (Math.Cos(Rad(90.833))-Math.Sin(Rad(lat))*Math.Sin(dec))/(Math.Cos(Rad(lat))*Math.Cos(dec));
        if (cosH > 1) return new(null,null,true);
        if (cosH < -1) return new(null,null,false);
        double delta = 4*Deg(Math.Acos(cosH));
        return new(noon.AddMinutes(-delta),noon.AddMinutes(delta),false);
    }
    public static SolarDecision Decide(DateTimeOffset now,double lat,double lon,TimeZoneInfo zone)
    {
        var day = TimeZoneInfo.ConvertTime(now,zone).Date;
        var today = Calculate(day,lat,lon,zone);
        // Adjacent days also cover coordinates far from the configured Windows time zone.
        var events = new List<(DateTimeOffset when,bool dark)>();
        for(int i=-2;i<=2;i++) { var d=Calculate(day.AddDays(i),lat,lon,zone); if(d.Sunrise is {} r) events.Add((r,false)); if(d.Sunset is {} s) events.Add((s,true)); }
        events.Sort((a,b)=>a.when.CompareTo(b.when));
        var previous=events.Where(x=>x.when<=now).ToArray(); var next=events.Where(x=>x.when>now).ToArray();
        bool dark=today.Sunrise is null ? today.PolarDark : previous.Length>0 ? previous[^1].dark : now<today.Sunrise.Value;
        var recheck=now.AddHours(today.Sunrise is null ? 6 : 30);
        return new(dark,next.Length>0 && next[0].when<recheck ? next[0].when:recheck,today);
    }
}
