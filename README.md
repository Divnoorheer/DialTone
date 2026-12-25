# Dialtone

Dialtone is a standalone macOS SwiftUI/AppKit music browser and local-file player. It opens as a full-screen overlay on the display under the pointer, with a transparent frosted backdrop, sharp square procedural artwork, a top browse HUD, and a bottom now-playing bar. The menu-bar app keeps the established Option+Q and Escape lifecycle. The Vite prototype outside this worktree is separate and is not modified by this app.

## Platform targets

- **macOS:** the original SwiftUI/AppKit app described in this document.
- **Windows:** a separate WPF app in [`Windows/`](Windows/README.md).
- **Linux:** an initial Avalonia desktop port in [`Linux/`](Linux/README.md), reusing `Windows/Dialtone.Core`. It currently supports local music scanning, search, and LibVLC playback; MPRIS, global shortcuts, and Discord Rich Presence remain future work.

## Build and verify

Run every native command from `/Users/divnoor2006/Documents/practice/music frontend/.agents/worktrees/native-radio-app/NativeRadio`:

```sh
DERIVED_DATA="$(mktemp -d /tmp/DialtoneNativeRadioDerivedData.XXXXXX)" && xcodebuild -project NativeRadio.xcodeproj -scheme NativeRadio -configuration Debug -sdk macosx CODE_SIGNING_ALLOWED=NO -derivedDataPath "$DERIVED_DATA" build-for-testing

DERIVED_DATA="$(mktemp -d /tmp/DialtoneNativeRadioDerivedData.XXXXXX)" && xcodebuild -project NativeRadio.xcodeproj -scheme NativeRadio -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO -derivedDataPath "$DERIVED_DATA" test

if git grep -nE 'RadioStation|MockRadioData|RadioOverlay|StationArtwork|Spotify|Apple Music|YouTube Music|URLSession|AVPlayer|apiKey|credential' -- 'NativeRadio/**/*.swift' 'NativeRadio/*.swift'; then exit 1; else echo Swift source check passed; fi

git diff --check
git status --short
```

`build-for-testing` must finish with `TEST BUILD SUCCEEDED`. The app is unsigned for local verification, targets macOS 14 or later, and has no third-party dependencies. XCTest requires a normal interactive macOS WindowServer and IOPM session. A restricted shell can fail earlier if it cannot create the fresh `/tmp` derived-data directory, and `xcode-select` must point to a full Xcode installation rather than CommandLineTools. Neither failure is a test pass. In a normal interactive session, run the commands above before release. After a successful build, launch the app with the derived-data path used for that build:

```sh
open /path/to/DialtoneNativeRadioDerivedData/Build/Products/Debug/Dialtone.app
```

Replace the placeholder with the exact writable directory passed to `-derivedDataPath`.

## Exact interaction steps

1. Launch Dialtone and find its music-note item in the macOS menu bar. If the global shortcut is unavailable, choose **Show Music Browser** from that menu.
2. Press **Option+Q** from any app to open the overlay on the display under the pointer. Press **Option+Q** again to dismiss it. Press **Escape** to dismiss the overlay when search is closed.
3. Choose **Songs**, **Albums**, or **Playlists** in the vertical selector with the mouse. The left and right arrow keys move the carousel selection with wrapping. Click a neighboring card to select it, or press **Space** or **Return** to activate the selected square card.
4. Selecting a playlist opens its detail view and track list. Select a track to start playback. Select **HOME** or the top-left logo to return to the browse carousel.
5. Activate the **SEARCH** action in the top bar. Search opens only after that action and focuses the query field. Recent searches and local suggestions are shown before input.
6. Type a multi-word query, including spaces. Press **Return** to record the nonblank query in recent searches and show matching local results. Clicking a suggestion fills and submits it. Results show songs, albums, artists, and playlists from the selected music folder.
7. Use **RETURN TO CAROUSEL** to close search and restore the category that was active before search. Press **Escape** while search is active to close search first. Press **Escape** again when browsing to dismiss the overlay. Clearing the field or entering only spaces also returns to the prior browse carousel.
8. Select a playlist result to open its detail view, or select a track result to start playback. Category changes, the home action, and detail transitions clear the active search query and results.
9. In the bottom player, use previous, play/pause, next, the progress slider, and the heart button. The queue button opens queued tracks; **CLEAR** removes upcoming tracks while keeping the current song and its playback position. The History button opens completed tracks. Completed tracks are recorded locally in History, where selecting one plays it again. Use the plus button beside a track to enqueue it. The overlay reports either **ADDED TO QUEUE** or **ALREADY IN QUEUE** while retaining the queue and player state.
10. Choose **Settings…** from the menu-bar item to record another shortcut or restore **Option+Q**.

