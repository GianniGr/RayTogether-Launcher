using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Windows;
using System.Windows.Media;

namespace RayTogether
{
    public partial class ServerWindow : Window
    {
        readonly MainWindow main;
        readonly Installation install;
        readonly Stopwatch uptime = new Stopwatch();
        bool loading, busy, stopping;
        string HostAddress => Address.SelectedValue as string;
        StorySlot Selected => Mode.SelectedItem as StorySlot;

        internal ServerWindow(MainWindow main, Installation install)
        {
            this.main = main;
            this.install = install;
            InitializeComponent();
            foreach (var adapter in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (adapter.OperationalStatus != OperationalStatus.Up) continue;
                foreach (var item in adapter.GetIPProperties().UnicastAddresses)
                {
                    if (item.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    var b = item.Address.GetAddressBytes();
                    if (b[0] == 10 || b[0] == 192 && b[1] == 168 || b[0] == 172 && b[1] >= 16 && b[1] < 32 ||
                        b[0] == 100 && b[1] >= 64 && b[1] < 128 ||
                        b[0] == 26 && adapter.Description.StartsWith("Famatech Radmin VPN Ethernet Adapter"))
                        Address.Items.Add(new { IP = item.Address.ToString(), Label = $"{item.Address}   •   {adapter.Name}" });
                }
            }
            Address.Items.Add(new { IP = "127.0.0.1", Label = "127.0.0.1   •   This PC only" });
            Address.SelectedIndex = 0;
        }

        internal async void RefreshStories()
        {
            if (loading || main.Hosting) return;
            loading = true;
            UpdateStart();
            Mode.IsEnabled = false;
            var previous = Selected;
            StorySlot[] slots;
            try { slots = await install.InspectStories(); }
            catch (Exception ex)
            {
                Log("Couldn't check saves: " + ex.Message);
                slots = Enumerable.Range(1, 3).Select(_ => new StorySlot { State = "unreadable" }).ToArray();
            }
            for (int i = 0; i < slots.Length; ++i) slots[i].Number = i + 1;
            var choices = slots.Append(new StorySlot { State = "quick" }).ToArray();
            Mode.ItemsSource = choices;
            Mode.SelectedItem = choices.FirstOrDefault(s => s.Playable && s.Number == previous?.Number &&
                (s.Identity == previous.Identity || previous.State == "new"))
                ?? choices.Where(s => s.Playable).OrderByDescending(s => s.Saved).First();
            loading = false;
            Mode.IsEnabled = true;
            UpdateStart();
        }

        void ModeChanged(object sender, RoutedEventArgs e) => UpdateStart();

        void EndpointChanged(object sender, RoutedEventArgs e)
        {
            if (Copy == null || HostAddress == null) return;
            bool local = HostAddress == "127.0.0.1";
            LocalEndpoint.Text = "127.0.0.1:" + Port.Text;
            NetworkHint.Text = local ? "   •   Only players on this PC can join." :
                $"   •   Friends join at {HostAddress}:{Port.Text}";
            HostHelpText.Text = local
                ? "Only this PC can join at 127.0.0.1. Select a shared LAN or VPN address to let friends join too."
                : "Friends enter this IP address to join your server. On this PC, use 127.0.0.1 instead. Everyone uses the same TCP port.";
            System.Windows.Automation.AutomationProperties.SetHelpText(HostHelp, HostHelpText.Text);
            Copy.IsEnabled = !local && int.TryParse(Port.Text, out int port) && port > 0 && port <= 65535;
        }

        void UpdateStart()
        {
            Start.IsEnabled = !stopping && (main.Hosting || (!busy && !loading && Selected?.Playable == true));
        }

        internal void Log(string text)
        {
            if (text.StartsWith("READY ", StringComparison.Ordinal)) uptime.Restart();
            if (Output.Text.Length > 60000) Output.Text = Output.Text.Substring(20000);
            Output.AppendText(text + Environment.NewLine);
            Output.ScrollToEnd();
        }
        internal void TickClock() => Clock.Text = uptime.IsRunning ? "●  Online    " + uptime.Elapsed.ToString(@"hh\:mm\:ss") : "Starting…";
        internal void SetControls(bool running, bool busy, bool stopping)
        {
            this.busy = busy;
            this.stopping = stopping;
            Options.IsEnabled = !running && !busy;
            UpdateStart();
            Start.Content = stopping ? "Stopping…" : running ? "Stop server" : "Start server";
            Start.Background = running ? Brushes.LightCoral : (Brush)FindResource("Sky");
            if (!running) { uptime.Reset(); Clock.Text = "Offline"; }
            else TickClock();
        }
        async void ToggleServer(object sender, RoutedEventArgs e)
        {
            if (main.Hosting) { main.StopServer(); return; }
            if (HostAddress == null || !int.TryParse(Port.Text, out int port) || port < 1 || port > 65535)
            {
                Log("Enter a valid IPv4 address and TCP port from 1 to 65535.");
                return;
            }
            if (Selected?.Playable == true)
                await main.StartServer(HostAddress, port, Capacity.SelectedIndex + 2, Selected);
        }
        void CopyClick(object sender, RoutedEventArgs e)
        {
            try { Clipboard.SetText(HostAddress); Log($"Host IP copied. Enter port {Port.Text} separately."); }
            catch (Exception ex) { Log(ex.Message); }
        }
        void ClosingPanel(object sender, CancelEventArgs e)
        {
            e.Cancel = true;
            Hide();
        }
    }
}
