using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Forms;
using WixToolset.BootstrapperApplicationApi;

namespace WpmuBA
{
    /// <summary>The setup window: same dark look as the earlier WixStdBA theme (the client's colours), drawn here so the library list and the per-library progress can come from gmcpkg at run time.</summary>
    internal sealed class MainForm : Form
    {
        private static readonly Color Bg = ColorTranslator.FromHtml("#14161A"), Panel = ColorTranslator.FromHtml("#1B1E23"),
            Text0 = ColorTranslator.FromHtml("#D4D7DD"), Dim = ColorTranslator.FromHtml("#8A919C"), Accent = ColorTranslator.FromHtml("#4C8DFF");

        private readonly SetupApp app;
        private readonly Dictionary<string, Control> pages = new Dictionary<string, Control>();
        private string current = "Loading";
        private Label loadingLabel, regStatus, optStatus, optDesc, progStatus, progPct, doneHeader, doneBody, modHeader, folderHint;
        private CheckBox accept;
        private Button btnOptions, btnInstall, btnCancel, optOk, optCancel, progCancel, repair, uninstall, modClose, doneClose, browse;
        private TextBox folder;
        private ListView optList, progList;
        private ProgressBar bar;
        private RichTextBox license;
        private LinkLabel logLink;
        private bool refreshing;
        private int lastPct;

        public MainForm(SetupApp app)
        {
            this.app = app;
            AutoScaleDimensions = new SizeF(96F, 96F);
            AutoScaleMode = AutoScaleMode.Dpi;
            Font = new Font("Segoe UI", 9F);
            Text = "WayPointMU Setup";
            BackColor = Bg; ForeColor = Text0;
            FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(660, 540);
            KeyPreview = true;
            try { Icon = Icon.ExtractAssociatedIcon(Path.Combine(app.BaDir, "WpmuBA.exe")); } catch { }
            var side = Path.Combine(app.BaDir, "side.png");
            if (File.Exists(side)) Controls.Add(new PictureBox { Image = Image.FromFile(side), SizeMode = PictureBoxSizeMode.StretchImage, Bounds = new Rectangle(0, 0, 200, 540), AccessibleName = "WayPointMU", TabStop = false });
            var title = Lbl("WayPointMU", 216, 20, 430, 34, 20F, FontStyle.Bold, Color.White); Controls.Add(title);
            Controls.Add(Lbl("Version " + app.Version, 216, 54, 430, 18, 9F, FontStyle.Regular, Dim));
            Controls.Add(new Panel { Bounds = new Rectangle(216, 78, 420, 1), BackColor = ColorTranslator.FromHtml("#2D3239") });
            BuildLoading(); BuildInstall(); BuildOptions(); BuildProgress(); BuildModify(); BuildDone();
            Shown += (s, e) => { app.FlushPending(); if (app.DetectDone) DetectFinished(); if (app.DiscoveryDone) DiscoveryFinished(); };
            FormClosing += (s, e) =>
            {
                if (current == "Progress" && !closing) { e.Cancel = true; app.Cancel(); }
            };
            Show("Loading");
        }
        private bool closing;

        // ------------------------------------------------------------- helpers
        private Label Lbl(string t, int x, int y, int w, int h, float size, FontStyle st, Color c)
        {
            return new Label { Text = t, Bounds = new Rectangle(x, y, w, h), ForeColor = c, BackColor = Color.Transparent, Font = new Font("Segoe UI", size, st), UseMnemonic = false, AutoEllipsis = false };
        }
        private Button Btn(string t, int x, int y, int w, string name)
        {
            var b = new Button { Text = t, Bounds = new Rectangle(x, y, w, 28), FlatStyle = FlatStyle.System, UseVisualStyleBackColor = true, AccessibleName = name ?? t.Replace("&", ""), TabStop = true };
            return b;
        }
        private Panel NewPage(string name)
        {
            var p = new Panel { Bounds = new Rectangle(200, 84, 460, 456), BackColor = Bg, Visible = false, Name = name };
            pages[name] = p; Controls.Add(p); return p;
        }
        private void Show(string name)
        {
            current = name;
            foreach (var kv in pages) kv.Value.Visible = kv.Key == name;
            AcceptButton = null;
            if (name == "Install") AcceptButton = btnInstall; else if (name == "Options") AcceptButton = optOk;
            CancelButton = name == "Options" ? (IButtonControl)optCancel : name == "Install" ? btnCancel : name == "Done" ? doneClose : name == "Modify" ? modClose : null;
            var p = pages[name]; var first = p.Controls.Cast<Control>().Where(c => c.TabStop && c.Enabled).OrderBy(c => c.TabIndex).FirstOrDefault();
            if (first != null) first.Focus();
        }
        internal string InstallFolder { get { return folder == null ? "" : folder.Text; } }