## Product boundary

Dialtone scans and plays files from a music folder you choose; it does not connect to a streaming service or require an account. Online lyric and artwork lookups are optional and described below. The original procedural artwork and bundled Pricedown font remain local app resources.

Liked songs are saved locally on this Mac and restored on the next launch. There is no account/login or cloud sync backend, so likes do not sync between devices. Local audio tracks fade between selections and fade in/out on play and pause.

## Manual verification checklist

Run this checklist in a normal interactive macOS WindowServer/IOPM session after building:

- Confirm the menu-bar music-note item, **Show Music Browser** fallback, Option+Q global shortcut, pointer-display placement, and Escape dismissal.
- Confirm the transparent frosted layer keeps the underlying app visible without a black backdrop, station-color glow, or artwork bloom. Confirm the top HUD, sharp square cards, Pricedown labels, staggered entrance, and fade/slide dismissal remain visible.
- Browse **Songs**, **Albums**, and **Playlists** with the vertical selector, mouse, arrows, Space, and Return. Open playlist details and return to the carousel.
- Activate **SEARCH**, confirm focus, recent searches, local suggestions, multi-word input with spaces, Return submission, result presentation, **RETURN TO CAROUSEL**, whitespace-only input keeps the panel open, and Escape routing.
- Select tracks and playlists, favorite tracks, move progress, toggle playback, move previous/next, enqueue tracks twice to verify both feedback messages, and open the queue and history.
- Confirm the settings shortcut can be recorded, persisted, and restored.

The normal interactive WindowServer/IOPM session is unavailable in the current restricted environment, so menu-bar presentation, global shortcut delivery, and live frosted/search/player behavior remain manual checks. The recorded XCTest limitation above must not be reported as a test pass.

## Runtime log boundary

Dialtone contains no AppIntents registration, `com.apple.linkd.autoShortcut` integration, Process Instance Registry code, task-port code, or LaunchServices registration code. Those diagnostics, if printed by macOS, are external to this app. The custom music overlay is a separate key-capable `NSPanel`; SwiftUI Settings uses its own system-managed window.

Local commit hash and the exact verification results are recorded in the FEAT-002 task findings when this feature is committed. No commit is pushed.

## Lyrics and category animation

- Press **L** or use the speech-bubble button in the player bar to show synced lyrics in the middle of the screen. The current line is bright and centered, nearby lines blur by distance, and clicking a line seeks to it. Lyrics hide while search or a playlist detail view is open.
- Playback progress and synced lyrics advance together. At the end of a track it leaves the upcoming queue and appears in History; the next queued song starts automatically. When the queue is empty, the last track remains in the player paused at 0:00, outside the queue, and Play starts it again.
- Lyrics come from a local `.lrc` file or the optional LRCLIB lookup described below.
- **↑ / ↓** switch category with a sliding marker and a slide-in of the new tiles from the direction of travel.

## Music sources (Settings → Music source)

The browser scans a chosen local music folder and reloads when you select a different folder in Settings. It watches that folder recursively and automatically rescans after changes settle. Scans run off the UI thread; refreshing the catalog keeps the current track and playback position, updates queued metadata, and removes missing upcoming tracks.

| Source | Status | Notes |
| --- | --- | --- |
| Local Music Folder | Available | Scans a folder recursively. Title, artist, album and genre come from the file's tags (ID3, MP4/iTunes, Vorbis comments for FLAC, AIFF info), falling back to the file and folder names. Adds an "All Files" playlist plus one playlist per sub-folder with two or more tracks. |
| iTunes, YouTube Music, Spotify, Apple Music | Coming soon | Listed but not selectable. Each needs its own sign-in or API key and a provider implementation. |

