# Exercise the publication gates with simulated GitHub responses. No remote writes.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$pin = Get-Content "$root/coop.json" -Raw | ConvertFrom-Json
$version = ([xml](Get-Content "$root/RayTogether.csproj" -Raw)).Project.PropertyGroup.Version
$tag = "v$version"
$fake = @{
    merged = $true; bump = $true; existing = $false; stale = $false
    change = $false; create = 0; publish = 0; checks = 0
}
function Invoke-RestMethod {
    $fake.checks++
    $latest = if ($fake.stale -and $fake.checks -eq 2) { 'v999.0.0' } else { $pin.version }
    $name = "OpenSpace-Coop-4P-$($pin.build).zip"
    @{draft=$false;prerelease=$false;tag_name=$latest;assets=@(@{
        name=$name;size=123;digest="sha256:$($pin.sha256)"
        browser_download_url="https://github.com/GianniGr/rayman2-online/releases/download/$latest/$name"
    })}
}
function gh {
    switch -Wildcard ($args -join ' ') {
        'api */commits/*/pulls' {
            if (!$fake.merged) { return '[]' }
            return (@{number=6;merged_at='today';base=@{ref='main'};merge_commit_sha=$env:GITHUB_SHA} | ConvertTo-Json)
        }
        'api */pulls/6/files*' {
            if (!$fake.bump) { return '[]' }
            return (@{filename='RayTogether.csproj';patch="@@ -7 +7 @@`n-    <Version>0.0.0</Version>`n+    <Version>$version</Version>"} | ConvertTo-Json)
        }
        'api */commits/main *' { return $env:GITHUB_SHA }
        'api */releases/latest *' { return 'v0.0.1' }
        'release list *' {
            if (!$fake.existing) { return '[]' }
            return (@{tagName=$tag;isDraft=$true} | ConvertTo-Json)
        }
        "release create $tag * --draft" {
            $notes = $args[[array]::IndexOf($args, '--notes') + 1]
            if ($notes -notlike '*Windows 10 or newer*' -or $notes -notlike "*$($pin.version)*") { throw 'Missing requirements or bundle version' }
            if ($tag -ceq 'v0.1.7' -and $notes -notlike '*since v0.1.6*Rayman 2 and Rayman 3*banners*icons*') {
                throw 'Missing artwork release notes'
            }
            if ($tag -ceq 'v0.1.7' -and $notes -notlike '*Download ZIP*server reports*Host server*Host Game*crash.txt*restart*Nothing is uploaded automatically*') {
                throw 'Missing server report release notes'
            }
            if ($tag -ceq 'v0.1.7' -and $notes -notlike '*Easy Setup and start Play*crash reports folder is unavailable*') {
                throw 'Missing report folder fix'
            }
            $fake.create++
            return
        }
        "release view $tag *" {
            $items = foreach ($file in "bin/Release/net48/RayTogether-$tag-Windows-x64.zip",'bin/Release/net48/RayTogether.exe','recomplauncher.json') {
                @{name=(Split-Path $file -Leaf);digest=('sha256:' + (Get-FileHash $file).Hash.ToLowerInvariant())}
            }
            if ($fake.change) { $items[0].digest = 'bad' }
            return (@{isDraft=$true;targetCommitish=$env:GITHUB_SHA;assets=$items} | ConvertTo-Json -Depth 4)
        }
        "release edit $tag --draft=false --latest" { $fake.publish++; return }
        default { throw "Unexpected gh call: $args" }
    }
}
function Run-Release([string]$Expected) {
    $fake.checks = $fake.publish = $fake.create = 0
    try { & "$root/tools/release.ps1" }
    catch {
        if ($Expected -and $_.Exception.Message -like $Expected -and !$fake.publish) { return }
        throw
    }
    if ($Expected) { throw "Expected a refusal: $Expected" }
}
$env:GITHUB_EVENT_NAME = 'push'
$env:GITHUB_REPOSITORY = 'GianniGr/RayTogether-Launcher'
$env:GITHUB_REF = 'refs/heads/main'
$env:GITHUB_SHA = 'a' * 40
Run-Release
if ($fake.publish -ne 1 -or $fake.create -ne 1 -or $fake.checks -ne 2) { throw 'Merge failed' }
$fake.existing = $true
Run-Release
if ($fake.publish -ne 1 -or $fake.create) { throw 'Retry failed' }
$fake.stale = $true
Run-Release 'Stale bundle*'
$fake.stale = $false
$fake.change = $true
Run-Release 'Draft digest mismatch*'
$fake.bump = $false
Run-Release
if ($fake.publish -or $fake.create) { throw 'Unrelated PR triggered release' }
$fake.merged = $false
Run-Release 'Expected a merged*'
'PASS simulated publication after merge, retry, changed draft, newer mod, unrelated PR and direct push'
