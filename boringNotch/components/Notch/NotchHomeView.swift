//
//  NotchHomeView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-18.
//  Modified by Harsh Vardhan Goswami & Richard Kunkli & Mustafa Ramadan
//

import CoreAudio
import Combine
import Defaults
import SwiftUI

// MARK: - Music Player Components

// Replace only the bitmap. The clipping mask and matched geometry belong
// to the stable container, so a skip never restarts the notch animation.
struct CrossfadingCover: View {
    let image: NSImage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .blendMode(.plusLighter)
                .id(ObjectIdentifier(image))
                .transition(.opacity)
        }
        // Add the fading layers in isolation to prevent a dark midpoint.
        .compositingGroup()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28),
                   value: ObjectIdentifier(image))
    }
}

// The outer triangles exchange places with the middle one over one step.
// The hit target stays fixed even when the symbol compresses on press.
struct TrackSkipButton: View {
    let forward: Bool
    @ObservedObject var music: MusicManager
    var compact = false
    @State private var trigger = 0
    @State private var turns = 0
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct SkipMotion {
        var progress: CGFloat = 1
        var scale: CGFloat = 1
    }

    nonisolated static func triangle(_ index: Int, at progress: CGFloat) -> (x: CGFloat, scale: CGFloat) {
        let p = min(1, max(0, progress))
        switch index {
        case 0: return (-1 + p / 2, p)
        case 1: return (p - 0.5, 1)
        default: return (0.5 + p / 2, 1 - p)
        }
    }

    var body: some View {
        let label: LocalizedStringKey = music.isPodcast
            ? (forward ? "Forward 15 seconds" : "Back 15 seconds")
            : (forward ? "Next track" : "Previous track")
        let target: CGFloat = compact ? 30 : 44
        let unit: CGFloat = compact ? 8 : 15
        Button {
            if !reduceMotion {
                trigger &+= 1
                if music.isPodcast {
                    turns += forward ? 1 : -1
                }
            }
            if music.isPodcast {
                music.skip(seconds: forward ? 15 : -15)
            } else if forward {
                music.nextTrack()
            } else {
                music.previousTrack()
            }
        } label: {
            Color.clear.frame(width: target, height: target)
                .keyframeAnimator(initialValue: SkipMotion(), trigger: trigger) { base, motion in
                    base.overlay {
                        Group {
                            if music.isPodcast {
                                // Center the ring, accounting for the arrowhead above it.
                                let rise: CGFloat = compact ? 1 : 1.5
                                ZStack {
                                    Image(systemName: forward ? "goforward" : "gobackward")
                                        .font(.system(size: compact ? 17 : 25, weight: .semibold))
                                        .offset(y: -rise)
                                        .rotationEffect(.degrees(Double(turns) * 360))
                                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.42), value: turns)
                                    Text(verbatim: "15")
                                        .font(.system(size: compact ? 8.5 : 12.5, weight: .bold, design: .rounded))
                                        .fixedSize()
                                }
                                .scaleEffect(motion.scale)
                                .offset(y: rise)
                            } else {
                                ZStack {
                                    ForEach(0..<3, id: \.self) { index in
                                        let phase = Self.triangle(index, at: motion.progress)
                                        Image(systemName: "play.fill")
                                            .resizable()
                                            .frame(width: unit, height: unit * 1.14)
                                            .scaleEffect(phase.scale)
                                            .opacity(min(1, phase.scale * 3))
                                            .offset(x: phase.x * unit)
                                    }
                                }
                                .scaleEffect(x: forward ? 1 : -1, y: 1)
                                .scaleEffect(motion.scale)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                } keyframes: { _ in
                    KeyframeTrack(\.progress) {
                        MoveKeyframe(CGFloat.zero)
                        CubicKeyframe(CGFloat(1), duration: 0.27, startVelocity: 0, endVelocity: 0)
                    }
                    KeyframeTrack(\.scale) {
                        CubicKeyframe(CGFloat(0.60), duration: 0.08, endVelocity: 0)
                        CubicKeyframe(CGFloat(1), duration: 0.19, startVelocity: 0, endVelocity: 0)
                    }
                }
                .background(.white.opacity(compact && hovered ? 0.10 : 0), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(TransportPressStyle(reduceMotion: reduceMotion, scalesOnPress: false, dimsOnPress: !music.isPodcast || reduceMotion))
        .onHover { hovered = $0 }
        .accessibilityLabel(Text(label))
        .help(Text(label))
    }

}

struct PlayPauseButton: View {
    let isPlaying: Bool
    var compact = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let label: LocalizedStringKey = isPlaying ? "Pause" : "Play"
        let target: CGFloat = compact ? 40 : 44
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(compact ? .largeTitle : .system(size: 30, weight: .medium))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .animation(reduceMotion ? nil : .smooth(duration: 0.27), value: isPlaying)
                .frame(width: target, height: target)
                .background(.white.opacity(compact && hovered ? 0.10 : 0), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(TransportPressStyle(reduceMotion: reduceMotion))
        .onHover { hovered = $0 }
        .accessibilityLabel(Text(label))
        .help(Text(label))
    }
}

private struct TransportPressStyle: ButtonStyle {
    let reduceMotion: Bool
    var scalesOnPress = true
    var dimsOnPress = true

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let motion: Animation = pressed ? .easeOut(duration: 0.075) : .smooth(duration: 0.18)
        // Animate only the press transform, leaving the symbol animations independent.
        configuration.label
            .animation(reduceMotion ? nil : motion) { label in
                label
                    .scaleEffect(pressed && scalesOnPress && !reduceMotion ? 0.60 : 1)
                    .opacity(pressed && dimsOnPress ? 0.65 : 1)
            }
            .contentShape(Rectangle())
    }
}

enum CoverFlip {
    static let duration: TimeInterval = 0.36

    static func pose(elapsed: TimeInterval, backwards: Bool) -> (incoming: Bool, angle: Double) {
        let t = min(1, max(0, elapsed / duration))
        let degrees = 180 * t * t * (3 - 2 * t)
        // Turn the incoming face upright at the edge, never mirror the lettering.
        return (t >= 0.5, (t >= 0.5 ? degrees - 180 : degrees) * (backwards ? 1 : -1))
    }
}

struct PlaybackCoverScale: ViewModifier {
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shrinkDuration = 0.22
        let motion: Animation = playing
            ? .spring(response: 0.34, dampingFraction: 0.82)
            : .easeOut(duration: shrinkDuration)
        let tint = Animation.easeOut(duration: 0.16).delay(playing ? 0 : shrinkDuration)
        content
            .animation(reduceMotion ? nil : tint) { artwork in
                artwork.colorMultiply(Color(white: playing ? 1 : 0.78))
            }
            .animation(reduceMotion ? nil : motion) { artwork in
                artwork.scaleEffect(playing ? 1 : 0.80, anchor: .center)
            }
    }
}

struct FlippingCover: View {
    let cover: MusicManager.CoverPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var finished: Date = .distantPast

