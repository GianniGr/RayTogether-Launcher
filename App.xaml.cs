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
            try
            {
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
                MessageBox.Show(ex.Message, "RayTogether", MessageBoxButton.OK, MessageBoxImage.Error);
                Shutdown(1);
            }
        }
    }
}
