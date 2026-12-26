//
//  ContentView.swift
//  boringNotchApp
//
//  Created by Harsh Vardhan Goswami  on 02/08/24
//  Modified by Richard Kunkli on 24/08/2024.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI
import SwiftUIIntrospect

@MainActor
struct ContentView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var webcamManager = WebcamManager.shared

    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var brightnessManager = BrightnessManager.shared
    @ObservedObject var volumeManager = VolumeManager.shared
    @State private var hoverTask: Task<Void, Never>?
    @State private var isHovering: Bool = false
    @State private var anyDropDebounceTask: Task<Void, Never>?

    @State private var gestureProgress: CGFloat = .zero

    @State private var haptics: Bool = false

    @Namespace var albumArtNamespace

    @Default(.useMusicVisualizer) var useMusicVisualizer

    @Default(.showNotHumanFace) var showNotHumanFace

    // Shared interactive spring for movement/resizing to avoid conflicting animations
    private var animationSpring: Animation? {
        reduceMotion ? nil : .interactiveSpring(response: 0.36, dampingFraction: 0.92, blendDuration: 0)
    }

    private let extendedHoverPadding: CGFloat = 30
    private let zeroHeightHoverPadding: CGFloat = 10

    @Default(.compactMusicIsland) private var compactMusicIsland
    @State private var preferHome: Bool?
    @State private var soundMenuOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showIsland: Bool {
        guard vm.notchState == .open, coordinator.currentView == .home,
              !coordinator.firstLaunch, !coordinator.helloAnimationRunning,
              !vm.isCameraExpanded, !vm.isBatteryPopoverActive,
              !vm.isHoveringCalendar, !vm.isRequestingAuthorization else { return false }
        guard !musicManager.sourceHidden else { return false }
        if let preferHome { return !preferHome }
        // The idle timer hides the closed activity only. Keep the selected
        // background player available when the user reopens the island.
        return compactMusicIsland
    }

    private var showOpenHUD: Bool {
        guard vm.notchState == .open, coordinator.sneakPeek.show,
              Defaults[.showOpenNotchHUD] else { return false }
        switch coordinator.sneakPeek.type {
        case .volume: return !soundMenuOpen
        case .brightness, .backlight, .mic: return true
        default: return false
        }
    }

    private var islandSize: CGSize {
        let screen = vm.screenUUID.flatMap { NSScreen.screen(withUUID: $0) } ?? NSScreen.main
        let inset = screen?.safeAreaInsets.top ?? 0
        return MusicIslandMetrics.size(cutout: inset > 0 ? vm.closedNotchSize.width : 0, top: inset)
    }

    // Both music states keep the same SwiftUI identity. Closed alerts have their own route.
    private var compactMusic: Bool {
        vm.notchState == .closed && compactMusicIsland && coordinator.currentView == .home
            && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed
            && musicManager.showBackgroundPlayback
            && !coordinator.expandingView.show && !coordinator.sneakPeek.show
            && !coordinator.firstLaunch && !coordinator.helloAnimationRunning
            && !vm.isCameraExpanded && vm.effectiveClosedNotchHeight > 0
    }

    @State private var previewRequest: UUID?
    @State private var previewingCharge = false

    private func replayCharge() async {
        guard previewRequest != nil else { return }
        defer { if !Task.isCancelled { previewRequest = nil; previewingCharge = false } }
        hoverTask?.cancel()
        previewingCharge = false
        if vm.notchState == .open { vm.close() }
        // Let the menu and expanded controls settle before replaying the reveal.
        do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
        guard !Task.isCancelled, vm.notchState == .closed else { return }
        previewingCharge = true
        try? await Task.sleep(for: .seconds(3))
    }

    private var showingPower: Bool {
        let live = coordinator.expandingView.show && coordinator.expandingView.type == .battery
            && Defaults[.showPowerStatusNotifications]
        return (previewingCharge || live) && vm.notchState == .closed
            && !coordinator.helloAnimationRunning && vm.effectiveClosedNotchHeight > 0
    }

    private let powerWing: CGFloat = 98

    private var presentedNotch: some View {
        ZStack(alignment: .top) {
            if showingPower {
                let cutout = vm.closedNotchSize.width
                let height = vm.effectiveClosedNotchHeight
                let hasPlayer = compactMusicIsland && musicManager.showBackgroundPlayback
                    && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed && coordinator.currentView == .home
                let restingWidth = cutout + (hasPlayer ? 2 * max(0, height - 12) + 38 : 12)
                let bannerWidth = cutout + 2 * powerWing
                HStack(spacing: 0) {
                    Text(previewingCharge ? "Charging" : batteryModel.statusText)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        .font(.system(size: 14, weight: .medium))
                        .padding(.leading, 18)
                        .frame(width: powerWing, alignment: .leading)
                    Color.clear.frame(width: cutout)
                    Group {
                        if previewingCharge {
                            ChargingIndicator(charging: true, level: batteryModel.levelBattery,
                                              showPercentage: true, isInLowPowerMode: batteryModel.isInLowPowerMode)
                        } else {
                            BoringBatteryView(
                                batteryWidth: 26, isCharging: batteryModel.isCharging,
                                isInLowPowerMode: batteryModel.isInLowPowerMode,
                                isPluggedIn: batteryModel.isPluggedIn, levelBattery: batteryModel.levelBattery,
                                maxCapacity: batteryModel.maxCapacity, timeToFullCharge: batteryModel.timeToFullCharge,
                                isForNotification: true
                            )
                        }
                    }
                    .padding(.trailing, 18)
                    .frame(width: powerWing, alignment: .trailing)
                }
                .frame(height: height)
                .fixedSize(horizontal: true, vertical: false)
                .transition(.modifier(
                    active: PowerReveal(progress: 0, restingWidth: restingWidth, bannerWidth: bannerWidth, reduceMotion: reduceMotion),
                    identity: PowerReveal(progress: 1, restingWidth: restingWidth, bannerWidth: bannerWidth, reduceMotion: reduceMotion)
                ))
                .zIndex(1)
            } else if showIsland || compactMusic {
                MusicIslandView(music: musicManager, namespace: albumArtNamespace,
                                size: islandSize, expanded: showIsland,
                                closedSize: CGSize(width: vm.closedNotchSize.width,
                                                   height: vm.effectiveClosedNotchHeight),
                                useVisualizer: useMusicVisualizer, soundMenuOpen: $soundMenuOpen) {
                    preferHome = true
                }
                .onReceive(musicManager.$sourceHidden.removeDuplicates()) { hidden in
                    if hidden && showIsland { vm.close() }
                }
                .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data],
                        delegate: GeneralDropTargetDelegate(isTargeted: $vm.generalDropTargeting))
            } else if vm.notchState == .open && !coordinator.helloAnimationRunning {
                CompactHomeIsland {
                    preferHome = false
                }
                .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data],
                        delegate: GeneralDropTargetDelegate(isTargeted: $vm.generalDropTargeting))
                .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .top).combined(with: .opacity))
            } else {
                ClosedActivities()
                    .padding(.horizontal, cornerRadiusInsets.closed.bottom)
                    .background(.black)
                    .clipShape(NotchShape())
            }
        }
        .overlay(alignment: .top) {
            if showOpenHUD {
                OpenNotchHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value,
                             icon: $coordinator.sneakPeek.icon)
                    .padding(.top, max(36, vm.closedNotchSize.height + 4))
                    .transition(.opacity)
            }
        }
    }

    private var computedChinWidth: CGFloat {
        var chinWidth: CGFloat = vm.closedNotchSize.width

        if showingPower {
            chinWidth += 2 * powerWing
        } else if (!coordinator.expandingView.show || coordinator.expandingView.type == .music)
            && vm.notchState == .closed && musicManager.showBackgroundPlayback
            && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed
        {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
        } else if !coordinator.expandingView.show && vm.notchState == .closed
            && !musicManager.showBackgroundPlayback && Defaults[.showNotHumanFace]
            && !vm.hideOnClosed
        {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
        }

        return chinWidth
    }

    var body: some View {
        // Calculate scale based on gesture progress only
        let gestureScale: CGFloat = {
            guard gestureProgress != 0 else { return 1.0 }
            // Keep drag feedback small so crossing the threshold doesn't snap back 20%.
            let progress = min(1, max(-1, gestureProgress / 20))
            return 1 + progress * 0.035
        }()
        
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                let mainLayout = presentedNotch
                    .shadow(
                        color: ((vm.notchState == .open || isHovering) && Defaults[.enableShadow])
                            ? .black.opacity(0.7) : .clear, radius: Defaults[.cornerRadiusScaling] ? 6 : 4
                    )
                    .padding(
                        .bottom,
                        vm.effectiveClosedNotchHeight == 0 ? 10 : 0
                    )
                
                mainLayout
                    .animation(animationSpring, value: [vm.notchState == .open, showIsland])
                    .animation(reduceMotion ? .easeOut(duration: 0.14)
                               : (showingPower
                                  ? .timingCurve(0.22, 0.72, 0.24, 1, duration: 0.50)
                                  : .timingCurve(0.38, 0, 0.26, 1, duration: 0.55)),
                               value: showingPower)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        handleHover(hovering)
                    }
                    .onTapGesture {
                        // Preserve click-to-expand when hover expansion is disabled.
                        if compactMusic && Defaults[.openNotchOnHover] && musicManager.bundleIdentifier != nil {
                            musicManager.openMusicApp()
                        } else {
                            doOpen()
                        }
                    }
                    .conditionalModifier(Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .down) { translation, phase in
                                handleDownGesture(translation: translation, phase: phase)
                            }
                    }
                    .conditionalModifier(Defaults[.closeGestureEnabled] && Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .up) { translation, phase in
                                handleUpGesture(translation: translation, phase: phase)
                            }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .sharingDidFinish)) { _ in
                        if vm.notchState == .open && !isHovering && !vm.isBatteryPopoverActive {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if self.vm.notchState == .open && !self.isHovering && !self.vm.isBatteryPopoverActive && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: vm.notchState) { _, newState in
                        if newState == .closed { preferHome = nil }
                        if newState == .closed && isHovering {
                            withAnimation {
                                isHovering = false
                            }
                        }
                    }
                    .onChange(of: vm.isBatteryPopoverActive) {
                        if !vm.isBatteryPopoverActive && !isHovering && vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if !self.vm.isBatteryPopoverActive && !self.isHovering && self.vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .sensoryFeedback(.alignment, trigger: haptics)
                    .contextMenu {
                        if !coordinator.firstLaunch {
                            Button("Show Home") {
                                preferHome = true
                                coordinator.currentView = .home
                                doOpen()
                            }
                            if !musicManager.sourceHidden && !showIsland {
                                Button("Show Now Playing") {
                                    preferHome = false
                                    coordinator.currentView = .home
                                    doOpen()
                                }
                            }
                            if Defaults[.boringShelf] {
                                Button("Show Shelf") {
                                    preferHome = true
                                    coordinator.currentView = .shelf
                                    doOpen()
                                }
                            }
                        }
                        if !coordinator.firstLaunch {
                            Button("Test Charging Animation") { previewRequest = UUID() }
                        }
                        Button("Settings") {
                            DispatchQueue.main.async {
                                SettingsWindowController.shared.showWindow()
                            }
                        }
                        .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
                        //                    Button("Edit") { // Doesnt work....
                        //                        let dn = DynamicNotch(content: EditPanelView())
                        //                        dn.toggle()
                        //                    }
                        //                    .keyboardShortcut("E", modifiers: .command)
                    }
                if vm.chinHeight > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.01))
                        .frame(width: computedChinWidth, height: vm.chinHeight)
                }
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: windowSize.width, maxHeight: windowSize.height, alignment: .top)
        .compositingGroup()
        .scaleEffect(
            x: reduceMotion ? 1 : gestureScale,
            y: reduceMotion ? 1 : gestureScale,
            anchor: .top
        )
        .animation(animationSpring, value: gestureProgress)
        .background(dragDetector)
        .preferredColorScheme(.dark)
        .environmentObject(vm)
        .task(id: previewRequest) { await replayCharge() }
        .onChange(of: volumeManager.displayedVolume) { _, level in
            if coordinator.sneakPeek.show && coordinator.sneakPeek.type == .volume {
                coordinator.sneakPeek.value = CGFloat(level)
            }
        }
        .onChange(of: vm.anyDropZoneTargeting) { _, isTargeted in
            anyDropDebounceTask?.cancel()

            if isTargeted {
                if Defaults[.boringShelf] && coordinator.currentView != .shelf {
                    preferHome = true
                    coordinator.currentView = .shelf
                }
                if vm.notchState == .closed {
                    coordinator.currentView = .shelf
                    doOpen()
                }
                return
            }

            anyDropDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }

                if vm.dropEvent {
                    vm.dropEvent = false
                    return
                }

                vm.dropEvent = false
                if !SharingStateManager.shared.preventNotchClose {
                    vm.close()
                }
            }
        }
    }

    @ViewBuilder
    func ClosedActivities() -> some View {
        VStack(alignment: .leading) {
            VStack(alignment: .leading) {
                if coordinator.helloAnimationRunning {
                    Spacer()
                    HelloAnimation(onFinish: {
                        vm.closeHello()
                    }).frame(
                        width: getClosedNotchSize().width,
                        height: 80
                    )
                    .padding(.top, 40)
                    Spacer()
                } else {
                    if coordinator.sneakPeek.show && Defaults[.inlineHUD] && (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && vm.notchState == .closed {
                          InlineHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value, icon: $coordinator.sneakPeek.icon, hoverAnimation: $isHovering, gestureProgress: $gestureProgress)
                              .transition(.opacity)
                      } else if (!coordinator.expandingView.show || coordinator.expandingView.type == .music) && vm.notchState == .closed && musicManager.showBackgroundPlayback && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed {
                          MusicLiveActivity()
                              .frame(alignment: .center)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && !musicManager.showBackgroundPlayback && Defaults[.showNotHumanFace] && !vm.hideOnClosed  {
                          BoringFaceAnimation()
                       } else {
                           Rectangle().fill(.clear).frame(width: vm.closedNotchSize.width - 20, height: vm.effectiveClosedNotchHeight)
                       }

                      if coordinator.sneakPeek.show {
                          if (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && !Defaults[.inlineHUD] && vm.notchState == .closed {
                              SystemEventIndicatorModifier(
                                  eventType: $coordinator.sneakPeek.type,
                                  value: $coordinator.sneakPeek.value,
                                  icon: $coordinator.sneakPeek.icon,
                                  sendEventBack: { newVal in
                                      switch coordinator.sneakPeek.type {
                                      case .volume:
                                          VolumeManager.shared.setAbsolute(Float32(newVal))
                                      case .brightness:
                                          BrightnessManager.shared.setAbsolute(value: Float32(newVal))
                                      default:
                                          break
                                      }
                                  }
                              )
                              .padding(.bottom, 10)
                              .padding(.leading, 4)
                              .padding(.trailing, 8)
                          }
                          // Old sneak peek music
                          else if coordinator.sneakPeek.type == .music && !musicManager.sourceHidden {
                              if vm.notchState == .closed && !vm.hideOnClosed && Defaults[.sneakPeekStyles] == .standard {
                                  HStack(alignment: .center) {
                                      Image(systemName: "music.note")
                                      GeometryReader { geo in
                                          let cover = musicManager.cover
                                          TrackFade(title: cover.title, artist: cover.artist) {
                                              MarqueeText(.constant(cover.title + " - " + cover.artist),  textColor: Defaults[.playerColorTinting] ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.6) : .gray, minDuration: 1, frameWidth: geo.size.width)
                                          }
                                      }
                                  }
                                  .foregroundStyle(.gray)
                                  .padding(.bottom, 10)
                              }
                          }
                      }
                  }
              }
              .conditionalModifier((coordinator.sneakPeek.show && !musicManager.sourceHidden && (coordinator.sneakPeek.type == .music) && vm.notchState == .closed && !vm.hideOnClosed && Defaults[.sneakPeekStyles] == .standard) || (coordinator.sneakPeek.show && (coordinator.sneakPeek.type != .music) && (vm.notchState == .closed))) { view in
                  view
                      .fixedSize()
              }
              .zIndex(2)
        }
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], delegate: GeneralDropTargetDelegate(isTargeted: $vm.generalDropTargeting))
    }

    @ViewBuilder
    func BoringFaceAnimation() -> some View {
        HStack {
            HStack {
                Rectangle()
                    .fill(.clear)
                    .frame(
                        width: max(0, vm.effectiveClosedNotchHeight - 12),
                        height: max(0, vm.effectiveClosedNotchHeight - 12)
                    )
                Rectangle()
                    .fill(.black)
                    .frame(width: vm.closedNotchSize.width - 20)
                MinimalFaceFeatures()
            }
        }.frame(
            height: vm.effectiveClosedNotchHeight,
            alignment: .center
        )
    }

    @ViewBuilder
    func MusicLiveActivity() -> some View {
        HStack {
            FlippingCover(cover: musicManager.cover)
                .clipped()
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: MusicPlayerImageSizes.cornerRadiusInset.closed)
                )
                .modifier(PlaybackCoverScale(playing: musicManager.isPlaying))
                .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
                .frame(
                    width: max(0, vm.effectiveClosedNotchHeight - 12),
                    height: max(0, vm.effectiveClosedNotchHeight - 12)
                )

            Rectangle()
                .fill(.black)
                .overlay(
                    HStack(alignment: .top) {
                        if coordinator.expandingView.show
                            && coordinator.expandingView.type == .music
                        {
                            let cover = musicManager.cover
                            TrackFade(title: cover.title, artist: cover.artist) {
                                MarqueeText(
                                .constant(cover.title),
                                textColor: Defaults[.coloredSpectrogram]
                                    ? Color(nsColor: musicManager.avgColor) : Color.gray,
                                minDuration: 0.4,
                                frameWidth: 100
                                )
                            }
                            .opacity(
                                (coordinator.expandingView.show
                                    && Defaults[.sneakPeekStyles] == .inline)
                                    ? 1 : 0
                            )
                            Spacer(minLength: vm.closedNotchSize.width)
                            // Song Artist
                            TrackFade(title: cover.title, artist: cover.artist) { Text(cover.artist) }
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(
                                    Defaults[.coloredSpectrogram]
                                        ? Color(nsColor: musicManager.avgColor)
                                        : Color.gray
                                )
                                .opacity(
                                    (coordinator.expandingView.show
                                        && coordinator.expandingView.type == .music
                                        && Defaults[.sneakPeekStyles] == .inline)
                                        ? 1 : 0
                                )
                        }
                    }
                )
                .frame(
                    width: (coordinator.expandingView.show
                        && coordinator.expandingView.type == .music
                        && Defaults[.sneakPeekStyles] == .inline)
                        ? 380
                        : vm.closedNotchSize.width
                            + -cornerRadiusInsets.closed.top
                )

            HStack {
                if useMusicVisualizer {
                    AlbumWave(music: musicManager)
                        .frame(width: 50, alignment: .center)
                        .matchedGeometryEffect(id: "spectrum", in: albumArtNamespace)
                } else {
                    AlbumWave(music: musicManager, customAnimation: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(
                width: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                        + gestureProgress / 2
                ),
                height: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                ),
                alignment: .center
            )
        }
        .frame(
            height: vm.effectiveClosedNotchHeight,
            alignment: .center
        )
    }

    @ViewBuilder
    var dragDetector: some View {
        if Defaults[.boringShelf] && vm.notchState == .closed {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
            vm.dropEvent = true
            ShelfStateViewModel.shared.load(providers)
            return true
        }
        } else {
            EmptyView()
        }
    }

    private func doOpen() {
        guard vm.notchState == .closed else { return }
        withAnimation(animationSpring) {
            vm.open()
        }
    }

    // MARK: - Hover Management

    private func handleHover(_ hovering: Bool) {
        if coordinator.firstLaunch || previewRequest != nil { return }
        hoverTask?.cancel()
        
        if hovering {
            withAnimation(animationSpring) {
                isHovering = true
            }
            
            if vm.notchState == .closed && Defaults[.enableHaptics] {
                haptics.toggle()
            }
            
            guard vm.notchState == .closed,
                  !coordinator.sneakPeek.show,
                  Defaults[.openNotchOnHover] else { return }
            
            hoverTask = Task {
                try? await Task.sleep(for: .seconds(Defaults[.minimumHoverDuration]))
                guard !Task.isCancelled else { return }
                
                await MainActor.run {
                    guard self.vm.notchState == .closed,
                          self.isHovering,
                          !self.coordinator.sneakPeek.show else { return }
                    
                    self.doOpen()
                }
            }
        } else {
            hoverTask = Task {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                
                await MainActor.run {
                    withAnimation(animationSpring) {
                        self.isHovering = false
                    }
                    
                    if self.vm.notchState == .open && !self.vm.isBatteryPopoverActive && !SharingStateManager.shared.preventNotchClose {
                        self.vm.close()
                    }
                }
            }
        }
    }

    // MARK: - Gesture Handling

    private func handleDownGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .closed else { return }

        if phase == .ended {
            withAnimation(animationSpring) { gestureProgress = .zero }
            return
        }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * 20
        }

        if translation > Defaults[.gestureSensitivity] {
            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
            doOpen()
        }
    }

    private func handleUpGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .open && !vm.isHoveringCalendar else { return }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * -20
        }

        if phase == .ended {
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
        }

        if translation > Defaults[.gestureSensitivity] {
            withAnimation(animationSpring) {
                isHovering = false
            }
            if !SharingStateManager.shared.preventNotchClose { 
                gestureProgress = .zero
                vm.close()
            }

            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
        }
    }
}