        // ------------------------------------------------------------- Loading
        private void BuildLoading()
        {
            var p = NewPage("Loading");
            loadingLabel = Lbl("Checking this computer...", 16, 12, 430, 24, 11F, FontStyle.Regular, Text0);
            loadingLabel.AccessibleName = "Checking this computer"; p.Controls.Add(loadingLabel);
        }

        // ------------------------------------------------------------- Install (licence)
        private void BuildInstall()
        {
            var p = NewPage("Install");
            p.Controls.Add(Lbl("Install WayPointMU", 16, 8, 430, 28, 13F, FontStyle.Bold, Text0));
            p.Controls.Add(Lbl("The client is installed first, then the libraries you choose are fetched from the WayPointMU registry and checked against its signing key.", 16, 40, 428, 40, 9F, FontStyle.Regular, Dim));
            license = new RichTextBox { Bounds = new Rectangle(16, 90, 428, 210), ReadOnly = true, BackColor = Panel, ForeColor = Text0, BorderStyle = BorderStyle.FixedSingle, AccessibleName = "License", TabStop = true };
            try { license.LoadFile(Path.Combine(app.BaDir, "license.rtf")); } catch { license.Text = "GPL-3.0-or-later. See https://github.com/waypointmu/waypointmu-installer"; }
            p.Controls.Add(license);
            regStatus = Lbl("Reading the library list from the registry...", 16, 306, 428, 54, 9F, FontStyle.Regular, Dim); regStatus.AccessibleName = "Library status";
            p.Controls.Add(regStatus);
            accept = new CheckBox { Text = "I &agree to the license terms and conditions", Bounds = new Rectangle(16, 366, 428, 22), ForeColor = Text0, BackColor = Bg, TabStop = true };
            accept.CheckedChanged += (s, e) => UpdateInstallEnabled();
            p.Controls.Add(accept);
            btnOptions = Btn("&Options", 168, 416, 90, "Options"); btnInstall = Btn("&Install", 264, 416, 90, "Install"); btnCancel = Btn("&Cancel", 360, 416, 90, "Cancel");
            btnOptions.Click += (s, e) => { RefreshOptions(); Show("Options"); };
            btnInstall.Click += (s, e) => { app.Begin(); };
            btnCancel.Click += (s, e) => { app.Cancel(); Close(); };
            foreach (var b in new[] { btnOptions, btnInstall, btnCancel }) p.Controls.Add(b);
            UpdateInstallEnabled();
        }
        private void UpdateInstallEnabled()
        {
            if (btnInstall == null) return;
            btnInstall.Enabled = accept.Checked && app.DiscoveryDone && app.DetectDone;
            btnOptions.Enabled = app.DiscoveryDone;
        }

