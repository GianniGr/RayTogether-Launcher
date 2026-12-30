param([string]$Game, [string]$Zip)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = Split-Path $PSScriptRoot
$out = Join-Path $root 'bin/Release/net48'
$exe = Join-Path $out 'RayTogether.exe'
$version = [Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString(3)
if (!$Zip) { $Zip = Join-Path $out "RayTogether-v$version-Windows-x64.zip" }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('rt managed ' + [guid]::NewGuid().ToString('N'))
$data = "$tmp\recompdata"
function Run-Managed([string[]]$Arguments, [int]$Expected) {
    $start = [Diagnostics.ProcessStartInfo]::new("$tmp\RayTogether.exe")
    $start.WorkingDirectory = $root
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $start.RedirectStandardError = $true
    $start.EnvironmentVariables['RECOMPLAUNCHER'] = '1'
    $start.EnvironmentVariables['RECOMPLAUNCHER_DATA'] = $data
    $start.EnvironmentVariables['SDL_AUDIO_DRIVER'] = $start.EnvironmentVariables['SDL_AUDIODRIVER'] = 'dummy'
    $start.Arguments = ($Arguments | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $p = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $p.StandardOutput.ReadToEndAsync()
        $stderr = $p.StandardError.ReadToEndAsync()
        if (!$p.WaitForExit(60000)) { $p.Kill(); $p.WaitForExit(); throw 'Setup timeout.' }
        if ($p.ExitCode -ne $Expected) { throw "Exit $($p.ExitCode): $($stdout.Result) $($stderr.Result)" }
        if ($Expected -eq 23 -and $stderr.Result) { throw 'Unexpected direct Play error output.' }
        return $stdout.Result
    } finally { $p.Dispose() }
}
try {
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $tmp)
    foreach ($file in 'RayTogether.exe','recomplauncher.json') {
        $src = if ($file -eq 'RayTogether.exe') { $exe } else { Join-Path $root $file }
        if ((Get-FileHash $src).Hash -ne (Get-FileHash "$tmp\$file").Hash) { throw "Wrong $file" }
    }
    $spec = Get-Content "$tmp\recomplauncher.json" -Raw | ConvertFrom-Json
    if (($spec.prepare.args -join ' ') -cne '--prepare --game={input:game}' -or
        ($spec.start.args -join ' ') -cne '--game={input:game}') { throw 'Expected the Easy Setup folder in both commands' }
    # RecompLauncher stores a zero-based choice index per setting ID. The old
    # launch=1 meant Open RayTogether and must never turn into direct Play.
    $startup = @($spec.settings | Where-Object label -CEQ 'On Play')
    if ($startup.Count -ne 1 -or $startup[0].id -cne 'startup' -or $spec.settings.id -contains 'launch' -or
        $startup[0].in -cne 'args' -or $startup[0].choices.Count -ne 2) { throw 'Incorrect On Play setting' }
    $choices = $startup[0].choices
    if ($choices[0].label -cne 'Open RayTogether' -or $choices[0].args.Count -ne 0 -or
        $choices[1].label -cne 'Start Rayman 2' -or ($choices[1].args -join ' ') -cne '--direct-play') {
        throw 'Expected launcher by default and direct Play by request'
    }
    $invalid = Run-Managed @('--prepare',"--game=$tmp") 10
    if ($invalid -notmatch 'wrong-input game' -or (Test-Path "$data\game.txt")) { throw 'Incorrect invalid-input result.' }
    $null = Run-Managed @('--apply','42','fake') 11
    'PASS Windows ZIP, managed update refusal and wrong-input response'
    if ($Game) {
        $prepare = @($spec.prepare.args | ForEach-Object { $_.Replace('{input:game}', $Game) })
        # A previous EXE-only install could remember the chosen folder but
        # failed before setup finished. Supply the ZIP in place and retry.
        Rename-Item "$tmp\payload" 'held-payload'
        $null = Run-Managed $prepare 11
        if ([IO.File]::ReadAllText("$data\game.txt") -cne [IO.Path]::GetFullPath($Game)) { throw 'Lost Easy Setup input' }
        Rename-Item "$tmp\held-payload" 'payload'
        $first = Run-Managed @('--prepare') 0
        if ($first -notmatch 'progress 1 Ready to play') { throw $first }
        foreach ($file in $spec.prepare.done) {
            if (!(Test-Path $file.Replace('{data}',$data))) { throw "Missing $file" }
        }
        $kit = "$data\OpenSpace-Coop"
        $profile = "$data\RayTogether\Rayman2"
        if (![IO.Directory]::Exists("$data\CrashReports")) { throw 'Missing Open Crash Reports folder' }
        [IO.Directory]::CreateDirectory($profile) | Out-Null
        Set-Content "$profile\player.ini" "[Client]`r`nWindowed=1`r`nResolution=1" -Encoding ASCII
        Set-Content "$kit\coop-saves\sentinel" 'retain' -Encoding ASCII
        $second = Run-Managed $prepare 0
        if ($second -notmatch 'progress 1 Already built' -or (Get-Content "$kit\coop-saves\sentinel") -ne 'retain') {
            throw "Repeat setup failed: $second"
        }
        $previousLocal = $env:LOCALAPPDATA
        Push-Location $kit
        try {
            $env:LOCALAPPDATA = $data
            & "$data\python-3.13.12\python.exe" -E -s -B -c @'
from pathlib import Path
import configparser, os, play, net.menu_server
env = play.client_environment("player", True, {})
ini = Path(env["OSO_SETTINGS"])
assert ini == Path(os.environ["LOCALAPPDATA"]) / "RayTogether/Rayman2/player.ini"
cfg = configparser.ConfigParser()
assert cfg.read(ini) and cfg["Client"]["Resolution"] == cfg["Client"]["Windowed"] == "1"
assert Path(env["OSO_PROFILE"]) == Path.cwd() / "profile-player.txt"
'@
            if ($LASTEXITCODE) { throw 'Embedded Python or profile mismatch' }
        } finally {
            $env:LOCALAPPDATA = $previousLocal
            Pop-Location
        }
        'PASS missing bundle recovery in place, real GOG setup, compatibility, retained save, repeat setup, profile and embedded server imports'
        # Stop at run_client in this disposable copy. The real EXE, bridge,
        # validation and play.py prepare the private folder. The test interpreter
        # also blocks all subprocess launches before the bridge can import play.
        $probe = @'
from pathlib import Path
import os, sys
def deny(event, args):
    if event.startswith(('subprocess.', 'os.system', 'os.startfile', 'os.spawn', 'os.exec', 'socket.')):
        raise RuntimeError("The direct Play test must never launch a game.")
sys.addaudithook(deny)
import net.menu_host
class Exited:
    returncode = 1
    def poll(self):
        return self.returncode
    def wait(self, timeout):
        assert timeout == 5
        return self.returncode
    def close(self):
        pass
def run_client(root, box, local, env, compatibility):
    data = Path(os.environ["RECOMPLAUNCHER_DATA"])
    assert root == data / "OpenSpace-Coop"
    assert box.parent == data / "cache" and Path(local).is_file()
    assert Path(env["OSO_SETTINGS"]) == data / "RayTogether/Rayman2/player.ini"
    assert Path(env["OSO_PROFILE"]) == root / "profile-player.txt"
    assert env["OSO_COMPAT"] == compatibility and compatibility.startswith((root/"build.txt").read_text() + "-")
    assert Path(env["PATH"].split(";")[0]) == data.parent / "payload/x86"
    assert env["SDL_AUDIO_DRIVER"] == env["SDL_AUDIODRIVER"] == "dummy"
    import regress, runtime
    game = Path(regress.run.game_dir())
    assert Path(regress.run.BOX) == box and box.resolve() == box
    assert not (box / "DLL/Snd_Cpa.ini").samefile(game / "DLL/Snd_Cpa.ini")
    regress.sound_off()
    runtime.silent_sandbox(box, game)
    # A private server already stopped between polls. Use the real teardown
    # while the log is still in the disposable Play folder.
    host = net.menu_host.MenuHost(root, box / "host-control", compatibility, ["127.0.0.1"], 12345)
    host.log = host.folder / "server1.log"
    host.stop_file = host.folder / "stop1"
    host.log.write_bytes(b"READY 12345\nprivate-user 192.168.10.2\n"
                         b"HOST ENDED 2026-12-29 18:48:30 Learn_31 0 0x00000001 REJECT COLLECTIBLES\n")
    host.process = host.job = Exited()
    host.close()
    assert host.process is None and not host.stop_file.exists()
    print("Verified direct Play")
    return 23
net.menu_host.run_client = run_client
'@
        $runtime = "$data\python-3.13.12"
        Set-Content "$runtime\sitecustomize.py" $probe -Encoding ASCII
        Add-Content "$runtime\python313._pth" 'import site' -Encoding ASCII
        & "$runtime\python.exe" -E -s -B -u -X utf8 -c 'import net.menu_host; assert net.menu_host.run_client.__module__ == "sitecustomize"'
        if ($LASTEXITCODE) { throw 'Direct Play probe was not installed.' }
        $play = @($spec.start.args | ForEach-Object { $_.Replace('{input:game}', $Game) })
        $direct = Run-Managed ($play + $choices[1].args) 23
        $private = 'RT-MENU|RT-MOD|HOST ENDED|private-user|192\.168\.10\.2'
        if ($direct -notmatch 'Verified direct Play' -or $direct -notmatch 'A server report is ready' -or
            $direct -match $private -or (Get-ChildItem "$data\cache" -Filter 'oso-play-*')) {
            throw "Direct Play failed: $direct"
        }
        $reports = @(Get-ChildItem "$data\CrashReports" -File)
        if ($reports.Count -ne 1 -or $reports[0].Name -notlike 'Rayman2-Server-*.zip') { throw 'Missing server ZIP' }
        $report = [IO.Compression.ZipFile]::OpenRead($reports[0].FullName)
        try {
            if ($report.Entries.Count -ne 1 -or $report.Entries[0].FullName -cne 'crash.txt') { throw 'Unexpected report' }
            $reader = [IO.StreamReader]::new($report.Entries[0].Open())
            try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $report.Dispose() }
        foreach ($field in 'Host: Host Game','Level: Learn_31','Engine exit: 0x00000001','Reason: REJECT COLLECTIBLES',
                          "Co-op build: $([IO.File]::ReadAllText("$kit\build.txt"))","Launcher: $version") {
            if (!$text.Contains($field)) { throw "Missing $field" }
        }
        if ($text -match 'private-user|192\.168\.10\.2' -or $text.Contains($tmp)) { throw 'Raw log in report' }
        [IO.Directory]::Move("$data\CrashReports","$data\previous")
        [IO.File]::WriteAllText("$data\CrashReports",'retain')
        $repeat = Run-Managed $prepare 0
        if ($repeat -notmatch 'progress 1 Already built' -or [IO.File]::ReadAllText("$data\CrashReports") -cne 'retain') {
            throw 'An unavailable report folder blocked setup or changed an existing file'
        }
        $blocked = Run-Managed ($play + $choices[1].args) 23
        if ($blocked -notmatch 'Verified direct Play' -or $blocked -notmatch 'save the server report' -or
            $blocked -match $private -or $blocked.Contains($tmp) -or $blocked -match 'report is ready' -or
            [IO.File]::ReadAllText("$data\CrashReports") -cne 'retain' -or (Get-ChildItem "$data\cache" -Filter 'oso-play-*')) {
            throw 'Direct Play write failure was lost or leaked a path'
        }
        if ((Get-Content "$kit\coop-saves\sentinel") -cne 'retain' -or
            [IO.File]::ReadAllText("$profile\player.ini").Trim() -cne "[Client]`r`nWindowed=1`r`nResolution=1" -or
            [IO.File]::ReadAllText("$data\game.txt") -cne [IO.Path]::GetFullPath($Game)) {
            throw 'Direct Play changed the save, profile or selected game'
        }
        # The save directory remains mandatory, even if the build is current.
        [IO.Directory]::Move("$kit\coop-saves","$kit\held-saves")
        try {
            [IO.File]::WriteAllText("$kit\coop-saves",'retain')
            $null = Run-Managed $prepare 11
            if ([IO.File]::ReadAllText("$kit\coop-saves") -cne 'retain' -or
                (Get-Content "$kit\held-saves\sentinel") -cne 'retain') { throw 'Setup touched blocked saves' }
        } finally {
            [IO.File]::Delete("$kit\coop-saves")
            [IO.Directory]::Move("$kit\held-saves","$kit\coop-saves")
        }
        'PASS direct Play handoff, working paths, compatibility, exit propagation and cleanup'
        'PASS direct Play server ZIP, private log filtering, blocked writes and client exit preservation'
    }
} finally {
    if (Test-Path $tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp }
}
