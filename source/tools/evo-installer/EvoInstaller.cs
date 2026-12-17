using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace EvoInstaller {
    public class Dependency { public string name; public string minVersion; public string maxVersion; }
    public class AppInfo {
        public string name, version, fingerprint, reason, path, manifestHash;
        public bool ready, writable;
        public Dependency[] dependencies;
    }
    public class Change { public string name, kind, fingerprint; }
    public class Plan { public string mode, token; public Change[] changes; public string[] warnings; }
    public class Reply { public bool ok; public string error; public AppInfo[] catalog, installed; public Plan plan; }
    public class Request {
        public string operation, head, password, gateway, engineProfile, mode, token;
        public string hudVariant = "Skip";
        public string[] names = new string[0];
        public bool parked;
    }

    public sealed class MainWindow : Form {
        string repository;
        AppInfo[] catalog = new AppInfo[0], installed = new AppInfo[0];
        bool busy, connected, smokeTesting;
        readonly Label repoLabel = new Label(), status = new Label();
        readonly TextBox host = new TextBox(), password = new TextBox(), gateway = new TextBox();
        readonly ComboBox engine = new ComboBox();
        readonly ComboBox hud = new ComboBox();
        readonly CheckBox parked = new CheckBox();
        readonly DataGridView grid = new DataGridView();
        readonly TextBox log = new TextBox(), detail = new TextBox();
        readonly Button scan = new Button(), refresh = new Button(), choose = new Button();
        readonly Button install = new Button(), remove = new Button(), updateAll = new Button();

        public MainWindow(string root) {
            repository = root;
            Text = "Evo Installer — aplikacje iDrive";
            Font = new Font("Segoe UI", 10);
            MinimumSize = new Size(1150, 690); Size = new Size(1320, 820);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(245, 247, 250);
            var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(18), ColumnCount = 1, RowCount = 8 };
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 38));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 38));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 40));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 62));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 43));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 138));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 30));
            Controls.Add(layout);
            var top = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 3 };
            top.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 105));
            top.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            top.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 155));
            top.Controls.Add(new Label { Text = "Repozytorium", AutoSize = true, Anchor = AnchorStyles.Left }, 0, 0);
            repoLabel.Text = repository; repoLabel.Dock = DockStyle.Fill; repoLabel.TextAlign = ContentAlignment.MiddleLeft; repoLabel.AutoEllipsis = true;
            top.Controls.Add(repoLabel, 1, 0);
            choose.Text = "Zmień folder…"; choose.Dock = DockStyle.Fill; top.Controls.Add(choose, 2, 0); layout.Controls.Add(top);
            var connection = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false };
            host.Text = "169.254.199.119"; host.Width = 155;
            password.UseSystemPasswordChar = true; password.Width = 145;
            gateway.Text = "169.254.20.21"; gateway.Width = 150;
            engine.DropDownStyle = ComboBoxStyle.DropDownList; engine.Width = 85; engine.Items.AddRange(new object[] { "n20", "auto", "b48", "n13" }); engine.SelectedIndex = 0;
            AddField(connection, "HU", host); AddField(connection, "Hasło*", password);
            AddField(connection, "Gateway", gateway); AddField(connection, "Profil", engine);
            hud.DropDownStyle = ComboBoxStyle.DropDownList; hud.Width = 150; hud.Items.AddRange(new object[] { "Wybierz wariant", "Legacy", "Upstream", "UpstreamCds" }); hud.SelectedIndex = 0;
            AddField(connection, "HUD", hud);
            layout.Controls.Add(connection);
            var toolbar = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false };
            scan.Text = "Połącz / odśwież HU"; scan.Width = 195;
            refresh.Text = "Odśwież repo"; refresh.Width = 155;
            toolbar.Controls.Add(scan); toolbar.Controls.Add(refresh);
            toolbar.Controls.Add(new Label { Text = "* Puste hasło: lokalna konfiguracja SSH. Hasło wpisane tutaj nie jest zapisywane.", AutoSize = true, Padding = new Padding(12, 8, 0, 0) });
            layout.Controls.Add(toolbar);
            grid.Dock = DockStyle.Fill; grid.BackgroundColor = Color.White; grid.BorderStyle = BorderStyle.None;
            grid.AllowUserToAddRows = false; grid.AllowUserToDeleteRows = false;
            grid.AllowUserToResizeRows = false; grid.RowHeadersVisible = false;
            grid.SelectionMode = DataGridViewSelectionMode.FullRowSelect; grid.MultiSelect = false;
            grid.AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill;
            grid.ColumnHeadersHeight = 36; grid.RowTemplate.Height = 32;
            grid.Columns.Add(new DataGridViewCheckBoxColumn { Name = "Selected", HeaderText = "", FillWeight = 22 });
            AddColumn("Name", "Aplikacja", 100); AddColumn("Repo", "W repozytorium", 110);
            AddColumn("HU", "Na HU", 110); AddColumn("State", "Stan", 140);
            layout.Controls.Add(grid);
            detail.Dock = DockStyle.Fill; detail.Multiline = true; detail.ReadOnly = true; detail.BorderStyle = BorderStyle.None; detail.BackColor = BackColor;
            layout.Controls.Add(detail);
            var actions = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false };
            parked.Text = "Auto stoi, iDrive włączone"; parked.AutoSize = true; parked.Padding = new Padding(0, 7, 10, 0);
            install.Text = "Zainstaluj / aktualizuj"; install.Width = 195;
            remove.Text = "Usuń z HU"; remove.Width = 130;
            updateAll.Text = "Aktualizuj zainstalowane"; updateAll.Width = 220;
            actions.Controls.Add(parked); actions.Controls.Add(install); actions.Controls.Add(remove); actions.Controls.Add(updateAll);
            layout.Controls.Add(actions);
            log.Dock = DockStyle.Fill; log.Multiline = true; log.ReadOnly = true; log.ScrollBars = ScrollBars.Vertical;
            log.Font = new Font("Consolas", 9); log.BackColor = Color.FromArgb(27, 34, 45); log.ForeColor = Color.FromArgb(222, 232, 241);
            layout.Controls.Add(log);
            status.Dock = DockStyle.Fill; status.TextAlign = ContentAlignment.MiddleLeft; layout.Controls.Add(status);
            choose.Click += async (s, e) => {
                using (var dialog = new FolderBrowserDialog { SelectedPath = repository, Description = "Wybierz repozytorium ID6_apps" }) {
                    if (dialog.ShowDialog(this) != DialogResult.OK) return;
                    if (!File.Exists(Path.Combine(dialog.SelectedPath, "source", "tools", "evo-gui-bridge.ps1"))) { MessageBox.Show(this, "Brak plików instalatora w tym folderze."); return; }
                    repository = dialog.SelectedPath; repoLabel.Text = repository; connected = false; installed = new AppInfo[0];
                    await RefreshAsync("local");
                }
            };
            scan.Click += async (s, e) => await RefreshAsync("scan");
            refresh.Click += async (s, e) => await RefreshAsync("local");
            hud.SelectedIndexChanged += async (s, e) => await RefreshAsync("local");
            install.Click += async (s, e) => await MutateAsync("install");
            remove.Click += async (s, e) => await MutateAsync("remove");
            updateAll.Click += async (s, e) => await MutateAsync("updateAll");
            host.TextChanged += (s, e) => { connected = false; installed = new AppInfo[0]; Render(); };
            parked.CheckedChanged += (s, e) => EnableActions();
            grid.CurrentCellDirtyStateChanged += (s, e) => { if (grid.IsCurrentCellDirty) grid.CommitEdit(DataGridViewDataErrorContexts.Commit); };
            grid.SelectionChanged += (s, e) => ShowDetails();
            Shown += async (s, e) => { if (!smokeTesting) await RefreshAsync("local"); };
            FormClosing += (s, e) => { if (busy) { e.Cancel = true; MessageBox.Show(this, "Poczekaj na zakończenie operacji i potwierdzenie jej wyniku."); } else password.Clear(); };
            Render();
        }

        static void AddField(FlowLayoutPanel row, string label, Control control) {
            row.Controls.Add(new Label { Text = label, AutoSize = true, Padding = new Padding(0, 6, 4, 0) }); row.Controls.Add(control);
        }
        void AddColumn(string name, string title, float width) { grid.Columns.Add(new DataGridViewTextBoxColumn { Name = name, HeaderText = title, FillWeight = width, ReadOnly = true }); }
        void AppendLog(string text) {
            if (IsDisposed) return;
            if (InvokeRequired) { BeginInvoke(new Action<string>(AppendLog), text); return; }
            if (log.TextLength > 160000) log.Text = log.Text.Substring(log.TextLength - 80000);
            log.AppendText(text + Environment.NewLine);
        }
        Request MakeRequest(string operation) { return new Request { operation = operation, head = host.Text.Trim(), password = password.Text, gateway = gateway.Text.Trim(), engineProfile = (string)engine.SelectedItem, hudVariant = hud.SelectedIndex == 0 ? "Skip" : (string)hud.SelectedItem, parked = parked.Checked }; }
        public Reply RunBridge(Request request) {
            var json = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
            var start = new ProcessStartInfo {
                FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell", "v1.0", "powershell.exe"),
                Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + Path.Combine(repository, "source", "tools", "evo-gui-bridge.ps1") + "\"",
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, WorkingDirectory = repository
            };
            using (var process = new Process { StartInfo = start }) {
                process.ErrorDataReceived += (s, e) => { if (e.Data != null) AppendLog(e.Data); };
                process.Start(); process.BeginErrorReadLine();
                process.StandardInput.Write(json.Serialize(request)); process.StandardInput.Close(); request.password = null;
                string output = process.StandardOutput.ReadToEnd(); process.WaitForExit();
                Reply reply;
                try { reply = json.Deserialize<Reply>(output); }
                catch { throw new InvalidOperationException("Backend nie zwrócił poprawnego wyniku. Sprawdź log. Kod: " + process.ExitCode); }
                if (reply == null || !reply.ok) throw new InvalidOperationException(reply == null ? "Pusta odpowiedź backendu." : reply.error);
                if (process.ExitCode != 0) throw new InvalidOperationException("Proces zakończył się błędem " + process.ExitCode);
                return reply;
            }
        }
        void SetBusy(bool value) { busy = value; UseWaitCursor = value; EnableActions(); }
        void EnableActions() {
            choose.Enabled = refresh.Enabled = scan.Enabled = host.Enabled = password.Enabled = gateway.Enabled = engine.Enabled = hud.Enabled = !busy;
            grid.Enabled = parked.Enabled = !busy;
            install.Enabled = remove.Enabled = updateAll.Enabled = !busy && connected && parked.Checked;
            status.Text = busy ? "Operacja w toku — szczegóły w logu poniżej…" : connected ? "HU odczytane. Operacje wymagają potwierdzenia planu. Restart iDrive wykonujesz ręcznie." : "Tryb offline. Połącz z HU, aby zobaczyć zainstalowane aplikacje.";
        }
        async Task RefreshAsync(string operation) {
            if (busy) return;
            var request = MakeRequest(operation); SetBusy(true);
            try {
                var reply = await Task.Run(() => RunBridge(request));
                catalog = reply.catalog ?? new AppInfo[0];
                if (operation == "scan") { installed = reply.installed ?? new AppInfo[0]; connected = true; }
                Render();
            } catch (Exception ex) { if (operation == "scan") connected = false; ShowError(ex); }
            finally { SetBusy(false); }
        }
        async Task MutateAsync(string mode) {
            if (busy || !connected || !parked.Checked) return;
            var request = MakeRequest("plan"); request.mode = mode;
            request.names = grid.Rows.Cast<DataGridViewRow>().Where(r => Convert.ToBoolean(r.Cells[0].Value ?? false)).Select(r => (string)r.Cells[1].Value).ToArray();
            SetBusy(true);
            try {
                var reply = await Task.Run(() => RunBridge(request));
                var plan = reply.plan;
                if (plan == null || plan.changes == null || plan.changes.Length == 0) { MessageBox.Show(this, "Brak zmian do wykonania.\n" + string.Join("\n", plan == null ? new string[0] : plan.warnings ?? new string[0])); return; }
                var lines = plan.changes.Select(c => (c.kind == "remove" ? "Usuń" : c.kind == "update" ? "Aktualizuj" : "Zainstaluj") + ": " + c.name);
                string summary = string.Join("\n", lines) + "\n\n" + string.Join("\n", plan.warnings ?? new string[0]);
                summary += mode == "remove" ? "\nFoldery zostaną przeniesione do kopii na HU. Usunięcie menu nie cofa ustawień dokonanych w aplikacji." : "\nPoprzednie foldery zostaną zachowane jako kopie na HU.";
                summary += "\n\nWykonać ten plan?";
                if (MessageBox.Show(this, summary, "Plan zmian na " + request.head, MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
                request.operation = "apply"; request.token = plan.token; request.password = password.Text;
                reply = await Task.Run(() => RunBridge(request));
                catalog = reply.catalog ?? catalog; installed = reply.installed ?? installed; connected = true; Render();
                MessageBox.Show(this, "Operacja zakończona i potwierdzona.\nUruchom ponownie iDrive ręcznie, gdy auto stoi.", "Evo Installer");
            } catch (Exception ex) { connected = false; ShowError(ex); }
            finally { SetBusy(false); }
        }
        void ShowError(Exception ex) { AppendLog("BŁĄD: " + ex.Message); MessageBox.Show(this, ex.Message, "Evo Installer", MessageBoxButtons.OK, MessageBoxIcon.Error); }
        static string VersionLabel(AppInfo app) {
            if (app == null) return "—";
            if (!string.IsNullOrEmpty(app.version)) return app.version;
            if (!string.IsNullOrEmpty(app.fingerprint)) return "build " + app.fingerprint.Substring(0, Math.Min(10, app.fingerprint.Length));
            return "Wersja nieznana";
        }
        void Render() {
            var selected = new HashSet<string>(grid.Rows.Cast<DataGridViewRow>().Where(r => Convert.ToBoolean(r.Cells[0].Value ?? false)).Select(r => (string)r.Cells[1].Value));
            grid.Rows.Clear();
            var names = catalog.Select(a => a.name).Union(installed.Select(a => a.name)).OrderBy(n => n);
            foreach (var name in names) {
                var local = catalog.FirstOrDefault(a => a.name == name); var remote = installed.FirstOrDefault(a => a.name == name);
                string state = remote != null && !remote.writable ? "Systemowa / tylko odczyt" : local == null ? "Tylko na HU" : !local.ready ? "Paczka niegotowa" : remote == null ? (connected ? "Gotowa do instalacji" : "Gotowa paczka") : local.fingerprint == remote.fingerprint ? "Ta sama paczka" : string.IsNullOrEmpty(remote.fingerprint) ? "Wersja HU nieznana" : "Inna paczka / aktualizacja";
                int row = grid.Rows.Add(selected.Contains(name), name, local != null && !local.ready ? "Brak buildu" : VersionLabel(local), connected ? VersionLabel(remote) : "Nie odczytano", state);
                grid.Rows[row].Tag = name;
                if (local != null && !local.ready) grid.Rows[row].DefaultCellStyle.ForeColor = Color.DimGray;
            }
            ShowDetails(); EnableActions();
        }
        void ShowDetails() {
            if (grid.CurrentRow == null) { detail.Text = "Zaznacz aplikacje w pierwszej kolumnie."; return; }
            string name = (string)grid.CurrentRow.Cells[1].Value;
            var local = catalog.FirstOrDefault(a => a.name == name); var remote = installed.FirstOrDefault(a => a.name == name);
            var text = new List<string>();
            if (local != null && !string.IsNullOrEmpty(local.reason)) text.Add(local.reason);
            if (local != null && local.dependencies != null && local.dependencies.Length > 0) text.Add("Zależności: " + string.Join(", ", local.dependencies.Select(d => d.name + (string.IsNullOrEmpty(d.minVersion) ? "" : " >= " + d.minVersion))));
            if (remote != null) text.Add("HU: " + remote.path);
            if (remote != null && string.IsNullOrEmpty(remote.fingerprint)) text.Add("Starsza instalacja bez identyfikatora paczki. Zgodność wersji pozostaje nieznana.");
            detail.Text = text.Count == 0 ? "Zaznacz aplikacje w pierwszej kolumnie. Zależności zostaną uwzględnione w planie." : string.Join(Environment.NewLine, text);
        }
        public void SmokeTest() {
            smokeTesting = true;
            var reply = RunBridge(new Request { operation = "local", head = "169.254.199.119" });
            if (reply.catalog == null || reply.catalog.Length == 0) throw new Exception("Empty catalog");
            catalog = reply.catalog; Render();
            if (grid.Rows.Count != catalog.Length) throw new Exception("Grid/catalog mismatch");
            Opacity = 0; Show(); Application.DoEvents(); PerformLayout();
            if (grid.Height < 100 || !grid.Visible) throw new Exception("Grid layout is not visible");
            using (var bitmap = new Bitmap(Width, Height)) {
                DrawToBitmap(bitmap, new Rectangle(0, 0, Width, Height));
                bitmap.Save(Path.Combine(repository, ".local", "installer", "preview.png"));
            }
            Hide();
        }
    }
    static class Program {
        [STAThread] static int Main(string[] args) {
            try {
                string root = AppDomain.CurrentDomain.BaseDirectory;
                int index = Array.IndexOf(args, "--repo");
                if (index >= 0 && index + 1 < args.Length) root = Path.GetFullPath(args[index + 1]);
                else while (!File.Exists(Path.Combine(root, "source", "tools", "evo-gui-bridge.ps1"))) { var parent = Directory.GetParent(root); if (parent == null) throw new Exception("Nie znaleziono repozytorium. Użyj --repo PATH."); root = parent.FullName; }
                Application.EnableVisualStyles(); Application.SetCompatibleTextRenderingDefault(false);
                using (var window = new MainWindow(root)) {
                    if (args.Contains("--self-test")) { window.SmokeTest(); return 0; }
                    Application.Run(window);
                }
                return 0;
            } catch (Exception ex) {
                if (!args.Contains("--self-test")) MessageBox.Show(ex.Message, "Evo Installer", MessageBoxButtons.OK, MessageBoxIcon.Error);
                else Console.Error.WriteLine(ex.ToString());
                return 1;
            }
        }
    }
}