Notes:
- Local files get lyrics from a `.lrc` file next to the song, then from LRCLIB (see Online lyrics and artwork below).
- Changing the selected folder clears search and navigation state. Local track IDs are derived from file paths so they stay stable between scans.
- Changes to files or folders trigger a debounced automatic rescan. The Settings **Rescan** button uses the same playback-preserving refresh.
- The app is not sandboxed, so any folder you choose can be read. If you enable App Sandbox later, add the user-selected read-only file entitlement.
- Adding a provider means implementing `MusicProvider`, adding a case to `MusicProviderKind` and marking it available, and handling it in `MusicSourceSettings.makeProvider()`.

### Supported audio formats

Everything macOS can decode: **FLAC**, MP3, MP2, AAC / M4A / M4B, ALAC (Apple Lossless), WAV, AIFF / AIFC, CAF and AC-3. A file is only added if it opens successfully.

OGG Vorbis, Opus, WMA, APE, WavPack, DSD and a few others cannot be decoded by macOS. They are counted and listed in Settings ("3 files skipped because macOS cannot decode them (.ogg ×2, .wma ×1)") instead of being ignored silently. Supporting them would need a bundled decoder such as FFmpeg.

## Equalizer

Press **E** or use the sliders button in the player bar. Ten bands from 32 Hz to 16 kHz (±12 dB), a preamp, an on/off switch, a reset button and presets (Flat, Bass Boost, Treble Boost, Vocal, Rock, Pop, Jazz, Classical, Electronic). Drag anywhere on a slider; values snap to 0.5 dB. The setting is saved.

Local files are played through `AVAudioEngine` (player node → 10-band EQ → mixer), which is what makes the equalizer possible. The lyrics and equalizer panels share the centre of the screen, so opening one closes the other.

## UI sounds

The supplied `back ui.mp3`, `scroll ui.mp3` and `select ui.mp3` files remain bundled with their existing back, navigation and selection mapping. `MusicPlayerState.isPlaying` is the authoritative music-playback state: UI sounds play when that value is false and are suppressed whenever it is true. Pausing or stopping music therefore permits UI feedback again; selecting an action that starts playback does not produce a UI sound over the music. The Windows port has no corresponding UI-sound feature, so it is unchanged.

## Settings window

Menu-bar icon → **Settings…** (⌘,). The window is created by `AppDelegate.showSettings()` instead of a SwiftUI `Settings` scene, because a menu-bar-only app cannot reliably open that scene from a menu item. Opening Settings first closes the music overlay, which would otherwise sit on top of it.

## Online lyrics and artwork

Both are on by default and can be switched off in **Settings → Online services**. They apply to tracks in the selected local music folder.

**Lyrics** are looked up in order: a `.lrc` file next to the song (`Song.flac` → `Song.lrc`, works offline), lyrics already downloaded, then **LRCLIB** (lrclib.net, free, no key). Time-synced lyrics scroll with the song; if only plain text exists it is shown without highlighting and marked "not time-synced". Nothing is sent until you open the lyrics panel, and a song needs artist and title tags. Matching is strict on the title and length so a different song's lyrics are not shown.

**Artwork** is looked up in order: picture embedded in the file (MP3, M4A/ALAC and FLAC), `cover.jpg` / `folder.jpg` / `front.jpg` / `album.jpg` (also .png) in the song's folder, then **MusicBrainz + the Cover Art Archive** (free, no key; one request per second). Downloaded covers and lyrics are cached in `~/Library/Caches/<bundle id>/`; **Clear downloaded lyrics and artwork** in Settings empties the cache. Until a cover arrives the generated artwork is shown.

Every online request identifies the app as `Dialtone/1.0 (<contact>)`, where the contact is set in Settings - Online services - Contact. Enter your own email or project URL; if you were handed this app, replace the previous contact. A blank field uses a neutral default rather than the previous value. LRCLIB, MusicBrainz and Wikimedia ask every client to identify itself and may block anonymous ones.

Apple's iTunes Search API was not used for artwork because its terms limit album art to promoting store content.

## Custom playlists

