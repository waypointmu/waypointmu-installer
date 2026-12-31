using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using WixToolset.BootstrapperApplicationApi;

namespace WpmuBA
{
    /// <summary>
    /// The managed bootstrapper application. It owns the whole setup flow, windowed or not (the same code runs for
    /// /quiet, /passive and the full window): read the library list from the registry through the bundled gmcpkg,
    /// let the person choose (or take OPT_* from the command line), fetch and verify the chosen libraries into a
    /// staging folder, put them in the data folder's libs\ (where the client installs them at its first start, the
    /// way the Linux installer hands its staged files over), then let Burn install the client. Any failure after the
    /// libraries were put there removes them again, so there is no half install.
    /// </summary>
    internal sealed class SetupApp : BootstrapperApplication
    {
        private IEngine eng;
        private IBootstrapperCommand cmd;
        private MainForm form;
        private Display display;
        private LaunchAction action;
        private string baDir, registryUrl, clientVersion = "0.1.0", stageRoot, dataDir, libsDir, logNote = "";
        private List<Lib> libs = new List<Lib>();
        private Gmcpkg gm;
        private volatile bool discoveryDone, registryOk, detectDone, clientPresent, cancelled, applying, finished;
        private string registryError;
        private readonly HashSet<string> user = new HashSet<string>();   // optional libraries the person ticked
        private bool libsEnabled = true, forceFail;
        private readonly List<Staged> staged = new List<Staged>();
        private readonly List<string> addedFiles = new List<string>();
        private int exitCode;
        private string failure;
        private readonly ManualResetEvent quit = new ManualResetEvent(false);
        private volatile int libsPercent;           // 0..100 of the library part
        private bool hasLibsPart;

        // ----------------------------------------------------------------- wiring to the form
        internal IEngine Engine { get { return eng; } }
        internal List<Lib> Libs { get { return libs; } }
        internal bool DiscoveryDone { get { return discoveryDone; } }
        internal bool RegistryOk { get { return registryOk; } }
        internal string RegistryError { get { return registryError; } }
        internal string RegistryUrl { get { return registryUrl; } }
        internal bool ClientPresent { get { return clientPresent; } }
        internal LaunchAction Action { get { return action; } }
        internal bool LibsEnabled { get { return libsEnabled; } }
        internal HashSet<string> UserSelection { get { return user; } }
        internal string BaDir { get { return baDir; } }
        internal string DataDir { get { return dataDir; } }
        internal string LogPath { get { try { return eng.GetVariableString("WixBundleLog"); } catch { return ""; } } }
        internal string Version { get { try { return eng.GetVariableString("WixBundleVersion"); } catch { return ""; } } }

        internal void Log(string m)
        {
            try { eng.Log(LogLevel.Standard, "[WpmuBA] " + m); } catch { }
        }

        // ----------------------------------------------------------------- start
        protected override void OnCreate(CreateEventArgs args)
        {
            base.OnCreate(args);
            eng = args.Engine; cmd = args.Command;
        }

