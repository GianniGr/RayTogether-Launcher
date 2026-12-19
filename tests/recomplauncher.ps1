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
    if ($spec.prepare.args[0] -ne '--prepare') { throw 'Expected setup mode' }
    $invalid = Run-Managed @('--prepare',"--game=$tmp") 10
    if ($invalid -notmatch 'wrong-input game' -or (Test-Path "$data\game.txt")) { throw 'Incorrect invalid-input result.' }
    $null = Run-Managed @('--apply','42','fake') 11
    'PASS Windows ZIP, managed update refusal and wrong-input response'
    if ($Game) {
        $prepare = @($spec.prepare.args | ForEach-Object { $_.Replace('{input:game}', $Game) })
        $first = Run-Managed $prepare 0
        if ($first -notmatch 'progress 1 Ready to play') { throw $first }
        foreach ($file in $spec.prepare.done) {
            if (!(Test-Path $file.Replace('{data}',$data))) { throw "Missing $file" }
        }
        $kit = "$data\OpenSpace-Coop"
        $profile = "$data\RayTogether\Rayman2"
        [IO.Directory]::CreateDirectory($profile) | Out-Null
        Set-Content "$profile\player.ini" "[Client]`r`nWindowed=1`r`nResolution=1" -Encoding ASCII
        Set-Content "$kit\coop-saves\sentinel" 'retain' -Encoding ASCII
        $second = Run-Managed @('--prepare') 0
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
        'PASS real GOG setup, compatibility, retained save, repeat setup, profile and embedded server imports'
    }
} finally {
    if (Test-Path $tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp }
}