        // ------------------------------------------------------------- Options
        private void BuildOptions()
        {
            var p = NewPage("Options");
            p.Controls.Add(Lbl("Setup options", 16, 8, 430, 28, 13F, FontStyle.Bold, Text0));
            p.Controls.Add(Lbl("Install location:", 16, 40, 300, 18, 9F, FontStyle.Regular, Dim));
            folder = new TextBox { Bounds = new Rectangle(16, 60, 340, 24), BackColor = Panel, ForeColor = Text0, BorderStyle = BorderStyle.FixedSingle, AccessibleName = "Install location" };
            p.Controls.Add(folder);
            browse = Btn("&Browse", 362, 58, 82, "Browse");
            browse.Click += (s, e) => { using (var d = new FolderBrowserDialog { SelectedPath = folder.Text }) if (d.ShowDialog(this) == DialogResult.OK) folder.Text = d.SelectedPath; };
            p.Controls.Add(browse);
            p.Controls.Add(Lbl("Libraries", 16, 96, 300, 18, 9F, FontStyle.Bold, Accent));
            optStatus = Lbl("", 16, 114, 428, 32, 9F, FontStyle.Regular, Dim); optStatus.AccessibleName = "Library help"; p.Controls.Add(optStatus);
            optList = new ListView { Bounds = new Rectangle(16, 148, 428, 200), View = View.Details, CheckBoxes = true, FullRowSelect = true, HeaderStyle = ColumnHeaderStyle.None,
                BackColor = Panel, ForeColor = Text0, BorderStyle = BorderStyle.FixedSingle, ShowGroups = true, AccessibleName = "Libraries", MultiSelect = false, HideSelection = false };
            optList.Columns.Add("Library", 230); optList.Columns.Add("Needs", 180);
            optList.ItemCheck += OptItemCheck;
            optList.SelectedIndexChanged += (s, e) => { var l = SelectedLib(); optDesc.Text = l == null ? "" : l.Description; };
            p.Controls.Add(optList);
            optDesc = Lbl("", 16, 352, 428, 52, 9F, FontStyle.Regular, Text0); optDesc.AccessibleName = "Library description"; p.Controls.Add(optDesc);
            optOk = Btn("&OK", 264, 416, 90, "OK"); optCancel = Btn("&Cancel", 360, 416, 90, "Cancel");
            optOk.Click += (s, e) => { UpdateRegText(); Show("Install"); };
            optCancel.Click += (s, e) => { Show("Install"); };
            p.Controls.Add(optOk); p.Controls.Add(optCancel);
        }
        private Lib SelectedLib()
        {
            return optList.SelectedItems.Count == 0 ? null : optList.SelectedItems[0].Tag as Lib;
        }
        private static readonly string[] GroupOrder = { "Standard", "Core", "Widgets", "Other" };
        private void RefreshOptions()
        {
            if (folder.Text == "")
            {
                try { folder.Text = app.Engine.FormatString("[InstallFolder]"); } catch { }
            }
            refreshing = true;
            optList.BeginUpdate(); optList.Items.Clear(); optList.Groups.Clear();
            if (!app.LibsEnabled) optStatus.Text = "Libraries are turned off for this run (LIBS=0).";
            else if (!app.RegistryOk) optStatus.Text = "The library registry cannot be reached (" + app.RegistryError + "). WayPointMU will be installed without libraries; add them from the Package Manager when you are online.";
            else optStatus.Text = "Read from " + app.RegistryUrl + ". Everything from WaypointMU, latest versions, is selected; untick what you do not want. Standard libraries are always installed. A library you tick also installs what it needs.";
            if (app.LibsEnabled && app.RegistryOk)
            {
                var sel = new HashSet<string>(app.Selected().Select(x => x.Id));
                foreach (var g in GroupOrder.Concat(app.Libs.Select(x => x.Group)).Distinct())
                {
                    var members = app.Libs.Where(x => x.Group == g && x.Latest != null).ToList();
                    if (members.Count == 0) continue;
                    var grp = new ListViewGroup(g == "Standard" ? "Standard (always installed)" : g);
                    optList.Groups.Add(grp);
                    foreach (var l in members)
                    {
                        var it = new ListViewItem(l.Title + " " + l.Latest, grp) { Tag = l, Checked = sel.Contains(l.Id) };
                        if (app.IsBlocked(l)) it.ForeColor = System.Drawing.SystemColors.GrayText;
                        it.SubItems.Add(NeedsText(l, sel));
                        optList.Items.Add(it);
                    }
                }
            }
            optList.EndUpdate();
            refreshing = false;
        }
        private string NeedsText(Lib l, HashSet<string> sel)
        {
            var byId = app.Libs.ToDictionary(x => x.Id);
            if (l.Required) return "";
            var blocked = app.BlockedReason(l, 0); if (blocked != null) return "not installed: " + blocked;
            var by = app.Libs.Where(x => !x.Required && app.UserSelection.Contains(x.Id) && x.Id != l.Id && app.Closure(new[] { x.Id }).Any(y => y.Id == l.Id)).ToList();
            if (!app.UserSelection.Contains(l.Id) && by.Count > 0) return "needed by " + string.Join(", ", by.Select(x => x.Title));
            return l.Requires.Length == 0 ? "" : "needs " + string.Join(", ", l.Requires.Select(r => byId.ContainsKey(r) ? byId[r].Title : r));
        }
        private void OptItemCheck(object sender, ItemCheckEventArgs e)
        {
            if (refreshing) return;
            var l = optList.Items[e.Index].Tag as Lib;
            if (l == null) return;
            if (l.Required) { e.NewValue = CheckState.Checked; optStatus.Text = l.Title + " is always installed."; return; }
            if (app.IsBlocked(l)) { e.NewValue = CheckState.Unchecked; optStatus.Text = l.Title + " cannot be installed here: " + app.BlockedReason(l, 0) + "."; return; }
            if (e.NewValue == CheckState.Checked) app.UserSelection.Add(l.Id);
            else
            {
                var needers = app.Libs.Where(x => !x.Required && x.Id != l.Id && app.UserSelection.Contains(x.Id) && app.Closure(new[] { x.Id }).Any(y => y.Id == l.Id)).ToList();
                if (needers.Count > 0 && !app.Libs.Where(x => x.Required).Any(r => app.Closure(new[] { r.Id }).Any(y => y.Id == l.Id)) && app.UserSelection.Contains(l.Id) == false)
                { e.NewValue = CheckState.Checked; optStatus.Text = l.Title + " is needed by " + string.Join(", ", needers.Select(x => x.Title)) + "."; return; }
                if (needers.Count > 0) { e.NewValue = CheckState.Checked; optStatus.Text = l.Title + " is needed by " + string.Join(", ", needers.Select(x => x.Title)) + "; clear those first."; return; }
                app.UserSelection.Remove(l.Id);
            }
            BeginInvoke(new Action(RefreshOptionsKeepFocus));
        }
        private void RefreshOptionsKeepFocus()
        {
            var id = SelectedLib() == null ? null : SelectedLib().Id;
            var sel = new HashSet<string>(app.Selected().Select(x => x.Id));
            refreshing = true;
            foreach (ListViewItem it in optList.Items)
            {
                var l = (Lib)it.Tag; it.Checked = sel.Contains(l.Id); it.SubItems[1].Text = NeedsText(l, sel);
            }
            refreshing = false;
            optStatus.Text = app.Selected().Count + " libraries will be installed (a library you tick also installs what it needs).";
        }

