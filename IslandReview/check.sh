#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
find boringNotch BoringNotchXPCHelper -name '*.swift' -print0 | xargs -0 xcrun swiftc -frontend -parse
{
echo "import SwiftUI"
sed -n '/^struct MusicIslandOutline: Shape {/,/^}/p' boringNotch/components/Notch/NotchHomeView.swift
sed -n '/^enum MusicIslandMetrics {/,/^}/p' boringNotch/components/Notch/NotchHomeView.swift
cat <<'SWIFT'
typealias M = MusicIslandMetrics
precondition(M.size(cutout: 0, top: 0) == CGSize(width: 310, height: 165))
for w in [160, 185, 200, 240] {
    for h in [28, 32, 34, 38] {
        let size = M.size(cutout: CGFloat(w), top: CGFloat(h))
        precondition((size.width - CGFloat(w))/2 >= 71)
        precondition(size.height - 148 + 19 > CGFloat(h))
        precondition(size.height <= 190 && size.width <= 640)
    }
}
precondition(M.clock(155) == "2:35")
precondition(M.clock(246-155) == "1:31")
precondition(M.clock(3662) == "1:01:02")
precondition(M.clock(.nan) == "–:––")
precondition(M.position(-3, duration: 30) == 0)
precondition(M.position(31, duration: 30) == 30)
precondition(M.position(15, duration: 30) == 15)
precondition(M.position(.infinity, duration: 30) == 0)
precondition(M.position(10, duration: .nan) == 0)
precondition(M.position(10, duration: 0) == 0)
for step in -5...105 {
    let t = CGFloat(step) / 100
    let rect = CGRect(x: 0, y: 0, width: 263 + 64*t, height: 32 + 133*t)
    let outline = MusicIslandOutline(expansion: t).path(in: rect)
    precondition(outline.contains(CGPoint(x: rect.midX, y: 1)))
    precondition(outline.contains(CGPoint(x: rect.midX, y: rect.maxY - 1)))
    precondition(rect.insetBy(dx: -0.01, dy: -0.01).contains(outline.boundingRect))
}
print("Swift parse, camera clearance, outline, time and seek checks passed")
SWIFT
} > "$temp/check.swift"
xcrun swift -module-cache-path "$temp/modules" "$temp/check.swift"
{
echo 'import Foundation
enum Headset {'
sed -n '/^    enum Wear /,/^    static func batterySummary/{ /static func batterySummary/!p; }; /^    static func batterySummary/,/^    }/p' BoringNotchXPCHelper/BoringNotchXPCHelper.swift
cat <<'SWIFT'
}
let name = "Test AirPods"
func checkBattery(_ levels: [String: Any], _ expected: String, wear: Headset.Wear = .unknown) {
    let fields = Dictionary(uniqueKeysWithValues: levels.map { ("device_batteryLevel" + $0.key, $0.value) })
    let data = try! JSONSerialization.data(withJSONObject: ["SPBluetoothDataType": [["device_connected": [[name: fields]]]]])
    precondition(Headset.batterySummary(data, for: name, wear: wear) == expected)
    precondition(Headset.batterySummary(data, for: "Other AirPods").isEmpty)
}
checkBattery(["Left": "96%", "Right": "73%", "Case": "52%"], "73%|52%", wear: .both)
checkBattery(["Left": 83, "Right": 83], "83%", wear: .both)
checkBattery(["Left": "82%", "Case": 0], "82%,|0%")
checkBattery(["Right": 71, "Left": 255, "Case": 100], ",71%|100%")
checkBattery(["Main": "32%"], "32%")
checkBattery(["Case": 50], "|50%")
checkBattery([:], "")
let bothReported = ["Left": 89, "Right": 71, "Case": 42]
checkBattery(bothReported, "89%,71%|42%", wear: Headset.placement(1, 0, 2))
checkBattery(bothReported, "89%,71%|42%", wear: Headset.placement(1, 1, 0))
checkBattery(bothReported, "89%,71%|42%", wear: Headset.placement(2, 0, 1))
checkBattery(bothReported, "89%,71%|42%")
checkBattery(bothReported, "71%|42%", wear: Headset.placement(1, 0, 0))
precondition(Headset.placement(0, 0, 0) == .unknown)
checkBattery(bothReported, "89%,71%|42%", wear: Headset.livePlacement(0, 71))
checkBattery(bothReported, "89%,71%|42%", wear: Headset.livePlacement(89, 0))
checkBattery(bothReported, "71%|42%", wear: Headset.livePlacement(89, 71))
print("AirPods battery checks passed")
SWIFT
} > "$temp/battery.swift"
xcrun swift -module-cache-path "$temp/modules" "$temp/battery.swift"
{
echo 'import AppKit
import CoreAudio'
sed -n '/^    struct Device: Equatable {/,/^    }/p' boringNotch/components/Notch/NotchHomeView.swift
cat <<'SWIFT'
func verifyIcon(_ name: String, _ transport: UInt32, _ expected: String) {
    let device = Device(id: 1, name: name, transport: transport)
    precondition(device.playbackIcon == expected)
    precondition(NSImage(systemSymbolName: device.playbackIcon, accessibilityDescription: nil) != nil)
}
verifyIcon("MacBook Pro Speakers", kAudioDeviceTransportTypeBuiltIn, "airplayaudio")
verifyIcon("AirPods Pro #2", kAudioDeviceTransportTypeBluetooth, "airpodspro")
verifyIcon("AirPods Max", kAudioDeviceTransportTypeBluetooth, "airpodsmax")
verifyIcon("AirPods", kAudioDeviceTransportTypeBluetoothLE, "airpods")
verifyIcon("Portable Speaker", kAudioDeviceTransportTypeBluetooth, "hifispeaker.fill")
verifyIcon("External Speaker", kAudioDeviceTransportTypeUSB, "hifispeaker.fill")
verifyIcon("Wireless Headphones", kAudioDeviceTransportTypeBluetooth, "headphones")
print("Output icon checks passed")
SWIFT
} > "$temp/outputIcons.swift"
xcrun swift -module-cache-path "$temp/modules" "$temp/outputIcons.swift"

