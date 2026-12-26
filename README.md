# Boring Notch Island

This independent version of [Boring Notch](https://github.com/TheBoredTeam/boring.notch) builds on upstream revision `b7611bb`. The December 26, 2026 changes introduce a compact player, a Sound menu and a charging banner. The original contributors retain their credits. See the [GPL-3.0 license](LICENSE) and [third-party notices](THIRD_PARTY_LICENSES).

## Run on your Mac

1. Quit any other copy of Boring Notch. This version shares the upstream app identifier and may share preferences.
2. Download the source from this branch using **Code → Download ZIP**, or clone this branch. Open `boringNotch.xcodeproj` in Xcode 26 or later on a compatible Mac.
3. Wait for Swift packages to resolve. Select the **boringNotch** scheme and **My Mac**. For a personal build, use your own signing team on the app and XPC helper if needed. Keep signing changes local.
4. Press **Command-R**. Hover over the notch while music plays in another app. Right-click the notch to open Home, Shelf, Settings or the charging preview.
5. For standalone use, build for profiling in Xcode, then copy the Release app into your Applications folder. Stop the debug session before launching that copy. The built-in updater points to the upstream project. Installing an upstream update may replace this version.

## Features and permissions

- The music player follows background playback. Hover to bring a paused track back after the compact activity disappears. Click the artwork to open the player.
- The waveform uses a Core Audio process tap on macOS 14.2 or later. Allow system audio capture to animate it with the current player. Metering happens locally. Playback controls work without the waveform.
- The Sound menu lists macOS audio outputs. AirPods battery and wear readings depend on Bluetooth data available on that Mac. The menu does not offer AirPods listening modes.
- Calendar, camera, media automation and keyboard shortcuts may request permission when used. Enable only features you want.
- Run `bash IslandReview/check.sh` from the repository root to check the Swift sources, playback selection, charging, waveform, output icons and AirPods fixtures.

The app targets macOS 14 or later. Local testing used Apple silicon. Hardware and display coverage is incomplete.

See the [original project README](IslandReview/UPSTREAM.md) for upstream history and acknowledgments. Its download links install the upstream version.
