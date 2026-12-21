# Simulate a later stable release and a repeated scheduled run in a disposable tree.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('rt-sync-' + [guid]::NewGuid().ToString('N'))
$env:GITHUB_REPOSITORY = 'GianniGr/RayTogether-Launcher'
$env:GITHUB_REF = 'refs/heads/main'
$env:GITHUB_SHA = 'a' * 40
$env:GITHUB_OUTPUT = "$tmp/outputs"
$env:GITHUB_STEP_SUMMARY = "$tmp/summary"
$env:EXISTING = 'false'
$state = @{push=0;issue=0}
function Invoke-RestMethod {
    $name = 'OpenSpace-Coop-4P-012345abcdef.zip'
    @{tag_name='v999.0.0';draft=$false;prerelease=$false;assets=@(@{
        name=$name;size=123;digest=('sha256:' + 'b'*64)
        browser_download_url="https://github.com/GianniGr/rayman2-online/releases/download/v999.0.0/$name"
    })}
}
function git {
    switch -Wildcard ($args -join ' ') {
        'ls-remote --heads origin refs/heads/automation/coop-v999.0.0' { if ($state.push) { 'previous' }; return }
        'config user.*' { return }
        # PowerShell consumes the -- separator for functions.
        'add coop.json RayTogether.csproj' { return }
        'commit -m * coop.json RayTogether.csproj' { return }
        'push origin HEAD:refs/heads/automation/coop-v999.0.0' { $state.push++; return }
        default { throw "Unexpected git call: $args" }
    }
}
function gh {
    switch -Wildcard ($args -join ' ') {
        'api */commits/main *' { return $env:GITHUB_SHA }
        'auth setup-git' { return }
        'issue list *' {
            if ($state.issue) { return '[{"title":"Bundle Rayman 2 Online v999.0.0"}]' }
            return '[]'
        }
        'issue create *compare/main...automation/coop-v999.0.0?expand=1*' { $state.issue++; return }
        default { throw "Unexpected gh call: $args" }
    }
}
try {
    $null = [IO.Directory]::CreateDirectory("$tmp/tools")
    Copy-Item "$root/tools/coop.ps1","$root/tools/sync.ps1" "$tmp/tools"
    foreach ($expected in 'build=true','existing=true') {
        Copy-Item "$root/coop.json","$root/RayTogether.csproj" $tmp -Force
        & "$tmp/tools/sync.ps1"
        if ((Get-Content $env:GITHUB_OUTPUT -Tail 1) -cne $expected) { throw 'Incorrect sync plan' }
        $env:EXISTING = ($expected -eq 'existing=true').ToString()
        & "$tmp/tools/sync.ps1" -Submit
        if ($state.push -ne 1 -or $state.issue -ne 1) { throw 'Expected one branch and one notification.' }
    }
    'PASS simulated review branch, notification, duplicate suppression and no push to main'
} finally {
    if (Test-Path $tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp }
}