{
cat boringNotch/models/PlaybackState.swift
echo 'enum MediaControllerType { case nowPlaying, spotify, appleMusic, youtubeMusic }'
sed -n '/^enum BackgroundPlayback {/,/^}/p' boringNotch/managers/MusicManager.swift
cat <<'SWIFT'
let browser = "com.apple.Safari"
let spotify = "com.spotify.client"
var feeds: [MediaControllerType: PlaybackState] = [
    .nowPlaying: PlaybackState(bundleIdentifier: browser, isPlaying: true),
    .spotify: PlaybackState(bundleIdentifier: spotify, isPlaying: true)
]
func check(_ front: String, _ result: MediaControllerType?, current: MediaControllerType = .nowPlaying,
           preferred: MediaControllerType = .nowPlaying) {
    precondition(BackgroundPlayback.choose(preferred: preferred, sources: feeds,
        foreground: front, current: current) == result)
}
check(browser, .spotify)
check(spotify, .nowPlaying)
check("com.apple.finder", .nowPlaying)
check(spotify, nil, current: .spotify, preferred: .spotify)
feeds[.spotify]?.isPlaying = false
check(browser, nil)
check(browser, .spotify, current: .spotify)
feeds[.spotify] = nil
check(browser, nil)
feeds[.nowPlaying]?.bundleIdentifier = spotify
check(spotify, nil)
check(browser, .nowPlaying)
print("Background playback selection checks passed")
SWIFT
} > "$temp/background.swift"
xcrun swift -module-cache-path "$temp/modules" "$temp/background.swift"

{
echo 'import SwiftUI'
player=boringNotch/components/Notch/NotchHomeView.swift
meter=boringNotch/components/Music/MusicVisualizer.swift
sed -n '/^enum CoverFlip {/,/^}/p; /^struct MusicIslandOutline:/,/^}/p' "$player"
sed -n '/^    struct PauseClock {/,/^    }/p' boringNotch/managers/MusicManager.swift
sed -n '/^struct ChargingIndicator:/,/^}/p' 'boringNotch/components/Live activities/BoringBattery.swift'
sed -n '/^private final class WaveMeter:/,/^}/p; /^private struct BeatResponse {/,/^}/p' "$meter"
sed -n '/^private struct PowerReveal:/,/^}/p' boringNotch/ContentView.swift
cat <<'SWIFT'
func verify() {
    let now = Date()
    var pause = PauseClock(position: 42)
    precondition(pause.display(41.7, at: now) == 42)
    pause.resumedAt = now
    precondition(pause.display(41.7, at: now) == 42)
    precondition(pause.display(43, at: now) == 43)
    precondition(pause.display(2, at: now.addingTimeInterval(3)) == 2)
    precondition(CoverFlip.duration == 0.36)
    for hz in [60, 120] {
        for frame in 0...hz {
            let t = Double(frame) / Double(hz)
            let f = CoverFlip.pose(elapsed: t, backwards: false)
            let b = CoverFlip.pose(elapsed: t, backwards: true)
            precondition(f.angle == -b.angle && abs(f.angle) <= 90.001)
            precondition(f.incoming == (t >= 0.18))
            let pose = PowerReveal(progress: t, restingWidth: 190, bannerWidth: 380, reduceMotion: false)
            precondition(pose.animatableData == t)
        }
    }
    for (input, result): (Float, Int) in [(-5,0),(38.4,38),(38.6,39),(101,100),(.nan,0),(.greatestFiniteMagnitude,100)] {
        precondition(ChargingIndicator.percentage(input) == result)
    }
    for rate in [44100.0, 48000, 96000] {
        let meter = WaveMeter(rate: rate)
        var beat = BeatResponse()
        precondition(beat.step(meter.read()) == .zero)
        let input = (0..<1024).map { Float(sin(Double($0) * 0.1)) }
        input.withUnsafeBufferPointer { meter.ingest($0) }
        // Compare directly with the original per-sample SIMD filters.
        let gains = SIMD3<Float>(140,650,3000)
        var filters = SIMD3<Float>.zero
        var energy = SIMD4<Float>.zero
        var coefficients = SIMD3<Float>.zero
        for i in 0..<3 {
            coefficients[i] = Float(1 - exp(-2 * Double.pi * Double(gains[i]) / rate))
        }
        for sample in input {
            filters += (SIMD3(repeating: sample) - filters) * coefficients
            let bands = SIMD4(filters.x, filters.y - filters.x, filters.z - filters.y, sample - filters.z)
            energy += bands * bands
        }
        let expected = (energy / Float(input.count)).squareRoot() * SIMD4<Float>(1,1.35,1.8,2.5)
        let actual = meter.read()
        precondition(actual == expected)
        let levels = beat.step(actual)
        precondition(levels.max() > 0 && levels.max() <= 1)
        for _ in 0..<30 { _ = beat.step(meter.read()) }
        precondition(beat.step(meter.read()) == .zero)
    }
}
verify()
print("Pause, flip, charging, waveform, and 60/120 Hz sampling checks passed")
SWIFT
} > "$temp/animation.swift"
xcrun swift -module-cache-path "$temp/modules" "$temp/animation.swift"