        // ------------------------------------------------------------- Progress
        private void BuildProgress()
        {
            var p = NewPage("Progress");
            p.Controls.Add(Lbl("Installing", 16, 8, 430, 28, 13F, FontStyle.Bold, Text0));
            progStatus = Lbl("Starting...", 16, 44, 428, 20, 10F, FontStyle.Regular, Text0); progStatus.AccessibleName = "Progress"; p.Controls.Add(progStatus);
            bar = new ProgressBar { Bounds = new Rectangle(16, 70, 380, 18), Minimum = 0, Maximum = 100, AccessibleName = "Overall progress", TabStop = false };
            p.Controls.Add(bar);
            progPct = Lbl("0%", 404, 69, 44, 20, 9F, FontStyle.Regular, Dim); p.Controls.Add(progPct);
            progList = new ListView { Bounds = new Rectangle(16, 104, 428, 290), View = View.Details, FullRowSelect = true, HeaderStyle = ColumnHeaderStyle.Nonclickable,
                BackColor = Panel, ForeColor = Text0, BorderStyle = BorderStyle.FixedSingle, AccessibleName = "Library progress" };
            progList.Columns.Add("Library", 150); progList.Columns.Add("Version", 62); progList.Columns.Add("Step", 212);
            p.Controls.Add(progList);
            progCancel = Btn("&Cancel", 360, 416, 90, "Cancel");
            progCancel.Click += (s, e) => { progCancel.Enabled = false; SetStatus("Cancelling..."); app.Cancel(); };
            p.Controls.Add(progCancel);
        }
        internal void ShowProgress(LaunchAction a)
        {
            ((Label)pages["Progress"].Controls.Cast<Control>().First(c => c is Label)).Text =
                a == LaunchAction.Uninstall || a == LaunchAction.UnsafeUninstall ? "Removing" : a == LaunchAction.Repair ? "Repairing" : "Installing";
            Show("Progress");
        }
        internal void SetOverall(int pct)
        {
            pct = Math.Max(lastPct, Math.Min(100, pct)); lastPct = pct;
            bar.Value = pct; progPct.Text = pct + "%";
        }
        internal void SetStatus(string s) { progStatus.Text = s; progStatus.AccessibleDescription = s; }
        internal void SetLibRows(List<Lib> plan)
        {
            progList.Items.Clear();
            foreach (var l in plan)
            {
                var it = new ListViewItem(l.Title) { Name = l.Id };
                it.SubItems.Add(l.Latest ?? l.Version); it.SubItems.Add("waiting");
                progList.Items.Add(it);
            }
        }
        internal void SetRow(string id, string status, string version)
        {
            var it = progList.Items.Cast<ListViewItem>().FirstOrDefault(x => x.Name == id);
            if (it == null) return;
            it.SubItems[1].Text = version; it.SubItems[2].Text = status; it.EnsureVisible();
        }