    var body: some View {
        let paused = reduceMotion || cover.previous == nil || finished == cover.started
        TimelineView(.animation(paused: paused)) { tick in
            let pose = CoverFlip.pose(elapsed: paused ? CoverFlip.duration :
                tick.date.timeIntervalSince(cover.started), backwards: cover.backwards)
            let face = pose.incoming ? cover.image : (cover.previous ?? cover.image)
            Image(nsImage: face)
                .resizable()
                .scaledToFill()
                .clipShape(.rect(cornerRadius: 5, style: .continuous))
                .brightness(-0.14 * abs(pose.angle) / 90)
                .rotation3DEffect(.degrees(pose.angle), axis: (x: 0, y: 1, z: 0), perspective: 0.52)
                .transaction { $0.animation = nil }
        }
        .task(id: cover.started) {
            let start = cover.started
            let remaining = CoverFlip.duration - Date().timeIntervalSince(start)
            if remaining > 0 {
                do { try await Task.sleep(for: .seconds(remaining)) }
                catch { return }
            }
            if !Task.isCancelled { finished = start }
        }
    }
}

struct TrackFade<Content: View>: View {
    let title: String
    let artist: String
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let key = [title, artist]
        ZStack(alignment: .leading) {
            content
                .compositingGroup()
                .id(key)
                .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: CoverFlip.duration), value: key)
    }
}

private let playbackLabelGray = Color(white: 0.60)

private struct ExplicitBadge: View {
    var body: some View {
        Text(verbatim: "E")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 13, height: 13)
            .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 2))
            .accessibilityLabel("Explicit")
    }
}

private struct TrackTitle<ScrollingTitle: View>: View {
    let cover: MusicManager.CoverPresentation
    let font: Font
    let color: Color
    @ViewBuilder let scrollingTitle: ScrollingTitle

    var body: some View {
        if cover.isExplicit {
            HStack(spacing: 5) {
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: cover.title)
                        .font(font)
                        .foregroundStyle(color)
                        .fixedSize(horizontal: true, vertical: false)
                    scrollingTitle
                }
                ExplicitBadge().fixedSize()
            }
        } else {
            scrollingTitle
        }
    }
}

struct AlbumArtView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var vm: BoringViewModel
    let albumArtNamespace: Namespace.ID

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if Defaults[.lightingEffect] {
                albumArtBackground
            }
            albumArtButton
        }
    }

    private var albumArtBackground: some View {
        CrossfadingCover(image: musicManager.albumArt)
            .clipped()
            .clipShape(
                RoundedRectangle(
                    cornerRadius: Defaults[.cornerRadiusScaling]
                        ? MusicPlayerImageSizes.cornerRadiusInset.opened
                        : MusicPlayerImageSizes.cornerRadiusInset.closed)
            )
            .aspectRatio(1, contentMode: .fit)
            .scaleEffect(x: 1.3, y: 1.4)
            .rotationEffect(.degrees(92))
            .blur(radius: 40)
            .opacity(musicManager.isPlaying ? 0.5 : 0)
    }

    private var albumArtButton: some View {
        Button {
            musicManager.openMusicApp()
        } label: {
            ZStack(alignment:.bottomTrailing) {
                albumArtImage
                appIconOverlay
            }
        }
        .buttonStyle(PlainButtonStyle())
        .modifier(PlaybackCoverScale(playing: musicManager.isPlaying))
    }
                

    private var albumArtImage: some View {
        FlippingCover(cover: musicManager.cover)
            .aspectRatio(1, contentMode: .fit)
            .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
            .clipped()
            .clipShape(
                RoundedRectangle(
                    cornerRadius: Defaults[.cornerRadiusScaling]
                        ? MusicPlayerImageSizes.cornerRadiusInset.opened
                        : MusicPlayerImageSizes.cornerRadiusInset.closed)
            )
    }

    @ViewBuilder
    private var appIconOverlay: some View {
        if vm.notchState == .open && !musicManager.usingAppIconForArtwork {
            AppIcon(for: musicManager.bundleIdentifier ?? "com.apple.Music")
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 15, height: 15)
                .offset(x: 3, y: 3)
                .transition(.scale.combined(with: .opacity))
                .zIndex(2)
        }
    }
}