        protected override void Run()
        {
            baDir = Path.GetDirectoryName(System.Reflection.Assembly.GetExecutingAssembly().Location);
            display = cmd.Display; action = cmd.Action;
            Log("start: action " + action + ", display " + display + ", command line '" + Redact(cmd.CommandLine) + "'");
            dataDir = Environment.GetEnvironmentVariable("WPMU_HOME");
            if (string.IsNullOrEmpty(dataDir)) dataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "WaypointMU");
            libsDir = Path.Combine(dataDir, "libs");
            try { LoadLibs(); } catch (Exception e) { Log("libs.json: " + e.Message); libs.Clear(); }
            ReadVariables();
            stageRoot = Path.Combine(Path.GetTempPath(), "wpmu-setup-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(Path.Combine(stageRoot, "files"));
            gm = new Gmcpkg(Path.Combine(baDir, "gmcpkg.exe"), Path.Combine(baDir, "gmcp-root-1.json"), Path.Combine(stageRoot, "data"), registryUrl, Log) { ClientVersion = clientVersion };
            bool wantsLibs = libsEnabled && (action == LaunchAction.Install || action == LaunchAction.Repair || action == LaunchAction.Modify || action == LaunchAction.Unknown);
            if (!wantsLibs) discoveryDone = true;

            if (!eng.EvaluateCondition("VersionNT64 AND VersionNT >= v10.0"))
            {
                Log("this Windows is older than 10 or not 64-bit");
                if (display >= Display.Passive) MessageBox.Show("WayPointMU needs 64-bit Windows 10 or later.", "WayPointMU Setup");
                exitCode = 1603; eng.Quit(exitCode); return;
            }
            if (display >= Display.Passive)
            {
                var ready = new ManualResetEvent(false);
                var ui = new Thread(() =>
                {
                    try
                    {
                        Application.EnableVisualStyles();
                        Application.SetCompatibleTextRenderingDefault(false);
                        form = new MainForm(this);
                        form.FormClosed += (s, e) => { if (!finished) { cancelled = true; if (gm != null) gm.Cancel(); } };
                        ready.Set();
                        Application.Run(form);
                    }
                    catch (Exception e) { Log("window: " + e); exitCode = 1603; ready.Set(); }
                });
                ui.SetApartmentState(ApartmentState.STA);
                ui.Start();
                ready.WaitOne();
                if (wantsLibs) Task.Run(new Action(Discover));
                eng.Detect();
                ui.Join();
            }
            else { if (wantsLibs) Task.Run(new Action(Discover)); eng.Detect(); quit.WaitOne(); }
            try { if (gm != null) gm.Cancel(); } catch { }
            try { Directory.Delete(stageRoot, true); } catch { }
            eng.Quit(exitCode);
        }

        private static string Redact(string s) { return s ?? ""; }

        private void LoadLibs()
        {
            var j = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            var root = j.Deserialize<Dictionary<string, object>>(File.ReadAllText(Path.Combine(baDir, "libs.json")));
            registryUrl = (string)root["registry"];
            clientVersion = (string)root["client_version"];
            foreach (Dictionary<string, object> o in (System.Collections.IEnumerable)root["libraries"])
            {
                libs.Add(new Lib
                {
                    Id = (string)o["id"], Title = (string)o["title"], Description = (string)o["description"], Version = (string)o["version"],
                    Group = (string)o["group"], File = (string)o["file"], Required = (bool)o["required"], DefaultOn = (bool)o["default_on"],
                    Requires = ((System.Collections.IEnumerable)o["requires"]).Cast<object>().Select(x => (string)x).ToArray()
                });
            }
        }

        private string Var(string name)
        {
            try { return eng.ContainsVariable(name) ? eng.GetVariableString(name) : null; } catch { return null; }
        }

        /// <summary>Burn leaves NAME=value words of the command line to the application: set them as variables (a value in quotes may hold spaces).</summary>
        private void ApplyCommandLine()
        {
            var line = cmd.CommandLine ?? "";
            var words = new List<string>(); var sb = new StringBuilder(); bool q = false;
            foreach (char c in line)
            {
                if (c == '"') { q = !q; continue; }
                if (char.IsWhiteSpace(c) && !q) { if (sb.Length > 0) { words.Add(sb.ToString()); sb.Clear(); } continue; }
                sb.Append(c);
            }
            if (sb.Length > 0) words.Add(sb.ToString());
            foreach (var w in words)
            {
                int i = w.IndexOf('=');
                if (i <= 0 || w[0] == '/' || w[0] == '-') continue;
                var name = w.Substring(0, i); var val = w.Substring(i + 1);
                if (name == "InstallFolder" || name == "LIBS" || name == "LIBS_SOURCE" || name == "LIBS_FAILTEST" || name.StartsWith("OPT_"))
                {
                    try { eng.SetVariableString(name, val, false); Log("command line: " + name + "=" + val); } catch (Exception e) { Log("could not set " + name + ": " + e.Message); }
                }
            }
        }

