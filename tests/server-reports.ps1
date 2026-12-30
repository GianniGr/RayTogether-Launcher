# No game, listener, network, installed data or visible windows. Run in Windows PowerShell -STA.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem,PresentationFramework,PresentationCore
Add-Type -Path "$PSScriptRoot\ServerProbe.cs"
$env:SDL_AUDIO_DRIVER = $env:SDL_AUDIODRIVER = 'dummy'
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path "$PSScriptRoot\..\bin\Release\net48\RayTogether.exe").Path)
$instance = [Reflection.BindingFlags]'Instance,NonPublic'
$static = [Reflection.BindingFlags]'Static,NonPublic'
$type = $assembly.GetType('RayTogether.CrashReports', $true)
$server = $assembly.GetType('RayTogether.ServerReport', $true)
$reportsCtor = $type.GetConstructor($instance, $null, [type[]]@([string]), $null)
$observerCtor = $server.GetConstructor($instance, $null, [type[]]@($type, [string], [int]), $null)
$read = $server.GetMethod('Read', $instance)
$finish = $server.GetMethod('Finish', $instance)
$latest = $type.GetMethod('Latest', $instance)
$recent = $type.GetMethod('Recent', $instance)
$draft = $type.GetMethod('GameDraft', $static)
$copy = $type.GetMethod('Copy', $static)
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('rt-server-' + [guid]::NewGuid().ToString('N'))
$tag = '012345abcdef'
$private = 'C:\private\myname\secret.txt 26.0.0.4 token=secret'
$denied = 'private|secret|myname|26\.0\.0\.4|192\.168\.|DEADBEEF|bad-module|aabbccdd|LEAK'
$complete = 'Campaign complete. Shared progress saved.'
$engine = 'HOST ENDED 2026-12-29 18:48:30 Learn_31 0 0x00000001 REJECT COLLECTIBLES'
$crash = 'HOST ENDED 2026-12-29 18:48:30 Water_20 3119 0xc0000005 CRASH: exception 0xc0000005 at 0xDEADBEEF, reading 0xAABBCCDD, in bad-module.dll+123'
function New-Observer([int]$Port = 12345, [string]$Build = $tag) {
    $observerCtor.Invoke(@($reports, $Build, $Port))
}
function Feed($Observer, [string[]]$Lines) {
    foreach ($line in $Lines) {
        $hide = $read.Invoke($Observer, @([string]$line))
        if ($hide -ne ($line -cmatch '^RT-(MENU|MOD) ')) { throw "Bridge visibility: $line" }
    }
}
function End-Host($Observer, [int]$Code, [bool]$Requested = $false) {
    $finish.Invoke($Observer, @($Code, $Requested))
}
function Latest-Report { $latest.Invoke($reports, @()) }
function Read-Report([string]$File) {
    if (!$File -or (Split-Path $File -Leaf) -cnotmatch '^Rayman2-Server-[0-9]{8}-[0-9]{6}-(?:[a-f0-9]{32}|p[0-9]{14}-[a-f0-9]{16})\.zip$') { throw 'No server ZIP' }
    $zip = [IO.Compression.ZipFile]::OpenRead($File)
    try {
        if ($zip.Entries.Count -ne 1 -or $zip.Entries[0].FullName -cne 'crash.txt' -or
            $zip.Entries[0].Length -gt 2048) { throw 'Unexpected report contents' }
        $reader = [IO.StreamReader]::new($zip.Entries[0].Open())
        try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
    $url = [uri]::UnescapeDataString($draft.Invoke($null, @($File)))
    if (!$url.StartsWith('https://github.com/GianniGr/rayman2-online/issues/new?template=crash-report.md&labels=crash-report&')) { throw 'Wrong server draft destination' }
    if ($url -match '\bUTC\b|Recent server events|HOST ENDED|\.zip') { throw 'Local history in server draft' }
    if (($url + $text) -match $denied) { throw 'Private fixture field in server report' }
    if (!$text.StartsWith("RayTogether / Rayman 2 server report`r`nRecorded UTC: ") -or
        !$text.Contains('Recent server events:')) { throw 'Wrong report type' }
    $text
}
function Expect([string]$Text, [string[]]$Fields) {
    foreach ($field in $Fields) {
        if (!$Text.Contains($field)) { throw "Missing $field in $Text" }
    }
}
function Expect-Exit($Observer, [int]$Code, [string[]]$Fields) {
    $prior = @($recent.Invoke($reports,@()))
    $message = End-Host $Observer $Code $true
    if ($message -notlike '*A server report is ready.') { throw "No report for exit ${Code}: $message" }
    $written = @(Get-ChildItem "$tmp\CrashReports\*.zip" | Where-Object { $_.FullName -notin $prior })
    if ($written.Count -ne 1) { throw "Expected one new report for exit $Code" }
    Expect (Read-Report $written[0].FullName) $Fields
    if ((Latest-Report) -cne $written[0].FullName) { throw "Latest missed the new report for exit $Code" }
}
function Bad-Draft([string]$Text, [string]$Damage = '') {
    [IO.File]::WriteAllText("$tmp\edit\crash.txt", $Text)
    $file = "$tmp\bad.zip"
    if ($Damage -eq 'extra') { [IO.File]::WriteAllText("$tmp\edit\private.txt", $private) }
    [IO.Compression.ZipFile]::CreateFromDirectory("$tmp\edit", $file)
    try {
        if ($Damage -eq 'size') { [IO.File]::AppendAllText($file, ('a' * 16385)) }
        if ($Damage -eq 'invalid') { [IO.File]::WriteAllText($file, 'invalid ZIP') }
        $null = $draft.Invoke($null, @($file))
        throw 'Edited report accepted'
    } catch [System.Management.Automation.MethodInvocationException] {
        # ZipArchive wraps a short central directory's seek error.
        $cause = $_.Exception
        while ($cause -and $cause -isnot [IO.InvalidDataException]) { $cause = $cause.InnerException }
        if (!$cause) { throw }
    } finally {
        [IO.File]::Delete($file)
        [IO.File]::Delete("$tmp\edit\private.txt")
    }
}
function Inert-Install([string]$Root) {
    $item = $installation.GetConstructor($instance,$null,[type[]]@([string]),$null).Invoke(@($Root))
    # This directory contains no executable game or mod. Use the actual
    # Installation.Start paths and two asynchronous redirected readers.
    $fake = "$Root\fake"
    foreach ($name in 'Rayman2.exe','ubi.ini','DLL/Snd_Cpa.ini','Data/Game.dsb','Data/World/Levels/Fix.sna',
                      'Data/World/Levels/Jail_10/Jail_10.sna','Data/World/Levels/Jail_20/Jail_20.sna',
                      'Data/World/Levels/Water_10/Water_10.sna') {
        $file = Join-Path $fake $name
        $null = [IO.Directory]::CreateDirectory((Split-Path $file))
        [IO.File]::WriteAllText($file,'')
    }
    [IO.File]::WriteAllText("$Root\game.txt",$fake)
    $null = [IO.Directory]::CreateDirectory("$Root\OpenSpace-Coop")
    $null = [IO.Directory]::CreateDirectory("$Root\cache")
    [IO.File]::WriteAllText("$Root\OpenSpace-Coop\build.txt",$tag)
    [IO.File]::WriteAllText("$Root\OpenSpace-Coop\launch.py",'raise AssertionError()')
    $installation.GetField('python',$instance).SetValue($item, (Get-Command python -CommandType Application | Select-Object -First 1).Source)
    @'
from pathlib import Path
import os, sys, time
assert os.environ["SDL_AUDIO_DRIVER"] == os.environ["SDL_AUDIODRIVER"] == "dummy"
assert Path.cwd() == Path(__file__).parent / "OpenSpace-Coop"
print("RT-MOD v0.5.1")
if sys.argv[1] == "play":
    print("RT-MENU BEGIN")
    print("RT-MENU HOST ENDED 2026-12-29 18:48:30 Learn_31 0 0x00000001 REJECT COLLECTIBLES")
    print("RT-MENU END EXIT 00000001")
    print("Normal client output")
else:
    assert sys.argv[1] == "server"
    print("READY 12345")
    print("Starting Learn_30")
    until = time.monotonic() + 5
    while not Path(sys.argv[3]).exists():
        assert time.monotonic() < until
        time.sleep(.005)
    if sys.argv[4] == "stop":
        sys.exit(0)
    if sys.argv[4] == "error":
        print("Unexpected map boundary: private", file=sys.stderr)
    else:
        print("Session ended. Reconnect after the next READY.")
        if sys.argv[4] == "next":
            print("READY 12345")
            print("Starting Water_20")
        print("Invalid map entry: private")
    sys.exit(1)
'@ | Set-Content "$Root\bridge.py" -Encoding ASCII
    $item
}
function Observe-Client($WindowObject, $InstallObject) {
    # Keep a hidden launcher hidden on successful client exit, as it would
    # be while also hosting. No tray icon is displayed by this test.
    $hosting = $window.GetField('<Hosting>k__BackingField',$instance)
    $hosting.SetValue($WindowObject,$true)
    $o = $window.GetMethod('WatchHost',$instance).Invoke($WindowObject,@(0))
    $probe = [ServerProbe]::new($o,$null,'RT-MENU END EXIT 00000001')
    $old = [Threading.SynchronizationContext]::Current
    $ctx = [Windows.Threading.DispatcherSynchronizationContext]::new($WindowObject.Dispatcher)
    [Threading.SynchronizationContext]::SetSynchronizationContext($ctx)
    try {
        $child = $installation.GetMethod('Start',$instance).Invoke($InstallObject,@('play',$probe.Receive,[string[]]@()))
        if (!$probe.Entered.Wait(5000) -or !$child.WaitForExit(5000) -or $child.ExitCode -ne 0) { throw 'Stand-in client failed' }
        $task = $window.GetMethod('Observe',$instance).Invoke($WindowObject,@($child,$o,$false))
        if ($task.IsCompleted) { throw 'Observe ignored the final client callback' }
        $probe.Release.Set()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        do {
            $WindowObject.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{})
            if ($clock.ElapsedMilliseconds -gt 5000) { throw 'Observe did not drain' }
            if (!$task.IsCompleted) { [Threading.Thread]::Sleep(5) }
        } until ($task.IsCompleted)
        $null = $task.GetAwaiter().GetResult()
        $WindowObject.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{})
        if ($probe.Error) { throw $probe.Error }
        if ($WindowObject.IsVisible -or $WindowObject.FindName('Message').Text -cne 'Game closed. The dedicated server is still running.') {
            throw 'Unexpected client status'
        }
        $window.GetMethod('Status',$instance).Invoke($WindowObject,@('Normal client output'))
    } finally {
        $probe.Release.Set()
        [Threading.SynchronizationContext]::SetSynchronizationContext($old)
        $hosting.SetValue($WindowObject,$false)
        $probe.Dispose()
    }
}
try {
    $null = [IO.Directory]::CreateDirectory("$tmp\edit")
    $reports = $reportsCtor.Invoke(@([string]$tmp))
    foreach ($line in 'HOST PORT IN USE', 'Cannot lock save', 'READY 12346', 'READY 12345 ', $engine) {
        $o = New-Observer
        Feed $o @($line)
        if (End-Host $o 1) { throw 'Startup refusal treated as server crash' }
    }
    foreach ($last in "Disconnected $private", 'Session ended. Reconnect after the next READY.') {
        $o = New-Observer
        Feed $o @('READY 12345', 'Starting Water_10', $last)
        if (End-Host $o 0 $true) { throw 'Clean stop treated as server crash' }
    }
    $o = New-Observer
    Feed $o @('READY 12345', 'CAMPAIGN 42 Staff_10 123', $complete)
    if (End-Host $o 0) { throw 'Clean completion reported' }
    $o = New-Observer 0
    Feed $o @('READY 12345', $engine, 'RT-MENU END EXIT 00000001', 'LINK LOST', 'SERVER ENDED 1')
    if ((End-Host $o 1) -or (Test-Path "$tmp\CrashReports")) { throw 'Guest or unrelated launch reported' }
    $o = New-Observer
    Feed $o @('RT-MOD v0.5.0', 'READY 12345', 'Starting Learn_30', 'CAMPAIGN 23 Learn_30 110',
              "Connected $private", 'Changing level Learn_30 -> Learn_31', $engine, "Game launcher exited with code 1: $private")
    if ((Latest-Report) -or !(End-Host $o 1)) { throw 'Dedicated terminal report must wait for process exit' }
    $first = Latest-Report
    $text = Read-Report $first
    Expect $text @('Host: Dedicated server','Outcome: Host engine stopped','Server exit: 0x00000001','Engine exit: 0x00000001',
        'Last reported tick: 0','Level: Learn_31','Reason: REJECT COLLECTIBLES','Co-op version: v0.5.0',$tag,'CAMPAIGN Learn_30 110')
    $url = [uri]::UnescapeDataString($draft.Invoke($null, @($first)))
    Expect $url @('Learn_31','Host engine stopped','REJECT COLLECTIBLES','v0.5.0',$tag)
    if ($url.Contains('Learn_30') -or (End-Host $o 1)) { throw 'History exposed or exit processed twice' }
    if ($latest.Invoke($reportsCtor.Invoke(@([string]$tmp)), @()) -ne $first) { throw 'Not retained across restart' }
    $copy.Invoke($null, @($first, "$tmp\download.zip"))
    $copy.Invoke($null, @($first, $first))
    if ((Get-FileHash $first).Hash -ne (Get-FileHash "$tmp\download.zip").Hash) { throw 'Download changed the archive' }
    foreach ($needle in 'Host: Dedicated server','Host engine stopped','Level: Learn_31','Last reported tick: 0',
                        'Engine exit: 0x00000001','REJECT COLLECTIBLES','Co-op version: v0.5.0',$tag,'Launcher: ','Windows: ') {
        Bad-Draft $text.Replace($needle, $needle + '&LEAK')
    }
    foreach ($damage in 'extra','size','invalid') { Bad-Draft $text $damage }
    Bad-Draft ($text + ('a' * 2049))
    $edited = $text.Replace('CAMPAIGN Learn_30 110', $private)
    [IO.File]::WriteAllText("$tmp\edit\crash.txt", $edited)
    [IO.Compression.ZipFile]::CreateFromDirectory("$tmp\edit", "$tmp\history.zip")
    if ($draft.Invoke($null, @("$tmp\history.zip")) -cne $draft.Invoke($null, @($first))) { throw 'Edited history reached draft' }
    'PASS server report ZIP, restart, exact download, allowlisted draft, invalid edits and clean shutdowns'

    $o = New-Observer
    Feed $o @('RT-MOD v0.5.1', 'READY 12345', "$crash, started again")
    $recovery = Latest-Report
    if ($first -eq $recovery) { throw 'Automatic restart not captured while serving' }
    Expect (Read-Report $recovery) @('Automatic engine restart attempted','Server exit: pending','Engine exit: 0xC0000005',
        'Reason: Exception 0xC0000005','Last reported tick: 3119')
    Feed $o @('CAMPAIGN 24 Water_20 3120', $complete)
    if ((End-Host $o 0) -or (Latest-Report) -ne $recovery) { throw 'Recovery mislabeled as terminal' }
    $o = New-Observer
    Feed $o @('READY 12345', $crash)
    Expect-Exit $o 1 @('Host engine stopped','Exception 0xC0000005')
    foreach ($code in 1,-1,2,-1073741819) {
        $o = New-Observer
        Feed $o @('READY 12345','Starting Learn_31', $private)
        Expect-Exit $o $code @('Server exited unexpectedly','Reason: unknown',('Server exit: 0x{0:X8}' -f $code))
    }
    foreach ($stop in $true,$false) {
        $o = New-Observer
        Feed $o @('READY 12345','Starting Learn_31',"Unexpected map boundary: $private")
        if (!(End-Host $o 1 $stop)) { throw 'Lost map error' }
        Expect (Read-Report (Latest-Report)) @('Reason: Unexpected map boundary')
    }
    $timeout = 'No game exit after 30 s.'
    $unknown = $engine.Replace('REJECT COLLECTIBLES','no reason written')
    foreach ($order in 0,1,2) {
        $o = New-Observer
        if ($order -eq 0) { Feed $o @($timeout, 'READY 12345', $unknown) }
        if ($order -eq 1) { Feed $o @('READY 12345', $timeout, $unknown) }
        if ($order -eq 2) { Feed $o @('READY 12345', $unknown, $timeout) }
        if (!(End-Host $o 0 $true)) { throw 'Stop hid terminal engine line' }
        Expect (Read-Report (Latest-Report)) @('Host engine stopped', "Reason: $timeout",'Server exit: 0x00000000')
    }
    $rollover = 'Session ended. Reconnect after the next READY.'
    foreach ($bound in $true,$false) {
        $o = New-Observer
        Feed $o @('READY 12345','CAMPAIGN 42 Water_10 412', 'Checkpoint error', $rollover, "Invalid map entry $private")
        if ($bound) { Feed $o @('READY 12345') }
        if (!(End-Host $o 1)) { throw 'Lost rollover failure' }
        $text = Read-Report (Latest-Report)
        Expect $text @('Session rollover','Level: unknown','Last reported tick: unknown','Reason: Invalid map entry')
        if ($text -match 'Water_10|Checkpoint| 412\b') { throw 'Obsolete rollover context' }
    }
    $o = New-Observer
    Feed $o @('READY 12345', $complete)
    if (!(End-Host $o 1 $true)) { throw 'Completion hid nonzero process exit' }
    foreach ($code in 0,1,-1073741819) {
        $o = New-Observer
        Feed $o @('READY 12345', 'Starting Water_10', 'Session ended. Reconnect after the next READY.',
                  'READY 12345','Starting Water_20', "Snapshot relay stopped: $private")
        if (!(End-Host $o $code)) { throw "Unexpected exit $code missed" }
        $text = Read-Report (Latest-Report)
        Expect $text @('Server exited unexpectedly','Level: Water_20','Snapshot relay stopped',('Server exit: 0x{0:X8}' -f $code))
        if ($text.Contains('Water_10')) { throw 'Previous session carried over' }
    }
    $o = New-Observer
    Feed $o @("No world progress $private", 'READY 12345', 'Starting Water_20')
    $null = End-Host $o 1
    Expect (Read-Report (Latest-Report)) @('No world progress')
    $o = New-Observer 12345 $private
    Feed $o @("RT-MOD v1.2.3 $private", 'READY 12345', "CAMPAIGN 99 LEAK 101", ('a' * 513),
              'HOST ENDED 2026-12-29 18:48:30 LEAK 9999999999 0x00000001 REJECT SECRET')
    $null = End-Host $o 1
    Expect (Read-Report (Latest-Report)) @('Co-op build: unknown','Co-op version: unknown','Level: unknown',
        'Last reported tick: unknown','Reason: unknown')
    $o = New-Observer
    Feed $o @('READY 12345')
    1..13 | ForEach-Object { Feed $o @("CAMPAIGN $_ Jail_20 $_") }
    $null = End-Host $o 0
    $text = Read-Report (Latest-Report)
    if ([regex]::Matches($text, '(?m)^CAMPAIGN ').Count -ne 10) { throw 'Unbounded server history' }
    'PASS dedicated host: automatic restart, explicit failure during Stop, unexpected zero and nonzero exits, rollover and privacy'

    # Use the supervisor in the package that verify.ps1 just authenticated.
    # No game files are installed and no real server or client is started.
    $resource = $assembly.GetManifestResourceStream('RayTogether.bridge.py')
    try {
        $file = [IO.File]::Create("$tmp\bridge.py")
        try { $resource.CopyTo($file) } finally { $file.Dispose() }
    } finally { $resource.Dispose() }
    $pin = Get-Content "$PSScriptRoot\..\coop.json" -Raw | ConvertFrom-Json
    $archive = Join-Path (Split-Path $assembly.Location) "downloads\OpenSpace-Coop-4P-$($pin.build).zip"
    Push-Location $tmp
    try {
        $lines = @(& python -IB -u -X utf8 "$PSScriptRoot\host-reports.py" $archive $pin.sha256)
        if ($LASTEXITCODE -ne 0 -or ($lines -join "`n") -match $denied -or $lines[0] -cne 'RT-MOD v0.5.1') { throw 'Bridge handoff failed' }
    } finally { Pop-Location }
    $location = "$tmp\menu"
    $reports = $reportsCtor.Invoke(@($location))
    $o = New-Observer 0
    $seen = @{}
    $launches = @()
    $records = @()
    foreach ($line in $lines) {
        Feed $o @($line)
        foreach ($file in $recent.Invoke($reports, @())) {
            if ($seen[$file]) { continue }
            $seen[$file] = $true
            $records += Read-Report $file
        }
        if ($line -clike 'RT-MENU END *') { $launches += $records.Count }
    }
    if (($launches -join ',') -cne '1,2,2,3,4,4,5,6,7,8,9,11,15' -or (End-Host $o 1)) {
        throw "Host Game: reports after each host: $launches"
    }
    foreach ($record in $records) { Expect $record @('Host: Host Game','v0.5.1') }
    Expect $records[0] @('Level: Helic_10','Server exit: 0x00000000')
    Expect $records[1] @('Level: Learn_31','No world progress')
    Expect $records[2] @('Level: Learn_60','Server exited unexpectedly')
    Expect $records[3] @('Host engine stopped','REJECT COUNT_LAYOUT')
    Expect $records[4] @('Unexpected map boundary','Server exit: 0x00000001')
    Expect $records[5] @($timeout)
    Expect $records[6] @('Level: unknown','Server exited unexpectedly')
    Expect $records[7] @('Level: Ski_10','Server exited unexpectedly')
    Expect $records[8] @('Host engine stopped','Reason: unknown')
    Expect $records[9] @('Automatic engine restart attempted','Exception 0xC0000005')
    Expect $records[10] @('Host engine stopped','REJECT COUNT_LAYOUT')
    foreach ($i in 0..3) { Expect $records[11+$i] @("Last reported tick: $(6002+$i)",'Automatic engine restart attempted') }
    if (($records -join "`n") -match 'Jail_20|Bast_22|tick: 600[01]') { throw 'Earlier history carried over' }
    'PASS packaged MenuHost teardown, immediate exits, callback, replaced host, bounded retries and terminal failure'

    $location = "$tmp\mixed"
    $reports = $reportsCtor.Invoke(@($location))
    $o = New-Observer 0
    $game = $type.GetMethod('Record', $instance).Invoke($reports, @(-1073741819,[DateTime]::UtcNow,$tag,$false))
    if (!$draft.Invoke($null, @($game)).Contains('C0000005')) { throw 'Game report lost' }
    $zip = [IO.Compression.ZipFile]::OpenRead($game)
    try {
        $reader = [IO.StreamReader]::new($zip.Entries[0].Open())
        try { $gameText = $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
    # Force identical write times, including server followed by game. Check
    # publication order using returned paths, independent of Recent's sorting.
    $save = $type.GetMethod('Save',$instance)
    $stamp = [DateTime]::new(2099,1,1,0,0,0,[DateTimeKind]::Utc)
    $expected = @($game)
    [IO.File]::SetLastWriteTimeUtc($game,$stamp)
    foreach ($i in 1..9) {
        $hostReport = ($i % 3 -ne 2)
        $body = if ($hostReport) { $records[0] } else { $gameText }
        $file = $save.Invoke($reports,@($body,$hostReport))
        [IO.File]::SetLastWriteTimeUtc($file,$stamp)
        $expected = @($file) + $expected
        $reopened = $reportsCtor.Invoke(@($location))
        if ($latest.Invoke($reopened,@()) -cne $file -or
            ($recent.Invoke($reopened,@()) -join ',') -cne ($expected -join ',')) { throw 'Wrong equal-time order after restart' }
    }
    if (@($expected | ForEach-Object { [IO.File]::GetLastWriteTimeUtc($_).Ticks } | Select-Object -Unique).Count -ne 1) {
        throw 'Missing equal-time fixture'
    }
    $new = $save.Invoke($reopened,@($gameText,$false))
    if (@(Get-ChildItem "$location\CrashReports\*.zip").Count -ne 10 -or
        (Test-Path $game) -or (Test-Path "$location\CrashReports\*.part") -or
        (Test-Path "$location\CrashReports\RayTogether.pending")) { throw 'Mixed retention or launcher isolation failed' }
    if (($recent.Invoke($reports,@()) -join ',') -cne ((@($new) + $expected[0..8]) -join ',')) { throw 'Evicted the wrong report' }
    $published = [ServerProbe]::Overlap($reports,$reopened,$records[0],$gameText)
    $kept = $recent.Invoke($reports,@())
    if ($kept.Count -ne 10 -or @(Get-ChildItem "$location\CrashReports").Count -ne 10) { throw 'Concurrent retention failed' }
    $byOrder = @{}
    foreach ($file in $published) {
        if ($file -cnotmatch '-p([0-9]{14})-[a-f0-9]{16}\.zip$') { throw 'Missing report sequence' }
        $byOrder.Add([int]$Matches[1],$file)
    }
    if (($byOrder.Count -ne 40) -or (($kept -join ',') -cne ($byOrder[51..42] -join ','))) {
        throw 'Wrong concurrent report order'
    }
    foreach ($file in $kept) {
        $address = [uri]::UnescapeDataString($draft.Invoke($null,@($file)))
        if (($address -match 'server:') -ne ($file -like '*Rayman2-Server-*')) { throw 'Wrong retained report' }
    }
    'PASS mixed retention, equal-time order, exact eviction, 40 overlapping writes and separate launcher state'

    $location = "$tmp\legacy"
    $folder = [IO.Directory]::CreateDirectory("$location\CrashReports").FullName
    $reports = $reportsCtor.Invoke(@($location))
    $names = @("Rayman2-Server-20261229-100000-$('a' * 32).zip",
               "Rayman2-20261229-100000-$('f' * 32).zip","Rayman2-20261229-100000-$('0' * 32).zip")
    foreach ($name in $names) {
        Copy-Item "$tmp\download.zip" "$folder\$name"
        [IO.File]::SetLastWriteTimeUtc("$folder\$name",$stamp)
    }
    $unrelated = "$folder\Rayman2-20261229-100000-p123456789012345-$('a' * 16).zip"
    Copy-Item "$tmp\download.zip" $unrelated
    $legacy = $recent.Invoke($reports,@())
    if (($legacy -join ',') -cne (($names | ForEach-Object { "$folder\$_" }) -join ',')) { throw 'Legacy tie order changed' }
    $null = Read-Report $legacy[0]
    [IO.File]::SetLastWriteTimeUtc($legacy[2],$stamp.AddSeconds(4))
    $new = $save.Invoke($reports,@($gameText,$false))
    if (($recent.Invoke($reports,@()) -join ',') -cne (@($new,$legacy[2],$legacy[0],$legacy[1]) -join ',')) {
        throw 'Legacy timestamps or new publication order lost'
    }
    $maximum = "$folder\Rayman2-20261229-100000-p99999999999999-$('a' * 16).zip"
    Copy-Item "$tmp\download.zip" $maximum
    $o = New-Observer
    Feed $o @('READY 12345', $engine)
    if ((End-Host $o 1) -notlike '*save the server report*' -or
        @(Get-ChildItem $folder).Count -ne 6 -or !(Test-Path $unrelated) -or
        (Latest-Report) -cne $maximum -or (Test-Path "$folder\*.part")) { throw 'Sequence overflow or stray file' }
    'PASS persistent game and server order, legacy timestamps and names, unrelated files and sequence exhaustion'

    # Construct only the window and styles; never call App.OnStartup or show a dialog.
    [Windows.Application]::ResourceAssembly = $assembly
    $app = [Windows.Application]::new()
    $styles = (Get-Content "$PSScriptRoot\..\App.xaml" -Raw).Split(
        [string[]]@('<Application.Resources>', '</Application.Resources>'), [StringSplitOptions]::None)[1]
    $app.Resources = [Windows.Markup.XamlReader]::Parse(
        '<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">' +
        $styles + '</ResourceDictionary>')
    $app.ShutdownMode = 'OnExplicitShutdown'
    $installation = $assembly.GetType('RayTogether.Installation', $true)
    $window = $assembly.GetType('RayTogether.MainWindow', $true)
    $root = "$tmp\streams"
    $env:RECOMPLAUNCHER = '0'
    $install = Inert-Install $root
    $reports = $reportsCtor.Invoke(@($root))
    foreach ($scenario in 'stop','error','between','next') {
        $marker = "$root\stop-$scenario"
        $last = if ($scenario -eq 'stop') { 'Starting Learn_30' } elseif ($scenario -eq 'error') {
            'Unexpected map boundary: private'
        } else { 'Invalid map entry: private' }
        $o = New-Observer
        $probe = [ServerProbe]::new($o,$marker,$last)
        $child = $installation.GetMethod('Start',$instance).Invoke($install,@('server',$probe.Receive,[string[]]@($marker,$scenario)))
        try {
            if (!$probe.Entered.Wait(8000) -or !$child.WaitForExit(5000) -or !(Test-Path $marker)) { throw "Child: $scenario" }
            $probe.Release.Set()
            $child.WaitForExit()
            if ($probe.Error) { throw $probe.Error }
            if ($probe.Served -ne (1 + [int]($scenario -eq 'next'))) { throw 'Incorrect READY count' }
            $outcome = End-Host $o $child.ExitCode $true
            if ($scenario -eq 'stop') {
                if ($outcome -or (Latest-Report)) { throw 'Controlled shutdown reported' }
            } else {
                $map = if ($scenario -eq 'error') { 'Learn_30' } elseif ($scenario -eq 'between') { 'unknown' } else { 'Water_20' }
                if (!$outcome) { throw 'Lost failure during Stop' }
                Expect (Read-Report (Latest-Report)) @("Level: $map",'Server exit: 0x00000001',("Reason: " + $last.Split(':')[0]))
            }
        } finally {
            $probe.Release.Set()
            $child.WaitForExit()
            $child.Dispose()
            $probe.Dispose()
        }
    }
    'PASS real asynchronous stdout/stderr callbacks held through exit, Stop marker, rollover and fresh READY'
    foreach ($managed in '1','0') {
        $env:RECOMPLAUNCHER = $managed
        $root = "$tmp\wpf$managed"
        $install = Inert-Install $root
        foreach ($attempt in 1,2,3) {
            if ($attempt -eq 3) {
                [IO.Directory]::Move("$root\CrashReports","$root\previous")
                [IO.File]::WriteAllText("$root\CrashReports",'retain')
            }
            $w = $window.GetConstructor($instance,$null,[type[]]@($installation),$null).Invoke(@($install))
            $window.GetField('timer',$instance).GetValue($w).Stop()
            try {
                if ($attempt -ne 2) {
                    if ($w.FindName('CrashZip').Visibility -ne 'Collapsed') { throw 'Stale report in clean window' }
                    Observe-Client $w $install
                    $tray = $window.GetField('tray',$instance).GetValue($w)
                    $message = $w.FindName('HostMessage').Text
                    if ($w.FindName('HostNotice').Visibility -ne 'Visible' -or $message -notlike 'Host Game: *' -or
                        $tray.Visible -or $tray.BalloonTipTitle -cne 'RayTogether' -or $tray.BalloonTipIcon -ne 'Warning' -or
                        $tray.BalloonTipText -cne $message) { throw 'Server notice missing after normal exit' }
                    if ($attempt -eq 1 -and $message -notlike '*report is ready*') { throw 'Missing successful notice' }
                    if ($attempt -eq 3 -and ($message -notlike '*save the server report*' -or
                        $w.FindName('CrashZip').Visibility -ne 'Collapsed' -or
                        [IO.File]::ReadAllText("$root\CrashReports") -cne 'retain')) { throw 'Missing write notice' }
                } elseif ($w.FindName('HostNotice').Visibility -ne 'Collapsed') {
                    throw 'Old failure redisplayed as new'
                }
                if ($attempt -ne 3 -and ($w.FindName('CrashZip').Visibility -ne 'Visible' -or
                    $w.FindName('ReportGame').Content -cne 'Report server issue')) { throw 'Server ZIP missing in footer' }
                $w.FindName('Third').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                if ($w.FindName('CrashZip').Visibility -ne 'Collapsed' -or $w.FindName('HostNotice').Visibility -ne 'Collapsed') {
                    throw 'Rayman 3 report mix-up'
                }
                $w.FindName('Second').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                if ($attempt -ne 2) {
                    if ($w.FindName('HostNotice').Visibility -ne 'Visible') { throw 'Lost persistent notice' }
                    $w.FindName('DismissHostNotice').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                    if ($w.FindName('HostNotice').Visibility -ne 'Collapsed' -or $w.FindName('HostMessage').Text) {
                        throw 'Dismiss failed'
                    }
                }
            } finally { $w.Close() }
        }
    }
    $reports = $reportsCtor.Invoke(@("$tmp\blocked"))
    [IO.File]::WriteAllText("$tmp\blocked", 'retain')
    $o = New-Observer
    Feed $o @('READY 12345', $engine)
    if ((End-Host $o 1) -notlike '*save the server report*' -or (Latest-Report) -or
        [IO.File]::ReadAllText("$tmp\blocked") -cne 'retain') { throw 'Failed write accepted' }
    'PASS standalone and managed WPF footer, game selection, restart visibility and failed writes'
} finally {
    if (Test-Path $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
}