struct MusicControlsView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @EnvironmentObject var vm: BoringViewModel
    @Namespace private var coverSpace
    @Default(.musicControlSlots) private var slotConfig
    @Default(.musicControlSlotLimit) private var slotLimit

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            songInfoAndSlider
            slotToolbar
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var songInfoAndSlider: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 12) {
                    AlbumArtView(vm: vm, albumArtNamespace: coverSpace)
                        .frame(width: 40, height: 40)
                        .accessibilityLabel("Open music app")
                    songInfo(width: max(0, geo.size.width - 52))
                        .frame(width: max(0, geo.size.width - 52), alignment: .leading)
                }
                musicSlider
            }
        }
        .padding(.top, 2)
        .padding(.leading, 5)
    }

    private func songInfo(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let cover = musicManager.cover
            TrackFade(title: cover.title, artist: cover.artist) {
                VStack(alignment: .leading, spacing: 0) {
                    TrackTitle(cover: cover, font: .headline, color: .white) {
                        MarqueeText(
                            .constant(cover.title), font: .headline, nsFont: .headline, textColor: .white,
                            frameWidth: max(0, width - (cover.isExplicit ? 18 : 0)))
                    }
                    MarqueeText(
                        .constant(cover.artist),
                        font: .headline,
                        nsFont: .headline,
                        textColor: playbackLabelGray,
                        frameWidth: width
                    )
                    .fontWeight(.medium)
                }
            }
            if Defaults[.enableLyrics] {
                TimelineView(.animation(minimumInterval: 0.25, paused: !musicManager.isPlaying || musicManager.syncedLyrics.isEmpty)) { timeline in
                    let currentElapsed: Double = {
                        guard musicManager.isPlaying else { return musicManager.elapsedTime }
                        let delta = timeline.date.timeIntervalSince(musicManager.timestampDate)
                        let progressed = musicManager.elapsedTime + (delta * musicManager.playbackRate)
                        return min(max(progressed, 0), musicManager.songDuration)
                    }()
                    let line: String = {
                        if musicManager.isFetchingLyrics { return "Loading lyrics…" }
                        if !musicManager.syncedLyrics.isEmpty {
                            return musicManager.lyricLine(at: currentElapsed)
                        }
                        let trimmed = musicManager.currentLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
                        return trimmed.isEmpty ? "No lyrics found" : trimmed.replacingOccurrences(of: "\n", with: " ")
                    }()
                    let isPersian = line.unicodeScalars.contains { scalar in
                        let v = scalar.value
                        return v >= 0x0600 && v <= 0x06FF
                    }
                    MarqueeText(
                        .constant(line),
                        font: .subheadline,
                        nsFont: .subheadline,
                        textColor: musicManager.isFetchingLyrics ? .gray.opacity(0.7) : .gray,
                        frameWidth: width
                    )
                    .font(isPersian ? .custom("Vazirmatn-Regular", size: NSFont.preferredFont(forTextStyle: .subheadline).pointSize) : .subheadline)
                    .lineLimit(1)
                    .opacity(musicManager.isPlaying ? 1 : 0)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var musicSlider: some View {
        let cover = musicManager.cover
        return TimelineView(.animation(minimumInterval: 0.1, paused: !musicManager.isPlaying)) { timeline in
            let clock = musicManager.displayTime(at: timeline.date)
            TrackFade(title: cover.title, artist: cover.artist) {
                MusicSliderView(position: clock.position, duration: clock.duration,
                                color: musicManager.avgColor) { newValue in
                    guard !musicManager.waitingForCover else { return }
                    musicManager.seek(to: newValue)
                }
                .disabled(musicManager.waitingForCover || clock.duration <= 0)
            }
            .padding(.top, 5)
            .frame(height: 36)
        }
        .transaction { $0.animation = nil }
    }

    private var slotToolbar: some View {
        let slots = activeSlots
        return HStack(spacing: 6) {
            ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                slotView(for: slot)
                    .frame(alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var activeSlots: [MusicControlButton] {
        let sanitizedLimit = min(
            max(slotLimit, MusicControlButton.minSlotCount),
            MusicControlButton.maxSlotCount
        )
        let padded = slotConfig.padded(to: sanitizedLimit, filler: .none)
        return Array(padded.prefix(sanitizedLimit))
    }

    @ViewBuilder
    private func slotView(for slot: MusicControlButton) -> some View {
        switch slot {
        case .shuffle:
            HoverButton(icon: "shuffle", iconColor: musicManager.isShuffled ? .red : .primary, scale: .medium) {
                MusicManager.shared.toggleShuffle()
            }
        case .previous:
            TrackSkipButton(forward: false, music: musicManager, compact: true)
        case .playPause:
            PlayPauseButton(isPlaying: musicManager.isPlaying, compact: true) {
                MusicManager.shared.togglePlay()
            }
        case .next:
            TrackSkipButton(forward: true, music: musicManager, compact: true)
        case .repeatMode:
            HoverButton(icon: repeatIcon, iconColor: repeatIconColor, scale: .medium) {
                MusicManager.shared.toggleRepeat()
            }
        case .volume:
            VolumeControlView()
        case .favorite:
            FavoriteControlButton()
        case .goBackward:
            HoverButton(icon: "gobackward.15", scale: .medium) {
                MusicManager.shared.skip(seconds: -15)
            }
        case .goForward:
            HoverButton(icon: "goforward.15", scale: .medium) {
                MusicManager.shared.skip(seconds: 15)
            }
        case .none:
            Color.clear.frame(height: 1)
        }
    }

    private var repeatIcon: String {
        switch musicManager.repeatMode {
        case .off:
            return "repeat"
        case .all:
            return "repeat"
        case .one:
            return "repeat.1"
        }
    }

    private var repeatIconColor: Color {
        switch musicManager.repeatMode {
        case .off:
            return .primary
        case .all, .one:
            return .red
        }
    }
}

struct FavoriteControlButton: View {
    @ObservedObject var musicManager = MusicManager.shared

    var body: some View {
        HoverButton(icon: iconName, iconColor: iconColor, scale: .medium) {
            MusicManager.shared.toggleFavoriteTrack()
        }
        .disabled(!musicManager.canFavoriteTrack)
        .opacity(musicManager.canFavoriteTrack ? 1 : 0.35)
    }

    private var iconName: String {
        musicManager.isFavoriteTrack ? "heart.fill" : "heart"
    }

    private var iconColor: Color {
        musicManager.isFavoriteTrack ? .red : .primary
    }
}

private extension Array where Element == MusicControlButton {
    func padded(to length: Int, filler: MusicControlButton) -> [MusicControlButton] {
        if count >= length { return self }
        return self + Array(repeating: filler, count: length - count)
    }
}

// MARK: - Volume Control View

struct VolumeControlView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @State private var volumeSliderValue: Double = 0.5
    @State private var dragging: Bool = false
    @State private var showVolumeSlider: Bool = false
    @State private var lastVolumeUpdateTime: Date = Date.distantPast
    private let volumeUpdateThrottle: TimeInterval = 0.1
    
    var body: some View {
        HStack(spacing: 4) {
            Button(action: {
                if musicManager.volumeControlSupported {
                    withAnimation(.easeInOut(duration: 0.12)) {
                        showVolumeSlider.toggle()
                    }
                }
            }) {
                Image(systemName: volumeIcon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(musicManager.volumeControlSupported ? .white : .gray)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!musicManager.volumeControlSupported)
            .frame(width: 24)

            if showVolumeSlider && musicManager.volumeControlSupported {
                CustomSlider(
                    value: $volumeSliderValue,
                    range: 0.0...1.0,
                    color: .white,
                    dragging: $dragging,
                    lastDragged: .constant(Date.distantPast),
                    onValueChange: { newValue in
                        MusicManager.shared.setVolume(to: newValue)
                    },
                    onDragChange: { newValue in
                        let now = Date()
                        if now.timeIntervalSince(lastVolumeUpdateTime) > volumeUpdateThrottle {
                            MusicManager.shared.setVolume(to: newValue)
                            lastVolumeUpdateTime = now
                        }
                    }
                )
                .frame(width: 48, height: 8)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .clipped()
        .onReceive(musicManager.$volume) { volume in
            if !dragging {
                volumeSliderValue = volume
            }
        }
        .onReceive(musicManager.$volumeControlSupported) { supported in
            if !supported {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showVolumeSlider = false
                }
            }
        }
        .onChange(of: showVolumeSlider) { _, isShowing in
            if isShowing {
                // Sync volume from app when slider appears
                Task {
                    await MusicManager.shared.syncVolumeFromActiveApp()
                }
            }
        }
        .onDisappear {
            // volumeUpdateTask?.cancel() // No longer needed
        }
    }
    
    
    private var volumeIcon: String {
        if !musicManager.volumeControlSupported {
            return "speaker.slash"
        } else if volumeSliderValue == 0 {
            return "speaker.slash.fill"
        } else if volumeSliderValue < 0.33 {
            return "speaker.1.fill"
        } else if volumeSliderValue < 0.66 {
            return "speaker.2.fill"
        } else {
            return "speaker.3.fill"
        }
    }
}

struct MusicSliderView: View {
    let position: Double
    let duration: Double
    let color: NSColor
    @State private var dragging = false
    @State private var lastDragged = Date.distantPast
    @State private var dragPosition = 0.0

    private var sliderValue: Double {
        dragging || Date().timeIntervalSince(lastDragged) < 0.35 ? dragPosition : position
    }
    var onValueChange: (Double) -> Void


    var body: some View {
        VStack {
            CustomSlider(
                value: Binding(get: { sliderValue }, set: { dragPosition = $0 }),
                range: 0...duration,
                color: Defaults[.sliderColor] == SliderColorEnum.albumArt
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.8)
                    : Defaults[.sliderColor] == SliderColorEnum.accent ? .effectiveAccent : .white,
                dragging: $dragging,
                lastDragged: $lastDragged,
                onValueChange: onValueChange
            )
            .frame(height: 10, alignment: .center)

            HStack {
                Text(timeString(from: sliderValue))
                Spacer()
                Text(timeString(from: duration))
            }
            .fontWeight(.medium)
            .foregroundColor(playbackLabelGray)
            .font(.caption)
        }
    }

    func timeString(from seconds: Double) -> String {
        let totalMinutes = Int(seconds) / 60
        let remainingSeconds = Int(seconds) % 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        } else {
            return String(format: "%d:%02d", minutes, remainingSeconds)
        }
    }
}

struct CustomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var color: Color = .white
    @Binding var dragging: Bool
    @Binding var lastDragged: Date
    var onValueChange: ((Double) -> Void)?
    var onDragChange: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = CGFloat(dragging ? 9 : 5)
            let rangeSpan = range.upperBound - range.lowerBound

            let progress = rangeSpan == .zero ? 0 : (value - range.lowerBound) / rangeSpan
            let filledTrackWidth = min(max(progress, 0), 1) * width

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.gray.opacity(0.3))
                    .frame(height: height)

                Rectangle()
                    .fill(color)
                    .frame(width: filledTrackWidth, height: height)
            }
            .cornerRadius(height / 2)
            .frame(height: 10)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        withAnimation {
                            dragging = true
                        }
                        let newValue = range.lowerBound + Double(gesture.location.x / width) * rangeSpan
                        value = min(max(newValue, range.lowerBound), range.upperBound)
                        onDragChange?(value)
                    }
                    .onEnded { _ in
                        onValueChange?(value)
                        dragging = false
                        lastDragged = Date()
                    }
            )
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dragging)
        }
    }
}

