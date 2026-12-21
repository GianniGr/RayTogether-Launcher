$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
. "$root/tools/coop.ps1"
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('rt-pin-' + [guid]::NewGuid().ToString('N'))
function Reject([scriptblock]$Action) {
    try { & $Action } catch { return }
    throw "Accepted invalid release: $Action"
}
try {
    $null = [IO.Directory]::CreateDirectory($tmp)
    Copy-Item "$root/coop.json","$root/RayTogether.csproj" $tmp
    $pin = Get-Content "$tmp/coop.json" -Raw | ConvertFrom-Json
    $project = Get-Content "$tmp/RayTogether.csproj" -Raw
    $app = [version]([xml]$project).Project.PropertyGroup.Version
    $tag = 'v' + ([version]$pin.version.Substring(1)).Major + '.99.9999'
    $build = '012345abcdef'
    $name = "OpenSpace-Coop-4P-$build.zip"
    $file = @{
        name=$name; digest=('sha256:' + 'b'*64); size=1000
        browser_download_url="https://github.com/GianniGr/rayman2-online/releases/download/$tag/$name"
    }
    $release = @{tag_name=$tag; draft=$false; prerelease=$false; assets=@($file)}
    $latest = ConvertTo-CoopPin $release
    if ($latest.build -cne $build -or $latest.sha256 -cne ('b'*64) -or $latest.version -cne $tag) { throw 'Incorrect release pin' }
    foreach ($bad in @(@{draft=$true},@{prerelease=$true},@{assets=@()},@{assets=@($file,$file)},@{tag_name='v1.0.0-beta'})) {
        $invalid = $release.Clone()
        foreach ($key in $bad.Keys) { $invalid[$key] = $bad[$key] }
        Reject { ConvertTo-CoopPin $invalid }
    }
    foreach ($bad in @(@{digest='sha256:abc'},@{size=0},@{size=257MB},@{name='../evil.zip'},@{browser_download_url='https://example.org/other.zip'})) {
        $invalid = $release.Clone()
        $asset = $file.Clone()
        foreach ($key in $bad.Keys) { $asset[$key] = $bad[$key] }
        $invalid.assets = @($asset)
        Reject { ConvertTo-CoopPin $invalid }
    }
    if (Test-CoopCurrent $pin $latest) { throw 'Stale package accepted' }
    function Get-LatestCoop { $latest }
    Reject { Assert-CurrentBundle }
    Reject { Test-CoopCurrent $latest $pin }
    Reject { Test-CoopCurrent $latest @{version=$tag;build=$build;sha256=('a'*64)} }
    $next = Update-CoopPin $tmp $latest
    if ($next -ne "$($app.Major).$($app.Minor).$($app.Build + 1)" -or
        (Get-Content "$tmp/RayTogether.csproj" -Raw) -cne $project.Replace("<Version>$app</Version>", "<Version>$next</Version>") -or
        !(Test-CoopCurrent (Get-Content "$tmp/coop.json" -Raw | ConvertFrom-Json) $latest) -or
        (Update-CoopPin $tmp $latest)) { throw 'Version increment, pin or repeat failed' }
    'PASS stable release, duplicate, downgrade, replaced asset, stale package, version bump and repeat'
} finally {
    if (Test-Path $tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp }
}
