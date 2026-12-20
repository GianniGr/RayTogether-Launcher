# RayTogether

<a href="https://recomplauncher.com"><picture><source media="(prefers-color-scheme: dark)" srcset="https://recomplauncher.com/assets/press/launcher/badge-light.svg"><img alt="Get it on RecompLauncher" src="https://recomplauncher.com/assets/press/launcher/badge-dark.svg" height="48"></picture></a>

Windows launcher for Rayman co-op. Rayman 2 uses your installed GOG game data. Rayman 3 is a preview only.

**[Download RayTogether.exe for Windows](https://github.com/GianniGr/RayTogether-Launcher/releases/latest/download/RayTogether.exe)**

1. Run `RayTogether.exe` from a writable folder on 64-bit Windows with .NET Framework 4.8.
2. Click **Set up game** and select `Rayman2.exe` in the GOG installation. **Game folders** shows both games and remembers their paths separately. Setting a Rayman 3 path does not enable multiplayer yet.
3. Click **Play**. RayTogether downloads the co-op build from GitHub, checks the package and sets up missing prerequisites. A compatible build must be published before the first installation. Once installed, the game can launch even if GitHub is unavailable.

For **Host server**, choose a shared LAN/VPN address, TCP port, story and capacity. Click **Start server** and wait for `READY`. In **Play → Multiplayer → Join Game**, enter `127.0.0.1` on the host PC. Friends use the selected **Host IP**. Everyone uses the same TCP port. Choosing **This PC only** disables remote connections.

The save selector reads the mod’s own co-op saves and initially selects the most recently saved playable story. The percentage is Yellow Lums collected out of 1,000, shown when the save has that information. Story completion is separate. **Quick Play** does not use a story slot.

Two players are needed to start. The server runs separately from the game. Closing the launcher window while hosting sends it to the system tray; use **Stop server** to shut it down.

The launcher stores the selected folder in `%LOCALAPPDATA%\RayTogether\game.txt`. Back up `OpenSpace-Coop\coop-saves` under that directory while hosting is stopped. Updates preserve saves, controller mappings and player profiles. If needed, a private Python runtime is installed there from python.org. The Microsoft Visual C++ x86 installer may request elevation. Artwork is cached from GOG.

## RecompLauncher

Use the **Windows x64 ZIP** with RecompLauncher. In **Easy Setup**, choose your GOG Rayman 2 installation folder containing `Rayman2.exe`, `DLL` and `Data`. Leave the original installation in place. **Play** starts Rayman 2 directly. To run a dedicated server, set **On Play → Open RayTogether**. Skipping Easy Setup also opens RayTogether. Display mode, resolution and audio are available on the game page.

Starting from RecompLauncher (`RECOMPLAUNCHER=1`) uses its `recompdata` folder. This is separate from standalone saves and settings. Story backups use `OpenSpace-Coop/coop-saves` there; local crash reports are under `CrashReports`. RecompLauncher manages updates. The ZIP includes the matching [co-op build](https://github.com/GianniGr/rayman2-online), embedded Python and x86 runtime libraries. It includes no original game data. Both players need compatible co-op builds.

Opening `RayTogether.exe` directly, including the copy in the ZIP, uses the regular standalone steps above. Windows x64 only; Linux, Proton and Steam Deck are untested.

## Crash reports

If Rayman 2 exits with a Windows exception or runtime abort, choose **Report game crash** in the footer to open a draft in [Rayman 2 Online Issues](https://github.com/GianniGr/rayman2-online/issues). The draft contains the game exit code, failure category, build, launcher and Windows versions, and hosting status. **Download ZIP** saves the latest local report. RayTogether keeps the ten most recent ZIPs in `%LOCALAPPDATA%\RayTogether\CrashReports` across restarts and mod updates. You can delete them there.

If RayTogether itself closes due to an unhandled .NET exception, the next interactive start offers a separate draft in [RayTogether Issues](https://github.com/GianniGr/RayTogether-Launcher/issues). It contains only the launcher version and error code. For RecompLauncher direct play, choose **On Play → Open RayTogether** to review reports.

Opening a draft sends the listed details to GitHub through your browser. You decide whether to post the issue publicly. No report is sent automatically. Session timestamps stay in the local ZIP. Reports exclude saves, player names, network addresses, raw console output and memory dumps. Normal quits, failed setup and connection loss do not produce crash reports.

## Building and publishing

Build on Windows with the .NET SDK and .NET Framework 4.8 targeting pack:

```powershell
dotnet build -c Release
pwsh -NoProfile -File package.ps1
pwsh -NoProfile -File tests/recomplauncher.ps1
```

Packaging requires the Visual Studio x86 C++ redistributable files. To test Easy Setup locally, add `-Game "D:\Games\Rayman 2"` with your own GOG folder to the test command. On `main`, run the **RayTogether for Windows** workflow manually to publish a new project version. It checks the ZIP and validates the manifest before publishing. When updating bundled co-op, change the release URL and pinned hashes in `package.ps1` and `Installation.cs` together.

RayTogether reads the latest stable GitHub Release from each repository. Source snapshots, drafts and prereleases are not installable builds.

| Repository | Required release asset |
| --- | --- |
| `GianniGr/RayTogether-Launcher` | `RayTogether.exe`, `RayTogether-v<version>-Windows-x64.zip` and `recomplauncher.json`. The ZIP also contains the manifest at its root. Use a tag matching the project version. |
| `GianniGr/rayman2-online` | `OpenSpace-Coop-4P-<build>.zip` with the packaged client, host, Python entry points and `checksums.json` under `OpenSpace-Coop/`. The build ID is the first 12 hexadecimal characters of the SHA-256 of `checksums.json`. |

Use one matching asset per release with a GitHub-provided SHA-256 digest. The launcher checks both feeds at startup and when you click refresh. **Update launcher** installs and restarts the launcher. Co-op updates install on the next **Play** or **Start server** when neither the game nor the server is running.
