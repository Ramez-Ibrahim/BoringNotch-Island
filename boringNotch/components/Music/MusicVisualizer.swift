//
//  MusicVisualizer.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 02/08/24.
//
import AppKit
import Cocoa
import SwiftUI
import Defaults

import CoreAudio

@available(macOS 14.2, *)
func playerProcesses(_ bundle: String) -> [AudioObjectID] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var list = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
    guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return [] }
    return ids.filter { id in
        var key = list
        key.mSelector = kAudioProcessPropertyBundleID
        var value: Unmanaged<CFString>?
        var bytes = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &key, 0, nil, &bytes, &value) == noErr,
              let name = value?.takeRetainedValue() as String? else { return false }
        return name == bundle || name.hasPrefix(bundle + ".")
    }
}

// The audio callback retains only filter state and four energy measurements.
private final class WaveMeter: @unchecked Sendable {
    typealias Bands = SIMD4<Float>
    private let coefficients: SIMD3<Float>
    private var low = SIMD3<Float>.zero
    private let lock = NSLock()
    private var energy = Bands.zero
    private var count = 0

    init(rate: Double) {
        func alpha(_ hz: Double) -> Float { Float(1 - exp(-2 * .pi * hz / rate)) }
        coefficients = SIMD3(alpha(140), alpha(650), alpha(3000))
    }

    func ingest(_ samples: UnsafeBufferPointer<Float>) {
        // Keep each filter in a register. Avoid constructing Swift SIMD
        // temporaries for every sample, especially in unoptimized builds.
        var a = low.x, b = low.y, c = low.z
        let x = coefficients.x, y = coefficients.y, z = coefficients.z
        var e0: Float = 0, e1: Float = 0, e2: Float = 0, e3: Float = 0
        for sample in samples {
            a += (sample - a) * x
            b += (sample - b) * y
            c += (sample - c) * z
            let mid = b - a, high = c - b, rest = sample - c
            e0 += a * a
            e1 += mid * mid
            e2 += high * high
            e3 += rest * rest
        }
        low = SIMD3(a, b, c)
        let total = Bands(e0, e1, e2, e3)
        guard lock.try() else { return }
        energy += total
        count += samples.count
        lock.unlock()
    }

    func read() -> Bands {
        lock.lock()
        defer { energy = .zero; count = 0; lock.unlock() }
        return (energy / Float(max(1, count))).squareRoot() * Bands(1, 1.35, 1.8, 2.5)
    }
}

@available(macOS 14.2, *)
private final class PlayerTap {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?

    init?(bundle: String, meterReady: (WaveMeter) -> Void) {
        let ids = playerProcesses(bundle)
        let description = CATapDescription(monoMixdownOfProcesses: ids)
        if #available(macOS 26, *) {
            description.bundleIDs = [bundle]
        } else if ids.isEmpty { return nil }
        description.name = "Boring Notch Music Visualizer"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return nil }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        var key = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tap, &key, 0, nil, &size, &format) == noErr,
              format.mSampleRate > 0, format.mChannelsPerFrame == 1,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else { return nil }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: description.name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &device) == noErr else { return nil }
        let meter = WaveMeter(rate: format.mSampleRate)
        guard AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil, { _, input, _, _, _ in
            let buffer = input.pointee.mBuffers
            guard let data = buffer.mData else { return }
            meter.ingest(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                             count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride))
        }) == noErr, AudioDeviceStart(device, callback) == noErr else { return nil }
        meterReady(meter)
    }

    deinit {
        if let callback {
            AudioDeviceStop(device, callback)
            AudioDeviceDestroyIOProcID(device, callback)
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
    }
}

// Share one player tap across displays and both sizes of the island.
@MainActor
private final class PlayerWave: ObservableObject {
    static let shared = PlayerWave()
    @Published private(set) var levels = WaveMeter.Bands.zero
    private var clients = Set<UUID>()
    private var source: String?
    private var timer: Timer?
    private var response = BeatResponse()
    private var generation = 0
    private let worker = TapWorker()

    // Only this queue owns the Core Audio device. Permission prompts can block start.
    private final class TapWorker: @unchecked Sendable {
        private let queue = DispatchQueue(label: "boringNotch.playerWave")
        private var tap: AnyObject?

        func switchPlayer(_ bundle: String?, ready: @escaping @Sendable (WaveMeter) -> Void) {
            queue.async {
                self.tap = nil
                guard let bundle, #available(macOS 14.2, *) else { return }
                self.tap = PlayerTap(bundle: bundle, meterReady: ready)
            }
        }
    }

    func update(_ client: UUID, player: String?) {
        if let player, !player.isEmpty {
            clients.insert(client)
            guard player != source else { return }
            source = player
        } else {
            clients.remove(client)
            guard clients.isEmpty, source != nil else { return }
            source = nil
        }
        timer?.invalidate()
        timer = nil
        levels = .zero
        response = BeatResponse()
        generation += 1
        let request = generation
        worker.switchPlayer(source) { meter in
            DispatchQueue.main.async {
                guard self.generation == request else { return }
                let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.render(meter.read()) }
                }
                self.timer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }
    }

    private func render(_ bands: WaveMeter.Bands) {
        let next = response.step(bands)
        if next != levels { levels = next }
    }
}

// Compare each 33 ms window with its recent loudness so even a compressed
// mix has room for attacks. Bass accents also give the other bars a lift.
private struct BeatResponse {
    private var average = WaveMeter.Bands(repeating: 0.04)
    private var levels = WaveMeter.Bands.zero

    mutating func step(_ bands: WaveMeter.Bands) -> WaveMeter.Bands {
        let bass = max(0, min(1, (bands[0] - average[0]) / max(0.012, average[0] * 0.65)))
        for i in 0..<4 {
            let energy = max(0, bands[i] - 0.001)
            let relative = energy / max(0.015, average[i])
            let accent = max(0, relative - 1)
            let lift = bass * (i == 0 ? 0.32 : 0.20)
            let target = min(1, 0.30 * relative + 0.95 * accent + lift)
            levels[i] += (target - levels[i]) * (target > levels[i] ? 0.96 : 0.48)
            if levels[i] < 0.005 { levels[i] = 0 }
            average[i] += (bands[i] - average[i]) * 0.075
        }
        return levels
    }
}

private struct AudioSpectrumView: View {
    @ObservedObject private var wave = PlayerWave.shared

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                Capsule().frame(width: 2, height: 2 + 12 * CGFloat(wave.levels[i]))
            }
        }
        .frame(width: 16, height: 14)
        .animation(.linear(duration: 1 / 30), value: wave.levels)
    }
}

struct AlbumWave: View {
    @ObservedObject var music: MusicManager
    @Default(.coloredSpectrogram) private var colored
    var customAnimation = false
    @State private var client = UUID()

    private var palette: LinearGradient {
        LinearGradient(colors: colored ? music.waveColors : [.gray, .gray, .gray],
                       startPoint: UnitPoint(x: 0.06, y: 0.5),
                       endPoint: UnitPoint(x: 0.81, y: 0.5))
    }

    var body: some View {
        if customAnimation {
            if colored {
                palette.mask { LottieAnimationContainer() }
            } else {
                LottieAnimationContainer()
            }
        } else {
            palette
                .frame(width: 16, height: 14)
                .mask { AudioSpectrumView() }
                .onChange(of: music.isPlaying ? music.bundleIdentifier : nil, initial: true) { _, player in
                    PlayerWave.shared.update(client, player: player)
                }
                .onDisappear { PlayerWave.shared.update(client, player: nil) }
        }
    }
}
