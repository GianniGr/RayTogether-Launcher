using System;
using System.Threading;
using System.Windows;

namespace RayTogether
{
    public partial class App : Application
    {
        Mutex instance;
        protected override void OnStartup(StartupEventArgs e)
        {
            base.OnStartup(e);
            AppDomain.CurrentDomain.UnhandledException += (_, failure) =>
            {
                if (!failure.IsTerminating || !(failure.ExceptionObject is Exception error)) return;
                try
                {
                    string root = RecompLauncher.Managed ? RecompLauncher.Data :
                        System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RayTogether");
                    new CrashReports(root).RecordLauncher(error);
                }
                catch { /* Reporting must never obscure the original fatal exception. */ }
            };
            try
            {
                if (RecompLauncher.Managed)
                {
                    // A standalone session may already be running with a different
                    // build and save directory. Never redirect Play to that window.
                    instance = new Mutex(true, @"Local\RayTogether.RecompLauncher", out bool acquired);
                    if (!acquired) { Shutdown(12); return; }
                    var installation = new Installation(RecompLauncher.Data);
                    int? code = RecompLauncher.Run(installation, e.Args);
                    if (code.HasValue) { Shutdown(code.Value); return; }
                    MainWindow = new MainWindow(installation);
                    MainWindow.Show();
                    return;
                }
                if (e.Args.Length == 3 && e.Args[0] == "--apply")
                {
                    Updates.Apply(e.Args[1], e.Args[2]);
                    Shutdown();
                    return;
                }
                instance = new Mutex(true, @"Local\RayTogether.Desktop", out bool first);
                if (!first)
                {
                    using (var signal = EventWaitHandle.OpenExisting(@"Local\RayTogether.Show")) signal.Set();
                    Shutdown();
                    return;
                }
                MainWindow = new MainWindow();
                MainWindow.Show();
            }
            catch (Exception ex)
            {
                if (RecompLauncher.Managed)
                {
                    Console.Error.WriteLine(ex.Message);
                    Shutdown(11);
                    return;
                }
                MessageBox.Show(ex.Message, "RayTogether", MessageBoxButton.OK, MessageBoxImage.Error);
                Shutdown(1);
            }
        }
    }
}
