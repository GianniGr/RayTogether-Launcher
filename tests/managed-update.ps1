# Use the built .NET Framework assembly in Windows PowerShell, without game data.
param([string]$Staging)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$out = "$root\bin\Release\net48"
$exe = "$out\RayTogether.exe"
if (!$Staging) {
    # The CLR holds the tested EXE open for the process lifetime.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $version = [Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString(3)
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('rt-upgrade-' + [guid]::NewGuid().ToString('N'))
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory("$out\RayTogether-v$version-Windows-x64.zip",$tmp)
        & powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Staging $tmp
        if ($LASTEXITCODE) { throw 'Managed upgrade test failed.' }
    } finally {
        if (Test-Path $tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp }
    }
    return
}
$tmp = $Staging
$assembly = [Reflection.Assembly]::LoadFrom("$tmp\RayTogether.exe")
$static = [Reflection.BindingFlags]'Static,NonPublic'
$instance = [Reflection.BindingFlags]'Instance,NonPublic'
$managed = $assembly.GetType('RayTogether.RecompLauncher',$true)
$updates = $assembly.GetType('RayTogether.Updates',$true)
$pin = Get-Content "$root\coop.json" -Raw | ConvertFrom-Json
$original = $env:RECOMPLAUNCHER
try {
    $env:RECOMPLAUNCHER = '1'
    $bundle = $managed.GetField('Bundle',$static).GetValue($null)
    foreach ($key in 'version','build','sha256') {
        if ($bundle.$key -cne $pin.$key) { throw "Wrong embedded $key" }
    }
    $future = "v$(([version]$pin.version.Substring(1)).Major + 1).0.0"
    $asset = [Activator]::CreateInstance($assembly.GetType('RayTogether.Asset',$true))
    $asset.digest = 'sha256:' + 'a'*64
    $notice = $managed.GetMethod('Notice',$static)
    foreach ($tag in 'v0.0.0',$pin.version,'v2.0.0-beta','bad','v3.0.0.1') {
        $asset.Version = $tag
        if ($notice.Invoke($null,@($asset))) { throw "False notice: $tag" }
    }
    $asset.Version = $future
    $text = $notice.Invoke($null,@($asset))
    if (!$text.Contains($pin.version) -or !$text.Contains($future) -or !$text.Contains('RecompLauncher')) { throw 'Missing notice' }
    $asset.digest = 'sha256:' + $pin.sha256
    if ($notice.Invoke($null,@($asset))) { throw 'Identical mod prompted' }
    foreach ($repo in 'GianniGr/RayTogether-Launcher','GianniGr/rayman2-online') {
        if ($updates.GetMethod('Latest',$static).Invoke($null,@($repo)).GetAwaiter().GetResult()) { throw 'Updater enabled' }
    }
    'PASS embedded version, managed update notice, matching/older/invalid releases, self-update disabled'

    $type = $assembly.GetType('RayTogether.Installation',$true)
    $ctor = $type.GetConstructor($instance,$null,[type[]]@([string]),$null)
    $data = "$tmp\recompdata"
    $install = $ctor.Invoke(@($data))
    $prepare = $type.GetMethod('PrepareBundle',$instance)
    $kit = "$data\OpenSpace-Coop"
    if ($prepare.Invoke($install,@()) -or !$prepare.Invoke($install,@())) { throw 'Fresh or repeat install failed' }
    if ((Get-Content "$kit\build.txt" -Raw) -cne $pin.build -or
        (Get-Content "$kit\archive.sha256" -Raw) -cne $pin.sha256) { throw 'Wrong installed mod' }

    # Exercise App.OnStartup's managed handoff without showing a window.
    # Only the file names are needed. No game data or playable executable.
    $game = "$tmp\Fixture Game"
    foreach ($name in 'Rayman2.exe','ubi.ini','DLL/Snd_Cpa.ini','Data/Game.dsb','Data/Textures.cnt','Data/Vignette.cnt',
            'Data/World/Levels/Fix.sna','Data/World/Levels/Jail_10/Jail_10.sna','Data/World/Levels/Jail_20/Jail_20.sna',
            'Data/World/Levels/Water_10/Water_10.sna','Data/Options/.empty','Data/World/Sound/.empty') {
        $null = [IO.Directory]::CreateDirectory((Split-Path "$game\$name"))
        [IO.File]::WriteAllText("$game\$name",'')
    }
    $spec = Get-Content "$tmp\recomplauncher.json" -Raw | ConvertFrom-Json
    $start = @($spec.start.args | ForEach-Object { $_.Replace('{input:game}', $game) })
    $choices = ($spec.settings | Where-Object id -CEQ 'startup').choices
    $run = $managed.GetMethod('Run',$static)
    function Expect-Launcher([string[]]$Arguments) {
        $call = [object[]]::new(2)
        $call[0] = $install
        $call[1] = $Arguments
        if ($null -ne $run.Invoke($null,$call)) { throw "Expected the main window for $Arguments" }
    }
    Expect-Launcher $choices[1].args  # Easy Setup skipped: no game folder
    Expect-Launcher $start           # No On Play choice saved
    if (!$type.GetProperty('Ready',$instance).GetValue($install) -or [IO.File]::ReadAllText("$data\game.txt") -cne $game) {
        throw 'The launcher would ask for the game folder again'
    }
    Expect-Launcher ($start + $choices[0].args)
    Expect-Launcher ($start + '--launcher')  # v0.1.5
    'PASS default and explicit launcher, legacy setting, skipped setup and Easy Setup folder handoff'

    # Install the real historical bundle into a second isolated library.
    $previous = 'dc57d842cbaf'
    $hash = '47401b4d193871e1882fdcba1dd5ab67726381594019caddec5aee5bb6a214ba'
    $old = "OpenSpace-Coop-4P-$previous.zip"
    $archive = "$out\downloads\$old"
    if (!(Test-Path $archive)) {
        Invoke-WebRequest "https://github.com/GianniGr/rayman2-online/releases/download/v0.3.0/$old" -OutFile "$tmp\$old" -UseBasicParsing
        $archive = "$tmp\$old"
    }
    $data = "$tmp\upgrade"
    $install = $ctor.Invoke(@($data))
    $type.GetMethod('Install',$instance).Invoke($install,@($archive,$hash,$previous))
    $kit = "$data\OpenSpace-Coop"
    $files = @('OpenSpace-Coop\coop-saves\Story2.json','OpenSpace-Coop\coop-saves\backup\Story2.json',
               'OpenSpace-Coop\controllers.txt','OpenSpace-Coop\profile-player.txt','OpenSpace-Coop\server-ip.txt',
               'RayTogether\Rayman2\player.ini','game.txt')
    foreach ($file in $files) {
        $null = [IO.Directory]::CreateDirectory((Split-Path "$data\$file"))
        [IO.File]::WriteAllText("$data\$file","retain $file")
    }
    $payload = "$tmp\payload\OpenSpace-Coop-4P-$($pin.build).zip"
    $bytes = [IO.File]::ReadAllBytes($payload)
    [IO.File]::WriteAllText($payload,'damaged')
    try {
        $prepare.Invoke($install,@())
        throw 'Corrupt bundle accepted'
    } catch {
        if ($_.Exception.GetBaseException().Message -cne 'Co-op download verification failed.') { throw }
    }
    if ((Get-Content "$kit\build.txt" -Raw) -cne $previous) { throw 'Bad update replaced the old install' }
    [IO.File]::WriteAllBytes($payload,$bytes)
    if ($prepare.Invoke($install,@()) -or !$prepare.Invoke($install,@()) -or
        (Get-Content "$kit\build.txt" -Raw) -cne $pin.build -or
        (Get-Content "$kit.rollback\build.txt" -Raw) -cne $previous) { throw 'Upgrade or rollback failed' }
    foreach ($file in $files) {
        if ([IO.File]::ReadAllText("$data\$file") -cne "retain $file") { throw "Lost $file" }
    }
    "PASS clean setup, corrupt ZIP refusal, v0.3.0 -> $($pin.version), rollback, saves, settings and repeat"
} finally {
    $env:RECOMPLAUNCHER = $original
}
