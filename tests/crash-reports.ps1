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