// MARK: - Compact Now Playing

enum MusicIslandMetrics {
    static func size(cutout: CGFloat, top: CGFloat) -> CGSize {
        // Keep both 54-point artwork and waveform outside the camera's exclusion area.
        CGSize(width: max(310, cutout + 142), height: 165 + max(0, top - 34))
    }

    static func position(_ value: Double, duration: Double) -> Double {
        guard duration.isFinite, duration > 0, value.isFinite else { return 0 }
        return min(duration, max(0, value))
    }

    static func clock(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < Double(Int.max) else { return "–:––" }
        let seconds = Int(value)
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// The same outline stays mounted during a reversal. The inward shoulders
// flatten as the panel grows, then become the rounded upper corners.
struct MusicIslandOutline: Shape {
    var expansion: CGFloat
    var animatableData: CGFloat {
        get { expansion }
        set { expansion = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let t = min(1, max(0, expansion))
        let shoulder = min(rect.height / 2, 6 * max(0, 1 - 3 * t))
        let top = min(rect.height / 2, 35 * max(0, (3 * t - 1) / 2))
        let bottom = min(rect.height / 2, 14 + 21 * t)
        let l = rect.minX + shoulder, r = rect.maxX - shoulder
        let y = rect.minY, b = rect.maxY
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + top, y: y))
        p.addQuadCurve(to: CGPoint(x: l, y: y + shoulder + top), control: CGPoint(x: l, y: y))
        p.addLine(to: CGPoint(x: l, y: b - bottom))
        p.addQuadCurve(to: CGPoint(x: l + bottom, y: b), control: CGPoint(x: l, y: b))
        p.addLine(to: CGPoint(x: r - bottom, y: b))
        p.addQuadCurve(to: CGPoint(x: r, y: b - bottom), control: CGPoint(x: r, y: b))
        p.addLine(to: CGPoint(x: r, y: y + shoulder + top))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - top, y: y), control: CGPoint(x: r, y: y))
        p.closeSubpath()
        return p
    }
}