- **Create:** in the Playlists category press **NEW PLAYLIST**, or choose **Add to playlist → New Playlist…** on any song. Names are 1 to 60 characters and must be unique.
- **Add songs:** the **ADD TO PLAYLIST** menu under the carousel adds the selected song, or every song of the selected album or playlist. There is also a menu in the player bar for the playing song and one on each row in search results and playlists.
- **Open a playlist** to **PLAY** it (starts the first song and queues the rest), **RENAME** it, **DELETE** it (asks to confirm), and move or remove songs with the arrows and minus buttons on each row.
- Your playlists are listed before the built-in ones, show up in search, and are saved between launches. They store song IDs, so tracks temporarily disappear from a playlist if they are not in the currently loaded folder and return when those tracks are available again. Built-in playlists cannot be edited.
- **Import/export:** in Settings → **Playlist files**, import `.m3u` or `.m3u8` files; entries are matched to tracks in the selected folder and unmatched entries are skipped. Export writes a UTF-8 M3U8 file with absolute local paths, so the playlist works as long as those tracks stay at the same paths.

## Running the tests

`xcodebuild test` needs a sleep assertion that some sandboxed shells deny. The suite can be built and run directly instead:
compile the app sources (everything except `DialtoneApp.swift`) together with `DialtoneTests/*.swift` (without the `@testable import`) into an `.xctest` bundle and run it with `xcrun xctest`. Tests use a fake audio backend and stubbed network responses, so they need neither audio hardware nor internet access.

## Volume

A speaker button (mute) and slider sit in the player bar. Keys: **M** mutes, **-** and **+** change the level in 5% steps (also the keypad keys). The level and mute state are saved. The slider is linear but the audio gain is the level squared, so the lower half of the slider is usable and the top is not the only place where changes are audible. Moving the slider while muted unmutes. This is the app's own volume, separate from the macOS system volume.

## Media keys and Control Center

The keyboard media keys (play/pause, next, previous), AirPods and headphone buttons, and the Now Playing widget in Control Center control the app, using Apple's `MPRemoteCommandCenter` and `MPNowPlayingInfoCenter`. The widget shows the title, artist, album, cover and a draggable scrubber. This needs no Accessibility permission. macOS gives media keys to the app that most recently started playing audio, so starting another player takes them over until you press play here again.

## Discord Rich Presence

Off by default, because it shows other people what you listen to. Turn it on in **Settings → Discord Rich Presence**:

1. Create a free application at discord.com/developers/applications. Its name is what appears after "Listening to".
2. Copy its **Application ID** (17 to 20 digits) into Settings.
3. Keep the Discord desktop app running. The app connects to Discord's local socket (`$TMPDIR/discord-ipc-0`), so no login or token is involved.

While a song plays Discord shows its title, artist and album with a progress bar; when paused it shows "Paused". **Show song title and artist** can be switched off to show only "Listening to music". Updates are limited to one every four seconds (Discord allows about five per twenty), and skipping through songs sends only the one you land on. If Discord is not running the app retries every 15 seconds; a rejected Application ID is reported and not retried. Cover art is not shown on Discord, because Discord only displays images that have been uploaded to the application or are reachable online.

## Callbacks from system threads (Swift 6)

macOS calls some of our closures on its own threads: the media-key and Control Center handlers, the Now Playing artwork provider, and the audio engine's "finished playing" callback. In Swift 6 a closure written inside a `@MainActor` class is treated as main-actor-only, and when the system calls it from another thread the app stops with `EXC_BREAKPOINT` (`brk #0x1`).

Rule: build such closures in a `nonisolated static` function (see `SystemMediaControls.simpleHandler`, `seekHandler` and `makeArtwork`) and have them hop to the main actor with `Task { @MainActor in ... }`. `VolumeAndMediaTests` calls these closures from a background thread so a regression crashes the test run. To audit the compiled code for such checks, emit the IR (`swiftc -emit-ir`) and look for `swift_task_isCurrentExecutor` in closures that system code can call.

## Album grouping

An album is the album **title**, not the track artist. Songs are grouped like this, using only what the files say:

- Same album title and the same **album-artist** tag: one album. Different album-artist tags with the same title ("Greatest Hits" by Queen and by ABBA) stay separate.
- No album-artist tag: songs in the same folder, songs that share an artist, and `CD1` / `CD2` / `Disc 3` sibling folders join one album. Featured artists ("Daft Punk feat. Pharrell Williams") count as the same artist.
- A compilation flag, or an album artist of "Various Artists" / "Various" / "VA", makes one "Various Artists" album however many different artists play on it.
- The album's artist is the album-artist tag, or the artist on most of the songs, so a guest on one song does not change whose album it is.

