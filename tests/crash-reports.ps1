$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path "$PSScriptRoot\..\bin\Release\net48\RayTogether.exe").Path)
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$type = $assembly.GetType("RayTogether.CrashReports",$true)
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('rt-test-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($tmp) | Out-Null
try {
    $ctor = $type.GetConstructor($flags,$null,[type[]]@([string]),$null)
    $reports = $ctor.Invoke(@($tmp.ToString()))
    $latest = $type.GetMethod('Latest',$flags)
    $record = $type.GetMethod('Record',$flags)
    if ($latest.Invoke($reports,@())) { throw 'Unexpected report' }
    foreach ($code in @(0,1,2,-1,-1073741510)) {
        if ($record.Invoke($reports,@($code,[DateTime]::UtcNow,'012345abcdef',$false))) { throw "Unexpected crash for $code" }
    }
    if (Test-Path "$tmp\CrashReports") { throw 'Normal quit created a folder' }
    $s = $assembly.GetManifestResourceStream('RayTogether.bridge.py')
    try {
        $file = [IO.File]::Create("$tmp\bridge.py")
        try { $s.CopyTo($file) } finally { $file.Dispose() }
    } finally { $s.Dispose() }
    @'
from pathlib import Path
ROOT = Path.cwd()
def check_files(): return "012345abcdef"
def setup(game): pass
def check_game(build): return build + "-0123456789abcdef01234567"
'@ | Set-Content "$tmp\launch.py" -Encoding ASCII
    @'
import sys, subprocess
from pathlib import Path
def main():
    assert sys.argv == ["play.py", "--compatibility", "012345abcdef-0123456789abcdef01234567"]
    return subprocess.call([sys.executable, "-c", "import sys; sys.exit(" + Path("code").read_text().strip() + ")"])
'@ | Set-Content "$tmp\play.py" -Encoding ASCII
    Push-Location $tmp
    try {
        foreach ($code in @(0,1,3,-1073741819,-1073740791)) {
            $code | Set-Content code -Encoding ASCII
            & python -E -s -B -u -X utf8 bridge.py play fake
            if ($LASTEXITCODE -ne $code) { throw "Windows status lost: $code -> $LASTEXITCODE" }
        }
    } finally { Pop-Location }
    $zip = $record.Invoke($reports,@(-1073741819,[DateTime]::UtcNow,'012345abcdef',$true))
    if ($latest.Invoke($ctor.Invoke(@($tmp.ToString())),@()) -ne $zip) { throw 'Missing report after restart' }
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        if ($archive.Entries.Count -ne 1 -or $archive.Entries[0].FullName -ne 'crash.txt') { throw 'Unexpected ZIP contents' }
        $reader = [IO.StreamReader]::new($archive.Entries[0].Open())
        try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
        foreach ($expected in '0xC0000005','Access violation','012345abcdef','running at exit: True') {
            if (!$text.Contains($expected)) { throw "Missing $expected" }
        }
    } finally { $archive.Dispose() }
    $gameDraft = $type.GetMethod('GameDraft',[Reflection.BindingFlags]'Static,NonPublic')
    $launcherDraft = $type.GetMethod('LauncherDraft',$flags)
    if ($launcherDraft.Invoke($reports,@())) { throw 'Game crash marked as launcher crash' }
    $gameUrl = $gameDraft.Invoke($null,@($zip))
    $decoded = [uri]::UnescapeDataString($gameUrl)
    if (!$decoded.StartsWith('https://github.com/GianniGr/rayman2-online/issues/new?template=crash-report.md&labels=crash-report&') -or
        $decoded -match 'UTC|RayTogether-Launcher|\.zip' -or
        $decoded -notmatch '0xC0000005' -or $decoded -notmatch 'Access violation' -or
        $decoded -notmatch '012345abcdef') { throw 'Game crash routing or fields changed' }
    $errorSample = [InvalidOperationException]::new('C:\private\26.0.0.4')
    $type.GetMethod('RecordLauncher',$flags).Invoke($reports,@($errorSample))
    $reopened = $ctor.Invoke(@($tmp.ToString()))
    $launcherUrl = [uri]::UnescapeDataString($launcherDraft.Invoke($reopened,@()))
    if (!$launcherUrl.StartsWith('https://github.com/GianniGr/RayTogether-Launcher/issues/new?template=crash-report.md&labels=crash-report&') -or
        $launcherUrl -match 'rayman2-online|private|26\.0\.0\.4|012345abcdef|C0000005' -or
        !$launcherUrl.Contains(('0x{0:X8}' -f $errorSample.HResult)) -or
        $latest.Invoke($reopened,@()) -ne $zip) { throw 'Launcher crash reporting overlapped the game' }
    [IO.File]::WriteAllText("$tmp\CrashReports\RayTogether.pending",'1.2.3 00000000&private')
    if ($launcherDraft.Invoke($reopened,@())) { throw 'Invalid marker accepted' }
    [IO.Directory]::CreateDirectory("$tmp\edited") | Out-Null
    [IO.File]::WriteAllText("$tmp\edited\crash.txt",$text.Replace('012345abcdef','012345abcdef&private'))
    [IO.Compression.ZipFile]::CreateFromDirectory("$tmp\edited","$tmp\edited.zip")
    try {
        $null = $gameDraft.Invoke($null,@("$tmp\edited.zip"))
        throw 'Edited game report accepted'
    } catch [System.Management.Automation.MethodInvocationException] {
        if ($_.Exception.GetBaseException() -isnot [IO.InvalidDataException]) { throw }
    }
    'PASS: game and launcher drafts, separate destinations, privacy and invalid reports'
    Copy-Item $zip "$tmp\CrashReports\unrelated.zip"
    1..11 | ForEach-Object {
        $zip = $record.Invoke($reports,@(3,[DateTime]::UtcNow,'C:\private\26.0.0.4',$false))
    }
    if (@(Get-ChildItem "$tmp\CrashReports\Rayman2-*.zip").Count -ne 10 -or
        !(Test-Path "$tmp\CrashReports\unrelated.zip")) { throw 'Retention failed' }
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, "$tmp\copy")
    $text = [IO.File]::ReadAllText("$tmp\copy\crash.txt")
    if (!$text.Contains('build: unknown') -or $text.Contains('private') -or $text.Contains('26.0.0.4')) { throw 'Untrusted build data in report' }
    "PASS: embedded bridge exit codes, clean exits, exception, ZIP contents, privacy, restart and retention"
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force
}
