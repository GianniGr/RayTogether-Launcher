# Scheduled on the launcher repository. No credentials in the mod repository.
param([switch]$Submit)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. "$PSScriptRoot/coop.ps1"
$root = Split-Path $PSScriptRoot
$repo = 'GianniGr/RayTogether-Launcher'
if ($env:GITHUB_REPOSITORY -cne $repo -or $env:GITHUB_REF -cne 'refs/heads/main') {
    throw 'Only run from the launcher main branch.'
}
if (!$Submit) {
    $latest = Get-LatestCoop
    $version = Update-CoopPin $root $latest
    if (!$version) {
        "Already current: $($latest.version)"
        return
    }
    $branch = "automation/coop-$($latest.version)"
    $remote = git ls-remote --heads origin "refs/heads/$branch"
    if ($remote) {
        "Review existing branch: https://github.com/$repo/compare/main...$branch" >> $env:GITHUB_STEP_SUMMARY
        # A previous run may have pushed successfully but failed to notify.
        "existing=true" >> $env:GITHUB_OUTPUT
    } else {
        "build=true" >> $env:GITHUB_OUTPUT
    }
    return
}

$pin = Assert-CurrentBundle
$branch = "automation/coop-$($pin.version)"
$title = "Bundle Rayman 2 Online $($pin.version)"
$url = "https://github.com/$repo/compare/main...${branch}?expand=1"
if ($env:EXISTING -ne 'true') {
    $head = gh api "repos/$repo/commits/main" --jq .sha
    if ($head -cne $env:GITHUB_SHA) { throw 'Main moved during testing. Retry the sync.' }
    git config user.name 'github-actions[bot]'
    git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
    git add -- coop.json RayTogether.csproj
    git commit -m $title -- coop.json RayTogether.csproj
    # Never overwrite another review branch. Only this step can push.
    gh auth setup-git
    git push origin "HEAD:refs/heads/$branch"
}
"[Open the source pull request]($url)" >> $env:GITHUB_STEP_SUMMARY
$issues = gh issue list --repo $repo --state all --search "$title in:title" --json title | ConvertFrom-Json
if ($issues.title -cnotcontains $title) {
    $body = "Review the co-op pin and launcher patch version, then [open the pull request]($url). Merging it into main approves automatic publication after Windows checks pass."
    gh issue create --repo $repo --title $title --body $body
}