        private void ReadVariables()
        {
            ApplyCommandLine();
            var src = Var("LIBS_SOURCE"); if (!string.IsNullOrWhiteSpace(src)) registryUrl = src.Trim();
            var l = Var("LIBS"); if (l != null && l.Trim() == "0") libsEnabled = false;
            var f = Var("LIBS_FAILTEST"); forceFail = f != null && f.Trim() == "1";
            foreach (var lib in libs.Where(x => !x.Required))
            {
                string v = Var(lib.OptVar);
                bool on = v != null ? v.Trim() != "0" && v.Trim() != "" : lib.DefaultOn;
                if (on) user.Add(lib.Id);
            }
            Log("registry " + registryUrl + "; libraries " + (libsEnabled ? "on" : "off") + "; chosen: " + string.Join(",", Selected().Select(x => x.Id)));
        }

        // ----------------------------------------------------------------- registry (gmcpkg search -json)
        private void Discover()
        {
            string err;
            Dictionary<string, string> skip;
            var latest = gm.Search(out err, out skip);
            if (latest == null) { registryOk = false; registryError = err; Log("the registry could not be read: " + err); }
            else
            {
                registryOk = true;
                foreach (var l in libs) { string v; if (latest.TryGetValue(l.Id, out v)) l.Latest = v; string why; if (skip.TryGetValue(l.Id, out why)) l.Skip = why; }
                var gone = libs.Where(x => x.Latest == null).Select(x => x.Id).ToList();
                if (gone.Count > 0) Log("not in the registry: " + string.Join(",", gone));
                var ours = new HashSet<string>(libs.Select(x => x.Id));
                var extra = latest.Keys.Where(k => !ours.Contains(k)).OrderBy(k => k).ToList();
                if (extra.Count > 0) Log("skipped: registry packages this installer does not offer (client built-ins or other programs): " + string.Join(", ", extra));
                foreach (var l in libs.Where(x => x.Skip != null)) Log("skipped: " + l.Id + " because " + l.Skip);
                foreach (var l in libs.Where(x => x.Skip == null && IsBlocked(x))) Log("skipped: " + l.Id + " because a package it needs cannot be installed here");
                Log("registry ok: " + string.Join(", ", libs.Where(x => x.Latest != null).Select(x => x.Id + " " + x.Latest)));
            }
            if (registryOk) LogDecisions();
            discoveryDone = true;
            Post(() => { if (form != null) form.DiscoveryFinished(); });
            TryAutoStart();
        }

        private void LogDecisions()
        {
            var sel = Selected();
            foreach (var l in sel)
            {
                if (l.Required) Log("selected: " + l.Id + " " + (l.Latest ?? l.Version) + " (always installed)");
                else if (user.Contains(l.Id)) Log("selected: " + l.Id + " " + (l.Latest ?? l.Version) + " (default: everything from WaypointMU)");
                else
                {
                    var by = sel.Where(x => x.Id != l.Id && Closure(new[] { x.Id }).Any(y => y.Id == l.Id)).Select(x => x.Id);
                    Log("pulled in: " + l.Id + " " + (l.Latest ?? l.Version) + " because " + string.Join(", ", by) + " needs it");
                }
            }
            foreach (var l in libs.Where(x => !x.Required && !user.Contains(x.Id) && !sel.Any(y => y.Id == x.Id) && !IsBlocked(x))) Log("skipped: " + l.Id + " because it was left out (OPT_ or LIBS)");
            Log("install order (dependencies first): " + string.Join(", ", sel.Select(x => x.Id)));
        }

