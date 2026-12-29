# PC Remote helper. Runs in your signed-in Windows session.
# Only does the fixed actions below, and only opens items listed in apps.json.
param([int]$Port = 8765)
$ErrorActionPreference = 'Stop'
$Dir  = $PSScriptRoot
$Test = [bool]$env:PCREMOTE_TEST
$Key  = (Get-Content (Join-Path $Dir 'key.txt') -Raw).Trim()
if ($Key.Length -lt 32) { throw 'key.txt is missing or too short. Run Install again.' }
$Version = 0; try { $Version = [int](Get-Content (Join-Path $Dir 'version.txt') -Raw) } catch {}
$UpdateUrl = 'https://raw.githubusercontent.com/Stxrmoni/pc-remote/main'
if ($Test -and $env:PCREMOTE_UPDATE_URL) { $UpdateUrl = $env:PCREMOTE_UPDATE_URL }
$Updatable = 'helper.ps1','page.html','icon.png','addapps.ps1','games.ps1','pair.ps1','pair-template.html','pin.ps1','version.txt'
$script:Latest = $null; $script:LatestAt = (Get-Date).AddDays(-1); $script:RestartFor = $null
$script:Pending = $null   # @{ Kind='shutdown'|'restart'; At=[datetime] }

function Log($t) {
  $f = Join-Path $Dir 'log.txt'
  if ((Test-Path $f) -and (Get-Item $f).Length -gt 500kb) { Clear-Content $f }
  Add-Content $f ("{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $t)
}
$Win = @'
using System; using System.Runtime.InteropServices; using System.Threading;
namespace PCR {
  [StructLayout(LayoutKind.Sequential)] public struct MI { public int dx, dy; public uint data, flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Sequential)] public struct KI { public ushort vk, scan; public uint flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Explicit)] public struct U { [FieldOffset(0)] public MI m; [FieldOffset(0)] public KI k; }
  [StructLayout(LayoutKind.Sequential)] public struct INPUT { public uint type; public U u; }
  public static class In {
    [DllImport("user32.dll", SetLastError=true)] static extern uint SendInput(uint n, INPUT[] i, int size);
    static void Go(params INPUT[] a) { SendInput((uint)a.Length, a, Marshal.SizeOf(typeof(INPUT))); }
    static INPUT Ms(uint f, int x, int y, int d) { INPUT i = new INPUT(); i.type = 0; i.u.m.dx = x; i.u.m.dy = y; i.u.m.data = unchecked((uint)d); i.u.m.flags = f; return i; }
    static INPUT Kb(ushort v, ushort s, uint f) { INPUT i = new INPUT(); i.type = 1; i.u.k.vk = v; i.u.k.scan = s; i.u.k.flags = f; return i; }
    [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
    [DllImport("winmm.dll")] static extern uint timeEndPeriod(uint ms);
    // Movement arrives in bursts, so a small thread glides the pointer between them.
    static readonly object L = new object(); static double rx, ry; static bool gliding, held; static DateTime last = DateTime.UtcNow;
    static void Step(double f) {
      int x = (int)Math.Round(rx * f), y = (int)Math.Round(ry * f);
      if (x == 0 && y == 0) { x = Math.Sign((int)Math.Round(rx)); y = Math.Sign((int)Math.Round(ry)); }
      rx -= x; ry -= y; if (x != 0 || y != 0) Go(Ms(1, x, y, 0));
    }
    static void Glide() {
      timeBeginPeriod(1);
      try { while (true) { lock (L) { if (Math.Abs(rx) < 1 && Math.Abs(ry) < 1) { gliding = false; return; } Step(0.35); } Thread.Sleep(7); } }
      finally { timeEndPeriod(1); }
    }
    public static void Move(int x, int y) {
      lock (L) { last = DateTime.UtcNow; rx += x; ry += y; if (gliding) return; gliding = true; }
      Thread t = new Thread(Glide); t.IsBackground = true; t.Start();
    }
    public static void To(double x, double y) { Settle(); Go(Ms(0x8001, (int)Math.Round(Math.Max(0, Math.Min(1, x)) * 65535), (int)Math.Round(Math.Max(0, Math.Min(1, y)) * 65535), 0)); }
    static void Settle() { lock (L) { last = DateTime.UtcNow; Step(1.0); } }
    public static void Hold(bool down) { Settle(); if (down != held) { held = down; Go(Ms(down ? 2u : 4u, 0, 0, 0)); } }
    // If the phone drops out while dragging, let go of the button.
    public static void LetGo() { if (held && (DateTime.UtcNow - last).TotalSeconds > 8) Hold(false); }
    public static void Scroll(int d) { Go(Ms(0x800, 0, 0, d)); }
    public static void Click(bool right) { Hold(false); if (right) Go(Ms(8,0,0,0), Ms(16,0,0,0)); else Go(Ms(2,0,0,0), Ms(4,0,0,0)); }
    public static void Key(ushort v) { uint e = (v >= 0x21 && v <= 0x28) ? 1u : 0u; Go(Kb(v,0,e), Kb(v,0,e|2)); }
    public static void Text(string s) { foreach (char c in s) Go(Kb(0,c,4), Kb(0,c,6)); }
  }
  [Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface IVol {
    [PreserveSig] int a(); [PreserveSig] int b(); [PreserveSig] int c(); [PreserveSig] int d();
    [PreserveSig] int Set(float v, ref Guid g); [PreserveSig] int e(); [PreserveSig] int Get(out float v);
    [PreserveSig] int f(); [PreserveSig] int g(); [PreserveSig] int h(); [PreserveSig] int i();
    [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, ref Guid g); [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool m); }
  [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface IDev {
    [PreserveSig] int Activate(ref Guid id, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
  [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface IEnum {
    [PreserveSig] int a(); [PreserveSig] int Default(int flow, int role, out IDev d); }
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class EnumObj { }
  public static class Vol {
    static IVol V() { IDev d; ((IEnum)(object)new EnumObj()).Default(0, 1, out d); Guid g = typeof(IVol).GUID; object o; d.Activate(ref g, 23, IntPtr.Zero, out o); return (IVol)o; }
    public static int Get() { float f; V().Get(out f); return (int)Math.Round(f * 100); }
    public static bool Muted() { bool m; V().GetMute(out m); return m; }
    public static void Set(int p) { Guid g = Guid.Empty; IVol v = V(); v.Set(Math.Max(0, Math.Min(100, p)) / 100f, ref g); v.SetMute(false, ref g); }
  }
}
'@
$SndCode = @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading;
namespace PCR {
  // Each app's own volume, and which speakers Windows uses.
  [Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISCol { [PreserveSig] int Count(out uint n); [PreserveSig] int Item(uint i, out ISDev d); }
  [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISDev {
    [PreserveSig] int Activate(ref Guid id, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); [PreserveSig] int Props(int mode, out ISProps p); [PreserveSig] int Id([MarshalAs(UnmanagedType.LPWStr)] out string id); }
  [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISEnum { [PreserveSig] int All(int flow, int mask, out ISCol c); [PreserveSig] int Default(int flow, int role, out ISDev d); }
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class SEnumObj { }
  [StructLayout(LayoutKind.Sequential)] struct SKey { public Guid f; public int id; }
  [StructLayout(LayoutKind.Sequential)] struct SVal { public ushort vt, a, b, c; public IntPtr p; public IntPtr q; }
  [Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISProps { [PreserveSig] int a(); [PreserveSig] int b(); [PreserveSig] int Get(ref SKey k, out SVal v); }
  [Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISMan { [PreserveSig] int a(); [PreserveSig] int b(); [PreserveSig] int List(out ISList l); }
  [Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISList { [PreserveSig] int Count(out int n); [PreserveSig] int Get(int i, out ISOne s); }
  [Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISOne {
    [PreserveSig] int State(out int s); [PreserveSig] int b(); [PreserveSig] int c(); [PreserveSig] int d(); [PreserveSig] int e(); [PreserveSig] int f(); [PreserveSig] int g(); [PreserveSig] int h(); [PreserveSig] int i();
    [PreserveSig] int j(); [PreserveSig] int k(); [PreserveSig] int Pid(out uint p); [PreserveSig] int IsSystem(); }
  [Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISVol { [PreserveSig] int Set(float v, ref Guid g); [PreserveSig] int Get(out float v); [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, ref Guid g); [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool m); }
  [Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISPol { [PreserveSig] int a(); [PreserveSig] int b(); [PreserveSig] int c(); [PreserveSig] int d(); [PreserveSig] int e(); [PreserveSig] int f(); [PreserveSig] int g(); [PreserveSig] int h(); [PreserveSig] int i(); [PreserveSig] int j(); [PreserveSig] int Default([MarshalAs(UnmanagedType.LPWStr)] string id, int role); }
  [ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")] class SPolObj { }
  [Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown), ComImport] interface ISMeter { [PreserveSig] int Peak(out float f); }
  // Auto quiet: turns music and videos down while someone talks on Discord, then back up. Only ever touches the volume of the
  // apps in Tunes, and what it was before is kept in a file, so a crash or a restart can't leave them turned down.
  public static class Quiet {
    class One { public ISVol v; public ISMeter m; public string name; public bool talk; public float was = -1, put = -1; public DateTime loud; }
    static readonly string[] Tunes = { "spotify", "chrome", "msedge", "firefox", "brave", "opera", "vivaldi", "zen", "arc", "applemusic", "itunes", "youtube music", "vlc", "stremio", "stremio-shell-ng", "deezer", "tidal", "foobar2000", "wmplayer", "microsoft.media.player", "amazon music", "cider" };
    static readonly object L = new object(); static bool on, up; static string file = "", talker = ""; static Dictionary<string, float> owed = new Dictionary<string, float>(); static List<One> all = new List<One>();
    public const float Low = 0.3f;
    public static void Set(bool v, string f, string who) { lock (L) { on = v; file = f; talker = who.ToLower(); if (up) return; up = true; Mend(); Thread t = new Thread(Loop); t.IsBackground = true; t.Start(); } }
    public static bool On { get { return on; } }
    // What an app is really set to while it is turned down for a moment.
    public static int Real(string name) { lock (L) { foreach (One o in all) if (o.was >= 0 && string.Equals(o.name, name, StringComparison.OrdinalIgnoreCase)) return (int)Math.Round(o.was * 100); } return -1; }
    public static bool Down { get { lock (L) { foreach (One o in all) if (o.was >= 0) return true; } return false; } }
    static void Mend() { try { foreach (string l in System.IO.File.ReadAllLines(file)) { string[] p = l.Split('|'); float f; if (p.Length == 2 && float.TryParse(p[1], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out f) && f > 0 && f <= 1) owed[p[0]] = f; } } catch { } }
    static void Note() { try { List<string> l = new List<string>(); foreach (KeyValuePair<string, float> k in owed) l.Add(k.Key + "|" + k.Value.ToString(System.Globalization.CultureInfo.InvariantCulture)); foreach (One o in all) if (o.was >= 0 && !owed.ContainsKey(o.name)) l.Add(o.name + "|" + o.was.ToString(System.Globalization.CultureInfo.InvariantCulture)); if (l.Count == 0) System.IO.File.Delete(file); else System.IO.File.WriteAllLines(file, l.ToArray()); } catch { } }
    static void Find() {
      List<One> now = new List<One>();
      Snd.Each(delegate(uint pid, ISVol v) {
        string pn; try { using (Process p = Process.GetProcessById((int)pid)) pn = p.ProcessName.ToLower(); } catch { return; }
        bool talk = Array.IndexOf(talker.Split(','), pn) >= 0; if (!talk && Array.IndexOf(Tunes, pn) < 0) return; string n = Snd.NameOf(pid); if (n == "") return;
        One o = new One(); o.v = v; o.m = v as ISMeter; o.name = n; o.talk = talk; if (o.m == null) return; float f; v.Get(out f);
        foreach (One x in all) if (x.was >= 0 && !x.talk && x.name == n && Math.Abs(f - x.put) < 0.02f) { o.was = x.was; o.put = x.put; o.loud = x.loud; break; }
        float back; if (!talk && o.was < 0 && owed.TryGetValue(n, out back)) { if (Math.Abs(f - back * Low) < 0.03f) { Guid none = Guid.Empty; v.Set(back, ref none); } owed.Remove(n); }
        now.Add(o);
      });
      all = now;
    }
    static void Fade(bool down) {
      Guid none = Guid.Empty; List<One> l = new List<One>();
      foreach (One o in all) { if (o.talk) continue; float f; if (o.v.Get(out f) != 0) continue;
        if (o.was >= 0 && Math.Abs(f - o.put) > 0.02f) { o.was = o.put = -1; if (!down) continue; }   // changed by hand, so leave it how it is
        if (down) { bool m; o.v.GetMute(out m); if (o.was >= 0 || m || f < 0.02f || (DateTime.UtcNow - o.loud).TotalSeconds > 4) continue; o.was = f; o.put = f; l.Add(o); } else if (o.was >= 0) l.Add(o); }
      if (l.Count == 0) return; if (down) Note(); int n = down ? 4 : 12; float[] a = new float[l.Count]; for (int i = 0; i < a.Length; i++) a[i] = l[i].put;
      for (int k = 1; k <= n; k++) { for (int i = 0; i < a.Length; i++) { One o = l[i]; if (o.was < 0) continue; float f; if (o.v.Get(out f) == 0 && Math.Abs(f - o.put) > 0.02f) { o.was = o.put = -1; continue; } float to = down ? o.was * Low : o.was; o.put = a[i] + (to - a[i]) * k / n; o.v.Set(o.put, ref none); } Thread.Sleep(35); }
      if (!down) { foreach (One o in l) o.was = o.put = -1; Note(); }
    }
    static void Loop() {
      DateTime look = DateTime.MinValue, heard = DateTime.MinValue; int hot = 0; bool low = false;
      while (true) {
        int wait = 1000;
        try { lock (L) {
          if (on || low || owed.Count > 0) {
            if ((DateTime.UtcNow - look).TotalSeconds > 2) { look = DateTime.UtcNow; Find(); }
            bool t = false, m = false; float top = 0; foreach (One o in all) { float f; if (o.m.Peak(out f) != 0) continue; if (o.talk) { t = true; top = Math.Max(top, f); } else { m = true; if (f > 0.0005f) o.loud = DateTime.UtcNow; } }
            hot = top > 0.012f ? hot + 1 : Math.Max(0, hot - 1); if (hot > 4) hot = 4; if (hot >= 3) heard = DateTime.UtcNow;   // a short ping is not someone talking
            bool want = on && t && (DateTime.UtcNow - heard).TotalSeconds < 1.4; if (want) { Fade(true); low = true; } else if (low) { Fade(false); low = false; }
            if (t && m || low) wait = 70;
          }
        } } catch { }
        Thread.Sleep(wait);
      }
    }
  }
  public class SndApp { public string name; public int level; public bool muted; public List<uint> ids = new List<uint>(); }
  public static class Snd {
    [DllImport("ole32.dll")] static extern int PropVariantClear(ref SVal v);
    static ISEnum E() { return (ISEnum)(object)new SEnumObj(); }
    public static string NameOf(uint pid) {
      if (pid == 0) return "";
      try { using (Process p = Process.GetProcessById((int)pid)) { string n = ""; try { n = p.MainModule.FileVersionInfo.FileDescription; } catch { } if (string.IsNullOrWhiteSpace(n)) n = p.ProcessName; return n.Trim(); } } catch { return ""; }
    }
    internal static void Each(Action<uint, ISVol> f) {
      ISCol c; if (E().All(0, 1, out c) != 0) return; uint n; c.Count(out n);
      for (uint d = 0; d < n; d++) {
        ISDev dev; if (c.Item(d, out dev) != 0) continue; Guid g = typeof(ISMan).GUID; object o; if (dev.Activate(ref g, 23, IntPtr.Zero, out o) != 0) continue;
        ISList l; if (((ISMan)o).List(out l) != 0) continue; int m; l.Count(out m);
        for (int i = 0; i < m; i++) { ISOne s; if (l.Get(i, out s) != 0) continue; int st; s.State(out st); uint pid; if (st == 2 || s.Pid(out pid) < 0 || pid == 0) continue; f(pid, (ISVol)s); }
      }
    }
    public static List<SndApp> Apps() {
      Dictionary<string, SndApp> all = new Dictionary<string, SndApp>(StringComparer.OrdinalIgnoreCase);
      Each(delegate(uint pid, ISVol v) { string n = NameOf(pid); if (n == "") return; float f; bool m; v.Get(out f); v.GetMute(out m); SndApp a; if (!all.TryGetValue(n, out a)) { a = new SndApp(); a.name = n; all[n] = a; a.muted = m; } a.level = Math.Max(a.level, (int)Math.Round(f * 100)); a.ids.Add(pid); });
      foreach (SndApp x in all.Values) { int q = Quiet.Real(x.name); if (q >= 0) x.level = q; } return new List<SndApp>(all.Values);
    }
    public static int App(string name, int level, int mute) {
      int k = 0; Guid none = Guid.Empty; Each(delegate(uint pid, ISVol v) { if (!string.Equals(NameOf(pid), name, StringComparison.OrdinalIgnoreCase)) return; if (level >= 0) { v.Set(Math.Min(100, level) / 100f, ref none); v.SetMute(false, ref none); } if (mute >= 0) v.SetMute(mute == 1, ref none); k++; }); return k;
    }
    public static List<string[]> Devices() {
      List<string[]> r = new List<string[]>(); ISCol c; if (E().All(0, 1, out c) != 0) return r; uint n; c.Count(out n); string now = ""; ISDev def; if (E().Default(0, 1, out def) == 0) def.Id(out now);
      for (uint i = 0; i < n; i++) { ISDev d; if (c.Item(i, out d) != 0) continue; string id; d.Id(out id); ISProps p; string name = ""; if (d.Props(0, out p) == 0) { SKey k = new SKey(); k.f = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"); k.id = 14; SVal v; if (p.Get(ref k, out v) == 0) { if (v.vt == 31) name = Marshal.PtrToStringUni(v.p); PropVariantClear(ref v); } } r.Add(new string[] { id, name, id == now ? "1" : "" }); }
      return r;
    }
    public static bool Use(string id) { ISPol p = (ISPol)(object)new SPolObj(); bool ok = true; for (int r = 0; r < 3; r++) ok &= p.Default(id, r) == 0; return ok; }
  }
}
'@
$Scr = @'
using System; using System.Drawing; using System.Drawing.Imaging; using System.IO; using System.Runtime.InteropServices; using System.Threading;
namespace PCR {
  // Reads an app's own icon, the same one the Start menu shows.
  public static class Pic {
    [StructLayout(LayoutKind.Sequential)] struct SZ { public int cx, cy; }
    [StructLayout(LayoutKind.Sequential)] struct BM { public int type, w, h, stride; public short planes, bpp; public IntPtr bits; }
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IFac { [PreserveSig] int GetImage(SZ size, int flags, out IntPtr bmp); }
    [DllImport("shell32.dll", CharSet=CharSet.Unicode)] static extern int SHCreateItemFromParsingName(string p, IntPtr bc, ref Guid id, [MarshalAs(UnmanagedType.Interface)] out IFac f);
    [DllImport("gdi32.dll")] static extern int GetObject(IntPtr h, int n, out BM b);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);
    public static string Get(string app, int size) {
      Guid g = typeof(IFac).GUID; IFac f; if (SHCreateItemFromParsingName("shell:AppsFolder\\" + app, IntPtr.Zero, ref g, out f) != 0) return "";
      SZ s = new SZ(); s.cx = s.cy = size; IntPtr h; if (f.GetImage(s, 4, out h) != 0) return "";
      try {
        BM b; GetObject(h, Marshal.SizeOf(typeof(BM)), out b); if (b.bits == IntPtr.Zero || b.bpp != 32) return "";
        byte[] d = new byte[b.stride * b.h]; Marshal.Copy(b.bits, d, 0, d.Length); bool alpha = false; for (int i = 3; i < d.Length; i += 4) if (d[i] != 0) { alpha = true; break; }
        using (Bitmap o = new Bitmap(b.w, b.h, PixelFormat.Format32bppArgb)) {
          BitmapData x = o.LockBits(new Rectangle(0, 0, b.w, b.h), ImageLockMode.WriteOnly, alpha ? PixelFormat.Format32bppPArgb : PixelFormat.Format32bppRgb);
          for (int y = 0; y < b.h; y++) Marshal.Copy(d, y * b.stride, new IntPtr(x.Scan0.ToInt64() + (long)y * x.Stride), b.w * 4);
          o.UnlockBits(x); o.RotateFlip(RotateFlipType.RotateNoneFlipY);
          using (MemoryStream m = new MemoryStream()) { o.Save(m, ImageFormat.Png); return Convert.ToBase64String(m.ToArray()); }
        }
      } finally { DeleteObject(h); }
    }
  }
  // Takes pictures of the main screen on its own thread, only while a phone is asking for them.
  public static class Eye {
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr w);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr w, IntPtr dc);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("gdi32.dll")] static extern int SetStretchBltMode(IntPtr dc, int m);
    [DllImport("gdi32.dll", SetLastError=true)] static extern bool StretchBlt(IntPtr d, int x, int y, int w, int h, IntPtr s, int sx, int sy, int sw, int sh, uint op);
    static readonly object L = new object(); static bool running; static DateTime want; static int width = 1280, quality = 50, id; static byte[] jpg; static string err = "";
    public static void Want(int w, int q) {
      lock (L) { want = DateTime.UtcNow; width = Math.Max(480, Math.Min(2560, w)); quality = Math.Max(20, Math.Min(85, q)); if (running) return; running = true; jpg = null; err = ""; }
      Thread t = new Thread(Loop); t.IsBackground = true; t.Start();
    }
    public static int Id { get { lock (L) return id; } }
    public static string Err { get { lock (L) return err; } }
    public static byte[] Jpg { get { lock (L) return jpg; } }
    static byte[] Shot(int w, int q) {
      int W = GetSystemMetrics(0), H = GetSystemMetrics(1); if (w > W) w = W; int h = (int)((long)H * w / W);
      using (Bitmap b = new Bitmap(w, h, PixelFormat.Format24bppRgb)) {
        using (Graphics g = Graphics.FromImage(b)) {
          IntPtr s = GetDC(IntPtr.Zero), d = g.GetHdc();
          try { SetStretchBltMode(d, w == W ? 3 : 4); if (!StretchBlt(d, 0, 0, w, h, s, 0, 0, W, H, 0x40CC0020)) throw new Exception("blocked"); }
          finally { g.ReleaseHdc(d); ReleaseDC(IntPtr.Zero, s); }
        }
        ImageCodecInfo c = null; foreach (ImageCodecInfo i in ImageCodecInfo.GetImageEncoders()) if (i.MimeType == "image/jpeg") c = i;
        using (EncoderParameters p = new EncoderParameters(1)) using (MemoryStream m = new MemoryStream()) { p.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, (long)q); b.Save(m, c, p); return m.ToArray(); }
      }
    }
    static bool Same(byte[] a, byte[] b) { if (a == null || a.Length != b.Length) return false; for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false; return true; }
    static void Loop() {
      while (true) {
        int w, q; lock (L) { if ((DateTime.UtcNow - want).TotalSeconds > 3) { running = false; jpg = null; return; } w = width; q = quality; }
        DateTime t = DateTime.UtcNow;
        try { byte[] n = Shot(w, q); lock (L) { err = ""; if (!Same(jpg, n)) { jpg = n; id++; } } }
        catch (Exception e) { lock (L) { err = e.Message; jpg = null; } }
        int left = 65 - (int)(DateTime.UtcNow - t).TotalMilliseconds; Thread.Sleep(left > 5 ? left : 5);
      }
    }
  }
}
'@
$WndCode = @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
namespace PCR {
  // Lists the app windows you would see on the taskbar, and asks one to close.
  public class Win { public long H; public uint Pid; public string Title, Cls; }
  public static class Wnd {
    delegate bool CB(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(CB c, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint c);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", SetLastError=true)] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int n);
    [StructLayout(LayoutKind.Sequential)] struct IO { public ulong ro, wo, oo, rb, wb, ob; }
    [DllImport("kernel32.dll")] static extern bool GetProcessIoCounters(IntPtr p, out IO c);
    public static List<Win> All() {
      List<Win> r = new List<Win>();
      EnumWindows(delegate(IntPtr h, IntPtr l) {
        if (!IsWindowVisible(h) || GetWindow(h, 4) != IntPtr.Zero) return true;
        int ex = GetWindowLong(h, -20); if ((ex & 0x80) != 0) return true;
        int cl = 0; try { DwmGetWindowAttribute(h, 14, out cl, 4); } catch { } if (cl != 0) return true;
        StringBuilder t = new StringBuilder(200); GetWindowText(h, t, 200); if (t.Length == 0) return true;
        StringBuilder c = new StringBuilder(100); GetClassName(h, c, 100); uint pid; GetWindowThreadProcessId(h, out pid);
        Win w = new Win(); w.H = h.ToInt64(); w.Pid = pid; w.Title = t.ToString(); w.Cls = c.ToString(); r.Add(w); return true;
      }, IntPtr.Zero);
      return r;
    }
    [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
    [StructLayout(LayoutKind.Sequential)] struct MI { public int cb; public R mon, work; public uint f; }
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint f);
    [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr m, ref MI i);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out R r);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out R r, int n);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int t, uint f);
    public static int[] Where(long hl) { R r; GetWindowRect(new IntPtr(hl), out r); return new int[] { r.L, r.T, r.Rt, r.B }; }
    public static bool Front(long hl) {
      IntPtr h = new IntPtr(hl); SetForegroundWindow(h);
      if (GetForegroundWindow() != h) { ShowWindow(h, 6); ShowWindow(h, 9); SetForegroundWindow(h); }  // Windows only lets a restored window jump to the front
      return GetForegroundWindow() == h;
    }
    public static void Arrange(long hl, string how) {
      IntPtr h = new IntPtr(hl);
      if (how == "minimize") { ShowWindow(h, 6); return; }
      ShowWindow(h, 9); if (how == "focus") { Front(hl); return; }
      if (how == "maximize") { ShowWindow(h, 3); Front(hl); return; }
      MI m = new MI(); m.cb = Marshal.SizeOf(typeof(MI)); GetMonitorInfo(MonitorFromWindow(h, 2), ref m);
      int x = m.work.L, y = m.work.T, w = m.work.Rt - x, t = m.work.B - y;
      if (how == "left" || how == "right") { if (how == "right") x += w / 2; w /= 2; }
      else if (how == "top" || how == "bottom") { if (how == "bottom") y += t / 2; t /= 2; }
      else if (how == "center") { x += w / 6; y += t / 8; w = w * 2 / 3; t = t * 3 / 4; }
      else return;
      R a, b; GetWindowRect(h, out a);  // windows have a see-through edge, so allow for it
      if (DwmGetWindowAttribute(h, 9, out b, 16) == 0) { x -= b.L - a.L; y -= b.T - a.T; w += (b.L - a.L) + (a.Rt - b.Rt); t += (b.T - a.T) + (a.B - b.B); }
      SetWindowPos(h, IntPtr.Zero, x, y, w, t, 0x0004); Front(hl);
    }
    [StructLayout(LayoutKind.Sequential)] struct GTI { public int cb, flags; public IntPtr active, focus, capture, menu, move, caret; public R rc; }
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint t, ref GTI g);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint ms, out IntPtr r);
    // Older text boxes: returns the program, the kind of box, and "ok", "readonly", "selected" or "unsure".
    public static string[] Box() {
      IntPtr fg = GetForegroundWindow(); uint pid = 0; GetWindowThreadProcessId(fg, out pid); string[] no = new string[] { pid.ToString(), "", "" };
      GTI g = new GTI(); g.cb = Marshal.SizeOf(typeof(GTI)); if (fg == IntPtr.Zero || IsIconic(fg) || !GetGUIThreadInfo(0, ref g) || g.focus == IntPtr.Zero) { if (fg == IntPtr.Zero || IsIconic(fg)) no[0] = "0"; return no; }
      StringBuilder c = new StringBuilder(100); GetClassName(g.focus, c, 100); no[1] = c.ToString(); string k = no[1].ToLowerInvariant();
      if (k != "edit" && k.IndexOf("richedit") < 0 && !k.StartsWith("windowsforms10.edit.")) return no;
      if ((GetWindowLong(g.focus, -16) & 0x800) != 0) { no[2] = "readonly"; return no; }
      if ((GetWindowLong(g.focus, -16) & 0x20) != 0) { no[2] = "password"; return no; }
      IntPtr s; if (SendMessageTimeout(g.focus, 0xB0, IntPtr.Zero, IntPtr.Zero, 2, 500, out s) == IntPtr.Zero) return no;
      long v = s.ToInt64() & 0xFFFFFFFF; no[2] = (v & 0xFFFF) > (v >> 16) || v == 0xFFFFFFFF ? "unsure" : (v & 0xFFFF) == (v >> 16) ? "ok" : "selected"; return no;
    }
    // Looks for files by name. Gives up after a set time, and never follows links to other places.
    public static List<string> Find(string[] roots, string[] want, string[] ext, int ms, int max) {
      List<string> r = new List<string>(); Queue<string> q = new Queue<string>(); HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
      foreach (string s in roots) if (s.Length > 0 && seen.Add(s)) q.Enqueue(s);
      System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
      while (q.Count > 0 && sw.ElapsedMilliseconds < ms && r.Count < max) {
        string d = q.Dequeue();
        try {
          foreach (System.IO.FileSystemInfo f in new System.IO.DirectoryInfo(d).EnumerateFileSystemInfos()) {
            if (sw.ElapsedMilliseconds > ms) break;
            System.IO.FileAttributes at = f.Attributes; string n = f.Name;
            if ((at & (System.IO.FileAttributes.Hidden | System.IO.FileAttributes.System)) != 0 || n[0] == '.' || n[0] == '~') continue;
            if ((at & System.IO.FileAttributes.Directory) != 0) { if ((at & System.IO.FileAttributes.ReparsePoint) == 0 || (int)at > 0x20000) { if (n != "node_modules" && seen.Add(f.FullName)) q.Enqueue(f.FullName); } continue; }
            bool ok = ext.Length == 0; foreach (string e in ext) if (n.EndsWith(e, StringComparison.OrdinalIgnoreCase)) ok = true;
            foreach (string w in want) if (n.IndexOf(w, StringComparison.OrdinalIgnoreCase) < 0) ok = false;
            if (ok) { r.Add(f.LastWriteTimeUtc.Ticks + "\t" + f.FullName); if (r.Count >= max) break; }
          }
        } catch (Exception) { }
      }
      return r;
    }
    public static bool Close(long h) { return PostMessage(new IntPtr(h), 0x10, IntPtr.Zero, IntPtr.Zero); }
    public static long Written(IntPtr p) { IO c; return GetProcessIoCounters(p, out c) ? (long)c.wb : -1; }
  }
}
'@
$script:HasWnd = $false; $script:Eye = $false; $script:Watched = (Get-Date).AddDays(-1); $ScreenFile = Join-Path $Dir 'screen-allowed.txt'
$script:TestVol = 40; $script:Paused = $false; $script:Tray = $null
if (-not $Test) {
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -TypeDefinition $Win
  try { Add-Type -TypeDefinition $Scr -ReferencedAssemblies System.Drawing; [void][PCR.Eye]::SetProcessDPIAware(); $script:Eye = $true } catch { Log "screen view not available: $_" }
  try { Add-Type -TypeDefinition $WndCode; $script:HasWnd = $true } catch { Log "window list not available: $_" }
  try { Add-Type -TypeDefinition $SndCode; $script:HasSnd = $true } catch { Log "app volumes not available: $_" }
  Add-Type -Namespace PCR -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
[DllImport("user32.dll")] public static extern bool LockWorkStation();
'@
}
function Press-Key([byte]$k, [int]$times = 1) {
  for ($i = 0; $i -lt $times; $i++) {
    [PCR.Native]::keybd_event($k, 0, 1, [UIntPtr]::Zero)
    [PCR.Native]::keybd_event($k, 0, 3, [UIntPtr]::Zero)
  }
}
# ---- Tray icon, so whoever is at this PC can see PC Remote, pause it, or stop a shutdown.
function Start-Tray {
  if ($Test) { return }
  try {
    Add-Type -AssemblyName System.Drawing
    $n = New-Object Windows.Forms.NotifyIcon
    $bmp = New-Object Drawing.Bitmap (Join-Path $Dir 'icon.png')
    $small = New-Object Drawing.Bitmap $bmp, 32, 32
    $n.Icon = [Drawing.Icon]::FromHandle($small.GetHicon()); $bmp.Dispose()
    $n.Text = 'PC Remote is on'
    $m = New-Object Windows.Forms.ContextMenuStrip
    $script:PauseItem = $m.Items.Add('Pause remote control')
    $script:PauseItem.add_Click({
      $script:Paused = -not $script:Paused; $script:Token = ''; $script:Pending = $null; $script:Night = $null; $script:NightMsg = ''
      $script:PauseItem.Text = $(if ($script:Paused) { 'Turn remote control back on' } else { 'Pause remote control' })
      $script:Tray.Text = $(if ($script:Paused) { 'PC Remote is paused' } else { 'PC Remote is on' })
    })
    $c = $m.Items.Add('Cancel shutdown'); $c.add_Click({ $script:Pending = $null; $script:Night = $null; $script:NightMsg = '' })
    $x = $m.Items.Add('Connect Discord'); $x.add_Click({ Show-DiscordSetup })
    $script:JItem = $m.Items.Add('Listen for "Jarvis"'); $script:JItem.add_Click({ Set-Mark $JWake (-not (Test-Path $JWake)) })
    $script:JLoud = $m.Items.Add('Jarvis talks out loud'); $script:JLoud.add_Click({ Set-Mark $JQuiet (-not (Test-Path $JQuiet)) })
    $script:JSee = $m.Items.Add('Let Jarvis look at my screen'); $script:JSee.add_Click({ Set-Mark $JLook (-not (Test-Path $JLook)) })
    $script:JPress = $m.Items.Add('Let Jarvis click for me'); $script:JPress.add_Click({ $go = Test-Path $JClick; if (-not $go) { $go = [Windows.Forms.MessageBox]::Show("Jarvis can press buttons, scroll and type in the window you are using, but only when you ask.`n`nTo work out what to press, the words on that window go to Groq, the free online AI you already use. Password boxes are left out.`n`nHe can't delete, buy or pay for things, and he asks before sending, saving or typing. Move the mouse to stop him.", 'Let Jarvis click for me', 'OKCancel') -eq 'OK' }; if ($go) { Set-Mark $JClick (-not (Test-Path $JClick)) } })
    $script:JTeach = $m.Items.Add('Teach Jarvis my voice'); $script:JTeach.add_Click({ Set-Mark (Join-Path $Dir 'jarvis-teach.txt') $true })
    $m.add_Opening({
      foreach ($i in $script:JItem, $script:JLoud, $script:JSee, $script:JPress, $script:JTeach) { $i.Visible = Test-Path (Join-Path $JDir 'ready.txt') }
      $script:JPress.Checked = Test-Path $JClick; $script:JSee.Checked = Test-Path $JLook; $script:JItem.Checked = Test-Path $JWake; $script:JLoud.Checked = -not (Test-Path $JQuiet)
    })
    $n.ContextMenuStrip = $m; $n.Visible = $true; $script:Tray = $n
  } catch { Log "tray icon not available: $_"; $script:Tray = $null }
}
function Tell($text) { if ($script:Tray) { try { $script:Tray.ShowBalloonTip(8000, 'PC Remote', $text, 'Info') } catch {} } }
function Run-Tray { if ($script:Tray) { try { [Windows.Forms.Application]::DoEvents() } catch { Log "tray stopped: $_"; $script:Tray = $null } } }
# ---- Adding this PC to someone's PC Remote: a one-time code made on this PC's own screen.
$PairFile = Join-Path $Dir 'pair-code.txt'
function Use-PairCode([string]$code) {
  if (-not (Test-Path $PairFile)) { return $false }
  $want, $until, $left = (Get-Content $PairFile -Raw).Trim() -split ':'
  if ([DateTime]::UtcNow.Ticks -gt [long]$until -or [int]$left -le 0) { Remove-Item $PairFile; return $false }
  if ($code -ceq $want) { Remove-Item $PairFile; return $true }
  [IO.File]::WriteAllText($PairFile, "${want}:${until}:$([int]$left - 1)"); return $false
}
# ---- Updates: only from the fixed GitHub address above, only when asked, and only if every file matches its listed hash.
function Get-Bytes($path) {
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $r = [Net.WebRequest]::Create("$UpdateUrl/$path"); $r.Timeout = 8000; $r.ReadWriteTimeout = 8000
  $w = $r.GetResponse()
  try { $m = New-Object IO.MemoryStream; $w.GetResponseStream().CopyTo($m); return ,$m.ToArray() } finally { $w.Close() }
}
function Get-Latest([bool]$Fresh) {
  if ($Fresh -or -not $script:Latest -or ((Get-Date) - $script:LatestAt).TotalHours -gt 1) {
    $script:Latest = [Text.Encoding]::UTF8.GetString((Get-Bytes 'version.json')) | ConvertFrom-Json; $script:LatestAt = Get-Date
  }
  $script:Latest
}
function Get-Update {
  $l = Get-Latest $true
  if ([int]$l.version -le $Version) { return $false }
  $tmp = Join-Path $Dir 'incoming'; $back = Join-Path $Dir 'previous'
  foreach ($d in $tmp, $back) { if (Test-Path $d) { Remove-Item $d -Recurse -Force }; [void](New-Item -ItemType Directory $d) }
  $sha = [Security.Cryptography.SHA256]::Create()
  $names = @($l.main.PSObject.Properties | ForEach-Object { $_.Name })
  if ($names -notcontains 'helper.ps1' -or $names -notcontains 'version.txt') { throw 'The update is incomplete.' }
  foreach ($n in $names) {
    if ($Updatable -cnotcontains $n) { throw "Unexpected file in update: $n" }
    $b = Get-Bytes "main-pc/files/$n"
    if (([BitConverter]::ToString($sha.ComputeHash($b)) -replace '-', '') -ne $l.main.$n) { throw 'The update is still being published. Try again in 5 minutes.' }
    [IO.File]::WriteAllBytes((Join-Path $tmp $n), $b)
  }
  foreach ($n in $names) { $c = Join-Path $Dir $n; if (Test-Path $c) { Copy-Item $c $back } }
  Copy-Item (Join-Path $tmp '*') $Dir -Force
  $script:RestartFor = [string]$l.version
  return $true
}
# ---- Jarvis: an optional voice for this PC, set up from your main phone. His microphone can only be turned on here, at the PC.
$JDir = [IO.Path]::GetFullPath((Join-Path $Dir 'jarvis')); $JLink = Join-Path $Dir 'jarvis.json'; $JWake = Join-Path $Dir 'jarvis-wake.txt'; $JQuiet = Join-Path $Dir 'jarvis-quiet.txt'; $JLook = Join-Path $Dir 'jarvis-look.txt'
$JParts = 'jarvis.py','jarvis-setup.ps1','jarvis-requirements.txt'
$script:JRun = $null; $script:JNext = (Get-Date).AddSeconds(4); $script:JFails = 0; $script:JSince = Get-Date; $script:JCheck = (Get-Date).AddSeconds(60); $script:JTries = 0; $script:JNew = $false
function Read-Small([string]$f) { try { [IO.File]::ReadAllText($f).Trim() } catch { '' } }
function Get-JarvisParts {
  # Same rules as updates: the fixed address, and every file must match its listed hash.
  $l = Get-Latest $true; if ([int]$l.version -ne $Version) { throw 'Update PC Remote first, then set Jarvis up.' }
  $sha = [Security.Cryptography.SHA256]::Create(); $sum = { param($b) [BitConverter]::ToString($sha.ComputeHash([byte[]]$b)) -replace '-', '' }
  $got = @{}
  foreach ($n in $JParts) {
    $want = [string]$l.extra.$n; if (-not $want) { throw 'The update is still being published. Try again in 5 minutes.' }
    $f = Join-Path $Dir $n; if ((Test-Path $f) -and (& $sum ([IO.File]::ReadAllBytes($f))) -eq $want) { continue }
    $b = Get-Bytes "main-pc/files/$n"; if ((& $sum $b) -ne $want) { throw 'The update is still being published. Try again in 5 minutes.' }
    $got[$n] = $b
  }
  foreach ($n in $got.Keys) { [IO.File]::WriteAllBytes((Join-Path $Dir $n), $got[$n]) }
  @($got.Keys)
}
function Get-JarvisTask([string]$file) {
  # A number left over from before a restart may belong to another program now, so check it started before it was written down.
  $f = Join-Path $JDir $file; $n = 0; if (-not [int]::TryParse((Read-Small $f), [ref]$n) -or $n -le 0) { return }
  $q = Get-Process -Id $n -ErrorAction SilentlyContinue
  try { if ($q -and $q.StartTime -le (Get-Item $f).LastWriteTime.AddSeconds(2)) { $q } } catch {}
}
function Stop-Jarvis {
  foreach ($f in 'setup-pid.txt','pid.txt') { $q = Get-JarvisTask $f; if ($q) { Stop-Process -Id $q.Id -Force -ErrorAction SilentlyContinue }; $f = Join-Path $JDir $f; if (Test-Path $f) { Remove-Item $f -Force -ErrorAction SilentlyContinue } }
  $script:JRun = $null
  Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith("$JDir\", 'OrdinalIgnoreCase') } | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
}
function Start-JarvisSetup {
  Stop-Jarvis; [void](New-Item -ItemType Directory -Force $JDir); [IO.File]::WriteAllText((Join-Path $JDir 'setup.txt'), '0|Starting')
  $a = @{ FilePath=(Get-Process -Id $PID).Path; PassThru=$true; ArgumentList="-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Dir 'jarvis-setup.ps1')`"" }
  if ($env:OS -eq 'Windows_NT') { $a.WindowStyle = 'Hidden' }
  $q = Start-Process @a; [IO.File]::WriteAllText((Join-Path $JDir 'setup-pid.txt'), "$($q.Id)"); $script:JNew = $true; Log 'setting up Jarvis'
}
function Watch-Jarvis {
  if ((Get-Date) -lt $script:JNext) { return }
  $script:JNext = (Get-Date).AddSeconds(5); if (-not (Test-Path $JLink)) { return }
  if (Get-JarvisTask 'setup-pid.txt') { return }
  $ready = Join-Path $JDir 'ready.txt'
  if (-not (Test-Path $ready)) {
    # The PC was turned off part way through setting up, so carry on.
    if ((Read-Small (Join-Path $JDir 'setup.txt')) -match '^\d' -and $script:JTries -lt 2 -and (Test-Path (Join-Path $Dir 'jarvis-setup.ps1'))) { $script:JTries++; Start-JarvisSetup }
    return
  }
  if (($script:JRun -and -not $script:JRun.HasExited) -or (Get-JarvisTask 'pid.txt')) {
    if ($script:JFails -and ((Get-Date) - $script:JSince).TotalMinutes -gt 5) { $script:JFails = 0 }
    if ($script:JCheck -and (Get-Date) -gt $script:JCheck) {
      $script:JCheck = $null
      if ((Read-Small $ready) -ne "$Version") {
        try {
          $new = @(Get-JarvisParts)
          if ($new -match 'setup|requirements') { Remove-Item $ready -Force; Start-JarvisSetup; $script:JNew = $false }
          else { if ($new.Count) { Stop-Jarvis }; [IO.File]::WriteAllText($ready, "$Version") }
        } catch { Log "Jarvis files: $($_.Exception.Message)"; $script:JCheck = (Get-Date).AddHours(1) }
      }
    }
    return
  }
  if ($script:JRun) {
    $script:JRun = $null; $script:JFails++; Log "Jarvis stopped ($($script:JFails))"
    $script:JNext = (Get-Date).AddSeconds([Math]::Min(1800, 5 * [Math]::Pow(3, $script:JFails))); return
  }
  $script:JRun = Start-Process (Join-Path $JDir 'env\Scripts\pythonw.exe') ('"' + (Join-Path $Dir 'jarvis.py') + '"') -WorkingDirectory $JDir -PassThru; $script:JSince = Get-Date; Log 'started Jarvis'
  if ($script:JNew) { $script:JNew = $false; Tell 'Jarvis is ready. Right-click this icon to let him listen, or press Ctrl+Alt+J.' }
}
function Set-Mark([string]$f, [bool]$on) { if ($on) { [IO.File]::WriteAllText($f, 'yes') } elseif (Test-Path $f) { Remove-Item $f -Force } }
function Use-Jarvis($b) {
  $do = [string]$b.do; $url = [string]$b.url; $okUrl = $url -match '\Ahttp://\d{1,3}(\.\d{1,3}){3}:\d{2,5}\z'
  if ($do -eq 'setup') {
    if (-not $okUrl -or [string]$b.key -notmatch '\A[0-9a-f]{32}\z') { throw 'That did not look right. Try again.' }
    [void](Get-JarvisParts); [IO.File]::WriteAllText($JLink, (ConvertTo-Json @{ url=$url; key=[string]$b.key })); $script:JTries = 0; $script:JFails = 0; $script:JNext = Get-Date; Start-JarvisSetup
  }
  if ($do -eq 'url' -and $okUrl -and (Test-Path $JLink)) { $k = (Get-Content $JLink -Raw | ConvertFrom-Json).key; [IO.File]::WriteAllText($JLink, (ConvertTo-Json @{ url=$url; key=$k })) }
  if ($do -eq 'quiet') { Set-Mark $JQuiet ($b.on -eq $true) }
  if ($do -eq 'handsoff') { Set-Mark $JClick $false }
  if ($do -eq 'blind') { Set-Mark $JLook $false }  # the same goes for looking at the screen
  if ($do -eq 'dictate') {  # words you spoke while holding Ctrl+Alt+D, typed where your cursor is. It has the same checks as typing from the phone.
    $t = ([string]$b.text) -replace '[\x00-\x1f\x7f]', ' '; if (-not $t.Trim() -or $t.Length -gt 500) { return @{ no='There was nothing to type.' } }
    $m = $(if ($Test) { if (Test-Path (Join-Path $Dir 'fake-textbox.txt')) { '' } else { 'Click in a text box on your PC first.' } } else { Test-TextBox }); if ($m) { return @{ no=$m } }
    if ($Test) { Log "TEST dictate $($t.Length)" } else { [PCR.In]::Text($t) }; return @{ ok=$true }
  }
  if ($do -eq 'deaf') { Set-Mark $JWake $false }  # listening can be turned off from the phone, never on
  if ($do -eq 'remove') {
    Stop-Jarvis; Start-Sleep 1; foreach ($f in $JLink, $JWake, $JQuiet, $JLook, $JClick, (Join-Path $Dir 'jarvis-teach.txt')) { Set-Mark $f $false }
    foreach ($n in 'ready.txt','setup.txt') { Set-Mark (Join-Path $JDir $n) $false }
    # Thousands of small files, so let Windows clear them in the background.
    if (Test-Path $JDir) { $old = "$JDir-old-$(Get-Random)"; try { Move-Item $JDir $old } catch { $old = $JDir }; if ($env:OS -eq 'Windows_NT') { Start-Process cmd.exe "/c rmdir /s /q `"$old`"" -WindowStyle Hidden } else { Remove-Item $old -Recurse -Force } }
    Log 'removed Jarvis'
  }
  $busy = [bool](Get-JarvisTask 'setup-pid.txt'); $pct, $step = (Read-Small (Join-Path $JDir 'setup.txt')) -split '\|', 2; $n = 0; [void][int]::TryParse([string]$pct, [ref]$n)
  @{ ready=((Test-Path (Join-Path $JDir 'ready.txt')) -and -not $busy); busy=$busy; percent=$n; step=[string]$step; failed=$(if ($pct -eq 'failed') { [string]$step } else { '' })
     on=[bool](Get-JarvisTask 'pid.txt'); state=(Read-Small (Join-Path $JDir 'state.txt')); listen=(Test-Path $JWake); quiet=(Test-Path $JQuiet); look=(Test-Path $JLook); click=(Test-Path $JClick) }
}
function Run-Restart {
  if (-not $script:RestartFor) { return }
  Log "updating to version $($script:RestartFor)"
  $a = @{ FilePath=(Get-Process -Id $PID).Path; ArgumentList="-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Dir 'restart.ps1')`" -OldPid $PID -Version $($script:RestartFor) -Port $Port" }
  if (-not $Test) { $a.WindowStyle = 'Hidden' }
  $script:RestartFor = $null
  Start-Process @a
}
# ---- Seeing and pressing buttons in the window you are using. Off until "Let Jarvis click for me" is ticked at this PC.
# The rules about what may be pressed are here, on the PC, so nothing the AI or a web page says can change them.
$UiCode = @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading; using System.Windows.Automation;
namespace PCR {
  public class UiItem { public int n, x, y, w, h; public string t = "", name = "", id = "", more = ""; public bool pass, on; internal AutomationElement e; }
  public static class Ui {
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out PT p);
    [DllImport("user32.dll")] static extern void mouse_event(uint f, uint x, uint y, int d, UIntPtr e);
    [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
    [StructLayout(LayoutKind.Sequential)] struct PT { public int x, y; }
    public static List<UiItem> Items = new List<UiItem>(); public static List<string> Texts = new List<string>(); public static string Win = "", App = "", Err = ""; public static long H; public static int Bar = -1;
    static int lx = -1, ly; static DateTime lat = DateTime.MinValue;
    static bool In(Thread t, int ms) { t.IsBackground = true; t.Start(); return t.Join(ms); }  // a stuck app must not freeze the helper
    static string Clean(string s) { if (s == null) return ""; s = s.Replace("\r", " ").Replace("\n", " ").Trim(); return s.Length > 90 ? s.Substring(0, 90) : s; }
    public static bool Scan(long want, int ms) {
      List<UiItem> it = new List<UiItem>(); List<string> tx = new List<string>(); string win = "", app = "", err = ""; long hw = 0; int bar = -1;
      Thread t = new Thread(delegate() {
        try {
          IntPtr h = want != 0 ? new IntPtr(want) : GetForegroundWindow(); if (h == IntPtr.Zero || !IsWindow(h)) { err = "gone"; return; }
          hw = h.ToInt64(); AutomationElement r = AutomationElement.FromHandle(h); win = Clean(r.Current.Name); using (Process p = Process.GetProcessById(r.Current.ProcessId)) app = p.ProcessName;
          ControlType[] ty = { ControlType.Button, ControlType.Hyperlink, ControlType.MenuItem, ControlType.TabItem, ControlType.ListItem, ControlType.CheckBox, ControlType.RadioButton, ControlType.ComboBox, ControlType.Edit, ControlType.TreeItem, ControlType.SplitButton, ControlType.Text, ControlType.ProgressBar, ControlType.Image, ControlType.DataItem, ControlType.Document };
          Condition[] c = new Condition[ty.Length]; for (int i = 0; i < ty.Length; i++) c[i] = new PropertyCondition(AutomationElement.ControlTypeProperty, ty[i]);
          CacheRequest q = new CacheRequest(); foreach (AutomationProperty a in new AutomationProperty[] { AutomationElement.NameProperty, AutomationElement.ControlTypeProperty, AutomationElement.BoundingRectangleProperty, AutomationElement.IsOffscreenProperty, AutomationElement.IsEnabledProperty, AutomationElement.AutomationIdProperty, AutomationElement.IsPasswordProperty, AutomationElement.HelpTextProperty, AutomationElement.HasKeyboardFocusProperty, RangeValuePattern.ValueProperty, RangeValuePattern.MaximumProperty }) q.Add(a);
          System.Windows.Rect wr = r.Current.BoundingRectangle; AutomationElementCollection f; using (q.Activate()) f = r.FindAll(TreeScope.Descendants, new AndCondition(new PropertyCondition(AutomationElement.IsOffscreenProperty, false), new OrCondition(c)));
          foreach (AutomationElement e in f) {
            System.Windows.Rect b = e.Cached.BoundingRectangle; string k = e.Cached.ControlType.ProgrammaticName.Replace("ControlType.", "").ToLower(), n = Clean(e.Cached.Name);
            if (k == "progressbar") { object v = e.GetCachedPropertyValue(RangeValuePattern.ValueProperty, true), m = e.GetCachedPropertyValue(RangeValuePattern.MaximumProperty, true); if (v is double && m is double && (double)m > 0) bar = Math.Max(bar, (int)(100 * (double)v / (double)m)); continue; }
            if (k == "text") { if (n != "" && tx.Count < 2000 && !tx.Contains(n)) tx.Add(n); continue; }
            if (b.IsEmpty || b.Width < 4 || b.Height < 4 || !wr.IntersectsWith(b) || !e.Cached.IsEnabled || (k == "image" && n == "") || k == "document") continue;
            if (it.Count >= 400) break; UiItem o = new UiItem(); o.n = it.Count + 1; o.t = k; o.name = n; o.id = Clean(e.Cached.AutomationId); o.more = Clean(e.Cached.HelpText); o.pass = e.Cached.IsPassword; o.on = e.Cached.HasKeyboardFocus; o.x = (int)b.X; o.y = (int)b.Y; o.w = (int)b.Width; o.h = (int)b.Height; o.e = e; it.Add(o);
          }
        } catch (Exception x) { err = x.GetType().Name; }
      });
      if (!In(t, ms)) err = "slow"; Err = err; if (err != "") return false; Items = it; Texts = tx; Win = win; App = app; H = hw; Bar = bar; return true;
    }
    public static bool Moved() { PT p; GetCursorPos(out p); return lx >= 0 && (DateTime.UtcNow - lat).TotalSeconds < 45 && (Math.Abs(p.x - lx) > 12 || Math.Abs(p.y - ly) > 12); }
    public static void Forget() { lx = -1; }
    static void Glide(int x, int y) { PT p; GetCursorPos(out p); for (int i = 1; i <= 12; i++) { double k = i / 12.0; k = k * k * (3 - 2 * k); SetCursorPos((int)(p.x + (x - p.x) * k), (int)(p.y + (y - p.y) * k)); Thread.Sleep(14); } PT q; GetCursorPos(out q); lx = q.x; ly = q.y; lat = DateTime.UtcNow; }
    // Look again at exactly what is under the pointer. If it isn't the thing that was checked, nothing is pressed.
    public static string Click(int n) {
      UiItem o = null; foreach (UiItem i in Items) if (i.n == n) o = i; if (o == null) return "gone"; string r = "slow"; int cx = 0, cy = 0;
      Thread t = new Thread(delegate() {
        try {
          if (GetForegroundWindow().ToInt64() != H) { r = "window"; return; }
          if (Clean(o.e.Current.Name) != o.name || !o.e.Current.IsEnabled) { r = "changed"; return; }
          System.Windows.Rect b = o.e.Current.BoundingRectangle; if (b.IsEmpty) { r = "gone"; return; } double fx = b.X + b.Width / 2, fy = b.Y + b.Height / 2; if (o.t == "edit" && b.Width > 60) fx = b.X + Math.Min(b.Width / 2, 80);
          AutomationElement u = AutomationElement.FromPoint(new System.Windows.Point(fx, fy)); bool ok = false;
          for (int i = 0; i < 9 && u != null; i++) { if (Automation.Compare(u, o.e)) { ok = true; break; } u = TreeWalker.RawViewWalker.GetParent(u); }
          if (!ok) { r = "covered"; return; } cx = (int)fx; cy = (int)fy; r = "";
        } catch (Exception) { r = "gone"; }
      });
      if (!In(t, 4000)) return "slow"; if (r != "") return r; Glide(cx, cy); if (GetForegroundWindow().ToInt64() != H) return "window"; mouse_event(2, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(35); mouse_event(4, 0, 0, 0, UIntPtr.Zero); return "";
    }
    public static void Scroll(int d) { mouse_event(0x800, 0, 0, d, UIntPtr.Zero); }
    public static void Middle() { try { System.Windows.Rect b = AutomationElement.FromHandle(new IntPtr(H)).Current.BoundingRectangle; Glide((int)(b.X + b.Width / 2), (int)(b.Y + b.Height / 2)); } catch { } }
    public static void Press(byte a, byte b) { if (a != 0) keybd_event(a, 0, 0, UIntPtr.Zero); keybd_event(b, 0, (uint)((b >= 0x21 && b <= 0x28) ? 1 : 0), UIntPtr.Zero); Thread.Sleep(30); keybd_event(b, 0, (uint)((b >= 0x21 && b <= 0x28) ? 3 : 2), UIntPtr.Zero); if (a != 0) keybd_event(a, 0, 2, UIntPtr.Zero); }
    public static UiItem Focus() { UiItem o = null; Thread t = new Thread(delegate() { try { AutomationElement e = AutomationElement.FocusedElement; if (e == null) return; UiItem i = new UiItem(); i.t = e.Current.ControlType.ProgrammaticName.Replace("ControlType.", "").ToLower(); i.name = Clean(e.Current.Name); i.id = Clean(e.Current.AutomationId); i.pass = e.Current.IsPassword; o = i; } catch { } }); In(t, 2500); return o; }
  }
}
'@
$JClick = Join-Path $Dir 'jarvis-click.txt'; $script:UiReady = $false; $script:UiTyped = $null; $script:UiKnown = 0
$NoApp = '^(cmd|powershell|powershell_ise|pwsh|WindowsTerminal|conhost|OpenConsole|wsl|bash|mintty|putty|regedit|mmc|Taskmgr|msconfig|cleanmgr|control|dfrgui|1Password|Bitwarden|KeePass|KeePassXC|LastPass|Dashlane|CredentialUIBroker|consent|SecurityHealthSystray|SecHealthUI|LogonUI|unins\w*|setup|installer)$'
$NoWin = '(?i)\b(bank|banking|paypal|checkout|payment|billing|wallet|password|passwords|passkeys?|recycle bin|registry|disk (management|clean)|windows security)\b'
$NoWord = '(?i)\b(delet\w*|remov\w*|eras\w*|uninstall\w*|discard\w*|clear(?! filter)\w*|empty|reset\w*|wipe\w*|format(?!ting|s\b| painter| text| cells)\w*|trash\w*|bin|recycle\w*|shred\w*|destroy\w*|purge\w*|overwrit\w*|replac\w*|revert\w*|roll ?back|don.?t save|do not save|without saving|cut|deactivat\w*|disconnect\w*|unlink\w*|unfriend\w*|block|ban|kick|revok\w*|close account|factory|turn off (bitlocker|protection|firewall)|buy\w*|purchas\w*|pay\w*|check ?out|place (your )?order|order now|add to (cart|basket)|subscrib\w*|donat\w*|transfer|bid|bet|withdraw\w*|deposit\w*|top up|robux|v-?bucks|upgrade (to|now|plan)|undo\w*|unsend\w*|kill|sell\w*|trade\w*)\b'
$AskWord = '(?i)\b(send|post|publish\w*|submit\w*|repl(y|ies)|share|comment|tweet|sign (out|up|in)|log ?(out|in|off)|register|create account|join|leave|accept\w*|agree\w*|allow\w*|install\w*|download\w*|update\w*|book|reserve|confirm\w*|apply|save|close|end|stop|finish\w*|invite\w*|call|merge|commit|push|move|rename|archive|hide|disable\w*|turn off|quit|exit|restart|shut ?down|continue|proceed|yes|ok|okay|done|go live|record\w*|print|run|execute|x|unshare\w*|unfollow\w*|unsubscribe\w*|decline\w*|reject\w*|report|eject|repair|new game|start over|mark as)\b'
function Test-UiPress($o, [string[]]$around) {
  # Returns why something can't be pressed, "ask" if you should say yes first, or nothing.
  $all = "$($o.name) $($o.id -creplace '([a-z])([A-Z])', '$1 $2' -replace '[_\-.]', ' ') $($o.more)"
  if (-not ([string]$o.name -replace '[^\p{L}\p{N}]', '') -and $o.t -notin 'edit','combobox') { return 'That button has no name, so I can''t tell what it does.' }
  if ($all -match $NoWord) { return "I don't press things like `"$($o.name)`"." }
  if ($o.name -match $AskWord) {
    # "Yes" or "OK" could be answering a question about deleting something.
    if ($o.name -match '(?i)^\W*(yes|ok|okay|continue|confirm|proceed|apply|next|done|accept|agree|allow|i understand)\b' -and (@($around) -join ' . ') -match $NoWord) { return 'That could be agreeing to delete or pay for something, so I left it for you.' }
    return 'ask'
  }
  ''
}
function Test-UiWindow([string]$app, [string]$win) {
  if ($app -match $NoApp) { return "I don't click in that kind of window." }
  if ($win -match $NoWin) { return 'That window looks private or about money, so I left it alone.' }
  ''
}
function Use-Ui($b) {
  if (-not (Test-Path $JClick)) { throw 'Clicking is turned off. At the PC, right-click the PC Remote icon near the clock and tick "Let Jarvis click for me".' }
  $do = [string]$b.do; $fake = Join-Path $Dir 'fake-ui.json'
  if (-not $script:UiReady -and -not $Test) { Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase; Add-Type -TypeDefinition $UiCode -ReferencedAssemblies UIAutomationClient, UIAutomationTypes, WindowsBase; $script:UiReady = $true }
  if ($Test) { $f = Get-Content $fake -Raw | ConvertFrom-Json; $items = @($f.items); $texts = @($f.texts); $app = $f.app; $win = $f.win }
  if ($do -eq 'scan') {
    if (-not $Test) {
      $h = [long]0; if ($b.h) { [void][long]::TryParse([string]$b.h, [ref]$h) }
      for ($i = 0; $i -lt 3; $i++) { if (-not [PCR.Ui]::Scan($h, $(if ($b.quick) { 2500 } else { 7000 }))) { if ([PCR.Ui]::Err -eq 'gone') { return @{ gone=$true } }; if ($i -eq 2) { throw 'I could not read that window.' } } elseif ([PCR.Ui]::Items.Count -gt 6 -or $h) { break }; Start-Sleep -Milliseconds 450 }
      # Browsers only describe the page itself after being asked once, so the first look at each window is followed by another.
      if (-not $b.quick -and [PCR.Ui]::App -match '^(chrome|msedge|brave|firefox|opera|vivaldi|discord|slack|teams|ms-teams|spotify|notion|claude|chatgpt|code)$' -and $script:UiKnown -ne [PCR.Ui]::H) { $script:UiKnown = [PCR.Ui]::H; Start-Sleep -Milliseconds 1100; [void][PCR.Ui]::Scan([PCR.Ui]::H, 7000) }
      $items = @([PCR.Ui]::Items); $texts = @([PCR.Ui]::Texts); $app = [PCR.Ui]::App; $win = [PCR.Ui]::Win
      if ($b.fresh) { [PCR.Ui]::Forget() }
    }
    $no = Test-UiWindow $app $win; if ($no) { return @{ no=$no; app=$app } }
    return @{ app=$app; win=$win; h=$(if ($Test) { '1' } else { [string][PCR.Ui]::H }); bar=$(if ($Test) { [int]$f.bar } else { [PCR.Ui]::Bar }); moved=(-not $Test -and [PCR.Ui]::Moved()); texts=@($texts | Select-Object -First 150)
      items=@($items | ForEach-Object { @{ n=$_.n; t=$_.t; name=$(if ($_.pass) { 'password box' } else { $_.name }); x=$_.x; y=$_.y; w=$_.w; h=$_.h; on=[bool]$_.on; no=$(switch (Test-UiPress $_ $texts) { '' { 0 } 'ask' { 2 } default { 1 } }) } }) }
  }
  if (-not $Test) { $items = @([PCR.Ui]::Items); $texts = @([PCR.Ui]::Texts); $app = [PCR.Ui]::App; $win = [PCR.Ui]::Win; if ([PCR.Ui]::Moved()) { return @{ moved=$true } } }
  $no = Test-UiWindow $app $win; if ($no) { return @{ no=$no } }
  $texts = @($texts) + $win  # the title counts too, as in "Delete file"
  $o = $items | Where-Object { $_.n -eq [int]$b.n } | Select-Object -First 1; $yes = $b.yes -eq $true
  if ($do -in 'click','type' -and -not $o) { return @{ no='That is not there any more.' } }
  if ($do -eq 'click') {
    if ($o.name -cne [string]$b.name -and $b.name) { return @{ no='That is not there any more.' } }
    $w = Test-UiPress $o $texts; if ($w -eq 'ask' -and -not $yes) { return @{ ask=$true; name=$o.name } }; if ($w -and $w -ne 'ask') { return @{ no=$w } }
    if ($Test) { Log "TEST click $($o.name)" } else { $r = [PCR.Ui]::Click([int]$b.n); if ($r) { return @{ no=$(switch ($r) { 'covered' { 'Something is covering that.' } 'window' { 'You switched to another window.' } default { 'That is not there any more.' } }); again=$true } } }
    $script:LastInput = Get-Date; return @{ ok=$true; name=$o.name }
  }
  if ($do -eq 'type') {
    $t = ([string]$b.text) -replace '[\x00-\x1f\x7f]', ' '; if (-not $t.Trim() -or $t.Length -gt 500) { throw 'I can type up to 500 letters.' }
    if ($o.t -notin 'edit','combobox') { return @{ no='That is not a box to type in.' } }
    if ($o.pass -or "$($o.name) $($o.id)" -match '(?i)\b(pass(word|code|phrase)?|pin|card|cvv|cvc|expiry|iban|bsb|account number|security code|one.?time|otp|2fa|address and search bar|address bar)\b') { return @{ no='I don''t type into that kind of box.' } }
    $find = "$($o.name) $($o.id)" -match '(?i)\b(search|find|filter|look ?up)\b'; if (-not $find -and -not $yes) { return @{ ask=$true; name=$o.name; type=$true } }
    if ($Test) { Log "TEST uitype $($o.name)|$t" } else {
      $r = [PCR.Ui]::Click([int]$b.n); if ($r) { return @{ no='I could not get to that box.'; again=$true } }; Start-Sleep -Milliseconds 350
      $m = Test-TextBox; if ($m) { return @{ no=$m } }; [PCR.In]::Text($t); Start-Sleep -Milliseconds 120
    }
    $script:UiTyped = @{ at=(Get-Date); find=$find; win=$win }; return @{ ok=$true }
  }
  if ($do -eq 'press') {
    $k = [string]$b.key
    if ($k -eq 'enter') {
      # Enter can send a message or press the selected button, so it follows the same rules.
      $c = $(if ($Test) { $items | Where-Object { $_.on } | Select-Object -First 1 } else { [PCR.Ui]::Focus() }); if (-not $c) { return @{ no='I can''t tell what Enter would do there.' } }
      $just = $script:UiTyped -and $script:UiTyped.find -and ((Get-Date) - $script:UiTyped.at).TotalSeconds -lt 40
      if ($c.t -in 'edit','combobox','document') { if ($c.pass) { return @{ no='I leave password boxes to you.' } }; if (-not $just -and -not $yes) { return @{ ask=$true; name='Enter'; send=$true } } }
      else { $w = Test-UiPress $c $texts; if ($w -eq 'ask' -and -not $yes) { return @{ ask=$true; name=$c.name } }; if ($w -and $w -ne 'ask') { return @{ no=$w } } }
      if ($Test) { Log 'TEST press enter' } else { [PCR.Ui]::Press(0, 0x0D) }; return @{ ok=$true }
    }
    $keys = @{ escape=@(0,0x1B); tab=@(0,0x09); pageup=@(0,0x21); pagedown=@(0,0x22); up=@(0,0x26); down=@(0,0x28); left=@(0,0x25); right=@(0,0x27); back=@(0x12,0x25) }
    if (-not $keys.ContainsKey($k)) { return @{ no='I don''t press that key.' } }
    if ($Test) { Log "TEST press $k" } else { [PCR.Ui]::Press([byte]$keys[$k][0], [byte]$keys[$k][1]) }; return @{ ok=$true }
  }
  if ($do -eq 'scroll') { if ($Test) { Log "TEST scroll $($b.how)" } else { [PCR.Ui]::Middle(); $d = $(if ($b.how -eq 'up') { 120 } else { -120 }); for ($i = 0; $i -lt 5; $i++) { [PCR.Ui]::Scroll($d); Start-Sleep -Milliseconds 25 } }; return @{ ok=$true } }
  throw 'I can''t do that.'
}
function Get-Browser {
  try {
    $id = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice').ProgId
    $c = (Get-ItemProperty "Registry::HKEY_CLASSES_ROOT\$id\shell\open\command").'(default)'; if ($c -match '^"([^"]+\.exe)"' -or $c -match '^(\S+\.exe)') { if (Test-Path $Matches[1]) { return $Matches[1] } }
  } catch {}
}
function Open-Site([string]$url, [string]$how) {
  # One of a fixed list of sites. With a side to go to, it gets its own window, which is moved once it appears.
  $u = $null; if (-not [Uri]::TryCreate($url, [UriKind]::Absolute, [ref]$u) -or $u.Scheme -ne 'https' -or $url -match '[\s"''<>|&^%]') { throw 'That link does not look right.' }
  if ($how -and ('left','right','top','bottom','center','maximize' -notcontains $how)) { throw 'That is not a place on the screen.' }
  if ($Test) { Log "TEST site $($u.AbsoluteUri) $how"; return @{ ok=$true } }
  $x = Get-Browser; $n = $(if ($x) { [IO.Path]::GetFileNameWithoutExtension($x).ToLower() } else { '' })
  if (-not $how -or 'chrome','msedge','brave','vivaldi','opera','firefox' -notcontains $n) { Start-Process $u.AbsoluteUri; return @{ ok=$true; placed=(-not $how) } }
  $script:SiteWin += @(@{ exe=$x; name=$n; how=$how; url=$u.AbsoluteUri; old=$null; until=$null }); @{ ok=$true; placed=$true }
}
$script:SiteWin = @(); $script:SiteNext = Get-Date
function Watch-Site {
  # One at a time, so each new window goes to the side it was meant for.
  if (-not $script:SiteWin.Count -or (Get-Date) -lt $script:SiteNext) { return }
  $script:SiteNext = (Get-Date).AddMilliseconds(300); $j = $script:SiteWin[0]; $all = @([PCR.Wnd]::All())
  if ($null -eq $j.old) {
    $j.old = @{}; foreach ($w in $all) { $j.old["$($w.H)"] = 1 }; $j.until = (Get-Date).AddSeconds(12)
    try { Start-Process $j.exe "$(if ($j.name -eq 'firefox') { '-new-window' } else { '--new-window' }) $($j.url)" } catch { Log "site: $_"; $j.until = Get-Date }
    return
  }
  $done = (Get-Date) -gt $j.until
  foreach ($w in $all) {
    if ($done -or $j.old["$($w.H)"]) { continue }
    $q = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue; if (-not $q -or $q.ProcessName -ne $j.name) { continue }
    Start-Sleep -Milliseconds 150; [PCR.Wnd]::Arrange($w.H, $j.how); $done = $true
  }
  if ($done) { $script:SiteWin = @($script:SiteWin | Select-Object -Skip 1) }
}
$QuietOn = Join-Path $Dir 'auto-quiet.txt'
function Start-Quiet { if ($script:HasSnd) { [PCR.Quiet]::Set((Test-Path $QuietOn), (Join-Path $Dir 'quiet-levels.txt'), $(if ($env:PCREMOTE_TALKER) { $env:PCREMOTE_TALKER } else { 'discord,discordptb,discordcanary' })) } }
function Use-Sound($b) {
  # One app's volume, or which speakers or headset to use.
  if ($Test) {
    if (-not $script:TestSnd) { $script:TestSnd = @{ apps=@(@{ name='Discord'; level=80; muted=$false }, @{ name='Rainbow Six Siege'; level=100; muted=$false }); dev='a' } }
    $t = $script:TestSnd; if ($b.do -eq 'quiet') { $t.quiet = [bool]$b.on; return @{ ok=$true } }; if ($b.do -eq 'app') { foreach ($x in $t.apps) { if ($x.name -eq [string]$b.name) { if ($null -ne $b.mute) { $x.muted = [bool]$b.mute } else { $x.level = [int]$b.level } } }; return @{ ok=$true } }
    if ($b.do -eq 'device') { $t.dev = [string]$b.id; return @{ ok=$true } }
    return @{ quiet=[bool]$t.quiet; apps=$t.apps; devices=@(@{ id='a'; name='Speakers (Realtek Audio)'; on=($t.dev -eq 'a') }, @{ id='b'; name='Headset Earphone (HyperX Cloud)'; on=($t.dev -eq 'b') }) }
  }
  if (-not $script:HasSnd) { throw 'That PC can''t do that.' }
  if ($b.do -eq 'quiet') { Set-Mark $QuietOn ([bool]$b.on); Start-Quiet; Log "auto quiet $([bool]$b.on)"; return @{ ok=$true } }
  if ($b.do -eq 'app') {
    $lv = -1; $mu = -1; if ($null -ne $b.mute) { $mu = [int][bool]$b.mute } else { $lv = [int](Clamp ([double]$b.level) 100); if ($lv -lt 0) { $lv = 0 } }
    if ([PCR.Snd]::App([string]$b.name, $lv, $mu) -eq 0) { throw 'That app is not making any sound right now.' }; return @{ ok=$true }
  }
  if ($b.do -eq 'device') {
    $id = [string]$b.id; if (-not (@([PCR.Snd]::Devices()) | Where-Object { $_[0] -ceq $id })) { throw 'Those speakers are not connected any more.' }
    if (-not [PCR.Snd]::Use($id)) { throw 'Windows would not switch to those.' }; Log 'switched speakers'; return @{ ok=$true }
  }
  @{ quiet=(Test-Path $QuietOn); apps=@([PCR.Snd]::Apps() | Select-Object -First 40 | ForEach-Object { @{ name=$_.name; level=$_.level; muted=$_.muted } }); devices=@([PCR.Snd]::Devices() | ForEach-Object { @{ id=$_[0]; name=$_[1]; on=[bool]$_[2] } }) }
}
# ---- How the PC is doing. Reads only, and nothing is installed or changed.
$PcCode = @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text; using System.Threading;
namespace PCR {
  public class Use { public string name; public int pid; public double cpu; public long mem; }
  public static class Pc {
    [StructLayout(LayoutKind.Sequential)] class MS { public uint len = 64, load; public ulong total, avail, a, b, c, d, e; }
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx([In, Out] MS m);
    [DllImport("kernel32.dll")] public static extern ulong GetTickCount64();
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint a, bool b, uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, uint f, StringBuilder s, ref int n);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern int GetApplicationUserModelId(IntPtr h, ref int n, StringBuilder s);
    public static int Cpu; public static List<Use> Top = new List<Use>();
    static Dictionary<int, long> Times() { Dictionary<int, long> d = new Dictionary<int, long>(); foreach (Process p in Process.GetProcesses()) using (p) { try { d[p.Id] = p.TotalProcessorTime.Ticks; } catch { } } return d; }
    // Two looks, a moment apart, to see what is busy right now.
    public static void Look(int ms) {
      long i0, k0, u0, i1, k1, u1; GetSystemTimes(out i0, out k0, out u0); Dictionary<int, long> a = Times(); long t0 = DateTime.UtcNow.Ticks; Thread.Sleep(ms); GetSystemTimes(out i1, out k1, out u1);
      double all = (k1 - k0) + (u1 - u0); Cpu = all > 0 ? (int)Math.Round(100 * (1 - (i1 - i0) / all)) : 0; Dictionary<string, Use> by = new Dictionary<string, Use>(StringComparer.OrdinalIgnoreCase);
      foreach (Process p in Process.GetProcesses()) using (p) { try { if (p.Id < 5) continue; long now = p.TotalProcessorTime.Ticks, was; Use u; string n = p.ProcessName; if (!by.TryGetValue(n, out u)) { u = new Use(); u.name = n; u.pid = p.Id; by[n] = u; } u.mem += p.WorkingSet64; if (a.TryGetValue(p.Id, out was)) u.cpu += now - was; } catch { } }
      double span = (double)(DateTime.UtcNow.Ticks - t0) * Environment.ProcessorCount; List<Use> l = new List<Use>(by.Values); foreach (Use u in l) u.cpu = Math.Round(100 * u.cpu / span, 1); Top = l;
    }
    public static long[] Mem() { MS m = new MS(); GlobalMemoryStatusEx(m); return new long[] { m.load, (long)m.total, (long)m.avail }; }
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    public static int Front() { uint p; GetWindowThreadProcessId(GetForegroundWindow(), out p); return (int)p; }
    static IntPtr Open(uint pid) { return OpenProcess(0x1000, false, pid); }
    public static string Exe(uint pid) { IntPtr h = Open(pid); if (h == IntPtr.Zero) return ""; try { int n = 1024; StringBuilder s = new StringBuilder(n); return QueryFullProcessImageName(h, 0, s, ref n) ? s.ToString() : ""; } finally { CloseHandle(h); } }
    public static string Aumid(uint pid) { IntPtr h = Open(pid); if (h == IntPtr.Zero) return ""; try { int n = 256; StringBuilder s = new StringBuilder(n); return GetApplicationUserModelId(h, ref n, s) == 0 ? s.ToString() : ""; } catch { return ""; } finally { CloseHandle(h); } }
    // The graphics card's temperature, from the same place Task Manager gets it. Works for any make.
    [StructLayout(LayoutKind.Sequential)] struct EA { public uint n; public IntPtr p; }
    [StructLayout(LayoutKind.Sequential)] struct AI { public uint h; public uint lo; public int hi; public uint src; public int pres; }
    [StructLayout(LayoutKind.Sequential)] struct QI { public uint h; public uint type; public IntPtr p; public uint size; }
    [DllImport("gdi32.dll")] static extern int D3DKMTEnumAdapters2(ref EA e);
    [DllImport("gdi32.dll")] static extern int D3DKMTQueryAdapterInfo(ref QI q);
    [DllImport("gdi32.dll")] static extern int D3DKMTCloseAdapter(ref uint h);
    public static string[] Gpu() {
      string[] best = null; EA e = new EA(); if (D3DKMTEnumAdapters2(ref e) != 0 || e.n == 0 || e.n > 64) return null; int z = Marshal.SizeOf(typeof(AI)); e.p = Marshal.AllocHGlobal(z * (int)e.n); IntPtr buf = Marshal.AllocHGlobal(4096);
      try {
        if (D3DKMTEnumAdapters2(ref e) != 0) return null;
        for (int i = 0; i < e.n; i++) {
          AI a = (AI)Marshal.PtrToStructure(new IntPtr(e.p.ToInt64() + i * z), typeof(AI)); QI q = new QI(); q.h = a.h; q.p = buf; for (int k = 0; k < 4096; k += 8) Marshal.WriteInt64(buf, k, 0);
          q.type = 62; q.size = 64; int t = D3DKMTQueryAdapterInfo(ref q) == 0 ? Marshal.ReadInt32(buf, 56) / 10 : 0; for (int k = 0; k < 4096; k += 8) Marshal.WriteInt64(buf, k, 0);
          q.type = 8; q.size = 2080; string name = D3DKMTQueryAdapterInfo(ref q) == 0 ? Marshal.PtrToStringUni(buf, 259).Split('\0')[0] : ""; D3DKMTCloseAdapter(ref a.h);
          if (t >= 10 && t <= 125 && (best == null || t > int.Parse(best[1]))) best = new string[] { name, t.ToString() };
        }
      } finally { Marshal.FreeHGlobal(e.p); Marshal.FreeHGlobal(buf); }
      return best;
    }
  }
}
'@
$script:HasPc = $null; $script:DiskAt = [datetime]::MinValue; $script:DiskBad = @(); $script:Labels = @{}; $script:GpuAt = [datetime]::MinValue; $script:GpuNow = $null
function Test-Pc { if ($null -eq $script:HasPc) { try { Add-Type -TypeDefinition $PcCode; $script:HasPc = $true } catch { $script:HasPc = $false; Log "PC health not available: $_" } }; $script:HasPc }
function Get-Label($u) {
  if (-not $script:Labels.ContainsKey($u.name)) { $n = ''; try { $n = [Diagnostics.FileVersionInfo]::GetVersionInfo([PCR.Pc]::Exe([uint32]$u.pid)).FileDescription } catch {}; if (-not $n -or $n.Length -gt 40) { $n = $u.name }; if ($u.name -eq 'svchost') { $n = 'Windows' }; $script:Labels[$u.name] = $n.Trim() }
  $script:Labels[$u.name]
}
function Get-Gpu {
  if (((Get-Date) - $script:GpuAt).TotalSeconds -lt 4) { return $script:GpuNow }
  $script:GpuAt = Get-Date; $script:GpuNow = $null; $smi = Join-Path $env:WINDIR 'System32\nvidia-smi.exe'; if ($env:PCREMOTE_SMI) { $smi = $env:PCREMOTE_SMI }
  if (Test-Path $smi) {
    try {
      $i = New-Object Diagnostics.ProcessStartInfo $smi, '--query-gpu=name,temperature.gpu,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits'; $i.UseShellExecute = $false; $i.CreateNoWindow = $true; $i.RedirectStandardOutput = $true
      $p = [Diagnostics.Process]::Start($i); if ($p.WaitForExit(2500)) { $v = ($p.StandardOutput.ReadLine() -split ',').Trim(); if ($v.Count -ge 5 -and $v[1] -match '^\d+$') { $script:GpuNow = @{ name=($v[0] -replace '^NVIDIA (GeForce )?', ''); temp=[int]$v[1]; load=$(if ($v[2] -match '^\d+$') { [int]$v[2] } else { $null }); mem=$(if ($v[3] -match '^\d+$' -and [int]$v[4]) { [int](100 * [int]$v[3] / [int]$v[4]) } else { $null }) } } } else { $p.Kill() }
    } catch {}
  }
  if (-not $script:GpuNow) { try { $g = [PCR.Pc]::Gpu(); if ($g) { $script:GpuNow = @{ name=($g[0] -replace '^(NVIDIA GeForce|AMD Radeon) ', ''); temp=[int]$g[1]; load=$null; mem=$null } } } catch {} }
  $script:GpuNow
}
function Get-Health($b) {
  if ($Test) { $f = Join-Path $Dir 'fake-health.json'; if (Test-Path $f) { $j = Get-Content $f -Raw | ConvertFrom-Json; $j | Add-Member game (Get-Playing) -Force; return $j }; return @{ game=(Get-Playing); cpu=12; mem=41; mem_gb=32; gpu=@{ name='RTX 4060'; temp=52; load=8; mem=20 }; disks=@(@{ name='C:'; free=212; total=930 }, @{ name='D:'; free=640; total=1863 }); bad=@(); hours=5; cpu_top=@(@{ name='Google Chrome'; cpu=6.1 }, @{ name='Discord'; cpu=2.2 }); mem_top=@(@{ name='Google Chrome'; gb=3.1 }, @{ name='Discord'; gb=0.7 }) } }
  if (-not (Test-Pc)) { throw 'That PC can''t show its health.' }
  [PCR.Pc]::Look($(if ($b.quick) { 200 } else { 500 })); $m = [PCR.Pc]::Mem()
  $d = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady -and $_.TotalSize -gt 20GB } | Select-Object -First 6 | ForEach-Object { @{ name=$_.Name.Substring(0, 2); free=[int]($_.AvailableFreeSpace / 1GB); total=[int]($_.TotalSize / 1GB) } })
  if (((Get-Date) - $script:DiskAt).TotalHours -gt 6) { $script:DiskAt = Get-Date; try { $script:DiskBad = @(Get-CimInstance -Namespace root/Microsoft/Windows/Storage -ClassName MSFT_PhysicalDisk -OperationTimeoutSec 4 -ErrorAction Stop | Where-Object { $_.HealthStatus -in 1, 2 } | ForEach-Object { [string]$_.FriendlyName }) } catch { $script:DiskBad = @() } }
  $skip = 'Idle','System','Registry','Memory Compression','vmmem','Secure System'; $t = @([PCR.Pc]::Top | Where-Object { $skip -notcontains $_.name })
  @{ game=(Get-Playing); cpu=[PCR.Pc]::Cpu; mem=[int]$m[0]; mem_gb=[int][Math]::Round($m[1] / 1GB); gpu=(Get-Gpu); disks=$d; bad=@($script:DiskBad); hours=[int]([PCR.Pc]::GetTickCount64() / 3600000)
    cpu_top=@($t | Sort-Object cpu -Descending | Where-Object { $_.cpu -ge 1 } | Select-Object -First 3 | ForEach-Object { @{ name=(Get-Label $_); cpu=$_.cpu } }); mem_top=@($t | Sort-Object mem -Descending | Select-Object -First 3 | ForEach-Object { @{ name=(Get-Label $_); gb=[Math]::Round($_.mem / 1GB, 1) } }) }
}
# ---- What's playing: the song name and cover that Windows shows on its own volume pop-up. Nothing is kept.
$script:AsTask = $null; $script:Mgr = $null; $script:Cover = @{ k=''; p='' }
function Wait-Win($op, $type) { $t = $script:AsTask.MakeGenericMethod($type).Invoke($null, @($op)); if ($t.Wait(1500)) { $t.Result } }
function Get-Now($b) {
  if ($Test) { $f = Join-Path $Dir 'fake-now.json'; if (Test-Path $f) { return Get-Content $f -Raw | ConvertFrom-Json }; return @{ title='' } }
  Read-Now $b
}
function Read-Now($b) {
  if ($script:AsTask -eq $false) { return @{ title='' } }
  if (-not $script:Mgr) {
    try {
      Add-Type -AssemblyName System.Runtime.WindowsRuntime; [void][Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType=WindowsRuntime]; [void][Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType=WindowsRuntime]
      $script:AsTask = @([WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
      $script:Mgr = Wait-Win ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
    } catch { Log "now playing not available: $_"; $script:AsTask = $false }
    if (-not $script:Mgr) { return @{ title='' } }
  }
  $l = @($script:Mgr.GetSessions()); $x = @($l | Where-Object { "$($_.GetPlaybackInfo().PlaybackStatus)" -eq 'Playing' })[0]; if (-not $x) { $x = $script:Mgr.GetCurrentSession() }; if (-not $x) { return @{ title='' } }
  $m = Wait-Win ($x.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]); if (-not $m -or -not $m.Title) { return @{ title='' } }
  $k = "$($m.Title)|$($m.Artist)"; if ($k.Length -gt 300) { $k = $k.Substring(0, 300) }
  $o = @{ title=[string]$m.Title; artist=[string]$m.Artist; playing=("$($x.GetPlaybackInfo().PlaybackStatus)" -eq 'Playing'); key=$k }
  # The cover is only sent when the phone hasn't got it yet, and made small first.
  if ($b.pic -and [string]$b.have -cne $k) {
    if ($script:Cover.k -cne $k -or -not $script:Cover.p) {
      $p = ''; try { if ($m.Thumbnail) { $st = Wait-Win ($m.Thumbnail.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType]); if ($st) { Add-Type -AssemblyName System.Drawing; $in = [IO.WindowsRuntimeStreamExtensions].GetMethod('AsStream', [Type[]]@([Windows.Storage.Streams.IRandomAccessStream, Windows.Storage.Streams, ContentType=WindowsRuntime])).Invoke($null, @($st)); if ($in.Length -gt 8MB) { throw 'too big' }; $g = [Drawing.Image]::FromStream($in); $z = [Math]::Min(1, 160 / [Math]::Min($g.Width, $g.Height)); $sm = New-Object Drawing.Bitmap $g, ([Math]::Max(1, [int]($g.Width * $z))), ([Math]::Max(1, [int]($g.Height * $z))); $ms = New-Object IO.MemoryStream; $sm.Save($ms, [Drawing.Imaging.ImageFormat]::Jpeg); $p = [Convert]::ToBase64String($ms.ToArray()); $g.Dispose(); $sm.Dispose(); $in.Dispose() } } } catch { Log "cover: $_" }
      $script:Cover = @{ k=$k; p=$p }
    }
    $o.pic = $script:Cover.p
  }
  $o
}
# ---- What's taking up space. It measures and opens folders, and has no way to delete, move or change anything.
$BigCode = @'
using System; using System.Collections.Generic; using System.IO; using System.Runtime.InteropServices; using System.Threading;
namespace PCR {
  public class Big1 { public string name, kind, path, open; public long size; public bool part; }
  public static class Big {
    [StructLayout(LayoutKind.Sequential)] struct RB { public int cb; public long size, items; }
    [DllImport("shell32.dll", CharSet=CharSet.Unicode)] static extern int SHQueryRecycleBin(string root, ref RB r);
    public static volatile bool Busy; public static DateTime At; public static List<Big1> Done = new List<Big1>();
    public static long Bin() { RB r = new RB(); r.cb = Marshal.SizeOf(typeof(RB)); return SHQueryRecycleBin(null, ref r) == 0 ? r.size : 0; }
    // Skips shortcuts to other folders, and files that are only in the cloud.
    static long Size(string dir, DateTime stop, ref bool part) {
      long n = 0; Stack<string> s = new Stack<string>(); s.Push(dir);
      while (s.Count > 0) { if (DateTime.UtcNow > stop) { part = true; break; }
        try { foreach (FileSystemInfo f in new DirectoryInfo(s.Pop()).EnumerateFileSystemInfos()) { int a = (int)f.Attributes; if ((a & 0x10) != 0) { if ((a & 0x400) == 0) s.Push(f.FullName); } else if ((a & 0x441000) == 0) n += ((FileInfo)f).Length; } } catch { } }
      return n;
    }
    public static void Go(List<Big1> l) {
      if (Busy) return; Busy = true; Thread t = new Thread(delegate() { try { DateTime all = DateTime.UtcNow.AddMinutes(5); foreach (Big1 b in l) if (b.size < 0) { DateTime one = DateTime.UtcNow.AddSeconds(60); b.size = Size(b.path, one < all ? one : all, ref b.part); } l.Sort(delegate(Big1 a, Big1 b) { return b.size.CompareTo(a.size); }); Done = l; At = DateTime.UtcNow; } finally { Busy = false; } });
      t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start();
    }
  }
}
'@
$script:HasBig = $null
function New-Big($name, $kind, $path, $size, $open) { $x = New-Object PCR.Big1; $x.name = $name; $x.kind = $kind; $x.path = $path; $x.size = $size; $x.open = $open; $x }
function Get-Libs { $l = @($SteamDir); $v = Join-Path $SteamDir 'steamapps/libraryfolders.vdf'; if (Test-Path $v) { $l += [regex]::Matches((Get-Content $v -Raw), '"path"\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' } }; $l }
function Get-Big {
  $l = New-Object 'Collections.Generic.List[PCR.Big1]'; $had = @{}
  $add = { param($n, $k, $p, $z, $o) $f = ''; try { $f = [IO.Path]::GetFullPath($p).TrimEnd('\', '/').ToLower() } catch { return }; if ($had[$f] -or -not (Test-Path -LiteralPath $p)) { return }; $had[$f] = 1; $l.Add((New-Big $n $k $p ([long]$z) $o)) }
  if ($SteamDir -and (Test-Path $SteamDir)) { foreach ($b in (Get-Libs)) { foreach ($f in @(Get-ChildItem (Join-Path $b 'steamapps') -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
    $t = ''; try { $t = [IO.File]::ReadAllText($f.FullName) } catch { continue }; if ($t -match '"installdir"\s+"([^"]+)"') { $d = $Matches[1]; $n = $d; if ($t -match '"name"\s+"([^"]+)"') { $n = $Matches[1] }; $z = -1; if ($t -match '"SizeOnDisk"\s+"(\d+)"') { $z = [long]$Matches[1] }; & $add $n 'game' (Join-Path $b "steamapps/common/$d") $z "steam://nav/games/details/$($f.BaseName -replace '\D')" } } } }
  foreach ($f in @(Get-ChildItem $EpicDir -Filter '*.item' -File -ErrorAction SilentlyContinue)) { try { $j = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json; if ($j.InstallLocation) { & $add ([string]$j.DisplayName) 'game' ([string]$j.InstallLocation) $(if ($j.InstallSize) { $j.InstallSize } else { -1 }) '' } } catch {} }
  if (-not $Test) {
    foreach ($k in @(Get-ChildItem 'HKLM:\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs' -ErrorAction SilentlyContinue)) { $d = [string]$k.GetValue('InstallDir'); if ($d) { & $add (Split-Path ($d.TrimEnd('/', '\')) -Leaf) 'game' ($d -replace '/', '\') -1 '' } }
    $e = [Environment]; foreach ($x in @(@('Downloads', $DlDir), @('Videos', $e::GetFolderPath('MyVideos')), @('Pictures', $e::GetFolderPath('MyPictures')), @('Documents', $e::GetFolderPath('MyDocuments')), @('Desktop', $e::GetFolderPath('Desktop')), @('Music', $e::GetFolderPath('MyMusic')), @('Minecraft', "$env:APPDATA\.minecraft"))) { if ($x[1]) { & $add $x[0] 'folder' $x[1] -1 '' } }
    $games = @($had.Keys)
    foreach ($d in @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady })) {
      foreach ($g in @(Get-ChildItem -LiteralPath (Join-Path $d.Name 'XboxGames') -Directory -ErrorAction SilentlyContinue)) { & $add $g.Name 'game' $g.FullName -1 '' }
      foreach ($g in @(Get-ChildItem -LiteralPath $d.Name -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^(Windows.*|Program Files.*|ProgramData|Users|PerfLogs|Recovery|XboxGames|WindowsApps|WpSystem|\$.*|Config\.Msi|MSOCache|Documents and Settings|System Volume Information)$' })) { $q = $g.FullName.ToLower() + '\'; if (-not @($games | Where-Object { ($_ + '\').StartsWith($q) }).Count) { & $add "$($g.Name) ($($d.Name.Substring(0, 2)))" 'folder' $g.FullName -1 '' } }
    }
    $z = [PCR.Big]::Bin(); if ($z -gt 0) { $l.Add((New-Big 'Recycle Bin' 'bin' '' $z 'shell:RecycleBinFolder')) }
  }
  , $l
}
function Use-Storage($b) {
  if ($null -eq $script:HasBig) { try { Add-Type -TypeDefinition $BigCode; $script:HasBig = $true } catch { $script:HasBig = $false; Log "storage: $_" } }; if (-not $script:HasBig) { throw 'That PC can''t do that.' }
  if ($b.do -eq 'open') {
    $x = @([PCR.Big]::Done | Where-Object { $_.name -ceq [string]$b.name })[0]; if (-not $x) { throw 'That is not in the list any more.' }
    if ($Test) { Log "TEST storage open $($x.name)" } elseif ($x.open) { Start-Process explorer.exe $x.open } else { Start-Process explorer.exe ('"' + $x.path + '"') }; return @{ ok=$true }
  }
  if (-not [PCR.Big]::Busy -and ($b.fresh -or ((Get-Date).ToUniversalTime() - [PCR.Big]::At).TotalMinutes -gt 60)) { [PCR.Big]::Go((Get-Big)) }
  @{ busy=[PCR.Big]::Busy; list=@([PCR.Big]::Done | Where-Object { $_.size -ge $(if ($Test) { 1 } else { 300MB }) } | Select-Object -First 15 | ForEach-Object { @{ name=$_.name; kind=$_.kind; gb=[Math]::Round($_.size / 1GB, 1); part=$_.part; where=$(if ($_.path) { $_.path.Substring(0, [Math]::Min(2, $_.path.Length)) } else { '' }) } }) }
}
# ---- Which game is open, for the game report. Worked out from where the program is installed.
function Get-Playing {
  if ($Test) { $f = Join-Path $Dir 'fake-game.txt'; if (Test-Path $f) { return (Get-Content $f -Raw).Trim() }; return '' }
  foreach ($x in @($script:Seen.Values | Sort-Object { $_.at })) {
    if ($x.title -match '^Minecraft' -and $x.exe -match '\\javaw?\.exe$|Minecraft') { return 'Minecraft' }; if ($x.exe -match '\\RobloxPlayerBeta\.exe$') { return 'Roblox' }
    if ($x.exe -match '\\(?:steamapps\\common|Epic Games|Ubisoft Game Launcher\\games|XboxGames|Riot Games)\\([^\\]+)\\' -and $Matches[1] -notmatch '(?i)launcher|wallpaper|steamvr|redist|blender|obs|aseprite|soundpad|voicemod|crosshair' -and $x.exe -notmatch '(?i)launcher|crash|setup|riotclient') { return ($Matches[1] -replace '^Tom Clancy.s ', '' -replace "[$([char]0xAE)$([char]0x2122)]", '') }
  }
  ''
}
# ---- Undo: remember which apps closed, however they were closed, so they can be opened again. Kept in memory only.
$script:Closed = New-Object Collections.ArrayList; $script:Seen = @{}; $script:SeenAt = [datetime]::MinValue
$NotAgain = '(?i)(unins|setup|install|update|crash|report|helper|consent|credential|splash)|^(explorer|ApplicationFrameHost|cmd|powershell|powershell_ise|pwsh|WindowsTerminal|OpenConsole|conhost|wsl|regedit|mmc|Taskmgr|python|pythonw|rundll32|msiexec|dllhost|javaw?)$'
function Add-Closed($x) { foreach ($o in @($script:Closed)) { if ($o.name -eq $x.name) { $script:Closed.Remove($o) } }; [void]$script:Closed.Add($x); while ($script:Closed.Count -gt 12) { $script:Closed.RemoveAt(0) } }
function Watch-Closed {
  if ($Test -or -not $script:HasWnd -or ((Get-Date) - $script:SeenAt).TotalSeconds -lt 3) { return }; $script:SeenAt = Get-Date; if (-not (Test-Pc)) { return }
  $now = @{}
  foreach ($w in [PCR.Wnd]::All()) {
    $id = [int]$w.Pid; if ($now.ContainsKey($id)) { continue }
    if (-not $script:Seen.ContainsKey($id)) { $exe = [PCR.Pc]::Exe([uint32]$id); $n = [IO.Path]::GetFileNameWithoutExtension($exe); $l = ''; if ($exe -and $n -notmatch $NotAgain -and $NotApps -notcontains $n) { try { $l = "$([Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileDescription)".Trim() } catch {}; if (-not $l -or $l.Length -gt 60) { $l = $n } }; $script:Seen[$id] = @{ exe=$exe; name=$l; title=[string]$w.Title; aumid=$(if ($exe -like '*\WindowsApps\*') { [PCR.Pc]::Aumid([uint32]$id) } else { '' }); at=Get-Date } }
    $now[$id] = $true
  }
  foreach ($id in @($script:Seen.Keys)) {
    if ($now.ContainsKey($id)) { continue }; $x = $script:Seen[$id]; $script:Seen.Remove($id)
    if (-not $x.name -or ((Get-Date) - $x.at).TotalSeconds -lt 12 -or @($script:Seen.Values | Where-Object { $_.exe -eq $x.exe }).Count) { continue }
    Add-Closed @{ name=$x.name; exe=$x.exe; aumid=$x.aumid; at=Get-Date }
  }
}
function Use-Reopen($b) {
  $l = @($script:Closed | Where-Object { ((Get-Date) - $_.at).TotalHours -lt 12 }); [Array]::Reverse($l)
  if ($b.do -notin 'open','drop') { return @{ closed=@($l | ForEach-Object { @{ name=$_.name; ago=[int]((Get-Date) - $_.at).TotalSeconds } }); up=@($script:Seen.Values | Where-Object { $_.name } | ForEach-Object { @{ name=$_.name; ago=[int]((Get-Date) - $_.at).TotalSeconds } }) } }
  $x = $l | Where-Object { $_.name -ceq [string]$b.name } | Select-Object -First 1; if ($b.do -eq 'drop') { if ($x) { $script:Closed.Remove($x) }; return @{ ok=$true } }; if (-not $x) { throw 'That is not one of the apps that closed.' }
  if ($Test) { Log "TEST reopen $($x.name)" }
  elseif ($x.aumid) { Start-Process explorer.exe ('"shell:AppsFolder\' + $x.aumid + '"') }
  else { if (-not (Test-Path -LiteralPath $x.exe)) { throw 'That app is not there any more.' }; Start-Process -FilePath $x.exe -WorkingDirectory ([IO.Path]::GetDirectoryName($x.exe)) }
  $script:Closed.Remove($x); Log "reopened $($x.name)"; @{ ok=$true; name=$x.name }
}
# ---- Discord's own Mute and Deafen buttons, pressed without bringing Discord to the front.
$DcCode = @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text; using System.Threading; using System.Windows.Automation;
namespace PCR {
  public static class Dc {
    delegate bool CB(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(CB c, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    static AutomationElement Find(List<IntPtr> wins, string what, ref IntPtr at) {
      OrCondition names = new OrCondition(new PropertyCondition(AutomationElement.NameProperty, what), new PropertyCondition(AutomationElement.NameProperty, "Un" + what.ToLower()));
      foreach (IntPtr h in wins) { try { AutomationElement r = AutomationElement.FromHandle(h); foreach (AutomationElement e in r.FindAll(TreeScope.Descendants, new AndCondition(new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button), names))) { object p; if (e.Current.IsEnabled && (e.TryGetCurrentPattern(TogglePattern.Pattern, out p) || e.TryGetCurrentPattern(InvokePattern.Pattern, out p))) { at = h; return e; } } } catch { } }
      return null;
    }
    static int On(AutomationElement e) { object p; if (e.TryGetCurrentPattern(TogglePattern.Pattern, out p)) return ((TogglePattern)p).Current.ToggleState == ToggleState.On ? 1 : 0; return e.Current.Name.StartsWith("Un") ? 1 : 0; }
    static void Push(AutomationElement e) { object p; if (e.TryGetCurrentPattern(TogglePattern.Pattern, out p)) ((TogglePattern)p).Toggle(); else ((InvokePattern)e.GetCurrentPattern(InvokePattern.Pattern)).Invoke(); }
    [StructLayout(LayoutKind.Sequential)] struct PT { public int x, y; }
    [StructLayout(LayoutKind.Sequential)] struct RC { public int l, t, r, b; }
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RC r);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(PT p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint f);
    // While Discord is minimised or behind a game its buttons still work, but Windows keeps showing how they looked before, or
    // one press late. So after pressing one then, keep count here and don't believe what Windows says until Discord is on screen again.
    static readonly object own1 = new object(); static bool m1, d1, drift; static IntPtr win; static DateTime since = DateTime.MaxValue;
    static bool Shown(IntPtr h) {
      RC r; if (h == IntPtr.Zero || !IsWindowVisible(h) || IsIconic(h) || !GetWindowRect(h, out r)) return false;
      for (int i = 1; i < 6; i++) for (int k = 1; k < 6; k++) { PT p; p.x = r.l + (r.r - r.l) * i / 6; p.y = r.t + (r.b - r.t) * k / 6; IntPtr w = WindowFromPoint(p); if (w != IntPtr.Zero && GetAncestor(w, 2) == h) return true; }
      return false;
    }
    public static void Seen() { if (!drift) return; if (!Shown(win)) since = DateTime.MaxValue; else if (since == DateTime.MaxValue) since = DateTime.UtcNow; else if ((DateTime.UtcNow - since).TotalSeconds > 1) drift = false; }
    static void Look(AutomationElement m, AutomationElement d) { if (drift) return; bool a = On(m) == 1; d1 = d != null && On(d) == 1; if (!d1) m1 = a; else if (!a) m1 = false; }
    // want: 1 on, 0 off, 2 the other way round, -1 only look. Gives back mute, deafen (1, 0, or -1 for can't tell) and 1 if that was read off the screen.
    public static int[] Go(uint[] pids, string what, int want, int ms) {
      int[] r = { -1, -1, 0 }; Thread t = new Thread(delegate() { lock (own1) {
        try {
          HashSet<uint> own = new HashSet<uint>(pids); List<IntPtr> wins = new List<IntPtr>(); EnumWindows(delegate(IntPtr h, IntPtr l) { uint p; GetWindowThreadProcessId(h, out p); if (own.Contains(p)) { StringBuilder s = new StringBuilder(80); GetClassName(h, s, 80); if (s.ToString().StartsWith("Chrome_WidgetWin")) wins.Add(h); } return true; }, IntPtr.Zero);
          IntPtr at = IntPtr.Zero; AutomationElement m = null; for (int i = 0; i < 6 && m == null; i++) { if (i > 0) Thread.Sleep(500); m = Find(wins, "Mute", ref at); } if (m == null) return;
          if (at != win) { win = at; drift = false; m1 = d1 = false; } Seen(); AutomationElement d = Find(wins, "Deafen", ref at); Look(m, d);
          if (want >= 0) {
            bool deaf = what == "deafen"; AutomationElement x = deaf ? d : m; if (x == null) return; bool on = deaf ? d1 : m1 || d1;
            if (want == 2 || on != (want == 1)) {
              // Turning your mic on while deafened also undeafens you, the same as in Discord.
              bool m2 = m1, d2 = d1; if (deaf) d2 = !d1; else if (on) m2 = d2 = false; else m2 = true;
              Push(x); bool ok = false; if (Shown(win)) for (int i = 0; i < 5 && !ok; i++) { Thread.Sleep(150); m = Find(wins, "Mute", ref at) ?? m; d = Find(wins, "Deafen", ref at) ?? d; ok = (On(m) == 1) == (m2 || d2) && (d == null || (On(d) == 1) == d2); }
              m1 = m2; d1 = d2; if (!ok) { drift = true; since = DateTime.MaxValue; }
            }
          }
          r[0] = m1 || d1 ? 1 : 0; r[1] = d == null ? -1 : d1 ? 1 : 0; r[2] = drift ? 0 : 1;
        } catch { }
      } }); t.IsBackground = true; t.Start(); t.Join(ms); return r;
    }
  }
}
'@
$script:DcReady = $false
function Get-DiscordPids { @(Get-Process -Name $(if ($env:PCREMOTE_DISCORD) { $env:PCREMOTE_DISCORD } else { 'Discord','DiscordPTB','DiscordCanary' }) -ErrorAction SilentlyContinue | ForEach-Object { [uint32]$_.Id }) }
function Add-Dc { if (-not $script:DcReady) { Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase; Add-Type -TypeDefinition $DcCode -ReferencedAssemblies UIAutomationClient, UIAutomationTypes, WindowsBase, System.Core; $script:DcReady = $true } }
# Windows only shares Discord's buttons once they have been looked at while Discord is on screen. So have a quick look while you are using it, and they still work after it is minimised or behind a game.
$script:DcAt = $script:DcLook = [datetime]::MinValue
function Watch-Discord {
  if ($Test -or -not $script:HasPc) { return }; if ($script:DcReady) { [PCR.Dc]::Seen() }; if (((Get-Date) - $script:DcAt).TotalSeconds -lt 8 -or ((Get-Date) - $script:DcLook).TotalSeconds -lt 1.5) { return }; $script:DcLook = Get-Date
  $n = try { (Get-Process -Id ([PCR.Pc]::Front()) -ErrorAction Stop).ProcessName } catch { '' }; if ($n -notin $(if ($env:PCREMOTE_DISCORD) { $env:PCREMOTE_DISCORD } else { 'Discord','DiscordPTB','DiscordCanary' })) { return }
  $script:DcAt = Get-Date; try { Add-Dc; [void][PCR.Dc]::Go([uint32[]](Get-DiscordPids), 'mute', -1, 0) } catch { Log "discord: $_"; $script:DcAt = (Get-Date).AddYears(1) }
}
function Use-Discord($b) {
  $do = [string]$b.do; $what = $(if ($do -match 'deafen') { 'deafen' } else { 'mute' }); $want = $(switch -regex ($do) { '^(mute|deafen)$' { 1 } '^un' { 0 } '^flip' { 2 } default { -1 } })
  if ($Test) {
    if (Test-Path (Join-Path $Dir 'no-discord.txt')) { return @{ open=$false } }; if (-not $script:TestDc) { $script:TestDc = @{ mute=$false; deafen=$false } }
    if ($want -ge 0) { $script:TestDc[$what] = $(if ($want -eq 2) { -not $script:TestDc[$what] } else { [bool]$want }); Log "TEST discord $what $($script:TestDc[$what])" }; return @{ open=$true; found=$true; sure=(-not (Test-Path (Join-Path $Dir 'unsure.txt'))); mute=$script:TestDc.mute; deafen=$script:TestDc.deafen }
  }
  $p = Get-DiscordPids; if (-not $p.Count) { return @{ open=$false } }; Add-Dc
  $r = [PCR.Dc]::Go([uint32[]]$p, $what, $want, $(if ($want -ge 0) { 8000 } else { 4500 })); @{ open=$true; found=($r[0] -ge 0); mute=($r[0] -eq 1); deafen=($r[1] -eq 1); sure=($r[2] -eq 1) }
}
$Clips = @{ gamebar=@(0x5B,0x12,0x47); nvidia=@(0x12,0x79); amd=@(0x11,0x10,0x53); medal=@(,0x77); discord=@(0x12,0x43) }  # Win+Alt+G, Alt+F10, Ctrl+Shift+S, F8, Alt+C
# ---- Who is in your Discord call, and who is talking. Uses Discord's own connection for other programs on the same PC, with an
# app you make in your own Discord account. It only reads the call. Your keys are locked to your Windows account and never leave this PC,
# except to Discord when signing in.
$RpcCode = @'
using System; using System.Collections; using System.Collections.Concurrent; using System.Collections.Generic; using System.IO; using System.IO.Pipes; using System.Net; using System.Security.Cryptography; using System.Text; using System.Threading; using System.Web.Script.Serialization;
namespace PCR {
  public class Who { public string id, name; public bool mute, deaf; public DateTime till; }
  public static class Rpc {
    static string file, pipeName, tokenUrl; static bool run; static volatile bool fresh; static readonly object L = new object(); static List<Who> now = new List<Who>(); static string room = "", me = "";
    public static volatile string State = "off", Err = "";
    static readonly JavaScriptSerializer J = new JavaScriptSerializer();
    static string Lock(string s) { return Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(s), null, DataProtectionScope.CurrentUser)); }
    static string Open(string s) { return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(s), null, DataProtectionScope.CurrentUser)); }
    static string[] Keys() { string[] l = File.ReadAllLines(file); return new string[] { l[0].Trim(), Open(l[1]), l.Length > 2 && l[2] != "" ? Open(l[2]) : "" }; }
    static void Keep(string id, string secret, string refresh) { File.WriteAllLines(file, new string[] { id, Lock(secret), refresh == "" ? "" : Lock(refresh) }); }
    public static void Save(string id, string secret) { Keep(id, secret, ""); State = "starting"; fresh = true; }
    public static void Start(string f, string p, string u) { file = f; pipeName = p; tokenUrl = u; if (run) return; run = true; Thread t = new Thread(Loop); t.IsBackground = true; t.Start(); }
    public static void Read(List<Who> l, out string r, out string m) { lock (L) { l.AddRange(now); r = room; m = me; } }
    static void Clear() { lock (L) { now = new List<Who>(); room = ""; } }
    static void Loop() { while (true) { if (File.Exists(file) && (fresh || State != "no")) { fresh = false; try { Session(); } catch (Exception e) { if (State != "no" && State != "keys") Err = e.GetType().Name + ": " + e.Message; if (State != "no" && State != "keys") State = e is TimeoutException || e is IOException || e is ObjectDisposedException ? "closed" : "problem"; } Clear(); } for (int i = 0; i < 50 && !fresh; i++) Thread.Sleep(State == "keys" ? 1000 : 200); } }
    static string S(object o, string k) { Dictionary<string, object> d = o as Dictionary<string, object>; object v; return d != null && d.TryGetValue(k, out v) && v != null ? v.ToString() : ""; }
    static object O(object o, string k) { Dictionary<string, object> d = o as Dictionary<string, object>; object v; return d != null && d.TryGetValue(k, out v) ? v : null; }
    static bool B(object o, string k) { return S(o, k) == "True"; }
    static NamedPipeClientStream p; static BlockingCollection<Dictionary<string, object>> q; static int nonce;
    static readonly object W = new object();
    static void Put(int op, object o) { byte[] b = Encoding.UTF8.GetBytes(J.Serialize(o)), m = new byte[b.Length + 8]; BitConverter.GetBytes(op).CopyTo(m, 0); BitConverter.GetBytes(b.Length).CopyTo(m, 4); b.CopyTo(m, 8); lock (W) { p.Write(m, 0, m.Length); p.Flush(); } }
    static void Fill(NamedPipeClientStream s, byte[] b) { int n = 0; while (n < b.Length) { int k = s.Read(b, n, b.Length - n); if (k <= 0) throw new IOException(); n += k; } }
    static string Ask(string cmd, object args, string evt) { string n = (++nonce).ToString(); Dictionary<string, object> d = new Dictionary<string, object>(); d["cmd"] = cmd; d["nonce"] = n; d["args"] = args; if (evt != null) d["evt"] = evt; Put(1, d); return n; }
    static Dictionary<string, object> Next(int ms) { Dictionary<string, object> d; return q.TryTake(out d, ms) ? d : null; }
    static Dictionary<string, object> Wait(string n, int ms) { DateTime end = DateTime.UtcNow.AddMilliseconds(ms); while (true) { int left = (int)(end - DateTime.UtcNow).TotalMilliseconds; if (left <= 0) throw new TimeoutException(); Dictionary<string, object> d = Next(left); if (d == null) throw new TimeoutException(); if (S(d, "cmd") == "GONE") throw new IOException(); if (S(d, "nonce") == n) return d; Event(d); } }
    static string Token(string id, string secret, string more) {
      ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12; HttpWebRequest w = (HttpWebRequest)WebRequest.Create(tokenUrl); w.Method = "POST"; w.ContentType = "application/x-www-form-urlencoded"; w.Timeout = 15000; w.UserAgent = "PC Remote (https://github.com/Stxrmoni/pc-remote, 1)";
      byte[] b = Encoding.UTF8.GetBytes("client_id=" + Uri.EscapeDataString(id) + "&client_secret=" + Uri.EscapeDataString(secret) + "&" + more); using (Stream s = w.GetRequestStream()) s.Write(b, 0, b.Length);
      try { using (WebResponse a = w.GetResponse()) using (StreamReader r = new StreamReader(a.GetResponseStream())) { object o = J.DeserializeObject(r.ReadToEnd()); Keep(id, secret, S(o, "refresh_token")); return S(o, "access_token"); } } catch (WebException e) { HttpWebResponse r = e.Response as HttpWebResponse; if (r == null) throw new IOException(); int c = (int)r.StatusCode; r.Close(); if (c == 400 || c == 401) return ""; throw new IOException(); }
    }
    static void Event(Dictionary<string, object> d) {
      string e = S(d, "evt"); object x = O(d, "data"); if (e != "SPEAKING_START" && e != "SPEAKING_STOP") return; string id = S(x, "user_id");
      lock (L) foreach (Who w in now) if (w.id == id) w.till = e == "SPEAKING_START" ? DateTime.UtcNow.AddMinutes(2) : DateTime.UtcNow.AddMilliseconds(700);
    }
    static void Session() {
      string[] k = Keys(); p = null; for (int i = 0; i < 10 && p == null; i++) { NamedPipeClientStream t = new NamedPipeClientStream(".", pipeName + i, PipeDirection.InOut, PipeOptions.Asynchronous); try { t.Connect(i == 0 ? 400 : 50); p = t; } catch { t.Dispose(); } } if (p == null) throw new IOException();
      q = new BlockingCollection<Dictionary<string, object>>(); NamedPipeClientStream mine = p; BlockingCollection<Dictionary<string, object>> box = q;
      Thread rd = new Thread(delegate() { try { while (true) { byte[] h = new byte[8]; Fill(mine, h); int op = BitConverter.ToInt32(h, 0), n = BitConverter.ToInt32(h, 4); if (n < 0 || n > 4000000) break; byte[] b = new byte[n]; Fill(mine, b); if (op == 2) break; Dictionary<string, object> o = J.DeserializeObject(Encoding.UTF8.GetString(b)) as Dictionary<string, object>; if (op == 3) { object pong = o; ThreadPool.QueueUserWorkItem(delegate { try { Put(4, pong); } catch { } }); } else if (o != null) box.Add(o); } } catch (Exception x) { if (!(x is IOException || x is ObjectDisposedException)) Err = x.GetType().Name + ": " + x.Message; } Dictionary<string, object> g = new Dictionary<string, object>(); g["cmd"] = "GONE"; box.Add(g); }); rd.IsBackground = true; rd.Start();
      try {
        Dictionary<string, object> a = new Dictionary<string, object>(); a["v"] = 1; a["client_id"] = k[0]; Put(0, a); Dictionary<string, object> hi = Next(8000); if (hi == null || S(hi, "evt") != "READY") { State = "keys"; throw new Exception(); }
        string tok = k[2] == "" ? "" : Token(k[0], k[1], "grant_type=refresh_token&refresh_token=" + Uri.EscapeDataString(k[2]));
        if (tok == "") {
          State = "allow"; a = new Dictionary<string, object>(); a["client_id"] = k[0]; a["scopes"] = new string[] { "rpc", "identify" }; Dictionary<string, object> r = Wait(Ask("AUTHORIZE", a, null), 180000); string code = S(O(r, "data"), "code"); if (S(r, "evt") == "ERROR" || code == "") { State = "no"; throw new Exception(); }
          tok = Token(k[0], k[1], "grant_type=authorization_code&code=" + Uri.EscapeDataString(code) + "&redirect_uri=" + Uri.EscapeDataString("http://localhost")); if (tok == "") { State = "keys"; throw new Exception(); }
        }
        a = new Dictionary<string, object>(); a["access_token"] = tok; Dictionary<string, object> au = Wait(Ask("AUTHENTICATE", a, null), 15000); if (S(au, "evt") == "ERROR") { State = "keys"; throw new Exception(); } lock (L) me = S(O(O(au, "data"), "user"), "id"); State = "ok";
        string at = ""; while (!fresh) {
          Dictionary<string, object> c = Wait(Ask("GET_SELECTED_VOICE_CHANNEL", new Dictionary<string, object>(), null), 10000); object x = S(c, "evt") == "ERROR" ? null : O(c, "data"); string ch = S(x, "id"); List<Who> l = new List<Who>(); IEnumerable vs = O(x, "voice_states") as IEnumerable;
          if (vs != null) foreach (object v in vs) { Who w = new Who(); object u = O(v, "user"), st = O(v, "voice_state"); w.id = S(u, "id"); w.name = S(v, "nick"); if (w.name == "") w.name = S(u, "global_name"); if (w.name == "") w.name = S(u, "username"); w.deaf = B(st, "deaf") || B(st, "self_deaf"); w.mute = w.deaf || B(st, "mute") || B(st, "self_mute") || B(st, "suppress"); if (w.id != "") l.Add(w); }
          lock (L) { if (ch == at) foreach (Who w in l) foreach (Who o in now) if (o.id == w.id) w.till = o.till; now = l; room = S(x, "name"); }
          if (ch != at) { foreach (string e in new string[] { "SPEAKING_START", "SPEAKING_STOP" }) { Dictionary<string, object> f = new Dictionary<string, object>(); if (at != "") { f["channel_id"] = at; Wait(Ask("UNSUBSCRIBE", f, e), 10000); } if (ch != "") { f = new Dictionary<string, object>(); f["channel_id"] = ch; Wait(Ask("SUBSCRIBE", f, e), 10000); } } at = ch; }
          DateTime till = DateTime.UtcNow.AddSeconds(ch == "" ? 5 : 3); while (DateTime.UtcNow < till && !fresh) { Dictionary<string, object> d = Next(200); if (d == null) continue; if (S(d, "cmd") == "GONE") throw new IOException(); Event(d); }
        }
      } finally { mine.Dispose(); }
    }
  }
}
'@
$RpcFile = Join-Path $Dir 'discord-keys.txt'; $script:HasRpc = $null; $script:RpcForm = $null
function Start-Rpc {
  if ($Test -or $script:HasRpc -eq $false) { return }
  if (-not $script:HasRpc) { try { Add-Type -AssemblyName System.Web.Extensions, System.Security, System.Core; Add-Type -TypeDefinition $RpcCode -ReferencedAssemblies System.Web.Extensions, System.Security, System.Core, System; $script:HasRpc = $true } catch { $script:HasRpc = $false; Log "discord call: $_"; return } }
  [PCR.Rpc]::Start($RpcFile, $(if ($env:PCREMOTE_DISCORD_PIPE) { $env:PCREMOTE_DISCORD_PIPE } else { 'discord-ipc-' }), $(if ($env:PCREMOTE_DISCORD_TOKEN) { $env:PCREMOTE_DISCORD_TOKEN } else { 'https://discord.com/api/oauth2/token' }))
}
function Get-Call {
  if ($Test) { $f = Join-Path $Dir 'fake-call.json'; if (Test-Path $f) { return Get-Content $f -Raw | ConvertFrom-Json }; return @{ state='off'; people=@() } }
  if (-not (Test-Path $RpcFile)) { return @{ state='off'; people=@() } }; Start-Rpc; if (-not $script:HasRpc) { return @{ state='problem'; people=@() } }
  $l = New-Object 'Collections.Generic.List[PCR.Who]'; $room = ''; $me = ''; [PCR.Rpc]::Read($l, [ref]$room, [ref]$me); $n = (Get-Date).ToUniversalTime()
  @{ state=[PCR.Rpc]::State; room=$room; people=@($l | Select-Object -First 25 | ForEach-Object { @{ name=$_.name; you=($_.id -eq $me); mute=$_.mute; deaf=$_.deaf; talking=($_.till -gt $n -and -not $_.mute) } }) }
}
# A small window at the PC for the two keys, so they are never typed on a phone or sent anywhere else.
function Show-DiscordSetup {
  if ($script:RpcForm -and -not $script:RpcForm.IsDisposed) { $script:RpcForm.Activate(); return }
  $f = New-Object Windows.Forms.Form; $f.Text = 'Connect Discord'; $f.ClientSize = New-Object Drawing.Size 480, 402; $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.Font = New-Object Drawing.Font 'Segoe UI', 10; $f.AutoScaleMode = 'Dpi'
  $put = { param($c, $x, $y, $w, $h) $c.SetBounds($x, $y, $w, $h); $f.Controls.Add($c); $c }
  $t = & $put (New-Object Windows.Forms.Label) 20 16 440 152; $t.Text = "This lets your phone show who is in your call and who is talking.`r`n`r`n1. Open Discord's page and sign in. Choose New Application and call it PC Remote.`r`n2. Open OAuth2 on the left. Under Redirects, add  http://localhost  and save.`r`n3. Copy the Client ID and the Client Secret from that page into the boxes."
  $o = & $put (New-Object Windows.Forms.Button) 20 172 200 34; $o.Text = 'Open Discord''s page'; $o.add_Click({ Start-Process 'https://discord.com/developers/applications' })
  $a = & $put (New-Object Windows.Forms.Label) 20 218 440 22; $a.Text = 'Client ID'; $script:RpcId = & $put (New-Object Windows.Forms.TextBox) 20 240 440 28
  $a = & $put (New-Object Windows.Forms.Label) 20 274 440 22; $a.Text = 'Client Secret (stays on this PC)'; $script:RpcKey = & $put (New-Object Windows.Forms.TextBox) 20 296 440 28; $script:RpcKey.UseSystemPasswordChar = $true
  $script:RpcSay = & $put (New-Object Windows.Forms.Label) 20 330 290 60; $g = & $put (New-Object Windows.Forms.Button) 320 346 140 38; $g.Text = 'Connect'; $f.AcceptButton = $g
  $g.add_Click({
    $i = $script:RpcId.Text.Trim(); $k = $script:RpcKey.Text.Trim(); if ($i -notmatch '^\d{15,22}$') { $script:RpcSay.Text = 'The Client ID is a long number.'; return }; if ($k -notmatch '^[\w\-]{20,64}$') { $script:RpcSay.Text = 'The Client Secret does not look right. Press Reset Secret on that page to get one.'; return }
    Start-Rpc; if (-not $script:HasRpc) { $script:RpcSay.Text = 'That did not work on this PC.'; return }; [PCR.Rpc]::Save($i, $k); $script:RpcKey.Text = ''; $script:RpcSay.Text = 'Now press Authorize in Discord.'; Log 'discord keys saved'
  })
  $script:RpcForm = $f; $f.Show(); $f.Activate()
}
function Watch-Rpc { if ($script:HasRpc -and [PCR.Rpc]::Err -ne ''-and [PCR.Rpc]::Err -ne $script:RpcErr) { $script:RpcErr = [PCR.Rpc]::Err; Log "discord call: $script:RpcErr" }; if ($script:RpcForm -and -not $script:RpcForm.IsDisposed -and $script:HasRpc) { $w = $(switch ([PCR.Rpc]::State) { 'ok' { 'Connected. You can close this.' } 'no' { 'You pressed Cancel in Discord. Press Connect to try again.' } 'keys' { 'Discord did not accept those keys. Check them, and that the redirect is http://localhost' } 'closed' { 'Open Discord on this PC first.' } default { '' } }); if ($w -and $script:RpcSay.Text -ne $w -and $script:RpcKey.Text -eq '') { $script:RpcSay.Text = $w } } }
function Save-Clip([string]$how) {
  if (-not $Clips.ContainsKey($how)) {
    $n = @(Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $_.ProcessName })
    $how = if ($n -contains 'Medal') { 'medal' } elseif ($n -contains 'NVIDIA Overlay' -or $n -contains 'NVIDIA Share') { 'nvidia' } elseif ($n -contains 'RadeonSoftware') { 'amd' } else { 'gamebar' }
  }
  if ($Test) { Log "TEST clip $how" } else {
    foreach ($k in $Clips[$how]) { [PCR.Native]::keybd_event($k, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 25 }; Start-Sleep -Milliseconds 40
    $r = @($Clips[$how]); [Array]::Reverse($r); foreach ($k in $r) { [PCR.Native]::keybd_event($k, 0, 2, [UIntPtr]::Zero) }
  }
  $how
}
function Get-Vol {
  if ($Test) { return $script:TestVol }
  try { return [PCR.Vol]::Get() } catch { return $null }
}
# ---- Done for the night: ask every window to close, then shut down only if they all did.
$script:Night = $null; $script:NightMsg = ''
function Get-OpenApps {
  if ($Test) { return @(if (Test-Path (Join-Path $Dir 'fake-open.txt')) { Get-Content (Join-Path $Dir 'fake-open.txt') }) }
  $skip = 'explorer','TextInputHost','ShellExperienceHost','SearchHost','StartMenuExperienceHost','LockApp'
  @(Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -and $_.Id -ne $PID -and $skip -notcontains $_.ProcessName })
}
function App-Label($p) { if ($p -is [string]) { $p } elseif ($p.Description) { $p.Description } else { $p.ProcessName } }
function Start-Night {
  $script:NightMsg = 'Closing your apps...'
  $script:Night = (Get-Date).AddSeconds($(if ($Test) { 4 } else { 40 }))
  foreach ($p in @(Get-OpenApps)) { if ($p -isnot [string]) { try { [void]$p.CloseMainWindow() } catch {} } }
  Log 'done for the night started'
}
$script:NextNight = Get-Date
function Run-Night {
  if (-not $script:Night -or (Get-Date) -lt $script:NextNight) { return }
  $script:NextNight = (Get-Date).AddSeconds(1)
  $left = @(Get-OpenApps)
  if ($left.Count -eq 0) {
    $script:Night = $null; $script:NightMsg = ''
    $script:Pending = @{ Kind='shutdown'; At=(Get-Date).AddSeconds(15) }
  } elseif ((Get-Date) -gt $script:Night) {
    $script:Night = $null
    $script:NightMsg = 'Not shut down. Still open, maybe with unsaved work: ' + (@($left | ForEach-Object { App-Label $_ } | Select-Object -Unique) -join ', ')
    Log $script:NightMsg
  }
}
# ---- Notice when a browser download finishes.
$script:Downloads = 0; $script:Temps = @(); $script:NextDl = Get-Date
$DlDir = if ($Test) { Join-Path $Dir 'dl' } else {
  try { (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders').'{374DE290-123F-4565-9164-39C4925E467B}' } catch { $null } }
if (-not $DlDir) { $DlDir = Join-Path $HOME 'Downloads' }
function Watch-Downloads {
  if ((Get-Date) -lt $script:NextDl) { return }
  $script:NextDl = (Get-Date).AddSeconds(3)
  $all = @(Get-ChildItem $DlDir -File -ErrorAction SilentlyContinue)
  $now = @($all | Where-Object { $_.Extension -in '.crdownload','.part','.opdownload' } | ForEach-Object { $_.Name })
  $gone = @($script:Temps | Where-Object { $now -notcontains $_ })
  if ($gone.Count -and @($all | Where-Object { $_.Extension -notin '.crdownload','.part','.opdownload' -and $_.Length -gt 0 -and $_.LastWriteTime -gt (Get-Date).AddSeconds(-20) }).Count) { $script:Downloads++ }
  $script:Temps = $now
}
# ---- What's open: list the open apps, and close one at a time.
# Some apps are several programs, and some hide near the clock instead of closing.
$TrayApps = @(
  @{ Id='discord'; Name='Discord'; Procs=@('Discord') }
  @{ Id='steam'; Name='Steam'; Procs=@('steam','steamwebhelper') }
  @{ Id='ubisoft'; Name='Ubisoft Connect'; Procs=@('upc','UplayWebCore','UbisoftConnect') }
  @{ Id='epic'; Name='Epic Games Launcher'; Procs=@('EpicGamesLauncher','EpicWebHelper') }
  @{ Id='spotify'; Name='Spotify'; Procs=@('Spotify') }
)
$NotApps = 'TextInputHost','ShellExperienceHost','SearchHost','SearchApp','StartMenuExperienceHost','LockApp','NVIDIA Overlay','NVIDIA Share'
function Get-Running {
  $out = [ordered]@{}
  if ($Test) {
    $f = Join-Path $Dir 'fake-running.txt'   # id|name|hidden
    if (Test-Path $f) { foreach ($l in @(Get-Content $f)) { $i, $n, $h = $l -split '\|'; if ($n) { $out[$i] = @{ id=$i; name=$n; hidden=($h -eq '1'); wins=@(); procs=@() } } } }
    return $out
  }
  if (-not $script:HasWnd) { throw 'no window list' }
  $all = @{}; foreach ($x in @(Get-Process)) { $all[[int]$x.Id] = $x }
  foreach ($w in [PCR.Wnd]::All()) {
    $x = $all[[int]$w.Pid]; if (-not $x -or $w.Pid -eq $PID -or $NotApps -contains $x.ProcessName) { continue }
    $pn = $x.ProcessName; $id = $pn.ToLower(); $name = ''; $procs = @($pn)
    $t = $TrayApps | Where-Object { $_.Procs -contains $pn } | Select-Object -First 1
    if ($t) { $id = $t.Id; $name = $t.Name; $procs = $t.Procs }
    elseif ($pn -eq 'explorer') { if ($w.Cls -ne 'CabinetWClass') { continue }; $name = 'File Explorer'; $procs = @() }
    elseif ($pn -eq 'ApplicationFrameHost') { $name = $w.Title; $id = 'store:' + $w.Title.ToLower(); $procs = @() }
    elseif ($pn -match '^javaw?$') { $name = $w.Title; $procs = @() ; $id = 'java:' + $w.Pid }
    else { try { $name = "$($x.Description)".Trim() } catch {}; if (-not $name) { $name = $pn } }
    if ($name.Length -gt 60) { $name = $name.Substring(0, 60) }; if ($id.Length -gt 100) { $id = $id.Substring(0, 100) }
    if (-not $out.Contains($id)) { $out[$id] = @{ id=$id; name=$name; hidden=$false; wins=@(); procs=$procs; pids=@() } }
    $out[$id].wins += $w.H; $out[$id].pids += [int]$w.Pid
  }
  $names = @($all.Values | ForEach-Object { $_.ProcessName })
  foreach ($t in $TrayApps) { if (-not $out.Contains($t.Id) -and $names -contains $t.Procs[0]) { $out[$t.Id] = @{ id=$t.Id; name=$t.Name; hidden=$true; wins=@(); procs=$t.Procs; pids=@() } } }
  $out
}
function Close-App([string]$id, [bool]$force) {
  $r = Get-Running; if (-not $r.Contains($id)) { return @{ ok=$true; gone=$true } }
  $a = $r[$id]
  if ($Test) {
    # stubborn apps stay open and tray apps hide, so both can be tested
    $f = Join-Path $Dir 'fake-running.txt'; $keep = @(Get-Content $f | Where-Object { ($_ -split '\|')[0] -ne $id })
    if (-not $force -and $id -eq 'stubborn') { return @{ ok=$true; name=$a.name } }
    if (-not $force -and $id -eq 'discord') { $keep += 'discord|Discord|1' } else { Add-Closed @{ name=$a.name; exe=''; aumid=''; at=Get-Date } }
    Set-Content $f $keep; return @{ ok=$true; name=$a.name }
  }
  if (-not $force) {
    if ($a.hidden) { return @{ ok=$true; name=$a.name } }
    $sent = 0; foreach ($h in $a.wins) { if ([PCR.Wnd]::Close($h)) { $sent++ } }
    if (-not $sent) { throw "Windows won't let PC Remote close $($a.name), maybe because it runs as administrator." }
  } else {
    if (-not $a.procs.Count -and $id -notlike 'java:*') { throw "$($a.name) can't be forced to close from here." }
    $me = (Get-Process -Id $PID).SessionId; $n = 0
    $list = if ($id -like 'java:*') { @(Get-Process -Id $a.pids -ErrorAction SilentlyContinue) } else { @(Get-Process -Name $a.procs -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $me -and $_.Id -ne $PID }) }
    foreach ($x in $list) { try { Stop-Process -Id $x.Id -Force -ErrorAction Stop; $n++ } catch {} }
    # Closing the main part takes its helpers with it, so only complain if it is really still there.
    Start-Sleep -Milliseconds 300
    if (-not $n -and @($list | Where-Object { Get-Process -Id $_.Id -ErrorAction SilentlyContinue }).Count) { throw "Windows won't let PC Remote close $($a.name)." }
  }
  if ($force) { Log "closed $($a.name) (forced)"; Tell "$($a.name) was closed from a phone." } else { Log "asked $($a.name) to close"; Tell "A phone asked $($a.name) to close." }
  @{ ok=$true; name=$a.name }
}
# ---- PC to phone. Looks in the folders you ticked and sends copies. It opens files for reading only, and has no way to change, move or delete one.
$GiveCode = @'
using System; using System.Collections.Generic; using System.IO; using System.Net.Sockets; using System.Text; using System.Threading;
namespace PCR {
  public class Out1 { public string path, place; public long size; public DateTime at; }
  public static class Give {
    static readonly string[] Skip = { ".tmp", ".crdownload", ".part", ".opdownload", ".partial", ".ini", ".lnk", ".url", ".db" }; public static int Busy;
    // Newest files first. Skips hidden ones, unfinished downloads and files that are only in the cloud.
    public static List<Out1> Newest(string[] places, string[] words, int max, int ms) {
      List<Out1> l = new List<Out1>(); DateTime stop = DateTime.UtcNow.AddMilliseconds(ms); HashSet<string> had = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
      foreach (string pl in places) {
        string[] p = pl.Split(new char[] { '|' }, 3); int deep = int.Parse(p[1]); Queue<KeyValuePair<string, int>> q = new Queue<KeyValuePair<string, int>>(); q.Enqueue(new KeyValuePair<string, int>(p[2], 0));
        while (q.Count > 0 && DateTime.UtcNow < stop) { KeyValuePair<string, int> d = q.Dequeue(); if (!had.Add(d.Key)) continue;
          try { foreach (FileSystemInfo f in new DirectoryInfo(d.Key).EnumerateFileSystemInfos()) { int a = (int)f.Attributes; if ((a & 6) != 0 || f.Name.StartsWith("~$") || f.Name.StartsWith(".")) continue;
            if ((a & 0x10) != 0) { if ((a & 0x400) == 0 && d.Value < deep && f.Name != "From phone") q.Enqueue(new KeyValuePair<string, int>(f.FullName, d.Value + 1)); continue; }
            if ((a & 0x401000) != 0 || Array.IndexOf(Skip, f.Extension.ToLower()) >= 0) continue; long z = ((FileInfo)f).Length; if (z == 0) continue;
            string n = f.Name.ToLower(); bool ok = true; foreach (string w in words) if (n.IndexOf(w, StringComparison.Ordinal) < 0) ok = false; if (!ok) continue;
            Out1 o = new Out1(); o.path = f.FullName; o.place = p[0]; o.size = z; o.at = f.LastWriteTimeUtc > f.CreationTimeUtc ? f.LastWriteTimeUtc : f.CreationTimeUtc; l.Add(o); } } catch { } }
      }
      l.Sort(delegate(Out1 a, Out1 b) { return b.at.CompareTo(a.at); }); if (l.Count > max) l.RemoveRange(max, l.Count - max); return l;
    }
    public static void Say(NetworkStream s, string head, byte[] b) { byte[] h = Encoding.ASCII.GetBytes(head + "Connection: close\r\n\r\n"); s.Write(h, 0, h.Length); if (b != null) s.Write(b, 0, b.Length); s.Flush(); }
    // Sent on its own thread, so a big clip never holds up a button press.
    public static bool Go(TcpClient c, string path, long from, long to) {
      if (Interlocked.Increment(ref Busy) > 8) { Interlocked.Decrement(ref Busy); return false; }
      Thread t = new Thread(delegate() { try { NetworkStream s = c.GetStream(); s.WriteTimeout = 30000;
        using (FileStream f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 262144, FileOptions.SequentialScan)) {
          long z = f.Length; if (to < 0 || to >= z) to = z - 1; if (from < 0 || from > to) { Say(s, "HTTP/1.1 416 X\r\nX-Size: " + z + "\r\nContent-Length: 0\r\n", null); return; }
          Say(s, "HTTP/1.1 200 X\r\nContent-Type: application/octet-stream\r\nX-Size: " + z + "\r\nContent-Length: " + (to - from + 1) + "\r\n", null); f.Seek(from, SeekOrigin.Begin); long left = to - from + 1; byte[] b = new byte[262144];
          while (left > 0) { int n = f.Read(b, 0, (int)Math.Min(b.Length, left)); if (n <= 0) break; s.Write(b, 0, n); left -= n; } s.Flush();
        } } catch { } finally { try { c.Close(); } catch { } Interlocked.Decrement(ref Busy); } });
      t.IsBackground = true; t.Start(); return true;
    }
  }
}
'@
$PicCode = @'
using System; using System.Drawing; using System.Drawing.Imaging; using System.IO; using System.Net.Sockets; using System.Runtime.InteropServices; using System.Text; using System.Threading;
namespace PCR {
  // The small picture Windows itself shows for a file.
  public static class Thumb {
    [StructLayout(LayoutKind.Sequential)] struct SZ { public int w, h; }
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IFac { [PreserveSig] int GetImage(SZ size, int flags, out IntPtr h); }
    [DllImport("shell32.dll", CharSet=CharSet.Unicode)] static extern int SHCreateItemFromParsingName(string p, IntPtr b, ref Guid g, [MarshalAs(UnmanagedType.Interface)] out object o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);
    static byte[] Make(string path, int size) {
      Guid g = typeof(IFac).GUID; object o; if (SHCreateItemFromParsingName(path, IntPtr.Zero, ref g, out o) != 0) return null; IntPtr h = IntPtr.Zero; SZ z; z.w = z.h = size;
      try { if (((IFac)o).GetImage(z, 9, out h) != 0 || h == IntPtr.Zero) return null; using (Bitmap b = Image.FromHbitmap(h)) using (Bitmap c = new Bitmap(b.Width, b.Height, PixelFormat.Format24bppRgb)) using (MemoryStream m = new MemoryStream()) { using (Graphics x = Graphics.FromImage(c)) { x.Clear(Color.White); x.DrawImage(b, 0, 0, b.Width, b.Height); } c.Save(m, ImageFormat.Jpeg); return m.ToArray(); } }
      finally { if (h != IntPtr.Zero) DeleteObject(h); Marshal.ReleaseComObject(o); }
    }
    static readonly SemaphoreSlim Two = new SemaphoreSlim(2);
    public static void Go(TcpClient c, string path, int size) {
      Thread t = new Thread(delegate() { try { byte[] b = null; if (Two.Wait(15000)) try { b = Make(path, size); } catch { } finally { Two.Release(); } if (b == null) b = new byte[0]; NetworkStream s = c.GetStream(); s.WriteTimeout = 8000; byte[] h = Encoding.ASCII.GetBytes("HTTP/1.1 200 X\r\nContent-Type: image/jpeg\r\nContent-Length: " + b.Length + "\r\nConnection: close\r\n\r\n"); s.Write(h, 0, h.Length); s.Write(b, 0, b.Length); s.Flush(); } catch { } finally { try { c.Close(); } catch { } } });
      t.SetApartmentState(ApartmentState.STA); t.IsBackground = true; t.Start();
    }
  }
}
'@
$script:HasGive = $null; $script:HasPic = $null; $script:OutMap = @{}; $script:Taken = $null
$OutKinds = @{ video='\.(mp4|mov|mkv|webm|avi|m4v|wmv)$'; picture='\.(png|jpe?g|gif|webp|bmp|heic|avif|jxr)$'; audio='\.(mp3|wav|m4a|flac|ogg|aac)$' }
$OutPlaces = 'videos','screenshots','downloads','pictures','documents','desktop'
function Use-Out($s, $b) {
  if ($null -eq $script:HasGive) { try { Add-Type -TypeDefinition $GiveCode; $script:HasGive = $true } catch { $script:HasGive = $false; Log "pc to phone: $_" } }; if (-not $script:HasGive) { throw 'That PC can''t do that.' }
  if ($b.do -eq 'list') {
    $pl = @($b.places | Where-Object { $OutPlaces -ccontains $_ } | Select-Object -Unique | ForEach-Object { $d = Get-Place $_; if ($d -and (Test-Path -LiteralPath $d)) { "$_|$(if ($_ -in 'videos','screenshots','pictures') { 3 } elseif ($_ -eq 'documents') { 2 } else { 0 })|$d" } })
    $w = @(([string]$b.q).ToLower() -split '[^\w]+' | Where-Object { $_ } | Select-Object -First 6); $l = [PCR.Give]::Newest([string[]]$pl, [string[]]$w, 400, 2500); $o = New-Object Collections.ArrayList
    if ($script:OutMap.Count -gt 5000) { $script:OutMap = @{} }
    foreach ($x in $l) {
      $k = 'file'; foreach ($n in $OutKinds.Keys) { if ($x.path -match $OutKinds[$n]) { $k = $n } }; if ($b.kind -and $b.kind -ne $k) { continue }; if ($o.Count -ge 40) { break }
      $h = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($x.path.ToLower()))).Replace('-', '').Substring(0, 16).ToLower(); $script:OutMap[$h] = $x.path
      [void]$o.Add(@{ id=$h; name=[IO.Path]::GetFileName($x.path); kind=$k; size=$x.size; ago=[int]([DateTime]::UtcNow - $x.at).TotalSeconds; place=$x.place })
    }
    Send-Json $s 200 @{ files=@($o) }; return
  }
  $f = $script:OutMap[[string]$b.id]; if (-not $f -or -not [IO.File]::Exists($f)) { throw 'That file is not there any more. Open the list again.' }
  if ($b.do -eq 'stat') { Send-Json $s 200 @{ name=[IO.Path]::GetFileName($f); size=(New-Object IO.FileInfo $f).Length }; return }
  if ($b.do -eq 'pic') {
    if ($null -eq $script:HasPic) { try { Add-Type -AssemblyName System.Drawing; Add-Type -TypeDefinition $PicCode -ReferencedAssemblies System.Drawing, System.Core, System; $script:HasPic = -not $Test } catch { $script:HasPic = $false; Log "small pictures: $_" } }
    if ($script:HasPic) { $script:Taken = $script:Client; [PCR.Thumb]::Go($script:Client, $f, 160) } else { Send $s 200 'image/jpeg' '' }; return
  }
  if ($b.do -eq 'file') { if (-not [PCR.Give]::Go($script:Client, $f, [long]$b.from, $(if ($null -eq $b.to) { -1 } else { [long]$b.to }))) { throw 'That PC is busy sending other files.' }; $script:Taken = $script:Client; return }
  throw 'That did not make sense.'
}
# ---- Bigger AI control. A fixed list of jobs, and none of them can delete, move or replace anything.
$Folders = @{ desktop='Desktop'; documents='MyDocuments'; pictures='MyPictures'; videos='MyVideos'; music='MyMusic' }
function Get-Place([string]$n) {
  if ($n -eq 'downloads') { return $DlDir }
  if ($n -eq 'screenshots') { return (Join-Path (Get-Place 'pictures') 'Screenshots') }
  if (-not $Folders.ContainsKey($n)) { throw "I don't know that folder." }
  if ($Test) { return (Join-Path $Dir "home/$n") }
  [Environment]::GetFolderPath($Folders[$n])
}
# Tools that could be used to remove things are left out. Approve one by hand if you want it.
$NotSmart = 'uninstall|\bremove|\breset|recovery|registry|regedit|\bprompt\b|\bshell\b|\bcmd\b|command line|powershell|terminal|\bcmd\b|\bbash\b|\bwsl\b|ubuntu|debian|\bdisk|defragment|format|clean|installer|\bsetup\b|^run$|event viewer|management|^services$|scheduler|system configuration|policy|component|odbc|iscsi|erase|shred|wipe|backup|restore'
$script:Start = $null; $script:StartAt = (Get-Date).AddDays(-1); $script:Found = @{}
function Get-Installed {
  if ($null -eq $script:Start -or ((Get-Date) - $script:StartAt).TotalMinutes -gt 30) {
    $l = if ($Test) { @(Get-Content (Join-Path $Dir 'fake-installed.txt') -ErrorAction SilentlyContinue | ForEach-Object { $n, $i = $_ -split '\|'; @{ Name=$n; AppID=$i } }) } else { @(Get-StartApps) }
    $script:Start = @($l | Where-Object { $_.Name -and $_.Name -notmatch $NotSmart -and $_.AppID -notmatch '^https?:|["\r\n]' }); $script:StartAt = Get-Date
  }
  $script:Start
}
$Kinds = @{ picture=@('.jpg','.jpeg','.png','.gif','.webp','.bmp','.heic'); video=@('.mp4','.mov','.mkv','.webm','.avi'); audio=@('.mp3','.wav','.flac','.m4a','.ogg'); pdf=@('.pdf'); document=@('.pdf','.docx','.doc','.txt','.rtf','.odt','.md','.xlsx','.xls','.csv','.pptx','.ppt'); any=@() }
# Only plain files open by themselves. Anything that could run, such as a program or script, is shown in its folder instead.
$Safe = $Kinds.picture + $Kinds.video + $Kinds.audio + $Kinds.document + @('.blend','.rbxl','.rbxlx','.stl','.3mf','.psd','.zip')
$Pages = @{ settings=''; display='display'; sound='sound'; bluetooth='bluetooth'; wifi='network-wifi'; network='network'; background='personalization-background'; colours='colors'; themes='themes'; 'night light'='nightlight'; notifications='notifications'; power='powersleep'; storage='storagesense'; mouse='mousetouchpad'; keyboard='typing'; printers='printers'; updates='windowsupdate'; 'default apps'='defaultapps'; apps='appsfeatures'; startup='startupapps'; time='dateandtime'; language='regionlanguage'; privacy='privacy'; gaming='gaming-gamebar'; 'game mode'='gaming-gamemode'; taskbar='taskbar'; 'lock screen'='lockscreen'; accessibility='easeofaccess-display'; about='about'; vpn='network-vpn'; camera='privacy-webcam'; microphone='privacy-microphone' }
function Test-TextBox {
  # Typing somewhere that is not a text box can trigger shortcuts, and some shortcuts delete things.
  $no = 'Click in a text box on your PC first.'; $sel = 'Some text is selected, and typing would replace it. Click once in the box first.'
  try {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
    $look = ''
    for ($try = 0; $try -lt 3; $try++) {   # browsers only describe their page after being asked once
      if ($try) { Start-Sleep -Milliseconds 350 }
      $w = [PCR.Wnd]::Box(); if ($w[0] -eq '0') { return $no }
      $pn = (Get-Process -Id ([int]$w[0])).ProcessName
      if ($pn -match '^(cmd|powershell|powershell_ise|pwsh|WindowsTerminal|conhost|OpenConsole|wsl|bash|mintty|putty|regedit|mmc|explorer|Taskmgr)$') { return "I don't type into that kind of window." }
      if ($w[2] -eq 'password') { return 'I leave password boxes to you.' }; if ($w[2] -eq 'ok') { return '' }; if ($w[2] -eq 'selected') { return $sel }
      # It is a text box, but it won't say what is selected. The right arrow steps past any selection without changing it.
      if ($w[2] -eq 'unsure') { [PCR.In]::Key(0x27); Start-Sleep -Milliseconds 80; return '' }; if ($w[2] -eq 'readonly') { return $no }
      $f = [Windows.Automation.AutomationElement]::FocusedElement; if (-not $f -or $f.Current.ProcessId -ne [int]$w[0]) { $look = "$pn focus is elsewhere"; continue }; if ($f.Current.IsPassword) { return 'I leave password boxes to you.' }
      $o = $null; $t = $null; $v = $f.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern, [ref]$o); $hasText = $f.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern, [ref]$t)
      $k = $f.Current.ControlType.ProgrammaticName; $look = "$pn $k value=$v text=$hasText class=$($w[1])"
      # Rich boxes on web pages have no simple value, but they do say whether they can be edited.
      $can = if ($v) { -not $o.Current.IsReadOnly } elseif ($hasText) { $a = $t.DocumentRange.GetAttributeValue([Windows.Automation.TextPattern]::IsReadOnlyAttribute); $a -is [bool] -and -not $a } else { $false }
      if (-not $can -or $k -notmatch 'Edit|Document|ComboBox|Group') { $look += " can=$can"; continue }
      if ($hasText) { foreach ($r in @($t.GetSelection())) { if ($r.GetText(2)) { return $sel } } }
      return ''
    }
    Log "text box check: $look"; return $no
  } catch { Log "text box check: $_"; return 'I could not tell if a text box is ready, so I did not type.' }
}
function Invoke-Smart($b) {
  if (-not (Test-Path $ScreenFile)) { throw 'Allow screen viewing on that PC first, with "5 - Set trackpad PIN".' }
  $n = ([string]$b.name).Trim(); $how = [string]$b.how
  switch ([string]$b.do) {
    'apps' { return @{ apps=[object[]]@(Get-Installed | ForEach-Object { @{ id=[string]$_.AppID; name=[string]$_.Name } }) } }
    'app' {
      $a = @(Get-Installed | Where-Object { $_.AppID -ceq $n })[0]; if (-not $a) { throw 'I can not find that app.' }
      if ($Test) { Log "TEST smart app $($a.Name)" } else { Start-Process explorer.exe ('"shell:AppsFolder\' + $a.AppID + '"') }; return @{ say="Opened $($a.Name)." }
    }
    'find' {
      if (-not ('PCR.Wnd' -as [type])) { Add-Type -TypeDefinition $WndCode }
      $ext = $Kinds[$how]; if ($null -eq $ext) { $ext = @() }
      $roots = @(if ($b.place) { Get-Place ([string]$b.place) } else { foreach ($x in 'desktop','documents','downloads','pictures','videos','music') { Get-Place $x } }) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
      $want = @($n -split '\s+' | Where-Object { $_ } | Select-Object -First 8)
      $hits = @([PCR.Wnd]::Find([string[]]@($roots), [string[]]$want, [string[]]$ext, 2500, 3000) | ForEach-Object { $t, $f = $_ -split "`t", 2; [pscustomobject]@{ T=[long]$t; F=$f; L=[IO.Path]::GetFileName($f).Length } })
      $hits = @(if ($b.latest) { $hits | Sort-Object T -Descending } else { $hits | Sort-Object L, @{ Expression='T'; Descending=$true } }) | Select-Object -First 5
      $script:Found = @{}; $k = 0
      return @{ files=[object[]]@($hits | ForEach-Object { $k++; $id = "f$k-$([Math]::Abs($_.F.GetHashCode()))"; $script:Found[$id] = $_.F; @{ id=$id; name=[IO.Path]::GetFileName($_.F); folder=[IO.Path]::GetFileName([IO.Path]::GetDirectoryName($_.F)) } }) }
    }
    'file' {
      $f = $script:Found[$n]; if (-not $f -or -not (Test-Path -LiteralPath $f)) { throw 'Search for that file again.' }
      $leaf = [IO.Path]::GetFileName($f)
      if ($Safe -contains [IO.Path]::GetExtension($f).ToLower()) {
        if ($Test) { Log "TEST file $leaf" } else { $i = New-Object Diagnostics.ProcessStartInfo $f; $i.UseShellExecute = $true; [void][Diagnostics.Process]::Start($i) }; return @{ say="Opened $leaf." }
      }
      if ($Test) { Log "TEST show $leaf" } else { Start-Process explorer.exe ('/select,"' + $f + '"') }; return @{ say="$leaf could run something, so I only showed you where it is." }
    }
    'folder' {
      $d = Get-Place $n; if (-not (Test-Path -LiteralPath $d)) { throw "That folder isn't there." }
      if ($Test) { Log "TEST folder $n" } else { Start-Process explorer.exe ('"' + $d + '"') }; return @{ say="Opened $n." }
    }
    'newfolder' {
      if (-not $n) { throw 'What should the folder be called?' }
      $d = Join-Path (Get-Place $(if ($b.place) { [string]$b.place } else { 'documents' })) ((Get-SafeName $n) -replace '\.+$', '')
      if (Test-Path -LiteralPath $d) { throw 'There is already something with that name, so I left it alone.' }
      [void][IO.Directory]::CreateDirectory($d); return @{ say="Made a folder called $([IO.Path]::GetFileName($d))." }
    }
    'note' {
      $t = [string]$b.text; if ($t.Length -gt 5000) { throw 'That note is too long.' }
      $s = (Get-SafeName $(if ($n) { $n } else { "Note $(Get-Date -Format 'yyyy-MM-dd HH.mm')" })) -replace '\.txt$', ''
      $d = Get-Place $(if ($b.place) { [string]$b.place } else { 'documents' }); [void][IO.Directory]::CreateDirectory($d)
      # CreateNew fails if the name is taken, so an existing file can never be written over.
      for ($i = 1; $i -le 50; $i++) {
        $f = Join-Path $d "$s$(if ($i -gt 1) { " ($i)" }).txt"; if (Test-Path -LiteralPath $f) { continue }
        $o = [IO.File]::Open($f, 'CreateNew', 'Write'); try { $x = (New-Object Text.UTF8Encoding $true).GetPreamble() + [Text.Encoding]::UTF8.GetBytes(($t -replace '\r?\n', "`r`n")); $o.Write($x, 0, $x.Length) } finally { $o.Close() }
        if (-not $Test) { $i2 = New-Object Diagnostics.ProcessStartInfo $f; $i2.UseShellExecute = $true; [void][Diagnostics.Process]::Start($i2) }
        return @{ say="Made a note called $([IO.Path]::GetFileNameWithoutExtension($f))." }
      }
      throw 'There are too many notes with that name.'
    }
    'window' {
      if ('focus','minimize','maximize','left','right','top','bottom','center' -notcontains $how) { throw "I can't do that to a window." }
      if ($Test) { Log "TEST window $n $how"; return @{ ok=$true } }
      $r = Get-Running; if ($n -eq '*') { foreach ($a in $r.Values) { foreach ($h in $a.wins) { [PCR.Wnd]::Arrange($h, 'minimize') } }; return @{ ok=$true } }
      if (-not $r.Contains($n) -or -not $r[$n].wins.Count) { throw 'That app has no window open.' }
      [PCR.Wnd]::Arrange($r[$n].wins[0], $how); return @{ ok=$true }
    }
    'page' {
      if (-not $Pages.ContainsKey($n)) { throw "I don't know that settings page." }
      if ($Test) { Log "TEST page $n" } else { Start-Process "ms-settings:$($Pages[$n])" }; return @{ say=$(if ($n -eq 'settings') { 'Opened Settings.' } else { "Opened $n settings." }) }
    }
    'type' {
      $t = ([string]$b.text) -replace '[\x00-\x1f\x7f]', ' '; if (-not $t.Trim() -or $t.Length -gt 500) { throw 'I can type up to 500 letters.' }
      if ($Test) { $m = $(if (Test-Path (Join-Path $Dir 'fake-textbox.txt')) { '' } else { 'Click in a text box on your PC first.' }) } else { $m = Test-TextBox }
      if ($m) { throw $m }
      if ($Test) { Log "TEST type $($t.Length)" } else { [PCR.In]::Text($t) }; Tell 'PC Remote typed something for you.'; return @{ say='Typed it.' }
    }
  }
  throw "I can't do that."
}
# ---- Send to PC: a link opens, text goes on the clipboard, files are saved but never opened.
$InDir = Join-Path $DlDir 'From phone'; $script:Up = @{}; $script:UpDone = @{}; $MaxFile = 2gb
function Get-SafeName([string]$n) {
  $n = ($n -split '[\\/]')[-1] -replace '[\x00-\x1f\x7f<>:"|?*%]', '_'
  $n = $n.Trim(' ', '.'); if (-not $n) { $n = 'file' }
  $e = [IO.Path]::GetExtension($n); $b = [IO.Path]::GetFileNameWithoutExtension($n)
  if ($e.Length -gt 12) { $b = $n; $e = '' }
  if ($b -match '^(con|prn|aux|nul|com\d|lpt\d)(\.|$)') { $b = "_$b" }
  if ($b.Length -gt 80) { $b = $b.Substring(0, 80) }
  "$b$e"
}
function Get-FreePath([string]$n) {
  $e = [IO.Path]::GetExtension($n); $b = [IO.Path]::GetFileNameWithoutExtension($n); $f = Join-Path $InDir $n
  for ($i = 2; Test-Path -LiteralPath $f; $i++) { $f = Join-Path $InDir "$b ($i)$e" }
  $f
}
function Save-Part($id, $name, [long]$at, [long]$total, [byte[]]$b) {
  if ($id -notmatch '\A[0-9a-f]{16}\z' -or $total -lt 0 -or $at -lt 0 -or $at + $b.Length -gt $total) { throw 'Bad request' }
  if ($total -gt $MaxFile) { throw 'That file is too big. The limit is 2 GB.' }
  foreach ($k in @($script:Up.Keys)) { if (((Get-Date) - $script:Up[$k].T).TotalMinutes -gt 30) { Remove-Item -LiteralPath $script:Up[$k].F -Force -ErrorAction SilentlyContinue; $script:Up.Remove($k) } }
  if ($script:UpDone[$id]) { return @{ at=$total; done=$true; name=$script:UpDone[$id] } }
  if (-not $script:Up.ContainsKey($id)) {
    if ($at -ne 0) { throw 'The upload was interrupted. Try again.' }
    if ($script:Up.Count -ge 10) { throw 'Too many files at once. Wait for the others to finish.' }
    [void](New-Item -ItemType Directory -Force $InDir)
    try { $free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($InDir))).AvailableFreeSpace } catch { $free = [long]::MaxValue }
    if ($free -lt $total + 1gb) { throw 'That PC is nearly out of storage.' }
    $f = Join-Path $InDir ".$id.sending"; [IO.File]::WriteAllBytes($f, (New-Object byte[] 0))
    $script:Up[$id] = @{ F=$f; At=[long]0; Name=(Get-SafeName $name); T=(Get-Date) }
  }
  $u = $script:Up[$id]; $u.T = Get-Date
  # A part that is sent twice, after a dropped reply, is simply skipped.
  if ($at + $b.Length -le $u.At -and $b.Length) { return @{ at=$u.At } }
  if ($at -ne $u.At) { throw 'The upload was interrupted. Try again.' }
  $s = [IO.File]::Open($u.F, 'Append'); try { $s.Write($b, 0, $b.Length) } finally { $s.Close() }
  $u.At += $b.Length
  if ($u.At -lt $total) { return @{ at=$u.At } }
  $script:Up.Remove($id); $to = Get-FreePath $u.Name; [IO.File]::Move($u.F, $to)
  if ($script:UpDone.Count -gt 200) { $script:UpDone.Clear() }; $script:UpDone[$id] = Split-Path $to -Leaf
  Log 'saved a file from a phone'; Tell "Saved from a phone: $(Split-Path $to -Leaf)"
  return @{ at=$total; done=$true; name=(Split-Path $to -Leaf) }
}
function Receive-Text([string]$t, [bool]$copy) {
  $t = $t.Trim(); if (-not $t) { throw 'There is nothing to send.' }; if ($t.Length -gt 20000) { throw 'That text is too long.' }
  $links = [regex]::Matches($t, 'https?://[^\s"<>]+')
  if (-not $copy -and $links.Count -eq 1) {
    $u = $null; if (-not [Uri]::TryCreate($links[0].Value, [UriKind]::Absolute, [ref]$u) -or $u.Scheme -notin 'http','https') { throw 'That link does not look right.' }
    if ($Test) { Log "TEST link $($u.AbsoluteUri)" } else { Start-Process $u.AbsoluteUri; Log 'opened a link from a phone' }
    Tell 'Opened a link from a phone.'; return @{ say='Opened on your PC.' }
  }
  if ($Test) { Log 'TEST clipboard' } else { [Windows.Forms.Clipboard]::SetDataObject($t, $true, 5, 100) }
  Tell 'Text from a phone is ready to paste.'; return @{ say='Copied. Paste it on your PC with Ctrl+V.' }
}
# ---- Game downloads: Steam and Epic say what they are doing. Ubisoft doesn't, so watch how much it is saving.
$script:Loading = @(); $script:NextLoad = Get-Date; $script:SteamSeen = @{}; $script:Was = @{}; $script:Ubi = @{ B=[long]-1; T=(Get-Date); Hot=0; Cool=0; On=$false }
$SteamDir = if ($Test) { Join-Path $Dir 'steam' } else { (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath }
$EpicDir = if ($Test) { Join-Path $Dir 'epic' } else { Join-Path "$env:ProgramData" 'Epic\EpicGamesLauncher\Data\Manifests' }
function Get-SteamLoading {
  if (-not $SteamDir -or -not (Test-Path $SteamDir)) { return }
  $libs = @($SteamDir); $v = Join-Path $SteamDir 'steamapps/libraryfolders.vdf'
  if (Test-Path $v) { $libs += [regex]::Matches((Get-Content $v -Raw), '"path"\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' } }
  $done = @{}
  foreach ($l in $libs) { foreach ($f in @(Get-ChildItem (Join-Path $l 'steamapps') -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
    if ($done[$f.Name]) { continue }; $done[$f.Name] = 1
    $c = $script:SteamSeen[$f.FullName]
    if (-not $c -or $c.T -ne $f.LastWriteTimeUtc) {
      $t = ''; try { $t = [IO.File]::ReadAllText($f.FullName) } catch { continue }
      $st = 4; if ($t -match '"StateFlags"\s+"(\d+)"') { $st = [long]$Matches[1] }; $n = 'A Steam game'; if ($t -match '"name"\s+"([^"]+)"') { $n = $Matches[1] }
      $c = @{ T=$f.LastWriteTimeUtc; S=$st; N=$n }; $script:SteamSeen[$f.FullName] = $c
    }
    if ($c.S -band 1024) { @{ id="steam:$($f.Name)"; name=$c.N; from='Steam'; paused=[bool]($c.S -band 512) } }
  } }
}
function Get-EpicLoading {
  foreach ($f in @(Get-ChildItem (Join-Path $EpicDir 'Pending') -Filter '*.item' -File -ErrorAction SilentlyContinue)) {
    $n = 'An Epic game'; try { $j = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json; if ($j.DisplayName) { $n = [string]$j.DisplayName } } catch {}
    @{ id="epic:$($f.Name)"; name=$n; from='Epic'; paused=$false }
  }
}
function Get-UbisoftLoading {
  if ($Test) { if (Test-Path (Join-Path $Dir 'fake-ubisoft.txt')) { @{ id='ubisoft'; name='Ubisoft download'; from='Ubisoft'; paused=$false } }; return }
  if (-not $script:HasWnd) { return }
  $x = @(Get-Process -Name 'upc' -ErrorAction SilentlyContinue)[0]; $u = $script:Ubi; $b = [long]-1
  if ($x) { try { $b = [PCR.Wnd]::Written($x.Handle) } catch {} }
  $s = ((Get-Date) - $u.T).TotalSeconds
  if ($b -lt 0) { $u.On = $false; $u.Hot = 0 }
  elseif ($u.B -ge 0 -and $b -ge $u.B -and $s -gt 1) {
    $rate = ($b - $u.B) / $s
    if ($rate -gt 700kb) { $u.Hot++; $u.Cool = 0 } elseif ($rate -lt 60kb) { $u.Hot = 0; $u.Cool++ }
    if ($u.Hot -ge 3) { $u.On = $true }; if ($u.Cool -ge 9) { $u.On = $false }   # about 30 seconds busy, 90 seconds quiet
  }
  $u.B = $b; $u.T = Get-Date
  if ($u.On) { @{ id='ubisoft'; name='Ubisoft download'; from='Ubisoft'; paused=$false } }
}
function Get-BrowserLoading {
  foreach ($f in @(Get-ChildItem $DlDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.crdownload','.part','.opdownload' })) {
    # Left-over pieces of old downloads are not being written to, so nothing has them open.
    $busy = $Test; if (-not $Test) { try { ([IO.File]::Open($f.FullName, 'Open', 'Read', 'Read, Delete')).Close() } catch [IO.FileNotFoundException] {} catch { $busy = $true } }
    if ($busy) { @{ id="web:$($f.Name)"; name='Browser download'; from='Browser'; paused=$false } }
  }
}
function Watch-Games {
  if ((Get-Date) -lt $script:NextLoad) { return }
  $script:NextLoad = (Get-Date).AddSeconds($(if ($Test) { 1 } else { 10 }))
  $games = @(@(Get-SteamLoading) + @(Get-EpicLoading) + @(Get-UbisoftLoading) | Where-Object { $_ }); $now = @{}; foreach ($g in $games) { $now[$g.id] = 1 }
  foreach ($k in @($script:Was.Keys)) {
    if ($now[$k]) { continue }
    # A Steam game counts as finished only if Steam now says it is fully installed.
    if ($k -like 'steam:*') { $c = @($script:SteamSeen.GetEnumerator() | Where-Object { $_.Key -like "*$($k.Substring(6))" -and (Test-Path -LiteralPath $_.Key) } | Select-Object -First 1); if (-not $c.Count -or -not ($c[0].Value.S -band 4)) { continue } }
    if ($k -like 'epic:*' -and -not (Test-Path -LiteralPath (Join-Path $EpicDir $k.Substring(5)))) { continue }
    $script:Downloads++; Log 'a game download finished'
  }
  $script:Was = $now
  $script:Loading = @($games + @(Get-BrowserLoading) | Where-Object { $_ } | Select-Object -First 12)
}
# ---- Trackpad and keyboard. Off until a PIN is set on this PC.
$script:Token = ''; $script:TokenUntil = Get-Date; $script:Fails = 0; $script:LockedUntil = Get-Date; $script:LastInput = (Get-Date).AddDays(-1)
$PinFile = Join-Path $Dir 'pin.txt'
function Unlock([string]$pin) {
  if (-not (Test-Path $PinFile)) { return @{ error='Set a trackpad PIN on your PC first.' } }
  if ((Get-Date) -lt $script:LockedUntil) { return @{ error='Too many wrong tries. Wait 5 minutes.' } }
  $salt, $want = (Get-Content $PinFile -Raw).Trim() -split ':'
  $d = New-Object Security.Cryptography.Rfc2898DeriveBytes $pin, ([Convert]::FromBase64String($salt)), 60000
  if ([Convert]::ToBase64String($d.GetBytes(32)) -cne $want) {
    $script:Fails++
    if ($script:Fails -ge 5) { $script:Fails = 0; $script:LockedUntil = (Get-Date).AddMinutes(5) }
    return @{ error='Wrong PIN.' }
  }
  $script:Fails = 0
  $b = New-Object byte[] 24; $r = [Security.Cryptography.RandomNumberGenerator]::Create(); $r.GetBytes($b); $r.Dispose()
  $script:Token = [Convert]::ToBase64String($b); $script:TokenUntil = (Get-Date).AddMinutes(30)
  return @{ token=$script:Token }
}
$Keys = @{ enter=0x0D; back=0x08; esc=0x1B; tab=0x09; space=0x20; left=0x25; up=0x26; right=0x27; down=0x28 }
function Clamp($v, $m) { [int][Math]::Max(-$m, [Math]::Min($m, [double]$v)) }
function Do-Input($events) {
  $script:LastInput = Get-Date; $script:TokenUntil = (Get-Date).AddMinutes(30)
  foreach ($e in @($events | Select-Object -First 40)) {
    if ($Test) { Log "TEST input $($e.t)"; continue }
    switch ([string]$e.t) {
      'm' { [PCR.In]::Move((Clamp $e.x 2000), (Clamp $e.y 2000)) }
      'a' { [PCR.In]::To([double]$e.x, [double]$e.y) }
      's' { [PCR.In]::Scroll((Clamp $e.y 1200)) }
      'd' { [PCR.In]::Hold($true) }
      'u' { [PCR.In]::Hold($false) }
      'c' { [PCR.In]::Click(([string]$e.b -eq 'r')) }
      'k' { if ($Keys.ContainsKey([string]$e.k)) { [PCR.In]::Key($Keys[[string]$e.k]) } }
      'w' { $t = [string]$e.w; if ($t.Length -gt 500) { $t = $t.Substring(0, 500) }; [PCR.In]::Text(($t -replace '[\x00-\x1f]', ' ')) }
    }
  }
}
function Read-List($file, $prop) {
  $p = Join-Path $Dir $file
  if (-not (Test-Path $p)) { return }
  $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
  foreach ($x in $j.$prop) { if ($x) { $x } }
}
function Save-Groups($groups) {
  $json = ConvertTo-Json -InputObject @{ groups = [object[]]$groups } -Depth 6
  $p = Join-Path $Dir 'groups.json'
  [IO.File]::WriteAllText($p, $json, (New-Object Text.UTF8Encoding $false))
}
# Only these kinds of link: start a game, or go to a Discord channel.
$LinkOk = '^(steam://rungameid/\d+|uplay://launch/\d+/\d+|com\.epicgames\.launcher://apps/[\w%.-]+\?action=launch&silent=true|discord://-/channels/(\d+|@me)/\d+)$'
function Open-Item($a) {
  if ($Test) { Log "TEST open $($a.name)"; return }
  if ($a.type -eq 'web') {
    if ($a.target -notmatch '^https?://') { throw 'Not a web address' }
    Start-Process $a.target
  } elseif ($a.type -eq 'link') {
    if ($a.target -notmatch $LinkOk) { throw 'Not an allowed game or Discord link' }
    Start-Process $a.target
  } else {
    Start-Process explorer.exe ('"shell:AppsFolder\' + $a.target + '"')
  }
}
function Do-Action($name) {
  switch ($name) {
    'shutdown' { Tell 'Shutting down in 15 seconds. Right-click this icon to cancel.'; $script:Pending = @{ Kind='shutdown'; At=(Get-Date).AddSeconds(15) } }
    'restart'  { Tell 'Restarting in 15 seconds. Right-click this icon to cancel.'; $script:Pending = @{ Kind='restart';  At=(Get-Date).AddSeconds(15) } }
    'night'    { Tell 'Closing apps, then shutting down. Right-click this icon to cancel.'; Start-Night }
    'cancel'   { $script:Pending = $null; $script:Night = $null; $script:NightMsg = '' }
    'lock'     { if (-not $Test) { [void][PCR.Native]::LockWorkStation() } }
    'sleep'    { $script:Pending = @{ Kind='sleep'; At=(Get-Date).AddSeconds(2) } }
    'volup'    { if (-not $Test) { Press-Key 0xAF 3 } }
    'voldown'  { if (-not $Test) { Press-Key 0xAE 3 } }
    'mute'     { if (-not $Test) { Press-Key 0xAD } }
    'next'     { if (-not $Test) { Press-Key 0xB0 } }
    'prev'     { if (-not $Test) { Press-Key 0xB1 } }
    'playpause'{ if (-not $Test) { Press-Key 0xB3 } }
    default    { return $false }
  }
  Log "action $name"
  return $true
}
function Run-Pending {
  if (-not $script:Pending -or (Get-Date) -lt $script:Pending.At) { return }
  $k = $script:Pending.Kind; $script:Pending = $null
  Log "running $k"
  if ($Test) { return }
  # /t 0 without /f: Windows still warns about unsaved work instead of killing apps.
  if ($k -eq 'shutdown') { shutdown.exe /s /t 0 }
  if ($k -eq 'restart')  { shutdown.exe /r /t 0 }
  if ($k -eq 'sleep')    { [void][Windows.Forms.Application]::SetSuspendState('Suspend', $false, $false) }
}
function Send($s, [int]$code, $type, [string]$body) {
  $b = [Text.Encoding]::UTF8.GetBytes($body)
  $h = "HTTP/1.1 $code X`r`nContent-Type: $type; charset=utf-8`r`nContent-Length: $($b.Length)`r`n" +
       "Cache-Control: no-store`r`nX-Frame-Options: DENY`r`nReferrer-Policy: no-referrer`r`nX-Content-Type-Options: nosniff`r`nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data: blob:; media-src blob: data:; connect-src 'self'; manifest-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'`r`nConnection: close`r`n`r`n"
  $hb = [Text.Encoding]::ASCII.GetBytes($h)
  $s.Write($hb, 0, $hb.Length); $s.Write($b, 0, $b.Length); $s.Flush()
}
function Send-Json($s, $code, $obj) { Send $s $code 'application/json' (ConvertTo-Json -InputObject $obj -Depth 6 -Compress) }

function Handle($client) {
  $s = $client.GetStream(); $s.ReadTimeout = 2000; $s.WriteTimeout = 3000
  $ms = New-Object IO.MemoryStream; $buf = New-Object byte[] 4096; $end = -1
  while ($end -lt 0) {
    $n = $s.Read($buf, 0, $buf.Length); if ($n -le 0) { return }
    $ms.Write($buf, 0, $n)
    $txt = [Text.Encoding]::ASCII.GetString($ms.ToArray())
    $end = $txt.IndexOf("`r`n`r`n")
    if ($end -lt 0 -and $ms.Length -gt 16384) { return }
  }
  $lines = $txt.Substring(0, $end) -split "`r`n"
  $method, $path, $null = $lines[0] -split ' '
  $path = ($path -split '\?')[0]
  $hd = @{}
  foreach ($l in $lines[1..($lines.Length)]) { if ($l -match '^([^:]+):\s*(.*)$') { $hd[$Matches[1].ToLower()] = $Matches[2] } }
  $len = 0; [void][int]::TryParse([string]$hd['content-length'], [ref]$len)
  # Pieces of a file may be bigger, but only from a phone with the right key.
  $put = $method -eq 'POST' -and $path -eq '/api/put' -and [string]$hd['x-key'] -ceq $Key
  if ($len -lt 0 -or $len -gt $(if ($put) { 2200000 } else { 65536 })) { Send-Json $s 413 @{ error='Too big' }; return }
  if ($put) { $buf = New-Object byte[] 65536 }
  while ($ms.Length -lt $end + 4 + $len) {
    $n = $s.Read($buf, 0, $buf.Length); if ($n -le 0) { return }; $ms.Write($buf, 0, $n)
  }
  if ($method -eq 'GET' -and $path -eq '/') {
    Send $s 200 'text/html' ([IO.File]::ReadAllText((Join-Path $Dir 'page.html'))); return
  }
  if ($method -eq 'GET' -and $path -eq '/icon.png') {
    $b = [IO.File]::ReadAllBytes((Join-Path $Dir 'icon.png'))
    $hb = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 X`r`nContent-Type: image/png`r`nContent-Length: $($b.Length)`r`nConnection: close`r`n`r`n")
    $s.Write($hb, 0, $hb.Length); $s.Write($b, 0, $b.Length); $s.Flush(); return
  }
  if (-not $path.StartsWith('/api/')) { Send-Json $s 404 @{ error='Not found' }; return }
  if ($method -eq 'POST' -and $path -eq '/api/pair') {
    $c = ''; try { $c = [string]([Text.Encoding]::UTF8.GetString($ms.ToArray(), $end + 4, $len) | ConvertFrom-Json).code } catch {}
    if (Use-PairCode $c) { Log 'added to a PC Remote server'; Tell 'This PC was added to PC Remote.'; Send-Json $s 200 @{ key=$Key; name=[Environment]::MachineName } }
    else { Send-Json $s 403 @{ error='Wrong or expired code' } }
    return
  }
  if ([string]$hd['x-key'] -cne $Key) { Send-Json $s 401 @{ error='Wrong key' }; return }

  if ($script:Paused -and $method -eq 'POST' -and $path -notlike '/api/update*') { Send-Json $s 400 @{ error='Remote control is paused on that PC.' }; return }
  if ($put) {
    $script:LastInput = Get-Date
    try {
      $b = New-Object byte[] $len; [Array]::Copy($ms.GetBuffer(), $end + 4, $b, 0, $len)
      Send-Json $s 200 (Save-Part ([string]$hd['x-id']) ([Uri]::UnescapeDataString([string]$hd['x-name'])) ([long]$hd['x-at']) ([long]$hd['x-total']) $b)
    } catch { $m = [string]$_.Exception.Message; Log "file not saved: $m"; Send-Json $s 400 @{ error=$(if ($m -match '^(That|Too many|The upload)') { $m } else { 'That PC could not save the file.' }) } }
    return
  }
  $body = $null
  if ($len -gt 0) {
    try { $body = [Text.Encoding]::UTF8.GetString($ms.ToArray(), $end + 4, $len) | ConvertFrom-Json }
    catch { Send-Json $s 400 @{ error='Bad request' }; return }
  }
  $apps = @(Read-List 'apps.json' 'apps')

  if ($method -eq 'GET' -and $path -eq '/api/status') {
    $p = $null
    if ($script:Pending) { $p = @{ kind=$script:Pending.Kind; seconds=[int][Math]::Max(0, ($script:Pending.At - (Get-Date)).TotalSeconds) } }
    Send-Json $s 200 @{
      name = [Environment]::MachineName; pending = $p; volume = (Get-Vol); night = @{ busy=[bool]$script:Night; text=$script:NightMsg }
      paused = $script:Paused; screen = ((Test-Path $ScreenFile) -and ($Test -or $script:Eye)); version = $Version; updateFailed = $(try { [int](Get-Content (Join-Path $Dir 'update-failed.txt') -Raw -ErrorAction Stop) } catch { 0 })
      loading = [object[]]@($script:Loading | ForEach-Object { @{ name=$_.name; from=$_.from; paused=$_.paused } })
      downloads = $script:Downloads; pin = (Test-Path $PinFile)
      apps = [object[]]@($apps | ForEach-Object { @{ id=$_.id; name=$_.name } })
      groups = [object[]]@(Read-List 'groups.json' 'groups' | ForEach-Object { @{ id=$_.id; name=$_.name; apps=[object[]]@($_.apps) } })
    }; return
  }
  if ($method -eq 'POST' -and $path -eq '/api/action') {
    if ([string]$body.action -match '\Aclip:([a-z]{2,10})\z') { $h = Save-Clip $Matches[1]; Send-Json $s 200 @{ ok=$true; how=$h }; return }
    if (Do-Action ([string]$body.action)) { Send-Json $s 200 @{ ok=$true } } else { Send-Json $s 400 @{ error='Unknown action' } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/open') {
    try { Send-Json $s 200 @{ open=[object[]]@((Get-Running).Values | ForEach-Object { @{ id=$_.id; name=$_.name; hidden=$_.hidden } }) } }
    catch { Log "open list: $_"; Send-Json $s 400 @{ error='That PC could not list its open apps.' } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/do') {
    try { Send-Json $s 200 (Invoke-Smart $body) } catch { $m = [string]$_.Exception.Message; Log "smart $($body.do): $m"; Send-Json $s 400 @{ error=$(if ($m.Length -lt 130 -and $m -match "^(I |I'|That|There|Allow|Click|Some|Search|What)") { $m } else { 'That PC could not do it.' }) } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/close') {
    try { Send-Json $s 200 (Close-App ([string]$body.id) ($body.force -eq $true)) } catch { Log "close: $_"; Send-Json $s 400 @{ error=[string]$_.Exception.Message } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/out') {
    try { Use-Out $s $body } catch { Log "pc to phone: $_"; Send-Json $s 400 @{ error=$(if ("$($_.Exception.Message)" -match '^That ') { [string]$_.Exception.Message } else { 'That PC could not send it. Try again.' }) } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/send') {
    try { Send-Json $s 200 (Receive-Text ([string]$body.text) ($body.copy -eq $true)) } catch { Log "send: $_"; Send-Json $s 400 @{ error=$(if ("$($_.Exception.Message)" -match '^(That|There)') { [string]$_.Exception.Message } else { 'That PC could not take it. Try again.' }) } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/showfiles') {
    if (-not $Test) { [void](New-Item -ItemType Directory -Force $InDir); Start-Process explorer.exe ('"' + $InDir + '"') }; Send-Json $s 200 @{ ok=$true }; return
  }
  if ($method -eq 'POST' -and $path -eq '/api/updatecheck') {
    try { $l = Get-Latest ([bool]$body.fresh); Send-Json $s 200 @{ current=$Version; latest=[int]$l.version; available=([int]$l.version -gt $Version); notes=[object[]]@($l.notes) } }
    catch { Send-Json $s 400 @{ error='Could not check for updates.' } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/update') {
    try { $did = Get-Update; Send-Json $s 200 @{ say=$(if ($did) { 'Updating. This takes about 20 seconds.' } else { 'Already up to date.' }) } }
    catch { Log "update failed: $_"; Send-Json $s 400 @{ error="Update failed: $($_.Exception.Message)" } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/ui') {
    try { Send-Json $s 200 (Use-Ui $body) } catch { $m = [string]$_.Exception.Message; Log "ui $($body.do): $m"; Send-Json $s 400 @{ error=$(if ($m -match "^(I |Clicking)") { $m } else { 'That did not work on the PC.' }) } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/site') {
    try { Send-Json $s 200 (Open-Site ([string]$body.url) ([string]$body.how)) } catch { Log "site: $_"; Send-Json $s 400 @{ error='That PC could not open that site.' } }
    return
  }
  if ($method -eq 'POST' -and $path -in '/api/health','/api/reopen','/api/discord','/api/now','/api/storage','/api/call') {
    try { Send-Json $s 200 $(switch ($path) { '/api/health' { Get-Health $body } '/api/reopen' { Use-Reopen $body } '/api/now' { Get-Now $body } '/api/storage' { Use-Storage $body } '/api/call' { Get-Call } default { Use-Discord $body } }) } catch { $m = [string]$_.Exception.Message; Log "${path}: $m"; Send-Json $s 400 @{ error=$(if ($m -match '^That ') { $m } else { 'That did not work on the PC.' }) } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/sound') {
    try { Send-Json $s 200 (Use-Sound $body) } catch { $m = [string]$_.Exception.Message; Log "sound: $m"; Send-Json $s 400 @{ error=$(if ($m -match '^(That|Those|Windows)') { $m } else { 'That PC could not change the sound.' }) } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/jarvis') {
    try { Send-Json $s 200 (Use-Jarvis $body) } catch { $m = [string]$_.Exception.Message; Log "jarvis: $m"; Send-Json $s 400 @{ error=$(if ($m -match '^(Update|The update|That did)') { $m } else { 'That PC could not do it. Check its internet, then try again.' }) } }
    return
  }
  if ($method -eq 'POST' -and $path -eq '/api/play') {
    # Only YouTube, YouTube Music, Stremio and Google search pages.
    $u = [string]$body.url
    if ($u -notmatch '\Ahttps://music\.youtube\.com/(watch\?(v=[A-Za-z0-9_-]{11}&list=RDAMVM[A-Za-z0-9_-]{11}|list=[A-Za-z0-9_-]{10,80})|search\?q=[A-Za-z0-9_%+.-]{1,400})\z' -and $u -notmatch '\Ahttps://www\.youtube\.com/(watch\?v=[A-Za-z0-9_-]{11}(&list=UU[A-Za-z0-9_-]{22})?|results\?search_query=[A-Za-z0-9_%+.-]{1,400})\z' -and $u -notmatch '\Ahttps://www\.google\.com/search\?q=[A-Za-z0-9_%+.-]{1,400}\z' -and $u -notmatch '\Astremio:///(detail/(movie|series)/tt[0-9]{5,10}(/tt[0-9]{5,10}(:[0-9]{1,3}:[0-9]{1,4})?)?|search\?search=[A-Za-z0-9_%.-]{1,400})\z') { Send-Json $s 400 @{ error='Not an allowed link' }; return }
    if ($Test) { Log "TEST play $u" } else { Start-Process $u; Log 'opened music or Stremio' }
    Send-Json $s 200 @{ ok=$true }; return
  }
  if ($method -eq 'POST' -and $path -eq '/api/volume') {
    $n = 0.0; if ($null -eq $body.level -or -not [double]::TryParse([string]$body.level, [ref]$n)) { Send-Json $s 400 @{ error='Which volume?' }; return }
    $v = Clamp $n 100; if ($v -lt 0) { $v = 0 }
    if ($Test) { $script:TestVol = $v } else { try { [PCR.Vol]::Set($v) } catch { Send-Json $s 400 @{ error='That PC has no speakers or headphones connected.' }; return } }
    Send-Json $s 200 @{ ok=$true }; return
  }
  if ($method -eq 'POST' -and $path -eq '/api/unlock') {
    $r = Unlock ([string]$body.pin); if ($r.token) { Tell 'The trackpad is being used from a phone.' }
    Send-Json $s $(if ($r.error) { 400 } else { 200 }) $r; return
  }
  if ($method -eq 'POST' -and $path -eq '/api/input') {
    if (-not $script:Token -or [string]$body.token -cne $script:Token -or (Get-Date) -gt $script:TokenUntil) { Send-Json $s 400 @{ error='Enter your PIN again.' }; return }
    Do-Input $body.ev; Send-Json $s 200 @{ ok=$true }; return
  }
  if ($method -eq 'POST' -and $path -eq '/api/screen') {
    if (-not $script:Token -or [string]$body.token -cne $script:Token -or (Get-Date) -gt $script:TokenUntil) { Send-Json $s 400 @{ error='Enter your PIN again.' }; return }
    if (-not (Test-Path $ScreenFile)) { Send-Json $s 400 @{ error='Screen viewing is off on that PC.' }; return }
    if (((Get-Date) - $script:Watched).TotalSeconds -gt 30) { Tell 'Your screen is being viewed from a phone.'; Log 'screen viewed' }
    $script:Watched = Get-Date; $script:LastInput = Get-Date; $script:TokenUntil = (Get-Date).AddMinutes(30)
    if ($Test) { $id = 1; $b = [IO.File]::ReadAllBytes((Join-Path $Dir 'test.jpg')) }
    else {
      [PCR.Eye]::Want([int]$body.w, [int]$body.q)
      for ($i = 0; $i -lt 12 -and -not [PCR.Eye]::Jpg -and -not [PCR.Eye]::Err; $i++) { Start-Sleep -Milliseconds 25 }
      if ([PCR.Eye]::Err) { Send-Json $s 400 @{ error='Windows is hiding the screen right now, like on the lock screen or a permission box.' }; return }
      $id = [PCR.Eye]::Id; $b = [PCR.Eye]::Jpg
    }
    $code = '200 X'; if (-not $b -or $id -eq [int]$body.since) { $code = '204 X'; $b = New-Object byte[] 0 }
    $hb = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $code`r`nContent-Type: image/jpeg`r`nX-Frame: $id`r`nCache-Control: no-store`r`nContent-Length: $($b.Length)`r`nConnection: close`r`n`r`n")
    $s.Write($hb, 0, $hb.Length); if ($b.Length) { $s.Write($b, 0, $b.Length) }; $s.Flush(); return
  }
  if ($method -eq 'POST' -and $path -eq '/api/icon') {
    $a = $apps | Where-Object { $_.id -ceq [string]$body.id } | Select-Object -First 1; $png = ''
    if ($a -and $a.type -eq 'app' -and $script:Eye) { try { $png = [PCR.Pic]::Get([string]$a.target, 96) } catch { Log "icon: $($a.name): $_" } }
    Send-Json $s 200 @{ png=$png }; return
  }
  if ($method -eq 'POST' -and $path -eq '/api/launch') {
    $opened = @(); $failed = @()
    foreach ($id in @($body.apps | Select-Object -Unique -First 20)) {
      $a = $apps | Where-Object { $_.id -ceq $id } | Select-Object -First 1
      if (-not $a) { $failed += 'An app not on the approved list'; continue }
      try { Open-Item $a; Log "opened $($a.name)"; $opened += $a.name } catch { Log "failed $($a.name): $_"; $failed += $a.name }
    }
    Send-Json $s 200 @{ opened=[object[]]$opened; failed=[object[]]$failed }; return
  }
  if ($method -eq 'POST' -and $path -eq '/api/groups') {
    $ok = @($apps | ForEach-Object { $_.id }); $out = @()
    foreach ($g in @($body.groups | Select-Object -First 30)) {
      if (-not $g) { continue }
      $nm = ([string]$g.name).Trim(); if (-not $nm) { continue }
      if ($nm.Length -gt 40) { $nm = $nm.Substring(0, 40) }
      $out += @{ id=[guid]::NewGuid().ToString('N'); name=$nm; apps=[object[]]@($g.apps | Where-Object { $ok -ccontains $_ }) }
    }
    Save-Groups $out; Send-Json $s 200 @{ ok=$true }; return
  }
  Send-Json $s 404 @{ error='Not found' }
}

$listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Any), $Port
try { $listener.Start() } catch { Log "Could not start (already running?): $_"; exit 1 }
Log "started on port $Port"
Start-Tray
if (-not $Test) { try { Start-Quiet; if (Test-Path $RpcFile) { Start-Rpc } } catch { Log "start: $_" } }
$waiting = New-Object Collections.ArrayList
while ($true) {
  try {
    while ($listener.Pending() -and $waiting.Count -lt 50) { [void]$waiting.Add(@{ C=$listener.AcceptTcpClient(); T=Get-Date }) }
    foreach ($w in @($waiting)) {
      # Browsers open spare idle connections; only read ones that have sent something.
      if ($w.C.Available -gt 0) {
        $waiting.Remove($w); $script:Client = $w.C; $script:Taken = $null; try { Handle $w.C } catch { Log "request error: $_"; try { Send-Json $w.C.GetStream() 500 @{ error='Something went wrong on that PC.' } } catch {} } finally { if ($script:Taken -ne $w.C) { $w.C.Close() } }
      } elseif (((Get-Date) - $w.T).TotalSeconds -gt 10) { $waiting.Remove($w); $w.C.Close() }
    }
    if (-not $Test) { [PCR.In]::LetGo() }
    Run-Tray; Run-Restart; Run-Night; Run-Pending; Watch-Downloads; Watch-Games; Watch-Jarvis; Watch-Site; Watch-Closed; Watch-Discord; Watch-Rpc
  } catch { Log "loop error: $_" }
  # Wait for the next request instead of sleeping, so nothing has to wait for the PC to wake up and look.
  $ms = $(if (((Get-Date) - $script:LastInput).TotalSeconds -lt 3) { 5 } else { 60 }); try { if ($waiting.Count) { [void]$waiting[$waiting.Count - 1].C.Client.Poll([Math]::Min($ms, 15) * 1000, 'SelectRead') } else { [void]$listener.Server.Poll($ms * 1000, 'SelectRead') } } catch { Start-Sleep -Milliseconds 20 }
}