private enum MacAudioOutput {
    struct Device: Equatable {
        let id: AudioDeviceID
        let name: String
        let transport: UInt32
        var isAirPods: Bool { name.localizedCaseInsensitiveContains("AirPods") }
        var airPlay: Bool { transport == kAudioDeviceTransportTypeAirPlay }
        var rank: Int { transport == kAudioDeviceTransportTypeBuiltIn ? 0 : 1 }
        var icon: String {
            if isAirPods {
                if name.localizedCaseInsensitiveContains("Max") { return "airpodsmax" }
                return name.localizedCaseInsensitiveContains("Pro") ? "airpodspro" : "airpods"
            }
            if airPlay { return "airplayaudio" }
            if rank == 0 { return "laptopcomputer" }
            if ["headphone", "headset", "earbud", "earphone", "earpods"].contains(where: { name.localizedCaseInsensitiveContains($0) }) {
                return "headphones"
            }
            return "hifispeaker.fill"
        }
        var volumeIcon: String { rank == 0 ? "speaker.wave.2.fill" : icon }
        var playbackIcon: String {
            if rank == 0 { return "airplayaudio" }
            if airPlay && !isAirPods { return "hifispeaker.fill" }
            return icon
        }
    }

    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func number(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32 {
        var property = address(selector, scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    static var current: AudioDeviceID { number(system, kAudioHardwarePropertyDefaultOutputDevice) }

    static func devices() -> [Device] {
        var property = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &ids) == noErr else { return [] }
        let active = current
        return ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.stride).compactMap { id in
            let transport = number(id, kAudioDevicePropertyTransportType)
            let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
            let scope = kAudioDevicePropertyScopeOutput
            var streams = address(kAudioDevicePropertyStreams, scope)
            var bytes: UInt32 = 0
            let hasOutput = AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr && bytes > 0
            let selectable = number(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, scope) != 0
            let alive = number(id, kAudioDevicePropertyDeviceIsAlive) != 0
            guard id == active || (alive && hasOutput && (selectable || bluetooth)) else { return nil }
            var key = address(kAudioObjectPropertyName)
            var name: Unmanaged<CFString>?
            var length = UInt32(MemoryLayout.size(ofValue: name))
            guard AudioObjectGetPropertyData(id, &key, 0, nil, &length, &name) == noErr,
                  let name else { return nil }
            return Device(id: id, name: name.takeRetainedValue() as String,
                          transport: transport)
        }
    }

    static func select(_ id: AudioDeviceID) -> Bool {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var output = id
        return AudioObjectSetPropertyData(system, &property, 0, nil,
                                          UInt32(MemoryLayout<AudioDeviceID>.size), &output) == noErr
    }
}

@MainActor
private final class SoundOutputs: ObservableObject {
    @Published var devices: [MacAudioOutput.Device] = []
    @Published var current: AudioDeviceID = 0
    @Published var error: String?
    @Published private(set) var showing = false
    @Published private(set) var playbackOutput: MacAudioOutput.Device?
    @Published private(set) var routeChange = 0

    init() {
        // The first frame must already contain the active route's symbol.
        refresh(animateChange: false)
    }

    weak var menuView: NSView?
    weak var buttonView: NSView?
    private var outsideClick: Any?
    private var localClick: Any?