        // ----------------------------------------------------------------- selection
        internal IEnumerable<Lib> Closure(IEnumerable<string> ids)
        {
            var byId = libs.ToDictionary(x => x.Id);
            var seen = new HashSet<string>(); var order = new List<Lib>();
            Action<string> visit = null;
            visit = id =>
            {
                Lib l; if (!byId.TryGetValue(id, out l) || !seen.Add(id)) return;
                foreach (var r in l.Requires) visit(r);
                order.Add(l);
            };
            foreach (var id in ids) visit(id);
            return order;
        }

        /// <summary>Everything that will be installed: the required libraries, the ticked ones and what they need, requirements first.</summary>
        internal List<Lib> Selected()
        {
            var list = Closure(libs.Where(x => x.Required).Select(x => x.Id).Concat(user).Distinct()).Where(x => !IsBlocked(x)).ToList();
            return list;
        }

        /// <summary>A package the registry says does not fit this program, or one that needs such a package: shown unticked with the reason, never installed.</summary>
        internal bool IsBlocked(Lib l)
        {
            return BlockedReason(l, 0) != null;
        }
        internal string BlockedReason(Lib l, int depth)
        {
            if (l.Skip != null) return l.Skip;
            if (depth > 20) return null;
            var byId = libs.ToDictionary(x => x.Id);
            foreach (var r in l.Requires)
            {
                Lib d; if (!byId.TryGetValue(r, out d)) continue;
                var why = BlockedReason(d, depth + 1);
                if (why != null) return "it needs " + d.Title + ", which cannot be installed here";
            }
            return null;
        }

        // ----------------------------------------------------------------- Burn events
        protected override void OnDetectPackageComplete(DetectPackageCompleteEventArgs e)
        {
            base.OnDetectPackageComplete(e);
            if (e.PackageId == "Client" && (e.State == PackageState.Present)) clientPresent = true;
        }

        protected override void OnDetectComplete(DetectCompleteEventArgs e)
        {
            base.OnDetectComplete(e);
            detectDone = true;
            Log("detect complete: client " + (clientPresent ? "installed" : "not installed") + ", status 0x" + e.Status.ToString("x"));
            if (e.Status < 0) { Fail("Setup could not examine this computer (0x" + e.Status.ToString("x") + ")."); return; }
            Post(() => { if (form != null) form.DetectFinished(); });
            TryAutoStart();
        }

        private int autoStarted;
        /// <summary>Quiet and passive runs, and uninstall from Add/Remove Programs, need no choice: go as soon as detect and the registry answer.</summary>
        private void TryAutoStart()
        {
            if (!detectDone || !discoveryDone) return;
            bool auto = display < Display.Full || action == LaunchAction.Uninstall || action == LaunchAction.UnsafeUninstall || action == LaunchAction.Repair;
            if (!auto) return;
            if (Interlocked.Exchange(ref autoStarted, 1) != 0) return;
            Post(() => Begin());
        }

        internal void Begin()
        {
            if (applying) return;
            applying = true;
            if (action == LaunchAction.Unknown || action == LaunchAction.Modify) action = LaunchAction.Install;
            Post(() => { if (form != null) form.ShowProgress(action); });
            bool doLibs = libsEnabled && registryOk && (action == LaunchAction.Install || action == LaunchAction.Repair);
            if (libsEnabled && !registryOk && (action == LaunchAction.Install))
            {
                logNote = "The library registry could not be reached (" + registryError + "). WayPointMU is installed without libraries; open the Package Manager in the client when you are online to add them.";
                Log(logNote);
            }
            hasLibsPart = doLibs;
            if (doLibs) Task.Run(new Action(StageAndPut)); else PlanNow();
        }

        internal void Cancel()
        {
            cancelled = true; if (gm != null) gm.Cancel();
            if (!applying) { exitCode = 1223; finish(); }
        }

