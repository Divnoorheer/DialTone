# Dialtone Windows port

This directory is a separate native Windows target for Dialtone. It uses .NET 8, WPF, NAudio, and TagLibSharp. It is not a web wrapper, reverse-engineered binary, or replacement for the macOS app. The original `NativeRadio/` source and `NativeRadio.xcodeproj` remain intact.

## Build `Dialtone.exe`

From the repository root on Windows 10/11 with the .NET 8 SDK and Windows desktop runtime:

```powershell
dotnet publish Windows/Dialtone/Dialtone.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=None -o Windows/artifacts/Dialtone-win-x64
if (-not (Test-Path Windows/artifacts/Dialtone-win-x64/Dialtone.exe)) { throw 'Dialtone.exe was not produced' }
```

The reproducible artifact is `Windows/artifacts/Dialtone-win-x64/Dialtone.exe`. Publishing and running the executable require a real Windows 10/11 machine or CI runner. The current macOS host has no `dotnet` SDK, Windows SDK, Windows runtime, or Windows audio session, so no Windows executable or Windows runtime behavior is claimed as verified here.

## Port boundary and feature mapping

The WPF shell keeps the Dialtone dark, square-card visual identity, GTA-style logo, Pricedown font, five browse categories, normalized search, local-folder scanning, tags, artwork fallback tiles, lyrics, playlists, queue, favorites, shuffle/repeat, and Windows audio playback path. It starts with an empty library until a music folder is chosen. Folder changes trigger debounced background rescans; refreshed catalogs preserve current playback and remove missing upcoming tracks. **Clear** in the queue removes upcoming tracks while keeping the current song and its playback position. Completed tracks leave the queue; when it empties, the last track remains paused at 0:00 and can be replayed. Liked track IDs are stored locally in the app settings; there is no account or cloud sync. Playback fades into new tracks and fades out when paused or replaced. The icon is regenerated from the existing macOS icon with `Tools/make_windows_icon.py`; it does not alter the macOS asset catalog.

| macOS implementation | Windows implementation | Boundary |
| --- | --- | --- |
| Menu-bar item | `NotifyIcon` tray menu | Tray commands expose Show Music Browser, Settings, and Quit. |
| Carbon global shortcut | Win32 `RegisterHotKey` | Default shortcut is Alt+Q; conflicts must be handled on Windows. |
| Full-screen `NSPanel` | Borderless, maximized WPF window | Pointer-monitor placement and backdrop effects can differ by Windows compositor. |
| AVFoundation | NAudio/Media Foundation-compatible local playback | Decoder support differs. Windows starts with MP3, WAV, AIFF, AAC/M4A, and WMA; skipped-file notes report failures. |
| Unix Discord socket | Discord IPC named pipes `discord-ipc-0` through `-9` | Rich Presence is off until configured and is retried only when Discord is available. |
| MPNowPlayingInfoCenter / Control Center | Windows media-key handling | Media keys are supported. A Windows Now Playing publication adapter is out of scope. |

Online artwork and lyrics remain optional and use the contact/key fields in Settings. No API key, email, token, or other secret is committed. iTunes, YouTube Music, Spotify, and Apple Music providers remain unavailable rather than pretending to be implemented.

## Verification matrix

Windows checks that must run on Windows include the publish command above, launching the executable, tray behavior, Alt+Q registration/conflict handling, pointer-monitor placement, Escape dismissal, media keys, local audio/equalizer output, folder picker, network artwork/lyrics, and Discord named-pipe connection. They are not macOS checks and must not be described as passed from this worktree.

Cross-platform Core checks, when the .NET 8 SDK is installed, are:

```sh
dotnet build Windows/Dialtone.Core/Dialtone.Core.csproj -c Release
dotnet test Windows/Dialtone.Tests/Dialtone.Tests.csproj -c Release --filter 'Category!=WindowsOnly'
```

The full Windows suite is:

```powershell
dotnet test Windows/Dialtone.sln -c Release
```

The native macOS build remains:

```sh
xcodebuild -project /Users/divnoor2006/Documents/practice/music frontend/.agents/worktrees/native-radio-app/NativeRadio/NativeRadio.xcodeproj -scheme NativeRadio -configuration Debug -sdk macosx CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/DialtoneNativeRadioDerivedData build-for-testing
xcodebuild -project /Users/divnoor2006/Documents/practice/music frontend/.agents/worktrees/native-radio-app/NativeRadio/NativeRadio.xcodeproj -scheme NativeRadio -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/DialtoneNativeRadioDerivedData test
```

Run the XCTest command only in an interactive WindowServer/IOPM session. The known restricted-environment sleep-assertion failure (`IOPMAssertionCreateWithName returned -536870199`) is an environment limitation, not a test pass. Always retain the source-boundary check and `git diff --check`.