ID3 stores the compilation flag in a generic frame that macOS does not expose, so for MP3 files set the **Album Artist** tag (to "Various Artists") instead. M4A (`cpil`) and FLAC (`COMPILATION`) flags are read.

### Matching albums online

With **Settings → Online services → Match albums online** on, the app also asks MusicBrainz which album your songs belong to. For each album it looks up up to three songs by **song title and album title, not by artist**, and takes the release group that at least two of them are on (or the only song, for a one-song album). Albums that resolve to the same release group are merged and take its official title and artist, which is how albums spelled differently in different folders get paired. The result is also used to fetch the cover directly.

- It runs in the background after a scan, one request per 1.1 seconds, and refreshes the library every five albums. Your selection, playback, playlists and favorites are not affected: song IDs never change.
- Results, and "no match" answers (for two weeks), are cached, so a library is only looked up once. A failed request is never cached as "no match".
- Albums with no album tag (named after their folder) are not looked up.
- Turning the setting off puts the albums back to grouping by tags alone.
- It sends song titles and album titles to MusicBrainz, not artists.

## Opening an album or an artist

Selecting an album (or an artist) in the carousel or in search opens its **song list**, the same view a playlist has: every song with play, add-to-playlist and add-to-queue buttons, and **PLAY** to start the album from the first song and queue the rest. Nothing starts playing just from opening it. **BACK** (or Escape) returns to the carousel on the same album, or to where a search began. Albums and artists are read-only; only your own playlists can be renamed, deleted or reordered.

## Categories: Songs, Albums, Artists, Genres, Playlists

The left-hand list now has five categories (↑ / ↓ switch between them).

- **Artists** lists every artist alphabetically. A credit like "Daft Punk feat. Pharrell Williams" is filed under **Daft Punk**; the song keeps its full credit. Duos such as "Simon & Garfunkel" stay one artist. Only the first artist tag of a file is read, so a guest listed only as a second tag is not given an artist page.
- **Genres** is built from the songs' genre tags, biggest first. Spellings that differ only in capitals are one genre. Songs with no genre tag are left out. Selecting one opens its song list.
- Artists, genres and albums all open the same read-only song list, with PLAY and add-to-playlist.

## Add-to-playlist menu

Every "add to playlist" button opens a GTA-style menu instead of a system menu: a **NEW PLAYLIST** row, then your playlists with their artwork and song counts, in a square frosted panel with a solid white highlight and Pricedown headings. **↑ / ↓** move, **Return** confirms, **Esc** or a click outside closes it, and the pointer highlights rows. While it is open other keys are ignored. Choosing **NEW PLAYLIST** asks for a name and puts the songs in it.

## Buttons

The overlay's buttons were hard to hit and gave no feedback, so they were reworked:
- Icon buttons have 36 pt click areas that cover the whole square, not only the symbol. Previous, next and favorite were about 12 pt before.
- Every button highlights under the pointer, darkens and shrinks slightly while pressed, and lights up while its panel is open. Hover tooltips name the action and key (Lyrics **L**, Equalizer **E**).
- **Lyrics and the equalizer now open in every view.** They used to be hidden whenever search or a song list was open, so the buttons seemed to do nothing. Over a list the lyrics get a frosted card to stay readable. **Esc** and **Backspace** both step back one level (close the menu, then a panel, then search, then a song list). Backspace stays in the browser; Esc with nothing left to go back from closes the overlay.

## Shuffle and repeat

Two buttons in the player bar, lit while on.
- **Shuffle** plays the queue in a random order that keeps the current song playing. A song added while shuffle is on plays last. Turning it off returns to queue order.
- **Repeat** cycles off, all, one. Off stops at the end of the queue; all rotates completed tracks to the end; one replays the current song (its icon shows `repeat.1`). Pressing **Next** always moves on, even under Repeat One; only a song finishing on its own repeats. **Previous** restarts the current song, or goes back if pressed in the first few seconds.
- Completed tracks are removed from the queue and recorded in a separate, device-local History list. History is capped at the 100 most recently completed tracks and can be cleared from its panel.

## Artist photos

Artist pages show a photo of the artist, not one of their album covers. The name is resolved to a MusicBrainz artist, then a photo is looked up in order:

1. **fanart.tv**, when you set a key (see below). It has a real portrait for far more artists than the free sources, which is why those left many artists on the solid tile.
2. The artist's **image** relationship in MusicBrainz, which points at a Wikimedia Commons file; the Wikimedia API turns that into a 500px image. If there is no such relation, the Wikidata **P18** image is used instead.
3. As a last resort, one of the artist's **album covers** from the Cover Art Archive, so the tile shows something rather than the solid default.

All sources share the same "find artwork online" switch and the same on-disk cache. A portrait is never taken from a track's embedded art or a folder image, since those are album art. An artist with no confident name match keeps the solid tile. "Various Artists" and untagged artists are not looked up.

### fanart.tv API key (optional)

**Settings → Online services → fanart.tv API key** takes a free personal key from [fanart.tv/get-an-api-key](https://fanart.tv/get-an-api-key). It is non-commercial use, so if you ship art from it, keep fanart.tv's attribution. Without a key, Dialtone skips fanart.tv and uses the keyless sources (Commons/Wikidata, then an album cover). The key is saved per copy of the app, like the contact field, and a bad key is ignored rather than blocking the keyless sources.

## Settings window

The Settings window is resizable and its content scrolls, so every section is reachable on a short screen. **Backspace** in a text field still deletes, rather than navigating back.

## Equalizer width, playlist covers, genre colours

- The equalizer panel is now as wide as its controls, so all ten bands, the preamp and every preset show together. The presets wrap onto more rows instead of scrolling, and the panel still fits narrow screens.
- A user playlist can have a **custom cover**: open it and choose SET COVER (or CHANGE COVER / REMOVE COVER). The image is used ahead of any generated or looked-up art, and the choice is saved. Built-in playlists cannot be given a cover.
- Genres are drawn as a deep royal colour with a large white name, rather than generated geometry.

## Layout and panel behaviour

- The lyrics, equalizer, add-to-playlist and new/rename panels are centered in the band below the carousel and above the player bar. The reserved space scales with the window height, so on 1080p and other sizes a panel no longer rises into the song title. Each panel scrolls if it is still taller than the band.
- The add-to-playlist menu now closes when you open anything else (an album, search, or another category), the same as the lyrics and equalizer panels. Switching between the Songs/Albums/Artists carousels still leaves lyrics and the equalizer open.

## Add-to-playlist toggle, playing in context, queue add/remove

- The add-to-playlist button is a toggle: pressing it again closes the menu, and opening anything else (an album, search, a category, or another panel) closes it too.
- In an album, playlist, genre or artist, playing a track (click it, or highlight with ↑/↓ and press Return) starts that track and queues the rest of the list after it, wrapping back to the top. **PLAY** on the detail header plays the whole list from the first song. Outside a list (the Songs carousel, search) a track just plays on its own.
- Each track row has a queue button that adds the track, or removes it if it is already queued (it lights up when queued). The Queue panel has an ✕ on each row to remove it. The track that is currently playing cannot be removed.

## Navigation keys and the per-row menu

- In the carousel and in a song list, **↑/↓** and **←/→** move the selection (Up/Left previous, Down/Right next). The carousel cards are not keyboard-focusable, so the arrows always reach the selector rather than being eaten by a focused card. **Tab** / **Shift+Tab** switch category. **Return** plays the highlighted item.
- Each song row has a button that opens a small options menu under it: **Play**, **Like**, **Queue** (add, or remove if already queued), **Playlist** (add to a playlist), and **Remove** inside your own playlists. The row's artwork and title play the track; the options button is separate, so its tap is not swallowed. Opening another row's menu, or leaving the list, closes it.
- Text drawn over album/song artwork has a dark scrim and a shadow, so the name is readable over any cover. Genre tiles draw their own name once (the carousel no longer adds a second title on top).

## Keyboard highlight in a song list

Opening an album, playlist, genre or artist starts the keyboard highlight on the **PLAY ALL** button. **↑/↓** move the highlight from PLAY ALL down through the songs and back; the selected button or row is ringed/shaded. **Return** plays the highlighted item: PLAY ALL starts the whole list, a song plays from there with the rest queued. The mouse still works the same, and the per-row **...** button opens the Play/Like/Queue/Playlist menu.

The Songs carousel has its own quick actions: with a song selected, the **OPTIONS** (X) button below the carousel reveals three round buttons under it, play, add/remove queue and like. Pressing it again, moving the selection, or changing category hides them. Albums, Artists, Genres and Playlists are opened to reach their song list, where each row has the full ... menu.

## Default artwork and the songs options menu

- Anything without a cover (songs, albums, artists, and until an image loads) now shows a flat colour tile with a small music glyph, the same solid style genres use, instead of the old generated geometric art. A real cover or artist photo replaces it when it loads.
- In the Songs carousel the OPTIONS (X) button reveals three round quick-action buttons under the selected song: play, add/remove queue, and like.
- Artist photos now come from **fanart.tv** first when you set a free key in Settings, then the keyless Commons/Wikidata image, then one of the artist's album covers. fanart.tv has a portrait for far more artists, so fewer stay on the solid tile.
- Artist photos still load one at a time because MusicBrainz and Wikimedia rate-limit to about one request a second, and each artist needs a few chained requests; the solid tile shows immediately and the found image is cached, so it is instant the next time.


## Windows port

The repository now includes a separate native Windows product target at `Windows/Dialtone`, built with .NET 8 and WPF. It is not a web wrapper or reverse-engineered binary. `NativeRadio/` and `NativeRadio.xcodeproj` remain the macOS source and are preserved. The Windows target ports the catalog, normalized search, five browse categories, local-folder/tag scanning, default artwork tiles, lyrics, playlists, queue, local playback history, favorites, shuffle/repeat, and the Dialtone logo/font where the chosen framework permits.

Build the Windows executable from the repository root on Windows 10/11 with the .NET 8 SDK, Windows desktop runtime, and an audio-capable session:

```powershell
dotnet publish Windows/Dialtone/Dialtone.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=None -o Windows/artifacts/Dialtone-win-x64
if (-not (Test-Path Windows/artifacts/Dialtone-win-x64/Dialtone.exe)) { throw 'Dialtone.exe was not produced' }
```

The expected artifact is `Windows/artifacts/Dialtone-win-x64/Dialtone.exe`. The publish command and `.exe` runtime/manual checks require Windows and are not verified on the current macOS host. The WPF borderless overlay replaces the macOS `NSPanel`, the tray replaces the menu bar, Win32 `RegisterHotKey` replaces Carbon shortcuts, NAudio/TagLibSharp replace AVFoundation metadata/playback, and Discord uses Windows named pipes instead of the macOS Unix socket. Windows media keys are supported, but a Windows Now Playing/Control Center equivalent is out of scope. Windows decoder support differs from AVFoundation; the scanner reports skipped files instead of claiming unsupported formats. Backdrop/transparency behavior can also differ by Windows compositor.

Core validation is cross-platform and should be run when a .NET 8 SDK is available:

```sh
dotnet build Windows/Dialtone.Core/Dialtone.Core.csproj -c Release
dotnet test Windows/Dialtone.Tests/Dialtone.Tests.csproj -c Release --filter 'Category!=WindowsOnly'
```

This macOS host has no `dotnet`, so those commands and the Windows publish check are unavailable here. Windows tray, hotkey, WPF, audio, folder-picker, media-key, network, Discord, and visual checks are not claimed as passed. On Windows, run `dotnet test Windows/Dialtone.sln -c Release` for the complete suite. The macOS build-for-testing path is:

```sh
xcodebuild -project /Users/divnoor2006/Documents/practice/music frontend/.agents/worktrees/native-radio-app/NativeRadio/NativeRadio.xcodeproj -scheme NativeRadio -configuration Debug -sdk macosx CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/DialtoneNativeRadioDerivedData build-for-testing
xcodebuild -project /Users/divnoor2006/Documents/practice/music frontend/.agents/worktrees/native-radio-app/NativeRadio/NativeRadio.xcodeproj -scheme NativeRadio -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/DialtoneNativeRadioDerivedData test
```

Run the XCTest command in a normal interactive WindowServer/IOPM session. The known restricted-environment XCTest sleep-assertion failure (`IOPMAssertionCreateWithName returned -536870199`) is an environment limitation, not a pass. Retain the existing source-boundary check and `git diff --check`. Generate the Windows logo without changing macOS assets with `python3 Tools/make_windows_icon.py --source NativeRadio/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png --output Windows/Dialtone/Assets/dialtone.ico`.