        private void PlanNow()
        {
            if (cancelled) { Fail("Setup was cancelled."); return; }
            if (form != null)
            {
                string folder = null; form.Invoke(new Action(() => folder = form.InstallFolder));
                string def = ""; try { def = eng.FormatString("[InstallFolder]"); } catch { }
                if (!string.IsNullOrWhiteSpace(folder) && folder.Trim() != def) { eng.SetVariableString("InstallFolder", folder.Trim(), false); Log("install folder " + folder.Trim()); }
            }
            Log("plan " + action);
            try { eng.Plan(action); } catch (Exception ex) { Log("plan: " + ex); Fail("Setup could not plan the installation: " + ex.Message); }
        }

        protected override void OnPlanComplete(PlanCompleteEventArgs e)
        {
            base.OnPlanComplete(e);
            if (e.Status < 0) { Fail("Setup could not plan the installation (0x" + e.Status.ToString("x") + ")."); return; }
            try
            {
                IntPtr h = GetDesktopWindow();   // Burn refuses a null parent window, also for /quiet
                if (form != null) form.Invoke(new Action(() => h = form.Handle));
                eng.Apply(h);
            }
            catch (Exception ex) { Log("apply: " + ex); Fail("Setup could not start the installation: " + ex.Message); }
        }

        protected override void OnApplyBegin(ApplyBeginEventArgs e) { base.OnApplyBegin(e); }

        protected override void OnExecutePackageBegin(ExecutePackageBeginEventArgs e)
        {
            base.OnExecutePackageBegin(e);
            if (!e.ShouldExecute) return;
            string what = e.PackageId == "Client" ? "WayPointMU" : e.PackageId == "WebView2Runtime" ? "Microsoft Edge WebView2 Runtime" : e.PackageId;
            string verb = e.Action == ActionState.Uninstall ? "Removing " : e.Action == ActionState.Repair ? "Repairing " : "Installing ";
            Status(verb + what + "...");
        }

        protected override void OnCacheAcquireBegin(CacheAcquireBeginEventArgs e) { base.OnCacheAcquireBegin(e); Status("Preparing the setup files..."); }

        protected override void OnProgress(ProgressEventArgs e)
        {
            base.OnProgress(e);
            Overall(e.OverallPercentage);
            e.Cancel = e.Cancel || cancelled;
        }

        protected override void OnExecuteProgress(ExecuteProgressEventArgs e)
        {
            base.OnExecuteProgress(e);
            Overall(e.OverallPercentage);
            e.Cancel = e.Cancel || cancelled;
        }

        private void Overall(int burnPct)
        {
            // libraries are the first half of an install that has them, Burn's packages the rest
            int total = hasLibsPart ? 50 + burnPct / 2 : burnPct;
            Post(() => { if (form != null) form.SetOverall(total); });
        }

        protected override void OnError(WixToolset.BootstrapperApplicationApi.ErrorEventArgs e)
        {
            base.OnError(e);
            Log("error " + e.ErrorCode + " " + e.PackageId + ": " + e.ErrorMessage);
            if (!string.IsNullOrEmpty(e.ErrorMessage)) failure = e.ErrorMessage;
        }

        protected override void OnApplyComplete(ApplyCompleteEventArgs e)
        {
            base.OnApplyComplete(e);
            bool ok = e.Status >= 0;
            Log("apply complete: status 0x" + e.Status.ToString("x") + ", restart " + e.Restart);
            if (ok && (action == LaunchAction.Uninstall || action == LaunchAction.UnsafeUninstall)) RemoveLibs();
            if (!ok)
            {
                RollbackLibs();
                if (cancelled) failure = "Setup was cancelled. Nothing was installed.";
                else if (string.IsNullOrEmpty(failure)) failure = "The installation failed (0x" + e.Status.ToString("x") + "). Everything this setup added was removed again.";
                else failure += "\r\nEverything this setup added was removed again.";
                exitCode = e.Status == unchecked((int)0x800704C7) ? 1223 : (e.Status != 0 ? e.Status : 1603);
            }
            else if (e.Restart != ApplyRestart.None) { }
            Post(() => { if (form != null) form.ShowDone(ok, ok ? SuccessText() : failure); else { finished = true; quit.Set(); } });
            if (form == null) { finished = true; quit.Set(); }
        }