    private func monitorDismissal(_ enabled: Bool) {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        if let localClick { NSEvent.removeMonitor(localClick) }
        outsideClick = nil
        localClick = nil
        guard enabled else { return }

        // The island is a nonactivating panel. Clicking another app may not
        // resign focus, so listen for mouse-down only while Sound is open.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            self?.present(false)
        }
        localClick = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let self, let window = event.window else { return event }
            if window === self.menuView?.window { return event }
            // The trigger handles its own toggle on release.
            if let button = self.buttonView, window === button.window,
               button.bounds.contains(button.convert(event.locationInWindow, from: nil)) {
                return event
            }
            self.present(false)
            return event
        }
    }

    func present(_ visible: Bool) {
        guard showing != visible else { return }
        showing = visible
        monitorDismissal(visible)
        if visible {
            SharingStateManager.shared.beginInteraction()
            error = nil
            refresh()
        } else {
            // Keep the island visible through the dismissal press and rebound.
            let delay = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 350
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(delay))
                SharingStateManager.shared.endInteraction()
            }
        }
    }

    private var observing = false
    private let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice]
    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in self?.refresh() }
    }

    func listen(_ enabled: Bool) {
        guard observing != enabled else { return }
        observing = enabled
        for key in selectors {
            var address = MacAudioOutput.address(key)
            if enabled {
                AudioObjectAddPropertyListenerBlock(MacAudioOutput.system, &address, .main, changed)
            } else {
                AudioObjectRemovePropertyListenerBlock(MacAudioOutput.system, &address, .main, changed)
            }
        }
        if enabled { refresh(animateChange: false) }
    }

    func refresh(animateChange: Bool = true) {
        let available = MacAudioOutput.devices().sorted { $0.rank < $1.rank }
        let active = MacAudioOutput.current
        if devices != available { devices = available }
        if current != active { current = active }
        // Keep the previous symbol through transient gaps in Core Audio's device list.
        if let selected = devices.first(where: { $0.id == current }) {
            if animateChange, let previous = playbackOutput, previous.id != selected.id,
               previous.playbackIcon != selected.playbackIcon {
                routeChange += 1
            }
            if playbackOutput != selected { playbackOutput = selected }
        }
        if showing { VolumeManager.shared.refresh() }
    }

    func select(_ device: MacAudioOutput.Device) {
        error = nil
        guard device.id != MacAudioOutput.current else { return }
        if !MacAudioOutput.select(device.id) { error = "Unable to switch to " + device.name }
        refresh()
    }
}

// Interpolate only the native slider's displayed position. Intermediate frames
// never write volume back to Core Audio.
private struct IslandVolumeSlider: View, Animatable {
    var level: Float
    let setLevel: (Float) -> Void
    let editing: (Bool) -> Void

    var animatableData: Float {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        Slider(value: Binding(get: { min(1, max(0, level)) }, set: setLevel),
               in: 0...1, onEditingChanged: editing)
            .tint(.primary)
            .accessibilityLabel("Output volume")
    }
}

private struct SoundClickRegion: NSViewRepresentable {
    let register: (NSView) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { register(view) }
}

private struct IslandSoundMenu: View {
    @ObservedObject var outputs: SoundOutputs
    @ObservedObject private var volume = VolumeManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var adjustingVolume = false
    @State private var hovered: AudioDeviceID?
    private var active: MacAudioOutput.Device? {
        outputs.devices.first { $0.id == outputs.current }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sound").bold().padding(.leading, 16)
            HStack(spacing: 9) {
                Image(systemName: active?.volumeIcon ?? "speaker.wave.2.fill").frame(width: 19)
                IslandVolumeSlider(level: volume.displayedVolume,
                                   setLevel: { volume.setAbsolute($0) },
                                   editing: { adjustingVolume = $0 })
                    .animation(reduceMotion || adjustingVolume ? nil : .smooth(duration: 0.16),
                               value: volume.displayedVolume)
                    .disabled(active == nil)
            }
            .frame(height: 34).padding(.horizontal, 16)
            Divider().padding(.horizontal, 16).padding(.bottom, 8)
            Text("Output").bold().padding(.leading, 16).padding(.bottom, 5)
            if outputs.devices.isEmpty {
                Text("No connected outputs").foregroundStyle(.secondary).padding(16)
            } else if outputs.devices.count > 5 {
                ScrollView { rows }.frame(height: 184)
            } else {
                rows
            }
            if let error = outputs.error {
                Text(error).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
            }
        }
        .font(.system(size: 13))
        .frame(width: 322, alignment: .leading)
        .padding(.top, 12).padding(.bottom, 8)
        .fixedSize(horizontal: false, vertical: true)
        .background(SoundClickRegion { outputs.menuView = $0 }.allowsHitTesting(false))
        .presentationBackground(.ultraThinMaterial)
        .task {
            // Some output drivers omit notifications. Stop polling when the menu closes.
            while !Task.isCancelled {
                do { try await Task.sleep(for: volume.fallbackInterval) } catch { return }
                volume.refresh()
            }
        }
        .task {
            for delay in [400, 1000, 2200] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                outputs.refresh()
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(outputs.devices, id: \.id) { device in
                let selected = device.id == outputs.current
                Button { outputs.select(device) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: device.icon)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(selected ? Color.blue : Color.primary)
                            .frame(width: 26, height: 26)
                            .background(selected ? Color.white : Color.primary.opacity(0.12), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: device.name).lineLimit(1).truncationMode(.middle)
                            if device.isAirPods {
                                HeadsetBattery(name: device.name, icon: device.icon)
                            }
                        }
                        Spacer(minLength: 1)
                    }
                    .padding(.leading, 9).frame(minHeight: 33)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .padding(.trailing, 6)
                .buttonStyle(.plain)
                .background(Color.primary.opacity(hovered == device.id ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, 7)
                .onHover { inside in hovered = inside ? device.id : nil }
            }
        }
    }
}

