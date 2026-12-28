# Boring Notch Island

A compact macOS player by [Ramez Ibrahim](https://github.com/Ramez-Ibrahim), built on [Boring Notch](https://github.com/TheBoredTeam/boring.notch). Hover over the notch to scrub through a track, switch audio outputs or return to the full controls.

<p align="center"><img src="Island.gif" width="580" alt="Compact, playing and paused states of the Island player"></p>

## Install on Apple silicon

[Open GitHub Releases](https://github.com/Ramez-Ibrahim/BoringNotch-Island/releases) and download the Island disk image. Quit any running copy of Boring Notch, open the disk image and drag **Boring Notch Island** to Applications.

The 1.0.0 preview is ad hoc signed and has no Apple notarization. macOS may block it. You can build from source below. Island uses a separate app identifier and starts with fresh preferences. Run one notch app at a time.

Use **Check for Updates** to look for new Island releases. You can enable checks at launch in Settings → About. Checks contact GitHub and installation is always manual.

<details>
<summary>Player screenshots</summary>

| Playing | Paused |
| --- | --- |
| ![Playing](Playing.png) | ![Paused](Paused.png) |

SwiftUI previews use sample artwork, track metadata and an illustrative audio output icon.

</details>

## Build from source

1. Quit any running notch app.
2. Download the source from this branch using **Code → Download ZIP**, or clone this branch. Open `boringNotch.xcodeproj` in Xcode 26 or later on a compatible Mac.
3. Wait for Swift packages to resolve. Select the **boringNotch** scheme and **My Mac**. For a personal build, use your own signing team on the app and XPC helper if needed. Keep signing changes local.
4. Press **Command-R**. Hover over the notch while music plays in another app. Right-click the notch to open Home, Shelf, Settings or the charging preview.
5. For standalone use, build for profiling in Xcode, then copy the Release app into your Applications folder. Stop the debug session before launching that copy.

## Features and permissions

- The music player follows background playback. Hover to bring a paused track back after the compact activity disappears. Click the artwork to open the player.
- The waveform uses a Core Audio process tap on macOS 14.2 or later. Allow system audio capture to animate it with the current player. Metering happens locally. Playback controls work without the waveform.
- The Sound menu lists macOS audio outputs. AirPods battery and wear readings depend on Bluetooth data available on that Mac. The menu does not offer AirPods listening modes.
- Calendar, camera, media automation and keyboard shortcuts may request permission when used. Enable only features you want.
- Run `bash IslandReview/check.sh` from the repository root to check the Swift sources, playback selection, charging, waveform, output icons and AirPods fixtures.

The app targets macOS 14 or later. Local testing used Apple silicon. Hardware and display coverage is incomplete.

See the [original project README](IslandReview/UPSTREAM.md) for upstream history and acknowledgments. Its download links install the upstream version.

Based on upstream revision `b7611bb`. See the [GPL-3.0 license](LICENSE) and [third-party notices](THIRD_PARTY_LICENSES).
