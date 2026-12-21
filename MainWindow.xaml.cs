using Microsoft.Win32;
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using Path = System.IO.Path;
using Tray = System.Windows.Forms;

namespace RayTogether
{
    public partial class MainWindow : Window
    {
        readonly Installation install;
        readonly EventWaitHandle show = new EventWaitHandle(false, EventResetMode.AutoReset,
            RecompLauncher.Managed ? @"Local\RayTogether.RecompLauncher.Show" : @"Local\RayTogether.Show");
        readonly Tray.NotifyIcon tray = new Tray.NotifyIcon();
        readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        readonly BitmapImage[] art = new BitmapImage[2];
        readonly DispatcherTimer flakes = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(50) };
        readonly Random random = new Random();
        Asset launcher, mod;
        ServerWindow panel;
        Process game;
        readonly CrashReports reports;
        string lastReport, managedNotice;
        DateTime gameStarted;
        bool third, folders, busy, checking, stopping, serverReady, modCheckFailed;
        string stopFile;
        DateTime lastCheck;
        Task checkTask;
        internal bool Hosting { get; private set; }
        bool Idle => !busy && game == null && !Hosting;
        bool HasUpdate => mod != null && (!install.Installed || mod.Hash != install.ZipHash);
        const string Unreleased = "Rayman 2 co-op hasn’t been released on GitHub yet. Check again later.";

