# RayTogether

<a href="https://recomplauncher.com"><picture><source media="(prefers-color-scheme: dark)" srcset="https://recomplauncher.com/assets/press/launcher/badge-light.svg"><img alt="Get it on RecompLauncher" src="https://recomplauncher.com/assets/press/launcher/badge-dark.svg" height="48"></picture></a>

Windows launcher for Rayman co-op. Rayman 2 uses your installed GOG game data. Rayman 3 is a preview only.

**[Download RayTogether.exe for Windows](https://github.com/GianniGr/RayTogether-Launcher/releases/latest/download/RayTogether.exe)**

1. Run `RayTogether.exe` from a writable folder on **64-bit Windows 10 or newer** with .NET Framework 4.8.
2. Click **Set up game** and select `Rayman2.exe` in the GOG installation. **Game folders** shows both games and remembers their paths separately. Setting a Rayman 3 path does not enable multiplayer yet.
3. Click **Play**. RayTogether downloads the co-op build from GitHub, checks the package and sets up missing prerequisites. A compatible build must be published before the first installation. Once installed, the game can launch even if GitHub is unavailable.

For **Host server**, choose a shared LAN/VPN address, TCP port, story and capacity. Click **Start server** and wait for `READY`. On the host PC, choose **Play → Multiplayer → My Server → Join**. Friends choose **Join Game** and enter the selected **Host IP**. Everyone uses the same TCP port. Choosing **This PC only** disables remote connections.

Everyone in the party needs the same co-op build. Rayman 2 Online v0.5.1 can continue a v0.5.0 Story, but the two versions cannot play together. In v0.5.1, **Backspace** leaves the name or IP address page. Press **Delete** to clear the line, or start typing to replace the finished value. This corrects the address instructions in `START-HERE.txt`.

The save selector reads the mod’s own co-op saves and initially selects the most recently saved playable story. The percentage is Yellow Lums collected out of 1,000, shown when the save has that information. Story completion is separate. **Quick Play** does not use a story slot.

**Players** sets the maximum party size (2–4). On compatible builds, you can start alone. Choose **Start Game** in the lobby and confirm **Yes** when asked “Are you sure you want to play alone?” The default is **No**. Older builds require two players to start. The server runs separately from the game. Closing the launcher window while hosting sends it to the system tray; use **Stop server** to shut it down.

The launcher stores the selected folder in `%LOCALAPPDATA%\RayTogether\game.txt`. Back up `OpenSpace-Coop\coop-saves` under that directory while hosting is stopped. Updates preserve saves, controller mappings and player profiles. If needed, a private Python runtime is installed there from python.org. The Microsoft Visual C++ x86 installer may request elevation. Artwork is cached from GOG.

## RecompLauncher

Use the **Windows x64 ZIP** with RecompLauncher. In **Easy Setup**, choose your GOG Rayman 2 installation folder containing `Rayman2.exe`, `DLL` and `Data`. Leave the original installation in place. **Play** opens RayTogether with that folder already selected. Choose **Play** or **Host server**. If you skip Easy Setup, you can select the game folder in RayTogether.

To go straight to the game after Easy Setup, choose **Game Settings → On Play → Start Rayman 2**. Choose **Open RayTogether** to bring back the launcher. Upgrading from v0.1.5 resets **On Play** to **Open RayTogether**. Display mode, resolution and audio are also available on the game page.

**Easy Setup failed on an older install?** Some RecompLauncher installs of v0.1.5 received only `RayTogether.exe`. Use **Updates → Update** to get the complete Windows ZIP, then finish **Easy Setup** if prompted. Keep your existing installation and `recompdata` folder. You can check the package name under **Manage → Installed version**.

Starting from RecompLauncher (`RECOMPLAUNCHER=1`) uses its `recompdata` folder. This is separate from standalone saves and settings. Story backups use `OpenSpace-Coop/coop-saves` there; local crash reports are under `CrashReports`. RecompLauncher manages updates. The ZIP includes the matching [co-op build](https://github.com/GianniGr/rayman2-online), embedded Python and x86 runtime libraries. It includes no original game data. Both players need compatible co-op builds.

On Play, RayTogether reads the latest public mod version from GitHub. If a newer version exists, the launcher shows both versions and directs you to RecompLauncher. Direct Play asks whether to continue with the installed version. A new bundle may still be awaiting review. If GitHub is unavailable, you can still play. Easy Setup uses the bundled files offline. RecompLauncher handles launcher and game updates.

The RayTogether window loads the Rayman 2 and Rayman 3 banners and library icons from GOG and saves them in `recompdata\cache\artwork`. After the first download they also appear offline. If an image is unavailable, you can still play or host. Easy Setup and direct launch skip the artwork.

Opening `RayTogether.exe` directly, including the copy in the ZIP, uses the regular standalone steps above. The launcher supports 64-bit Windows 10 or newer. Linux, Proton and Steam Deck are untested.

## Crash reports

On the Rayman 2 page, choose **Download ZIP** in the footer. If there are multiple reports, choose **Game** or **Server** and the time of the incident. Each ZIP contains one `crash.txt`. RayTogether keeps the ten most recent reports across restarts and updates. You can delete them in `%LOCALAPPDATA%\RayTogether\CrashReports` (standalone) or `recompdata\CrashReports` (RecompLauncher).

- **Game:** A Windows exception or runtime abort records the exit code, failure category, co-op build, launcher and Windows versions, and whether a dedicated server was running.
- **Server:** On the host PC, RayTogether records unexpected exits after **Host server** or **Multiplayer → Host Game** starts serving, even if the game stays open. It includes the hosting mode, outcome, available exit codes, level and tick, recognized failure reason, versions and build. Guests who lose the connection should ask the host for the ZIP.

An automatic engine restart gets a separate report for the attempt. Dedicated servers report it immediately. For **Host Game**, RayTogether checks the server log when that server closes. It needs a complete server-ready message in the first or last 64 KiB and can recover up to four engine failures from the last 64 KiB. Earlier attempts, missing logs and incomplete messages can be missed. If a failure coincides with Stop and the server exits normally without recording the failure, RayTogether cannot tell it apart from a clean stop.

The Rayman 2 page shows a dismissible server notice, including when a report could not be saved. If RayTogether is in the system tray, double-click its icon to view the notice. In RecompLauncher, Easy Setup and Play can still run if the reports folder is unavailable. The co-op saves folder must remain writable.

Choose **Report game crash** or **Report server issue** to open a draft in [Rayman 2 Online Issues](https://github.com/GianniGr/rayman2-online/issues). You can select an earlier report when more than one is available.

If RayTogether itself closes due to an unhandled .NET exception, the next interactive start offers a separate draft in [RayTogether Issues](https://github.com/GianniGr/RayTogether-Launcher/issues). It contains only the launcher version and error code. For RecompLauncher direct play, choose **On Play → Open RayTogether** to review reports.

Opening a draft sends the listed details to GitHub through your browser. You decide whether to post the issue publicly. No report is sent automatically. Timestamps and recent server events stay in the local ZIP. Reports exclude saves, player names, network addresses, file paths, raw console output and memory dumps. Clean stops, completed campaigns, ordinary setup errors and guest connection loss do not produce crash reports.

## Building and publishing

Build on Windows with the .NET SDK and .NET Framework 4.8 targeting pack:

```powershell
pwsh -NoProfile -File tools/verify.ps1
```

Packaging requires the Visual Studio x86 C++ redistributable files. To test Easy Setup locally, run `pwsh -NoProfile -File tests/recomplauncher.ps1 -Game "D:\Games\Rayman 2"` with your own GOG folder.

### Keeping the bundle current

1. **Prepare multiplayer update** checks the latest public mod release hourly. You can also run it manually on `main`. For a newer release it updates [coop.json](coop.json), increments the launcher patch version, builds and tests the package, then creates a review branch and an issue linking to the PR form. No cross-repository write access is needed.
2. **Open, review and merge the version PR.** Merging into `main` approves publication. Launcher-only releases also need a version bump in `RayTogether.csproj`. Direct pushes do not publish.
3. **RayTogether for Windows** rebuilds and tests the merged version, uploads a draft, verifies all three GitHub asset digests and checks the mod release again before publishing automatically. RecompLauncher receives the bundle through its normal release checks. No separate Actions approval is required.

The packager and executable use the same embedded version, build ID and SHA-256 from `coop.json`. A stale pin, changed asset under an existing tag, mismatched draft or newer merge stops publication. Inspect a failed run and its draft before retrying **RayTogether for Windows** on `main`. If a newer mod has appeared, review the newer bundle instead.

RayTogether reads the latest stable GitHub Release from each repository. Source snapshots, drafts and prereleases are not installable builds.

| Repository | Required release asset |
| --- | --- |
| `GianniGr/RayTogether-Launcher` | `RayTogether.exe`, `RayTogether-v<version>-Windows-x64.zip` and `recomplauncher.json`. The ZIP also contains the manifest at its root. Use a tag matching the project version. |
| `GianniGr/rayman2-online` | `OpenSpace-Coop-4P-<build>.zip` with the packaged client, host, Python entry points and `checksums.json` under `OpenSpace-Coop/`. The build ID is the first 12 hexadecimal characters of the SHA-256 of `checksums.json`. |

Use one matching asset per release with a GitHub-provided SHA-256 digest. The standalone launcher checks both feeds at startup and when you click refresh. **Update launcher** installs and restarts the launcher. Co-op updates install on the next **Play** or **Start server** when neither the game nor the server is running.