        // ------------------------------------------------------------- Modify (already installed)
        private void BuildModify()
        {
            var p = NewPage("Modify");
            modHeader = Lbl("WayPointMU is already installed", 16, 8, 430, 28, 13F, FontStyle.Bold, Text0); p.Controls.Add(modHeader);
            p.Controls.Add(Lbl("Repair puts the client back and fetches the libraries again. Uninstall removes the client and the libraries this setup added; your worlds and settings are kept.", 16, 44, 428, 60, 9F, FontStyle.Regular, Dim));
            repair = Btn("&Repair", 168, 416, 90, "Repair"); uninstall = Btn("&Uninstall", 264, 416, 90, "Uninstall"); modClose = Btn("&Close", 360, 416, 90, "Close");
            repair.Click += (s, e) => { app.Choose(LaunchAction.Repair); app.Begin(); };
            uninstall.Click += (s, e) => { app.Choose(LaunchAction.Uninstall); app.Begin(); };
            modClose.Click += (s, e) => { app.Cancel(); Close(); };
            p.Controls.Add(repair); p.Controls.Add(uninstall); p.Controls.Add(modClose);
        }

        // ------------------------------------------------------------- Done
        private void BuildDone()
        {
            var p = NewPage("Done");
            doneHeader = Lbl("", 16, 8, 430, 28, 13F, FontStyle.Bold, Text0); p.Controls.Add(doneHeader);
            doneBody = new Label { Bounds = new Rectangle(16, 44, 428, 300), ForeColor = Text0, BackColor = Bg, AccessibleName = "Result", UseMnemonic = false, TabStop = true };
            p.Controls.Add(doneBody);
            logLink = new LinkLabel { Bounds = new Rectangle(16, 380, 428, 32), LinkColor = Accent, ActiveLinkColor = Accent, VisitedLinkColor = Accent, BackColor = Bg, Text = "", AccessibleName = "Log file", UseMnemonic = false };
            logLink.LinkClicked += (s, e) => { try { Process.Start("explorer.exe", "/select,\"" + app.LogPath + "\""); } catch { } };
            p.Controls.Add(logLink);
            doneClose = Btn("&Close", 360, 416, 90, "Close");
            doneClose.Click += (s, e) => { closing = true; app.Finish(); };
            p.Controls.Add(doneClose);
        }
        internal void ShowDone(bool ok, string text)
        {
            var a = app.Action;
            bool un = a == LaunchAction.Uninstall || a == LaunchAction.UnsafeUninstall;
            doneHeader.Text = ok ? (un ? "Uninstall completed" : a == LaunchAction.Repair ? "Repair completed" : "Setup successful") : "Setup failed";
            doneHeader.ForeColor = ok ? Text0 : ColorTranslator.FromHtml("#FF8A80");
            doneBody.Text = text ?? "";
            var log = app.LogPath;
            logLink.Text = string.IsNullOrEmpty(log) ? "" : "Log file: " + log;
            if (!string.IsNullOrEmpty(log)) logLink.Links.Add(10, log.Length);
            Show("Done");
            doneBody.Focus();
        }

        // ------------------------------------------------------------- state from the engine and the registry
        internal void DetectFinished()
        {
            if (current != "Loading") { UpdateInstallEnabled(); return; }
            if (app.Action == LaunchAction.Help) { MessageBox.Show(this, "Setup options: /install /repair /uninstall, /passive /quiet /norestart /log FILE, InstallFolder=PATH, OPT_<library>=1|0 (OPT_waypoint_chat=0 leaves one out; everything is installed by default), LIBS=0 (no libraries).", "WayPointMU Setup"); app.Cancel(); Close(); return; }
            if (app.Action == LaunchAction.Uninstall || app.Action == LaunchAction.UnsafeUninstall || app.Action == LaunchAction.Repair) { loadingLabel.Text = "Starting..."; return; }
            if (app.ClientPresent) { Show("Modify"); return; }
            Show("Install"); UpdateInstallEnabled(); UpdateRegText();
        }
        internal void DiscoveryFinished() { UpdateInstallEnabled(); UpdateRegText(); }
        private void UpdateRegText()
        {
            if (regStatus == null) return;
            if (!app.DiscoveryDone) { regStatus.Text = "Reading the library list from the registry..."; return; }
            if (!app.LibsEnabled) { regStatus.Text = "Libraries are turned off for this run."; return; }
            if (!app.RegistryOk) { regStatus.Text = "The library registry cannot be reached (" + app.RegistryError + "). WayPointMU will be installed without libraries; add them later from the Package Manager."; return; }
            var sel = app.Selected();
            regStatus.Text = sel.Count + " libraries will be installed from the registry: " + string.Join(", ", sel.Select(x => x.Title)) + ". Use Options to change them.";
        }
    }
}