        private string SuccessText()
        {
            var sb = new StringBuilder();
            if (action == LaunchAction.Uninstall || action == LaunchAction.UnsafeUninstall)
                return "WayPointMU was removed. Your worlds and settings in " + dataDir + " were kept.";
            sb.Append("WayPointMU is installed. Start it from the Start menu or the desktop shortcut.");
            if (staged.Count > 0)
            {
                sb.Append("\r\n\r\nLibraries put in " + libsDir + " (the client installs them when it first starts):\r\n");
                foreach (var s in staged) sb.Append("  " + s.Id + " " + s.Version + "\r\n");
            }
            if (logNote != "") sb.Append("\r\n" + logNote);
            sb.Append("\r\nYour worlds and settings in " + dataDir + " are never removed by setup.");
            return sb.ToString();
        }

        protected override void OnShutdown(ShutdownEventArgs e) { base.OnShutdown(e); }

        // ----------------------------------------------------------------- libraries: gmcpkg into staging, then libs\
        private void StageAndPut()
        {
            try
            {
                var plan = Selected();
                Post(() => { if (form != null) form.SetLibRows(plan); });
                Status("Fetching the libraries from the registry...");
                var files = Path.Combine(stageRoot, "files");
                var got = new Dictionary<string, Staged>();
                int n = 0;
                foreach (var lib in plan)
                {
                    if (cancelled) throw new Exception("Setup was cancelled.");
                    n++;
                    if (got.ContainsKey(lib.Id)) { Row(lib.Id, "installed with another library", got[lib.Id].Version); continue; }
                    Row(lib.Id, "downloading and checking...", lib.Latest ?? lib.Version);
                    Status("Fetching " + lib.Title + " (" + n + " of " + plan.Count + ")...");
                    GmcpkgResult res;
                    var list = gm.Install(lib.Id, out res);
                    if (list != null)
                    {
                        foreach (var s in list) { if (!got.ContainsKey(s.Id)) got[s.Id] = s; Row(s.Id, "downloaded, signature checked", s.Version); }
                    }
                    else if (res.ErrorCode == "abi_mismatch" || (res.ErrorMessage ?? "").Contains("this host does not have"))
                    {
                        // gmcpkg's command line cannot yet state that the client has cairn built in; take the same signed file directly and let gmcpkg verify it
                        string err; var s = gm.Download(lib, files, out err);
                        if (s == null) throw new Exception(lib.Title + ": " + err);
                        got[s.Id] = s; Row(s.Id, "downloaded, signature checked", s.Version);
                    }
                    else throw new Exception(lib.Title + ": " + res.ErrorMessage);
                    libsPercent = n * 100 / plan.Count;
                    Post(() => { if (form != null) form.SetOverall(libsPercent / 2); });
                }
                if (forceFail) throw new Exception("A failure was forced for testing (LIBS_FAILTEST=1).");
                Status("Checking the signatures...");
                var v = gm.Verify(got.Values.Select(x => x.Path));
                if (v.ExitCode != 0) throw new Exception("A library failed its signature check: " + v.ErrorMessage);
                foreach (var s in got.Values) { Row(s.Id, "verified", s.Version); staged.Add(s); }
                Put();
                Post(() => { if (form != null) form.SetOverall(50); });
            }
            catch (Exception e)
            {
                Log("libraries failed: " + e.Message);
                RollbackLibs();
                staged.Clear();
                Fail(cancelled ? "Setup was cancelled. Nothing was installed." : "The libraries could not be installed, so nothing was installed.\r\n\r\n" + e.Message +
                    "\r\n\r\nCheck the connection and run setup again, or run it with LIBS=0 to install WayPointMU without libraries.");
                return;
            }
            PlanNow();
        }

        private string RecordFile { get { return Path.Combine(libsDir, "wpmu-setup-libs.txt"); } }

