# Exercise the compiled WPF window without showing it, starting a game or using the network.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,System.Net.Http,System.Drawing
Add-Type -ReferencedAssemblies System.Net.Http,System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

public sealed class ArtHandler : HttpMessageHandler {
    public int Pictures, Metadata;
    public bool Offline;
    public string Invalid;
    public bool HoldFirst;
    public readonly TaskCompletionSource<HttpResponseMessage> First = new TaskCompletionSource<HttpResponseMessage>();
    public volatile HttpResponseMessage Delayed;
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage req, CancellationToken token) {
        var uri = req.RequestUri;
        if (uri.Host == "api.github.com") {
            Interlocked.Increment(ref Metadata);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
        }
        Interlocked.Increment(ref Pictures);
        if (Offline || req.Method != HttpMethod.Get || uri.Scheme != "https" || uri.Host != "images.gog-statics.com" ||
            uri.Query.Length != 0 || !uri.IsDefaultPort)
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
        var name = uri.AbsolutePath;
        int width = name.StartsWith("/873425bd") ? 22 : name.StartsWith("/18256c04") ? 33 :
                    name.StartsWith("/ca00658a") ? 12 : name.StartsWith("/70f8a7af") ? 13 : 0;
        if (Invalid == "dimensions") width = 4097;
        using (var bmp = new Bitmap(width, 10))
        using (var stream = new MemoryStream()) {
            bmp.Save(stream, name.EndsWith(".jpg") ? ImageFormat.Jpeg : ImageFormat.Png);
            byte[] data = Invalid == "size" ? new byte[(8 << 20) + 1] :
                          Invalid == "format" ? new byte[32] : stream.ToArray();
            var result = new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(data) };
            if (HoldFirst && width == 22) {
                Delayed = result;
                return First.Task;
            }
            return Task.FromResult(result);
        }
    }
}
'@

$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path "$PSScriptRoot\..\bin\Release\net48\RayTogether.exe").Path)
[Windows.Application]::ResourceAssembly = $assembly
# Only load the styles. Constructing RayTogether.App would queue its real OnStartup.
$app = [Windows.Application]::new()
$styles = Get-Content "$PSScriptRoot\..\App.xaml" -Raw
$styles = $styles.Split([string[]]@('<Application.Resources>', '</Application.Resources>'), [StringSplitOptions]::None)[1]
$app.Resources = [Windows.Markup.XamlReader]::Parse(
    '<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">' +
    $styles + '</ResourceDictionary>')
$app.ShutdownMode = 'OnExplicitShutdown'
$instance = [Reflection.BindingFlags]'Instance,NonPublic'
$static = [Reflection.BindingFlags]'Static,NonPublic'
$window = $assembly.GetType('RayTogether.MainWindow', $true)
$install = $assembly.GetType('RayTogether.Installation', $true)
$updates = $assembly.GetType('RayTogether.Updates', $true)
$images = $assembly.GetType('RayTogether.Artwork', $true).GetField('Images', $static)
$handler = [ArtHandler]::new()
$http = [Net.Http.HttpClient]::new($handler)
$production = $images.GetValue($null)
if ($production.BaseAddress.AbsoluteUri -cne 'https://images.gog-statics.com/' -or
    $production.MaxResponseContentBufferSize -ne 8MB -or $production.Timeout.TotalSeconds -gt 10) {
    throw 'Unexpected artwork download settings'
}
$http.BaseAddress = $production.BaseAddress
$http.MaxResponseContentBufferSize = $production.MaxResponseContentBufferSize
$images.SetValue($null, $http)
$updates.GetField('Http', $static).SetValue($null, $http)

