import Defaults
import SwiftUI

/// The camera separates the two header groups. Only one tool occupies the body.
struct CompactHomeIsland: View {
    @EnvironmentObject private var vm: BoringViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var battery = BatteryStatusViewModel.shared
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @ObservedObject private var shelf = ShelfStateViewModel.shared
    @ObservedObject private var music = MusicManager.shared
    @Default(.showCalendar) private var calendarEnabled
    @Default(.showMirror) private var mirrorEnabled
    @Default(.boringShelf) private var shelfEnabled
    @Default(.showBatteryIndicator) private var showBattery
    @Default(.settingsIconInNotch) private var showSettings
    @State private var selection: Page?
    let showPlayer: () -> Void

    private enum Page { case controls, calendar, mirror, shelf, clock }

    private var page: Page {
        if coordinator.currentView == .shelf && shelfEnabled { return .shelf }
        if vm.isCameraExpanded && mirrorEnabled { return .mirror }
        if selection == .calendar && calendarEnabled { return .calendar }
        if selection == .controls || (music.showBackgroundPlayback && selection == nil) { return .controls }
        if calendarEnabled { return .calendar }
        return .clock
    }

    var body: some View {
        let width = max(openNotchSize.width, vm.closedNotchSize.width + 180)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    if page == .shelf {
                        tool("house.fill", "Home") { select(nil) }
                    } else if !music.sourceHidden {
                        tool("waveform", "Now Playing") {
                            stopMirror()
                            showPlayer()
                        }
                    }
                    if shelfEnabled && (coordinator.alwaysShowTabs || !shelf.isEmpty || page == .shelf) {
                        tool("tray.fill", "Shelf", active: page == .shelf) { select(.shelf) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: vm.closedNotchSize.width)
                HStack(spacing: 0) {
                    if showBattery {
                        BoringBatteryView(batteryWidth: 26, isCharging: battery.isCharging,
                            isInLowPowerMode: battery.isInLowPowerMode, isPluggedIn: battery.isPluggedIn,
                            levelBattery: battery.levelBattery, maxCapacity: battery.maxCapacity,
                            timeToFullCharge: battery.timeToFullCharge)
                            .accessibilityLabel("Battery details")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: 44)
            HStack(spacing: 14) {
                VStack(spacing: 4) {
                    if page != .controls {
                        tool("slider.horizontal.3", "Playback controls and lyrics") { select(.controls) }
                    }
                    if calendarEnabled {
                        tool("calendar", "Calendar", active: page == .calendar) { select(.calendar) }
                    }
                    if mirrorEnabled {
                        tool("web.camera", "Mirror", active: page == .mirror) {
                            coordinator.currentView = .home
                            vm.toggleCameraPreview()
                        }
                    }
                    if showSettings {
                        tool("gearshape", "Settings") { SettingsWindowController.shared.showWindow() }
                    }
                }
                panel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
            .frame(height: 124)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(width: width, height: openNotchSize.height)
        .background(.black)
        .clipShape(MusicIslandOutline(expansion: 1))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: page)
        .onChange(of: coordinator.currentView) { _, view in
            if view == .shelf { stopMirror() }
        }
        .onChange(of: mirrorEnabled) { _, enabled in
            if !enabled { stopMirror() }
        }
        .onDisappear { stopMirror() }
    }

    @ViewBuilder private var panel: some View {
        switch page {
        case .shelf:
            ShelfView()
        case .mirror:
            CameraPreviewView(webcamManager: vm.webcamManager)
                .frame(width: 120, height: 120)
        case .calendar:
            CalendarView()
                .onHover { vm.isHoveringCalendar = $0 }
                .onDisappear { vm.isHoveringCalendar = false }
        case .controls:
            MusicControlsView()
        case .clock:
            TimelineView(.everyMinute) { time in
                VStack(spacing: 4) {
                    Text(time.date, style: .time).font(.system(size: 32, weight: .medium, design: .rounded))
                    Text(time.date, format: .dateTime.weekday(.wide).month().day()).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func select(_ target: Page?) {
        stopMirror()
        selection = target
        coordinator.currentView = target == .shelf ? .shelf : .home
    }

    private func stopMirror() {
        guard vm.isCameraExpanded else { return }
        vm.isCameraExpanded = false
        // CameraPreviewView ends its capture session when removed.
    }

    private func tool(_ icon: String, _ label: LocalizedStringKey, active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(active ? 1 : 0.76))
                .frame(width: 28, height: 28)
                .background(.white.opacity(active ? 0.18 : 0.055), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .help(Text(label))
    }
}
