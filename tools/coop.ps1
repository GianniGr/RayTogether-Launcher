# The same pin is embedded in RayTogether.exe. Always validate before deriving
# a download URL, a filename or an automation branch from release metadata.
function Assert-CoopPin($Pin) {
    if ($Pin.version -cnotmatch '\Av\d+\.\d+\.\d+\z' -or
        $Pin.build -cnotmatch '\A[0-9a-f]{12}\z' -or
        $Pin.sha256 -cnotmatch '\A[0-9a-f]{64}\z' -or
        "v$([version]$Pin.version.Substring(1))" -cne $Pin.version) {
        throw 'Invalid co-op release pin.'
    }
}

function Get-CoopUrl($Pin) {
    Assert-CoopPin $Pin
    "https://github.com/GianniGr/rayman2-online/releases/download/$($Pin.version)/OpenSpace-Coop-4P-$($Pin.build).zip"
}

function ConvertTo-CoopPin($Release) {
    $files = @($Release.assets | Where-Object name -Match '^OpenSpace-Coop-4P-.*\.zip$')
    if ($Release.draft -ne $false -or $Release.prerelease -ne $false -or $files.Count -ne 1 -or
        $files[0].size -lt 1 -or $files[0].size -gt 256MB -or
        $files[0].digest -cnotmatch '\Asha256:[0-9a-f]{64}\z' -or
        $files[0].name -cnotmatch '\AOpenSpace-Coop-4P-([0-9a-f]{12})\.zip\z') {
        throw 'Expected one verified stable Rayman 2 Online ZIP.'
    }
    $pin = [pscustomobject]@{
        version = $Release.tag_name
        build = $Matches[1]
        sha256 = $files[0].digest.Substring(7)
    }
    if ($files[0].browser_download_url -cne (Get-CoopUrl $pin)) { throw 'Unexpected co-op asset URL.' }
    $pin
}

function Get-LatestCoop {
    $release = Invoke-RestMethod 'https://api.github.com/repos/GianniGr/rayman2-online/releases/latest' -TimeoutSec 30
    ConvertTo-CoopPin $release
}

function Test-CoopCurrent($Pin, $Latest) {
    Assert-CoopPin $Pin
    Assert-CoopPin $Latest
    if ($Pin.version -ceq $Latest.version) {
        if ($Pin.build -cne $Latest.build -or $Pin.sha256 -cne $Latest.sha256) {
            throw 'The published co-op asset changed under the same tag. Review it manually.'
        }
        return $true
    }
    if ([version]$Latest.version.Substring(1) -le [version]$Pin.version.Substring(1)) {
        throw 'Refusing to downgrade the bundled mod.'
    }
    return $false
}

function Assert-CurrentBundle {
    $pin = Get-Content "$PSScriptRoot/../coop.json" -Raw | ConvertFrom-Json
    $latest = Get-LatestCoop
    if (!(Test-CoopCurrent $pin $latest)) {
        throw "Stale bundle: $($pin.version). Prepare $($latest.version) before releasing."
    }
    $pin
}

function Update-CoopPin([string]$Root, $Latest) {
    $path = Join-Path $Root 'coop.json'
    $pin = Get-Content $path -Raw | ConvertFrom-Json
    if (Test-CoopCurrent $pin $Latest) { return }
    $project = Join-Path $Root 'RayTogether.csproj'
    $text = Get-Content $project -Raw
    $versions = [regex]::Matches($text, '<Version>(\d+\.\d+\.\d+)</Version>')
    if ($versions.Count -ne 1) { throw 'Expected one launcher version.' }
    $old = [version]$versions[0].Groups[1].Value
    $new = "$($old.Major).$($old.Minor).$($old.Build + 1)"
    [IO.File]::WriteAllText($project, $text.Replace($versions[0].Value, "<Version>$new</Version>"))
    [IO.File]::WriteAllText($path, (($Latest | ConvertTo-Json) -replace "`r`n", "`n") + "`n")
    $new
}