function Check-Window([string]$Root) {
    $installation = $install.GetConstructor($instance, $null, [type[]]@([string]), $null).Invoke(@($Root))
    $w = $window.GetConstructor($instance, $null, [type[]]@($install), $null).Invoke(@($installation))
    $window.GetField('timer', $instance).GetValue($w).Stop()
    try {
        $w.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.FrameworkElement]::LoadedEvent))
        $art = $window.GetField('art', $instance).GetValue($w)
        $icon2 = $w.FindName('Icon2')
        $icon3 = $w.FindName('Icon3')
        $banner = $w.FindName('Banner')
        $limit = [DateTime]::UtcNow.AddSeconds(8)
        if ($handler.HoldFirst) {
            $w.FindName('Third').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            while (!$art[1] -or !$handler.Delayed) {
                if ([DateTime]::UtcNow -gt $limit) { throw 'Loading one image blocked another' }
                $w.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{})
            }
            if ($art[0] -or $banner.ImageSource.PixelWidth -ne 33 -or
                !$window.GetField('checkTask', $instance).GetValue($w).IsCompleted) { throw 'Artwork blocked startup' }
            $handler.First.SetResult($handler.Delayed)
        }
        while (!$art[0] -or !$art[1] -or !$icon2.Source -or !$icon3.Source) {
            if ([DateTime]::UtcNow -gt $limit) { throw "Window artwork missing: $Root, $($handler.Pictures) requests" }
            $w.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{})
        }
        $width = if ($handler.HoldFirst) { 33 } else { 22 }
        if ($icon2.Source.PixelWidth -ne 12 -or $icon3.Source.PixelWidth -ne 13 -or
            $banner.ImageSource.PixelWidth -ne $width) { throw 'Incorrect icons or stale banner' }
        $w.FindName('Third').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        if ($banner.ImageSource.PixelWidth -ne 33 -or $w.FindName('Play').IsEnabled) { throw 'Incorrect Rayman 3 preview' }
        $w.FindName('Second').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        if ($banner.ImageSource.PixelWidth -ne 22 -or !$w.FindName('Play').IsEnabled -or
            !$w.FindName('Server').IsEnabled) { throw 'Incorrect Rayman 2 selection' }
    } finally { $w.Close() }
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('rt-art-' + [guid]::NewGuid().ToString('N'))
try {
    $env:RECOMPLAUNCHER = '1'
    $handler.HoldFirst = $true
    Check-Window "$tmp\managed"
    $handler.HoldFirst = $false
    $cache = "$tmp\managed\cache\artwork"
    if ($handler.Pictures -ne 4 -or $handler.Metadata -ne 1 -or @(Get-ChildItem $cache).Count -ne 4) {
        throw 'Expected managed notice and four images'
    }
    $handler.Offline = $true
    Check-Window "$tmp\managed"
    if ($handler.Pictures -ne 4) { throw 'Cached images requested again' }
    $handler.Offline = $false
    [IO.File]::WriteAllText((Get-ChildItem $cache -Filter '*.jpg')[0].FullName, 'corrupt')
    Check-Window "$tmp\managed"
    if ($handler.Pictures -ne 5 -or (Test-Path "$cache\*.part")) { throw 'Broken cache recovery failed' }
    try {
        $updates.GetMethod('Download', $static).Invoke($null, @('https://example.org/', "$tmp\file", 100L, $null, $null)).GetAwaiter().GetResult()
        throw 'Managed download accepted'
    } catch {
        if ($_.Exception.GetBaseException().Message -cne 'Downloads are managed by RecompLauncher.') { throw }
    }
    $env:RECOMPLAUNCHER = '0'
    Check-Window "$tmp\standalone"
    if ($handler.Pictures -ne 9 -or $handler.Metadata -ne 5 -or @(Get-ChildItem "$tmp\standalone\*.jpg").Count -ne 2) {
        throw 'Standalone artwork, update check or cache location changed'
    }
    $handler.Offline = $true
    Check-Window "$tmp\standalone"
    if ($handler.Pictures -ne 9) { throw 'Standalone cache not reused' }
    $env:RECOMPLAUNCHER = '1'
    $load = $assembly.GetType('RayTogether.Artwork', $true).GetMethod('Load', $static)
    foreach ($fault in 'offline','format','size','dimensions') {
        $handler.Offline = $fault -eq 'offline'
        $handler.Invalid = $fault
        $request = $load.Invoke($null, @("$tmp\failed", 0, $false))
        try { $null = $request.GetAwaiter().GetResult() } catch { if (!$request.IsFaulted) { throw } }
        if (!$request.IsFaulted -or (Test-Path "$tmp\failed")) { throw "Cached a bad response: $fault" }
    }
    $handler.Invalid = ''
    # A portable library can be readable with no space available for cache files.
    $null = [IO.Directory]::CreateDirectory("$tmp\failed")
    [IO.File]::WriteAllText("$tmp\failed\cache", 'retain')
    Check-Window "$tmp\failed"
    if ([IO.File]::ReadAllText("$tmp\failed\cache") -cne 'retain') { throw 'Cache collision overwrote a file' }
    'PASS managed and standalone library icons, both banners, offline cache, corrupt image recovery and update isolation'
} finally {
    $http.Dispose()
    if (Test-Path $tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp }
}