struct FullScreenDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let onDrop: () -> Void

    func dropEntered(info _: DropInfo) {
        isTargeted = true
    }

    func dropExited(info _: DropInfo) {
        isTargeted = false
    }

    func performDrop(info _: DropInfo) -> Bool {
        isTargeted = false
        onDrop()
        return true
    }

}

struct GeneralDropTargetDelegate: DropDelegate {
    @Binding var isTargeted: Bool

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        return false
    }
}

#Preview {
    let vm = BoringViewModel()
    vm.open()
    return ContentView()
        .environmentObject(vm)
        .frame(width: vm.notchSize.width, height: vm.notchSize.height)
}


// Keep the shell and labels on one timeline, including interrupted transitions.
private struct PowerReveal: ViewModifier, Animatable {
    var progress: CGFloat
    let restingWidth: CGFloat
    let bannerWidth: CGFloat
    let reduceMotion: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = min(1, max(0, progress))
        let width = reduceMotion ? bannerWidth : restingWidth + (bannerWidth - restingWidth) * t
        // Fade in as the camera clears the labels, and fade out before clipping them.
        let reveal = reduceMotion ? t : min(1, max(0, (t - 0.60) / 0.40))
        let alpha = reveal * reveal * (3 - 2 * reveal)
        content
            .opacity(Double(alpha))
            .frame(width: width)
            .background(.black)
            .clipShape(MusicIslandOutline(expansion: 0))
            .opacity(Double(reduceMotion ? t : min(1, t * 5)))
    }
}
