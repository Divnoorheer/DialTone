# Dialtone setup

This guide covers the macOS app's Discord Rich Presence and the separate Windows WPF port.

## Discord Rich Presence on macOS

Dialtone uses Discord's local desktop IPC connection. It does not ask for a Discord password, token, bot invite, or API secret. Rich Presence is off by default because it tells other people what you are listening to.

### 1. Create a Discord application

1. Open [Discord Developer Portal](https://discord.com/developers/applications) and sign in.
2. Choose **New Application**.
3. Give the application a name and create it. The name is used by Discord in the listening activity, so choose the name you want associated with Dialtone.
4. Open the application's **General Information** page.
5. Copy the numeric **Application ID**. It is normally a 17- to 20-digit number. Do not copy a bot token or a client secret.

You do not need to create a bot, add a redirect URL, upload an image, or invite the application to a server for Dialtone's current presence implementation.

### 2. Enter the ID in Dialtone

1. Start the **Discord desktop app** and leave it running. The browser version of Discord is not the connection Dialtone uses.
2. Open Dialtone's menu-bar item and choose **Settings…**. The same window can be opened with **⌘,** when the settings window is available.
3. Open the **Discord Rich Presence** section.
4. Turn on **Show what I'm listening to on Discord**.
5. Enter the copied number in the **Application ID** field. Dialtone trims surrounding spaces and accepts only a 17- to 20-digit numeric ID.
6. Leave **Show song title and artist** on if you want the track details to be visible. Turn it off if you want a less revealing presence.
7. Start a song. The settings status changes from **Ready. Play a song to show it on your profile.** to **Connected. Your listening is showing on your Discord profile.** when the IPC connection succeeds.

The settings are saved for this copy of Dialtone. Turning the main toggle off disconnects Dialtone and clears the activity it previously sent.

### What Discord shows

With **Show song title and artist** enabled:

- While playing, the activity shows the song title, artist, and album. Discord receives start and end timestamps, so it can show a progress bar.
- While paused, the activity remains visible and shows the song title and `Paused · artist`. A paused activity has no running progress clock.

With **Show song title and artist** disabled:

- While playing, Discord shows `Listening to music` without the song title or artist.
- While paused, it shows `Listening to music` and `Paused`.

The name of the Developer Portal application identifies the activity in Discord. Dialtone does not currently send local album artwork to Discord. Discord only displays activity images that are uploaded to the application or available from an online URL.

Dialtone sends at most one presence update every four seconds so it stays within Discord's rate limit. Skipping through several tracks updates the track you land on rather than sending every intermediate selection.

### Privacy controls

There are two separate controls in **Settings → Discord Rich Presence**:

- **Show what I'm listening to on Discord** is the master switch. When it is off, Dialtone does not publish the activity.
- **Show song title and artist** keeps the activity generic when it is off. This is useful if you want friends to see that you are listening to music without revealing the current track.

The master switch is off by default. Discord's own account and activity-privacy settings can also prevent other people from seeing activity, even when Dialtone reports **Connected**.

### Troubleshooting

- **The activity never appears:** Confirm that the Discord desktop app is open and signed in, then play a song. Dialtone connects to Discord's local socket, not to Discord in a browser. If Discord was just started, wait for the status to change; Dialtone retries a missing or lost connection every 15 seconds.
- **The settings status says `Enter your Discord application ID (17 to 20 digits).`:** Copy the **Application ID** from the Developer Portal's **General Information** page. Remove punctuation, quotes, and any other text. Do not use the application's public key, client secret, or bot token.
- **The status says `Waiting for the Discord app. This retries automatically.`:** Discord was not reachable, did not respond, or the connection was lost. Quit and reopen the Discord desktop app if necessary, keep it running, and wait for the next retry. A firewall or security tool that blocks Discord's local IPC can also prevent the connection.
- **The status says `Connected`, but other people cannot see the activity:** Check Discord's activity-privacy settings and whether the relevant viewer is allowed to see your activity. Also check that the main Dialtone toggle is still enabled and that the generic-details toggle has not been mistaken for the master toggle.
- **The application ID was rejected:** The ID may belong to a deleted application or may have been copied incorrectly. Create or select the intended application, copy its numeric **Application ID** again, and replace the value in Dialtone. Dialtone does not keep retrying an ID that Discord explicitly rejects until the setting changes.
- **The activity is stale after changing songs:** Dialtone rate-limits updates to four seconds. Wait briefly, and make sure playback is actually running or paused in Dialtone rather than only changing the selected card.
- **The album image is missing:** This is expected for the current implementation. Dialtone sends album text but does not send its local artwork as a Discord activity image.

## Build the Windows port into `Dialtone.exe`

The Windows target is a separate WPF application under `NativeRadio/Windows`. It is not the macOS Xcode target. The publish command below creates a Windows x64, self-contained, single-file executable.

### Requirements

Build and run the Windows port on Windows 10 or Windows 11. Install one of these toolchains:

- The **.NET 8 SDK** for Windows. The SDK is required; installing only the .NET Desktop Runtime is not enough to publish the project.
- **Visual Studio 2022** with the **Desktop development with .NET** workload, including the .NET 8 SDK and Windows 10/11 SDK components. Run the command from a Developer PowerShell or a terminal where `dotnet` is on `PATH`.

The first publish also needs internet access to restore the project's NuGet packages, including NAudio and TagLibSharp. A Windows audio session is required to verify playback. The published application does not install a Windows service or a separate runtime.

### Get the repository

Clone the repository on Windows, then enter the `NativeRadio` directory that contains `Windows\Dialtone\Dialtone.csproj`:

```powershell
git clone <repository-url> Dialtone
cd Dialtone\NativeRadio
```

Replace `<repository-url>` with the URL of your repository. If Git is not available, copy the complete repository to Windows instead. The copy must include `NativeRadio\Windows`, `NativeRadio\Windows\Dialtone`, `NativeRadio\Windows\Dialtone.Core`, and the solution/project files. The commands below are run from the `NativeRadio` directory, not from `NativeRadio\Windows`.

### Publish the single-file executable

Run this exact command from the `NativeRadio` directory:

```powershell
dotnet publish Windows/Dialtone/Dialtone.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=None -o Windows/artifacts/Dialtone-win-x64
```

The exact output file is:

```text
Windows/artifacts/Dialtone-win-x64/Dialtone.exe
```

From the repository's full path, that is `<repository-root>\NativeRadio\Windows\artifacts\Dialtone-win-x64\Dialtone.exe`. The `--self-contained true` option includes the .NET runtime, and `PublishSingleFile=true` produces one main executable. Native libraries may extract to a temporary location when the executable starts because of `IncludeNativeLibrariesForSelfExtract=true`.

### Run it

From the same `NativeRadio` directory, run:

```powershell
.\Windows\artifacts\Dialtone-win-x64\Dialtone.exe
```

You can also double-click `Dialtone.exe` in File Explorer. The WPF app starts with its tray/menu-bar equivalent. Windows uses **Alt+Q** as the default global shortcut. The Windows port's settings currently cover the music source, local folder, online services, contact, optional fanart.tv key, and shortcut. Its current settings window does not expose the macOS **Discord Rich Presence** controls; do not assume that configuring the macOS Application ID in Settings configures the Windows port.

### macOS build limitation and distribution notes

macOS cannot verify or build this Windows WPF executable. The macOS host cannot run the Windows WPF target, Windows SDK, Windows audio session, or Windows runtime verification. Run the publish command and all Windows-specific checks on a real Windows 10/11 machine or a Windows CI runner. A successful macOS Xcode build is not evidence that `Dialtone.exe` works.

The self-contained output is unsigned unless you sign it separately. Windows SmartScreen or antivirus software may warn about an unsigned or privately distributed executable. For distribution, use a Windows code-signing certificate and sign the published executable after publishing, then verify the signature on the copy you distribute. Keep the artifact's dependencies and any license/attribution requirements for bundled NAudio, TagLibSharp, fonts, and artwork in your distribution package. Do not claim Microsoft or Discord endorsement, and do not distribute Developer Portal secrets with the application.