private struct HeadsetBattery: View {
    let name: String
    let icon: String
    @State private var headset = ""
    @State private var caseLevel = ""

    private func reading(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).accessibilityLabel(Text(label))
            Text(verbatim: value.isEmpty ? "—" : value)
        }
    }

    var body: some View {
        let levels = headset.components(separatedBy: ",")
        let prefix = icon == "airpodspro" ? "airpodpro" : "airpod"
        HStack(spacing: 10) {
            if levels.count == 2 {
                reading(prefix + ".left", "Left AirPod", levels[0])
                reading(prefix + ".right", "Right AirPod", levels[1])
            } else {
                reading(icon, "Headphones", headset)
            }
            if icon != "airpodsmax" {
                reading(icon == "airpodspro" ? "airpodspro.chargingcase.wireless.fill" : "airpods.chargingcase.fill",
                        "Case", caseLevel)
            }
        }
        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
        .task(id: name) {
            headset = ""
            caseLevel = ""
            while !Task.isCancelled {
                let reading = await XPCHelperClient.shared.airPodsBattery(name)
                guard !Task.isCancelled else { return }
                let parts = reading.components(separatedBy: "|")
                let nextCase = parts.count == 2 ? parts[1] : ""
                if headset != parts[0] { headset = parts[0] }
                if caseLevel != nextCase { caseLevel = nextCase }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }
}

private struct AirPlayPressStyle: ButtonStyle {
    let pending: Bool
    let reduceMotion: Bool
    let onPress: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || pending
        return configuration.label
            .scaleEffect(down && !reduceMotion ? 0.60 : 1)
            .opacity(down ? 0.72 : 1)
            .animation(reduceMotion ? nil : (down ? .easeOut(duration: 0.085) : .smooth(duration: 0.20)), value: down)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { onPress() }
            }
    }
}

private struct IslandAirPlayButton: View {
    @ObservedObject var sound: SoundOutputs
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressedAt: ContinuousClock.Instant?
    @State private var pending: Task<Void, Never>?
    @State private var closingFromButton = false

    private func animatePress(from start: ContinuousClock.Instant, target: Bool?) {
        pending = Task { @MainActor in
            do { try await Task.sleep(until: start + .milliseconds(125), clock: .continuous) }
            catch { return }
            guard !Task.isCancelled else { return }
            if let target, sound.showing != target {
                closingFromButton = !target
                sound.present(target)
            }
            pending = nil
        }
    }

    var body: some View {
        let output = sound.playbackOutput
        let symbol = output?.playbackIcon ?? "airplayaudio"
        Button {
            guard pending == nil else { return }
            let start = pressedAt ?? .now
            pressedAt = nil
            guard !reduceMotion else { sound.present(!sound.showing); return }
            // A valid release is required. A long press already completed the shrink.
            animatePress(from: start, target: !sound.showing)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: sound.routeChange)
                .foregroundStyle(sound.showing || output?.airPlay == true
                                 ? Color.blue : Color.white.opacity(0.86))
                .frame(width: size, height: size).contentShape(Rectangle())
        }
        .buttonStyle(AirPlayPressStyle(pending: pending != nil, reduceMotion: reduceMotion,
                                       onPress: { pressedAt = .now }))
        .background(SoundClickRegion { sound.buttonView = $0 }.allowsHitTesting(false))
        .accessibilityLabel("Sound and Output")
        .accessibilityValue(Text(verbatim: output?.name ?? ""))
        .help("Sound and Output")
        .onChange(of: sound.showing) { _, visible in
            // macOS can dismiss the popover without delivering a button press.
            defer { closingFromButton = false }
            guard !visible, !closingFromButton, pending == nil, !reduceMotion else { return }
            animatePress(from: .now, target: nil)
        }
        .onDisappear {
            closingFromButton = false
            pending?.cancel()
            pending = nil
            pressedAt = nil
        }
    }
}

struct MusicIslandView: View {
    @StateObject private var sound = SoundOutputs()
    private let playerInset: CGFloat = 17
    private let soundButtonSize: CGFloat = 32
    @ObservedObject var music: MusicManager
    let namespace: Namespace.ID
    let size: CGSize
    let expanded: Bool
    let closedSize: CGSize
    let useVisualizer: Bool
    @Binding var soundMenuOpen: Bool
    let showHome: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrub: Double?
    @State private var hovering = false

