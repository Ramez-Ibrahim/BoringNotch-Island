import Cocoa
import Defaults
import Foundation
import IOKit.ps
import SwiftUI

/// A view model that manages and monitors the battery status of the device
class BatteryStatusViewModel: ObservableObject {

    private var pendingAlert: Task<Void, Never>?
    private var powerSourceChangedCallback: IOPowerSourceCallbackType?
    private var runLoopSource: Unmanaged<CFRunLoopSource>?

    @ObservedObject var coordinator = BoringViewCoordinator.shared

    @Published private(set) var levelBattery: Float = 0.0
    @Published private(set) var maxCapacity: Float = 0.0
    @Published private(set) var isPluggedIn: Bool = false
    @Published private(set) var isCharging: Bool = false
    @Published private(set) var isInLowPowerMode: Bool = false
    @Published private(set) var isInitial: Bool = false
    @Published private(set) var timeToFullCharge: Int = 0
    @Published private(set) var statusText: String = ""

    private let managerBattery = BatteryActivityManager.shared
    private var managerBatteryId: Int?

    static let shared = BatteryStatusViewModel()

    /// Initializes the view model with a given BoringViewModel instance
    /// - Parameter vm: The BoringViewModel instance
    private init() {
        setupPowerStatus()
        setupMonitor()
    }

    /// Sets up the initial power status by fetching battery information
    private func setupPowerStatus() {
        let batteryInfo = managerBattery.initializeBatteryInfo()
        updateBatteryInfo(batteryInfo)
    }

    /// Sets up the monitor to observe battery events
    private func setupMonitor() {
        managerBatteryId = managerBattery.addObserver { [weak self] event in
            guard let self = self else { return }
            self.handleBatteryEvent(event)
        }
    }

    /// Handles battery events and updates the corresponding properties
    /// - Parameter event: The battery event to handle
    private func handleBatteryEvent(_ event: BatteryActivityManager.BatteryEvent) {
        switch event {
        case .powerSourceChanged(let isPluggedIn):
            guard self.isPluggedIn != isPluggedIn else { return }
            self.isPluggedIn = isPluggedIn
            if isPluggedIn {
                // Start one reveal per connection, even if charge negotiation is slow.
                statusText = levelBattery >= 100 ? "Full charge" : "Charging"
                schedulePowerAlert()
            } else {
                pendingAlert?.cancel()
                if coordinator.expandingView.show && coordinator.expandingView.type == .battery {
                    coordinator.toggleExpandingView(status: false, type: .battery)
                }
            }

        case .batteryLevelChanged(let level):
            withAnimation {
                self.levelBattery = level
            }

        case .lowPowerModeChanged(let isEnabled):
            // Update the battery tint without interrupting the current island activity.
            isInLowPowerMode = isEnabled

        case .isChargingChanged(let isCharging):
            self.isCharging = isCharging
            // Charging can stop before the AC disconnect event. Never open an
            // alert for that edge. Confirmation only updates the existing reveal.
            guard isPluggedIn else { return }
            if isCharging {
                withAnimation { self.statusText = "Charging" }
            } else if levelBattery >= 100 {
                withAnimation { self.statusText = "Full charge" }
            }

        case .timeToFullChargeChanged(let time):
            withAnimation {
                self.timeToFullCharge = time
            }

        case .maxCapacityChanged(let capacity):
            withAnimation {
                self.maxCapacity = capacity
            }

        case .error(let description):
            print("⚠️ Error: \(description)")
        }
    }

    /// Updates the battery information with the given BatteryInfo instance
    /// - Parameter batteryInfo: The BatteryInfo instance containing the battery data
    private func updateBatteryInfo(_ batteryInfo: BatteryInfo) {
        withAnimation {
            self.levelBattery = batteryInfo.currentCapacity
            self.isPluggedIn = batteryInfo.isPluggedIn
            self.isCharging = batteryInfo.isCharging
            self.isInLowPowerMode = batteryInfo.isInLowPowerMode
            self.timeToFullCharge = batteryInfo.timeToFullCharge
            self.maxCapacity = batteryInfo.maxCapacity
        }
    }

    // IOKit can report connection, charging and power mode in the same snapshot.
    private func schedulePowerAlert() {
        pendingAlert?.cancel()
        pendingAlert = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
            guard let self, Defaults[.showPowerStatusNotifications] else { return }
            self.coordinator.toggleExpandingView(status: true, type: .battery)
        }
    }

    deinit {
        pendingAlert?.cancel()
        if let managerBatteryId: Int = managerBatteryId {
            managerBattery.removeObserver(byId: managerBatteryId)
        }
    }

}