        public MainWindow() : this(new Installation(Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RayTogether"))) { }

        internal MainWindow(Installation installation)
        {
            install = installation;
            InitializeComponent();
            if (RecompLauncher.Managed) Refresh.Visibility = Visibility.Collapsed;
            reports = new CrashReports(install.Root);
            lastReport = reports.Latest();
            ContentRendered += (_, __) => reports.OfferLauncher(this);
            VersionTag.Text = "v" + Updates.Current;
            tray.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Updates.Exe);
            tray.Text = "RayTogether";
            tray.DoubleClick += (_, __) => Restore();
            tray.ContextMenuStrip = new Tray.ContextMenuStrip();
            tray.ContextMenuStrip.Items.Add("Open RayTogether", null, (_, __) => Restore());
            tray.ContextMenuStrip.Items.Add("Stop server", null, (_, __) => StopServer());
            timer.Tick += (_, __) =>
            {
                if (show.WaitOne(0)) Restore();
                if (Hosting) panel.TickClock();
                bool winter = !folders && DateTime.Now.Month == 12 && IsVisible && WindowState != WindowState.Minimized &&
                              SystemParameters.ClientAreaAnimation;
                if (winter != flakes.IsEnabled)
                {
                    if (winter) flakes.Start();
                    else { flakes.Stop(); Snow.Children.Clear(); }
                }
            };
            flakes.Tick += (_, __) => Snowfall();
            timer.Start();
            Activated += (_, __) => RenderState();
            RenderState();
        }

        void Snowfall()
        {
            if (Snow.ActualWidth <= 0) return;
            if (Snow.Children.Count < 34)
            {
                double size = 1.3 + random.NextDouble() * 2.2;
                var dot = new Ellipse { Width = size, Height = size, Fill = Brushes.White, Opacity = .22 + random.NextDouble() * .45 };
                Canvas.SetLeft(dot, random.NextDouble() * Snow.ActualWidth);
                Canvas.SetTop(dot, random.NextDouble() * Snow.ActualHeight);
                Snow.Children.Add(dot);
            }
            foreach (Ellipse dot in Snow.Children)
            {
                double y = Canvas.GetTop(dot) + dot.Width * .45;
                if (y >= Snow.ActualHeight) { y = 0; Canvas.SetLeft(dot, random.NextDouble() * Snow.ActualWidth); }
                Canvas.SetTop(dot, y);
                Canvas.SetLeft(dot, Canvas.GetLeft(dot) + .17);
            }
        }

        async void LoadedWindow(object sender, RoutedEventArgs e)
        {
            if (checkTask != null) return;
            checkTask = Check();
            if (RecompLauncher.Managed) return;
            await Task.WhenAll(checkTask,
                Art(0, "873425bd287543f18a0ce863075804d45d730f8178a2093a9aee785b8b063e0b.jpg", false),
                Art(1, "18256c04b75ed0574896ec22da6b79b22ca133deb03e359dd783ddccdeec65d9.jpg", false),
                Art(0, "ca00658a5b1e8e547779555cea80c79057ff144dfefff329e1dd3595502e7928.png", true),
                Art(1, "70f8a7afd5d8507c040c16aacea2a25d2e73a1cde73d73ec93605a955f456775.png", true));
        }

        async Task Art(int i, string name, bool icon)
        {
            var file = Path.Combine(install.Root, name);
            try
            {
                if (!File.Exists(file))
                {
                    var tmp = file + ".part";
                    File.Delete(tmp);
                    await Updates.Download("https://images.gog-statics.com/" + name, tmp, 8L << 20);
                    File.Move(tmp, file);
                }
                var image = new BitmapImage();
                image.BeginInit();
                image.CacheOption = BitmapCacheOption.OnLoad;
                image.UriSource = new Uri(file);
                image.EndInit();
                image.Freeze();
                if (icon) (i == 0 ? Icon2 : Icon3).Source = image;
                else { art[i] = image; Banner.ImageSource = art[third ? 1 : 0]; }
            }
            catch (Exception ex) { Debug.WriteLine(ex.Message); }
        }

        void RenderState()
        {
            bool located = Installation.ValidGame(install.Game);
            var selected = new SolidColorBrush(Color.FromRgb(14, 43, 58));
            var line = new SolidColorBrush(Color.FromRgb(27, 85, 109));
            Second.Background = !folders && !third ? selected : Brushes.Transparent;
            Third.Background = !folders && third ? selected : Brushes.Transparent;
            Second.BorderBrush = !folders && !third ? line : Brushes.Transparent;
            Third.BorderBrush = !folders && third ? line : Brushes.Transparent;
            Browse.Background = folders ? selected : Brushes.Transparent;
            GamePanel.Visibility = folders ? Visibility.Collapsed : Visibility.Visible;
            FolderPanel.Visibility = folders ? Visibility.Visible : Visibility.Collapsed;
            Pick2.IsEnabled = Idle;
            Pick3.IsEnabled = !busy;
            Folder2.Text = FolderText(install.Game, "Rayman2.exe", located);
            Folder3.Text = FolderText(install.Game3, "Rayman3.exe", File.Exists(Path.Combine(install.Game3, "Rayman3.exe")));
            Banner.ImageSource = art[third ? 1 : 0];
            GameTitle.Text = third ? "Rayman 3" : "Rayman 2";
            Subtitle.Text = third ? "Hoodlum Havoc" : "The Great Escape";
            Badge.Text = third ? "COMING SOON" : "ONLINE CO-OP    /    2–4 PLAYERS";
            Play.Background = third ? Brushes.SlateGray : (Brush)FindResource("Sky");
            Play.Foreground = third ? Brushes.White : new SolidColorBrush(Color.FromRgb(4,24,36));
            PlayLabel.Text = third ? "Coming soon" : game != null ? "Playing" : located ? "Play" : "Set up game";
            PlayIcon.Text = located ? "\uE768" : "\uE8B7";
            PlayIcon.Visibility = third ? Visibility.Collapsed : Visibility.Visible;
            HostLabel.Text = Hosting ? "Server console" : "Host server";
            Play.IsEnabled = !third && !busy && game == null;
            Server.Visibility = third ? Visibility.Collapsed : Visibility.Visible;
            Server.IsEnabled = Hosting || !busy;
            Browse.IsEnabled = !busy;
            Refresh.IsEnabled = !checking && !busy;
            UpdateApp.IsEnabled = UpdateMod.IsEnabled = Idle && !checking;
            UpdateApp.Visibility = launcher == null ? Visibility.Collapsed : Visibility.Visible;
            UpdateApp.Content = "Update launcher  " + launcher?.Version;
            ReportGame.Visibility = CrashZip.Visibility = !third && lastReport != null ? Visibility.Visible : Visibility.Collapsed;
            UpdateMod.Visibility = !third && install.Installed && HasUpdate ? Visibility.Visible : Visibility.Collapsed;
            UpdateMod.Content = "Update mod  " + mod?.Version;
            LibraryStatus.Text = Hosting ? stopping ? "●  Stopping server" : serverReady ? "●  Server running" : "●  Starting server" : game != null ? "●  Playing" :
                install.Ready ? "●  Ready to play" : located ? "●  Game located" : "●  Setup required";
            LibraryStatus.Foreground = (Brush)FindResource(Hosting || install.Ready ? "Green" : "Sky");
            Info.Text = third ? "Co-op support for Rayman 3 is coming later." :
                managedNotice != null ? managedNotice :
                !located ? "Select Rayman2.exe in your GOG installation folder." :
                !install.Installed ? "Play downloads the co-op mod from GitHub automatically." :
                $"Co-op build  {install.Build}     •     {install.Game}";
            Info.ToolTip = Info.Text;
            panel?.SetControls(Hosting, busy, stopping);
        }

        void Status(string text) { Message.Text = text; Message.ToolTip = text; }
        async Task Check()
        {
            if (RecompLauncher.Managed)
            {
                Status("RecompLauncher manages RayTogether and co-op updates.");
                managedNotice = await Updates.ManagedNotice();
                RenderState();
                return;
            }
            checking = true;
            Status("Checking GitHub Releases…");
            RenderState();
            var app = Updates.Latest(Updates.Launcher);
            var kit = Updates.Latest(Updates.Mod);
            try { await Task.WhenAll(app, kit); }
            catch (Exception ex) { Debug.WriteLine(ex.Message); }
            launcher = app.Status == TaskStatus.RanToCompletion ? app.Result : null;
            modCheckFailed = kit.Status != TaskStatus.RanToCompletion;
            mod = modCheckFailed ? null : kit.Result;
            lastCheck = DateTime.UtcNow;
            checking = false;
            string checkStatus = modCheckFailed
                ? (install.Installed ? "Couldn’t reach GitHub. Your installed build is available." : "Couldn’t check for co-op releases. Click refresh to retry.")
                : mod == null && !install.Installed ? Unreleased
                : HasUpdate ? (install.Installed ? "Co-op will update on your next launch." : "Co-op will download from GitHub on first launch.")
                : launcher != null ? "A launcher update is available."
                : app.Status != TaskStatus.RanToCompletion ? "Couldn’t check for launcher updates." : "Up to date";
            if (!busy) Status(checkStatus);
            RenderState();
        }

        static string FolderText(string path, string exe, bool found) =>
            path == "" ? "Not set  •  Select " + exe : found ? path : "Not found  •  " + path;

        bool ChooseGame(bool rayman3 = false)
        {
            var title = rayman3 ? "Rayman 3" : "Rayman 2";
            var exe = rayman3 ? "Rayman3.exe" : "Rayman2.exe";
            var folder = rayman3 ? install.Game3 : install.Game;
            var pick = new OpenFileDialog { Title = "Locate " + title, FileName = exe,
                Filter = $"{title} ({exe})|{exe}", CheckFileExists = true };
            if (Directory.Exists(folder)) pick.InitialDirectory = folder;
            if (pick.ShowDialog(this) != true) return false;
            if (!string.Equals(Path.GetFileName(pick.FileName), exe, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Select " + exe + " in your game folder.");
            if (rayman3) install.SaveGame3(Path.GetDirectoryName(pick.FileName));
            else install.SaveGame(Path.GetDirectoryName(pick.FileName));
            return true;
        }

        IProgress<double> DownloadProgress() => new Progress<double>(value =>
        {
            Progress.IsIndeterminate = false;
            Progress.Value = value;
        });

        async Task Work(Func<Task> action)
        {
            if (busy) return;
            busy = true;
            Progress.Visibility = Visibility.Visible;
            Progress.IsIndeterminate = true;
            RenderState();
            try { await action(); }
            catch (Exception ex)
            {
                Status(ex.Message);
                MessageBox.Show(this, ex.Message, "RayTogether", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
            finally
            {
                busy = false;
                Progress.Visibility = Visibility.Collapsed;
                RenderState();
            }
        }

        async Task<bool> Prepare()
        {
            if (!Installation.ValidGame(install.Game) && !ChooseGame()) return false;
            // A running client and its dedicated server must use the same build.
            if (!RecompLauncher.Managed && !Hosting && game == null)
            {
                if (!checking && (modCheckFailed || DateTime.UtcNow - lastCheck > TimeSpan.FromMinutes(5)))
                    checkTask = Check();
                await checkTask;
                if (HasUpdate) await GetMod();
                else if (!install.Installed)
                    throw new InvalidOperationException(modCheckFailed
                        ? "Couldn’t check GitHub for Rayman 2 co-op. Check your connection and try again."
                        : Unreleased);
            }
            await install.Prerequisites(Status, DownloadProgress());
            return true;
        }

        async Task GetMod()
        {
            Status("Downloading and verifying co-op " + mod.Version + "…");
            await install.UpdateMod(mod, DownloadProgress());
            Status("Installed co-op " + mod.Version + ".");
        }

        async void PlayClick(object sender, RoutedEventArgs e)
        {
            if (third || game != null) return;
            await Work(async () =>
            {
                if (!Installation.ValidGame(install.Game))
                {
                    ChooseGame();
                    return;
                }
                if (!await Prepare()) return;
                Status("Starting Rayman 2…");
                gameStarted = DateTime.UtcNow;
                game = install.Start("play", text => Dispatcher.BeginInvoke(new Action(() =>
                    Status(text.StartsWith("Share this compatibility code") ? "Playing Rayman 2  •  " + text : text))));
                _ = Observe(game, false);
            });
        }

        async Task Observe(Process process, bool server)
        {
            await Task.Run(() => process.WaitForExit());
            int result = process.ExitCode;
            process.Dispose();
            if (server)
            {
                stopping = Hosting = serverReady = false;
                try { File.Delete(stopFile); } catch (IOException ex) { panel.Log(ex.Message); }
                panel.Log("Server stopped (exit " + result + ").");
                Status(result == 0 ? "Server stopped." : "Server stopped. Check the server console.");
                if (!IsVisible) Restore();
            }
            else
            {
                game = null;
                if (result == 0) Status(Hosting ? "Game closed. The dedicated server is still running." : "Game closed.");
                else if (CrashReports.IsCrash(result))
                {
                    try
                    {
                        lastReport = reports.Record(result, gameStarted, install.Build, Hosting);
                        Status("Rayman 2 crashed. A local report is ready." + (Hosting ? " Your server is still running." : ""));
                    }
                    catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
                    {
                        lastReport = null;
                        Status($"Rayman 2 crashed (0x{result:X8}). Couldn’t save the report: {ex.Message}");
                    }
                }
                if ((!Hosting || CrashReports.IsCrash(result)) && !IsVisible) Restore();
            }
            RenderState();
            panel?.RefreshStories();
        }

        void ReportGameCrash(object sender, RoutedEventArgs e)
        {
            if (third || lastReport == null) return;
            try
            {
                CrashReports.Offer(this, CrashReports.GameDraft(lastReport),
                    "The draft includes the game exit code, failure category, co-op build, launcher and Windows versions, and hosting status.");
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException || ex is InvalidDataException)
            {
                lastReport = reports.Latest();
                RenderState();
                Status("Couldn’t read this game crash report. No report was sent.");
            }
        }

        void DownloadCrash(object sender, RoutedEventArgs e)
        {
            var report = lastReport;
            if (!File.Exists(report))
            {
                lastReport = reports.Latest();
                RenderState();
                Status("The selected report is no longer available.");
                return;
            }
            var dialog = new SaveFileDialog { Title = "Save Rayman 2 crash log", Filter = "ZIP archive (*.zip)|*.zip",
                DefaultExt = ".zip", FileName = Path.GetFileName(report), OverwritePrompt = true };
            if (dialog.ShowDialog(this) != true) return;
            try
            {
                if (!string.Equals(report, dialog.FileName, StringComparison.OrdinalIgnoreCase))
                    File.Copy(report, dialog.FileName, true);
                Status("Crash log saved. No data was uploaded.");
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
            {
                Status("Couldn’t save the ZIP: " + ex.Message);
            }
        }

        internal async Task StartServer(string ip, int port, int capacity, StorySlot slot)
        {
            if (Hosting) return;
            await Work(async () =>
            {
                if (!await Prepare()) return;
                stopFile = Path.Combine(install.Root, "stop-" + Guid.NewGuid().ToString("N"));
                panel.Log($"Starting dedicated server on {ip}:{port}…");
                var proc = install.Start("server", text => Dispatcher.BeginInvoke(new Action(() =>
                {
                    panel.Log(text);
                    if (text == "READY " + port && Hosting && !stopping)
                    {
                        serverReady = true;
                        Status($"Server online. On this PC, join at 127.0.0.1:{port}.");
                        RenderState();
                    }
                })),
                    ip, port.ToString(), capacity.ToString(), slot.Number.ToString(), stopFile, slot.Identity ?? "new");
                Hosting = true;
                Status("Starting dedicated server…");
                _ = Observe(proc, true);
            });
        }

        internal void StopServer()
        {
            if (!Hosting || stopping) return;
            try
            {
                File.WriteAllText(stopFile, "");
                stopping = true;
                panel.Log("Stopping the server safely…");
                RenderState();
            }
            catch (IOException ex) { panel.Log(ex.Message); }
        }

        void ServerClick(object sender, RoutedEventArgs e)
        {
            if (panel == null) panel = new ServerWindow(this, install) { Owner = this };
            panel.RefreshStories();
            RenderState();
            panel.Show();
            panel.Activate();
        }
        void BrowseClick(object sender, RoutedEventArgs e) { folders = !folders; RenderState(); }
        async void SelectFolder(object sender, RoutedEventArgs e) => await Work(() =>
        {
            if (ChooseGame(sender == Pick3)) Status(sender == Pick3 ? "Rayman 3 folder saved." : "Rayman 2 folder saved.");
            return Task.CompletedTask;
        });
        async void UpdateModClick(object sender, RoutedEventArgs e) => await Work(GetMod);
        async void CheckClick(object sender, RoutedEventArgs e) => await (checkTask = Check());
        async void UpdateAppClick(object sender, RoutedEventArgs e) => await Work(async () =>
        {
            Status("Verifying launcher update…");
            await Updates.StartUpdate(launcher, DownloadProgress());
            Application.Current.Shutdown();
        });
        void SelectSecond(object sender, RoutedEventArgs e) { folders = false; third = false; RenderState(); }
        void SelectThird(object sender, RoutedEventArgs e) { folders = false; third = true; RenderState(); }
        void MinimizeClick(object sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;
        void MaximizeClick(object sender, RoutedEventArgs e) =>
            WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
        void CloseClick(object sender, RoutedEventArgs e) => Close();
        void GitHubClick(object sender, RoutedEventArgs e) => Process.Start("https://github.com/" + Updates.Launcher);
        void Restore()
        {
            tray.Visible = false;
            Show();
            WindowState = WindowState.Normal;
            Activate();
        }
        void ClosingWindow(object sender, CancelEventArgs e)
        {
            if (Hosting || game != null || busy)
            {
                e.Cancel = true;
                if (busy) return;
                panel?.Hide();
                Hide();
                tray.Visible = true;
                tray.ShowBalloonTip(3000, "RayTogether", Hosting ? "Your dedicated server is still running." :
                    "Double-click the tray icon to reopen RayTogether.", Tray.ToolTipIcon.Info);
            }
            else { timer.Stop(); flakes.Stop(); tray.Dispose(); show.Dispose(); }
        }
    }
}
