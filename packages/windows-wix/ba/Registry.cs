using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace WpmuBA
{
    /// <summary>One library as the build knew it (libs.json); Latest is what the registry answered at run time.</summary>
    internal sealed class Lib
    {
        public string Id, Title, Description, Version, Group, File, Latest, Skip;
        public string[] Requires = new string[0];
        public bool Required, DefaultOn;
        public string Name { get { return Id; } }
        public string OptVar { get { return "OPT_" + new string(Id.Select(c => char.IsLetterOrDigit(c) && c < 128 ? c : '_').ToArray()); } }
        public string Shown { get { return Title + " " + (Latest ?? Version); } }
    }

    /// <summary>A library that was fetched and verified into the staging folder.</summary>
    internal sealed class Staged
    {
        public string Id, Version, Path, Source;
    }

    internal sealed class GmcpkgResult
    {
        public int ExitCode;
        public bool TimedOut;
        public string Stdout = "", Stderr = "";
        public Dictionary<string, object> Json;
        public bool Ok { get { return ExitCode == 0 && Json != null && Json.ContainsKey("ok") && Json["ok"] is bool && (bool)Json["ok"]; } }
        public string ErrorCode { get { return Err("code"); } }
        public string ErrorMessage
        {
            get
            {
                var m = Err("message");
                if (!string.IsNullOrEmpty(m)) return m;
                if (TimedOut) return "gmcpkg did not answer in time";
                var s = (Stderr ?? "").Trim();
                if (s.Length == 0) s = (Stdout ?? "").Trim();
                return s.Length == 0 ? "gmcpkg exited with code " + ExitCode : s;
            }
        }
        private string Err(string k)
        {
            object e;
            if (Json != null && Json.TryGetValue("error", out e))
            {
                var d = e as Dictionary<string, object>;
                object v;
                if (d != null && d.TryGetValue(k, out v)) return v as string;
            }
            return null;
        }
    }

    /// <summary>The bundled gmcpkg.exe, run hidden. Everything the person sees is drawn by the setup window; this only returns its JSON.</summary>
    internal sealed class Gmcpkg
    {
        private readonly string exe, root, data;
        private readonly Action<string> log;
        private volatile Process current;
        private volatile bool cancelled;
        public string Registry { get; private set; }
        /// <summary>The client's release, x.y.z: a library may ask for one at least this new.</summary>
        public string ClientVersion { get; set; }

        public Gmcpkg(string exe, string root, string data, string registry, Action<string> log)
        {
            this.exe = exe; this.root = root; this.data = data; this.Registry = registry; this.log = log;
        }

        public void Cancel()
        {
            cancelled = true;
            try { var p = current; if (p != null && !p.HasExited) p.Kill(); } catch { }
        }
        public bool Cancelled { get { return cancelled; } }

        // the same host rules the Linux installer gives gmcpkg (installer.lua gmcpkg_args): what it offers is what the client accepts
        private string[] Common()
        {
            return new[] { "-data", data, "-root", root, "-platform", "waypointmu-client", "-platform-version", ClientVersion, "-lang", "lua,js,tf", "-contained", "lua,js", "-yes", "-run" };
        }

        private static string Quote(string a)
        {
            if (a.Length > 0 && a.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return a;
            return "\"" + a.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";
        }

        public GmcpkgResult Run(IEnumerable<string> args, int timeoutSeconds, bool common = true)
        {
            var all = args.ToList();
            if (common) all.AddRange(Common());
            var psi = new ProcessStartInfo(exe, string.Join(" ", all.Select(Quote)))
            {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, WorkingDirectory = Path.GetDirectoryName(exe)
            };
            var r = new GmcpkgResult();
            log("gmcpkg " + string.Join(" ", all.Where(a => a != root && a != data).Select(Quote)));
            using (var p = new Process { StartInfo = psi })
            {
                var so = new StringBuilder(); var se = new StringBuilder();
                p.OutputDataReceived += (s, e) => { if (e.Data != null) lock (so) so.AppendLine(e.Data); };
                p.ErrorDataReceived += (s, e) => { if (e.Data != null) lock (se) se.AppendLine(e.Data); };
                p.Start(); current = p;
                p.BeginOutputReadLine(); p.BeginErrorReadLine();
                if (!p.WaitForExit(timeoutSeconds * 1000)) { r.TimedOut = true; try { p.Kill(); } catch { } p.WaitForExit(); }
                else p.WaitForExit();
                current = null;
                r.ExitCode = r.TimedOut ? -1 : p.ExitCode;
                lock (so) r.Stdout = so.ToString();
                lock (se) r.Stderr = se.ToString();
            }
            try
            {
                var t = r.Stdout.Trim();
                if (t.StartsWith("{")) r.Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue }.Deserialize<Dictionary<string, object>>(t);
            }
            catch { r.Json = null; }
            log("gmcpkg -> exit " + r.ExitCode + (r.Ok ? " ok" : " " + r.ErrorMessage));
            return r;
        }

        /// <summary>Adds the central registry as a trusted source of the staging folder and asks it what it holds (gmcpkg search -json).</summary>
        public Dictionary<string, string> Search(out string error, out Dictionary<string, string> skip)
        {
            error = null; skip = new Dictionary<string, string>();
            var add = Run(new[] { "source", "add", "main", Registry, "-trust", "-json" }, 60);
            if (!add.Ok) { error = add.ErrorMessage; return null; }
            var s = Run(new[] { "search", "-json" }, 60);
            if (!s.Ok) { error = s.ErrorMessage; return null; }
            var latest = new Dictionary<string, string>();
            var res = s.Json["result"] as Dictionary<string, object>;
            var items = res == null ? null : res["items"] as System.Collections.IEnumerable;
            if (items == null) { error = "the registry listed nothing"; return null; }
            foreach (Dictionary<string, object> it in items)
            {
                var id = it["id"] as string; var v = it.ContainsKey("latest") ? it["latest"] as string : null;
                if (id != null && id.StartsWith("c/waypointmu/") && v != null)
                {
                    latest[id.Substring(13)] = v;
                    // gmcpkg's own verdict for this host (platform, languages, sandbox, versions): fits=false, or targets that do not name the desktop client
                    object fits;
                    if (it.TryGetValue("fits", out fits) && fits is bool && !(bool)fits) skip[id.Substring(13)] = "the registry says it does not fit this program (platform, language or version)";
                    else
                    {
                        object tg; bool any = false, client = false;
                        if (it.TryGetValue("targets", out tg) && tg is System.Collections.IEnumerable)
                            foreach (object t in (System.Collections.IEnumerable)tg)
                            {
                                var td = t as Dictionary<string, object>; any = true;
                                if (td != null && td.ContainsKey("platform") && (td["platform"] as string) == "waypointmu-client") client = true;
                            }
                        if (any && !client) skip[id.Substring(13)] = "not for this program (it targets other programs only)";
                    }
                }
            }
            return latest;
        }

        /// <summary>gmcpkg install, into the staging folder only (-no-activate): returns what it put there, dependencies included.</summary>
        public List<Staged> Install(string name, out GmcpkgResult res)
        {
            res = Run(new[] { "install", "c/waypointmu/" + name, "-no-activate", "-json" }, 240);
            if (!res.Ok) return null;
            var list = new List<Staged>();
            foreach (Dictionary<string, object> it in (System.Collections.IEnumerable)res.Json["result"])
            {
                var id = (it["id"] as string ?? "").Replace("c/waypointmu/", "");
                var dir = (it["dir"] as string ?? "").Replace('/', '\\');
                list.Add(new Staged { Id = id, Version = it["version"] as string, Path = Path.Combine(data, dir, "package"), Source = "gmcpkg" });
            }
            return list;
        }

        public GmcpkgResult Verify(IEnumerable<string> files)
        {
            return Run(new[] { "verify", "-root", root }.Concat(files), 120, false);
        }

        /// <summary>For a library gmcpkg beta3 cannot resolve (it has no flag for the client's built-in cairn): the same signed file from the same registry, checked by gmcpkg verify.</summary>
        public Staged Download(Lib l, string dir, out string error)
        {
            error = null;
            var ver = l.Latest ?? l.Version;
            var url = Registry.TrimEnd('/') + "/packages/" + l.Id + "-" + ver + ".mudcpk";
            var dest = Path.Combine(dir, l.Id + "-" + ver + ".mudcpk");
            try
            {
                ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072 | (SecurityProtocolType)768 | SecurityProtocolType.Tls;
                var rq = (HttpWebRequest)WebRequest.Create(url);
                rq.Timeout = 60000; rq.ReadWriteTimeout = 60000; rq.UserAgent = "WayPointMU-Setup";
                using (var rs = rq.GetResponse())
                using (var s = rs.GetResponseStream())
                using (var f = File.Create(dest)) s.CopyTo(f);
            }
            catch (Exception e) { error = "could not download " + url + ": " + e.Message; return null; }
            var v = Verify(new[] { dest });
            if (v.ExitCode != 0) { error = "the signature of " + l.Id + " " + ver + " did not verify: " + v.ErrorMessage; try { File.Delete(dest); } catch { } return null; }
            return new Staged { Id = l.Id, Version = ver, Path = dest, Source = "registry file, verified" };
        }
    }
}
