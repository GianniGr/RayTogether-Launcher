$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. "$PSScriptRoot/coop.ps1"
$repo = 'GianniGr/RayTogether-Launcher'
if ($env:GITHUB_REPOSITORY -cne $repo -or $env:GITHUB_REF -cne 'refs/heads/main' -or
    $env:GITHUB_EVENT_NAME -notin 'push','workflow_dispatch') { throw 'Invalid release context.' }

# The merge is the maintainer's approval. A direct push or a manual retry
# against an unrelated commit must never release a build.
$prs = gh api "repos/$repo/commits/$env:GITHUB_SHA/pulls" | ConvertFrom-Json
$approved = @($prs | Where-Object {
    $_.merged_at -and $_.base.ref -ceq 'main' -and $_.merge_commit_sha -ceq $env:GITHUB_SHA
})
if ($approved.Count -ne 1) { throw 'Expected a merged launcher pull request.' }
$changes = gh api "repos/$repo/pulls/$($approved[0].number)/files?per_page=100" | ConvertFrom-Json
$project = @($changes | Where-Object filename -CEQ 'RayTogether.csproj')

$pin = Assert-CurrentBundle
$exe = (Resolve-Path 'bin/Release/net48/RayTogether.exe').Path
$assembly = [Reflection.AssemblyName]::GetAssemblyName($exe)
if ($assembly.Name -ne 'RayTogether') { throw 'Unexpected launcher name.' }
$tag = 'v' + $assembly.Version.ToString(3)
if ($project.Count -ne 1 -or $project[0].patch -cnotmatch "(?m)^\+\s*<Version>$([regex]::Escape($tag.Substring(1)))</Version>\s*$") {
    'No launcher version bump in this merge.'
    return
}
$files = @($exe, "bin/Release/net48/RayTogether-$tag-Windows-x64.zip", "recomplauncher.json")
$public = gh api "repos/$repo/releases/latest" --jq .tag_name
if ($public -ceq $tag) { "$tag is already public."; return }
if ([version]$public.TrimStart('v') -ge [version]$tag.Substring(1)) { throw 'Refusing to publish an older launcher.' }
$releases = gh release list --limit 100 --json tagName,isDraft | ConvertFrom-Json
$existing = @($releases | Where-Object tagName -CEQ $tag)
if (!$existing.Count) {
    $notes = "Requires 64-bit Windows 10 or newer and .NET Framework 4.8. The RecompLauncher Windows x64 ZIP includes [Rayman 2 Online $($pin.version)](https://github.com/GianniGr/rayman2-online/releases/tag/$($pin.version)). Standalone users can use RayTogether.exe."
    if ($tag -ceq 'v0.1.7') {
        $notes += "`n`n**Changes since v0.1.6:**`n`n- Opening RayTogether through RecompLauncher now shows the Rayman 2 and Rayman 3 banners and library icons. RayTogether caches the GOG artwork for offline use. You can play or host while it loads. Rayman 3 remains a preview."
        $notes += "`n- **Download ZIP** now includes server reports on the host PC. After an unexpected stop, choose the **Server** report for **Host server** or **Multiplayer > Host Game**. Open ``crash.txt`` for the level, tick, exit codes and failure reason when available. Automatic restart attempts are labeled separately. In-game reports become available when that server closes and cover up to four engine failures in the last 64 KiB of the server log. A notice stays on the Rayman 2 page until dismissed."
        $notes += "`n- Choose from the ten most recent game and server reports, including after a restart. **Report server issue** opens a GitHub draft after confirmation. Nothing is uploaded automatically. Reports exclude player names, addresses, local paths and saves."
        $notes += "`n- RecompLauncher can now finish Easy Setup and start Play even if the crash reports folder is unavailable."
        $notes += "`n- The bundle updates Rayman 2 Online from v0.5.0 to v0.5.1. You can continue your Story. Back up the host's ``coop-saves`` folder first and have everyone update before joining. The two game versions cannot play together."
    }
    $notes += "`n`n**RecompLauncher:** Use **Update** to get the complete Windows ZIP, even if an earlier EXE-only install failed. Finish **Easy Setup** if prompted. **Play** opens RayTogether so you can play or host a dedicated server. For direct launch, select **Game Settings > On Play > Start Rayman 2**."
    gh release create $tag @files --target $env:GITHUB_SHA --title "RayTogether $tag" --notes $notes --generate-notes --draft
} elseif (!$existing[0].isDraft) {
    throw "RayTogether $tag is already published."
}
$draft = gh release view $tag --json assets,targetCommitish,isDraft | ConvertFrom-Json
if (!$draft.isDraft -or $draft.targetCommitish -cne $env:GITHUB_SHA -or $draft.assets.Count -ne $files.Count) {
    throw 'Draft source or asset count changed. Review before publishing.'
}
foreach ($file in $files) {
    $name = Split-Path $file -Leaf
    $hash = (Get-FileHash -LiteralPath $file).Hash
    $assets = @($draft.assets | Where-Object name -CEQ $name)
    if ($assets.Count -ne 1 -or $assets[0].digest -ne "sha256:$hash") { throw "Draft digest mismatch: $name" }
}
$head = gh api "repos/$repo/commits/main" --jq .sha
if ($head -cne $env:GITHUB_SHA) { throw 'Main moved during verification.' }
$null = Assert-CurrentBundle
gh release edit $tag --draft=false --latest