        private void Put()
        {
            Directory.CreateDirectory(libsDir);
            recordBefore = File.Exists(RecordFile) ? File.ReadAllLines(RecordFile) : null;
            recordTouched = true;
            var record = new HashSet<string>(recordBefore != null ? recordBefore.Where(x => x.Trim() != "") : new string[0]);
            foreach (var s in staged)
            {
                var name = s.Id + "-" + s.Version + ".mudcpk";
                var dest = Path.Combine(libsDir, name);
                if (!File.Exists(dest)) addedFiles.Add(dest);
                File.Copy(s.Path, dest, true);
                record.Add(name);
                Log("put " + dest);
            }
            File.WriteAllLines(RecordFile, record.OrderBy(x => x).ToArray());
        }

        private string[] recordBefore;   // the record as it was before this run put anything (null: there was none)

        private void RollbackLibs()
        {
            foreach (var f in addedFiles) { try { File.Delete(f); Log("removed " + f); } catch { } }
            if (addedFiles.Count > 0 || recordTouched)
            {
                try
                {
                    if (recordBefore == null) { if (File.Exists(RecordFile)) File.Delete(RecordFile); }
                    else File.WriteAllLines(RecordFile, recordBefore);
                    if (Directory.Exists(libsDir) && !Directory.EnumerateFileSystemEntries(libsDir).Any()) Directory.Delete(libsDir);
                }
                catch { }
            }
            addedFiles.Clear(); recordTouched = false;
        }
        private bool recordTouched;

        private void RemoveLibs()
        {
            try
            {
                if (!File.Exists(RecordFile)) return;
                foreach (var name in File.ReadAllLines(RecordFile).Where(x => x.Trim() != ""))
                    try { File.Delete(Path.Combine(libsDir, name)); Log("removed library file " + name); } catch (Exception e) { Log("could not remove " + name + ": " + e.Message); }
                File.Delete(RecordFile);
                if (Directory.Exists(libsDir) && !Directory.EnumerateFileSystemEntries(libsDir).Any()) Directory.Delete(libsDir);
            }
            catch (Exception e) { Log("removing libraries: " + e.Message); }
        }

        // ----------------------------------------------------------------- results
        [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern IntPtr GetDesktopWindow();

        private void Fail(string message)
        {
            RollbackLibs();
            failure = message;
            if (exitCode == 0) exitCode = cancelled ? 1223 : 1603;
            Post(() => { if (form != null) form.ShowDone(false, message); else { finished = true; quit.Set(); } });
            if (form == null) { finished = true; quit.Set(); }
        }

        private void finish() { finished = true; if (form != null) form.BeginInvoke(new Action(() => form.Close())); else quit.Set(); }

        internal void Finish() { finished = true; Post(() => { if (form != null) form.Close(); }); quit.Set(); }
        internal int ExitCode { get { return exitCode; } }
        internal void Choose(LaunchAction a) { action = a; }

        internal void Status(string s)
        {
            Log(s);
            Post(() => { if (form != null) form.SetStatus(s); });
        }

        private void Row(string id, string status, string version)
        {
            Post(() => { if (form != null) form.SetRow(id, status, version); });
        }

        private readonly List<Action> pending = new List<Action>();
        private void Post(Action a)
        {
            var f = form;
            if (f == null) { try { a(); } catch { } return; }
            lock (pending)
            {
                if (!f.IsHandleCreated) { pending.Add(a); return; }
            }
            try { f.BeginInvoke(a); } catch { }
        }

        /// <summary>The form calls this once its window exists: what happened before (detect, the registry answer) is replayed.</summary>
        internal void FlushPending()
        {
            List<Action> todo;
            lock (pending) { todo = pending.ToList(); pending.Clear(); }
            foreach (var a in todo) { try { a(); } catch (Exception e) { Log("ui: " + e.Message); } }
        }
        internal bool DetectDone { get { return detectDone; } }
    }
}