    var body: some View {
        let smallArt = max(0, closedSize.height - 12)
        let art: CGFloat = expanded ? 54 : smallArt
        let inset: CGFloat = expanded ? playerInset : 14
        let top = expanded ? size.height - 148 : (closedSize.height - smallArt) / 2
        let width = expanded ? size.width : closedSize.width + smallArt * 2 + 38
        let height = expanded ? size.height : closedSize.height
        let outline = MusicIslandOutline(expansion: expanded ? 1 : 0)

        Color.black
            .frame(width: width, height: height)
            // Keep the launch gesture behind the transport and routing controls.
            .onTapGesture(perform: music.openMusicApp)
            .allowsHitTesting(expanded)
            .overlay(alignment: .top) {
                if expanded {
                    details
                        .frame(width: size.width, height: size.height, alignment: .top)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topLeading) {
                Button { music.openMusicApp() } label: {
                    FlippingCover(cover: music.cover)
                        .frame(width: art, height: art)
                        .clipShape(RoundedRectangle(cornerRadius: expanded ? 12 : 4, style: .continuous))
                        .matchedGeometryEffect(id: "albumArt", in: namespace)
                        .modifier(PlaybackCoverScale(playing: music.isPlaying))
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Open music app")
                .help("Open music app")
                .allowsHitTesting(expanded)
                .accessibilityHidden(!expanded)
                .offset(x: inset, y: top)
            }
            .overlay(alignment: .topTrailing) {
                ZStack {
                    if !useVisualizer && !expanded {
                        AlbumWave(music: music, customAnimation: true)
                            .frame(width: art, height: art)
                    } else if (hovering && expanded) || !useVisualizer || reduceMotion {
                        Image(systemName: "ellipsis.circle").font(.system(size: 14))
                    } else {
                        AlbumWave(music: music)
                    }
                }
                .frame(width: expanded ? 26 : art, height: expanded ? 32 : art)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .overlay {
                    Button(action: showHome) {
                        Color.clear.contentShape(Rectangle())
                    }
                    .onHover { hovering = $0 }
                    .accessibilityLabel("Show Home")
                    .help("Show Home and all controls")
                    .allowsHitTesting(expanded)
                    .accessibilityHidden(!expanded)
                }
                .offset(x: -inset, y: top + (expanded ? 11 : 0))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.91))
            .clipShape(outline)
            .overlay(alignment: .trailing) {
                // Match the button's horizontal center, but clear the full island vertically.
                Color.clear.frame(width: soundButtonSize)
                    .allowsHitTesting(false)
                    .popover(isPresented: Binding(get: { sound.showing }, set: { sound.present($0) }),
                             attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                        IslandSoundMenu(outputs: sound)
                    }
                    .padding(.trailing, playerInset)
            }
            .onAppear { sound.listen(true) }
            .onChange(of: sound.showing) { _, visible in soundMenuOpen = visible }
            .onDisappear { soundMenuOpen = false; sound.present(false); sound.listen(false) }
            .onChange(of: music.songTitle) { scrub = nil }
            .onChange(of: expanded) { if !expanded { sound.present(false); hovering = false; scrub = nil } }
    }

    private var details: some View {
        VStack(spacing: 0) {
            let cover = music.cover
            TrackFade(title: cover.title, artist: cover.artist) {
                VStack(alignment: .leading, spacing: 0) {
                    TrackTitle(cover: cover, font: .system(size: 15, weight: .semibold),
                               color: .white.opacity(0.94)) {
                        metadata(.constant(cover.title), isTitle: true)
                    }
                    .frame(height: 17)
                    .offset(y: -3)
                    metadata(.constant(cover.artist), isTitle: false)
                }
            }
            .padding(.top, 19)
            .frame(height: 54)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: music.openMusicApp)
            .help("Open music app")
            .padding(.leading, 65)
            .padding(.trailing, 37)
            TimelineView(.animation(minimumInterval: 0.1, paused: !music.isPlaying)) { context in
                let clock = music.displayTime(at: context.date)
                TrackFade(title: cover.title, artist: cover.artist) {
                    progress(position: clock.position, duration: clock.duration)
                }
                .allowsHitTesting(!music.waitingForCover)
            }
            .transaction { $0.animation = nil }
            .frame(height: 20)
            .padding(.top, 10)
            HStack(spacing: 25) {
                TrackSkipButton(forward: false, music: music)
                PlayPauseButton(isPlaying: music.isPlaying) { music.togglePlay() }
                TrackSkipButton(forward: true, music: music)
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                IslandAirPlayButton(sound: sound, size: soundButtonSize)
            }
            .padding(.top, 7)
        }
        .padding(.horizontal, playerInset)
        .padding(.top, size.height - 148)
    }

    @ViewBuilder
    private func metadata(_ text: Binding<String>, isTitle: Bool) -> some View {
        let font = Font.system(size: 15, weight: isTitle ? .semibold : .regular)
        let color = isTitle ? Color.white.opacity(0.94) : playbackLabelGray
        if reduceMotion {
            Text(text.wrappedValue).font(font).foregroundStyle(color).lineLimit(1)
        } else {
            GeometryReader { proxy in
                MarqueeText(text, font: font, nsFont: .body, textColor: color,
                            frameWidth: proxy.size.width)
            }
            .frame(height: 17)
        }
    }

    private var trackColor: Color {
        switch Defaults[.sliderColor] {
        case .albumArt: return Color(nsColor: music.avgColor).ensureMinimumBrightness(factor: 0.8)
        case .accent: return .effectiveAccent
        default: return .white.opacity(0.53)
        }
    }

    private func progress(position elapsed: Double, duration: Double) -> some View {
        let seekable = duration.isFinite && duration > 0
        let position = MusicIslandMetrics.position(scrub ?? elapsed,
                                                   duration: duration)
        return HStack(spacing: 8) {
            Text(verbatim: MusicIslandMetrics.clock(position))
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(trackColor)
                        .frame(width: seekable ? width * position / duration : 0)
                }
                .frame(height: scrub == nil ? 5 : 8)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        guard seekable, !music.waitingForCover else { return }
                        scrub = MusicIslandMetrics.position(event.location.x / width * duration,
                                                            duration: duration)
                    }
                    .onEnded { _ in
                        if let scrub, seekable, !music.waitingForCover { music.seek(to: MusicIslandMetrics.position(scrub, duration: duration)) }
                        scrub = nil
                    })
            }
            .accessibilityElement()
            .accessibilityLabel("Playback position")
            .accessibilityValue(Text(verbatim: MusicIslandMetrics.clock(position)))
            .accessibilityAdjustableAction { direction in
                guard seekable, !music.waitingForCover else { return }
                music.seek(to: MusicIslandMetrics.position(position + (direction == .increment ? 5 : -5),
                                                           duration: duration))
            }
            .disabled(!seekable)
            Text(verbatim: seekable ? "−" + MusicIslandMetrics.clock(duration - position) : "–:––")
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(playbackLabelGray)
    }
}
