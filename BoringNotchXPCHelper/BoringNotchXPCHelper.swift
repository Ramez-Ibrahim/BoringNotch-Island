//
//  BoringNotchXPCHelper.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import Foundation
import AppKit
import ApplicationServices
import IOKit
import CoreGraphics
import IOBluetooth

class BoringNotchXPCHelper: NSObject, BoringNotchXPCHelperProtocol {
    
    // Serialize scans across rows and windows. Only cache the Bluetooth
    // snapshot. Read in-ear status live on every request.
    private let batteryQueue = DispatchQueue(label: "boringNotch.battery", qos: .utility)
    private var snapshot: (data: Data, time: ContinuousClock.Instant)?
    private var placementByName: [String: Wear] = [:]

    @objc func airPodsBattery(_ name: String, with reply: @escaping (String) -> Void) {
        guard name.localizedCaseInsensitiveContains("AirPods") else { reply(""); return }
        batteryQueue.async { [self] in
            if let snapshot, snapshot.time.duration(to: .now) < .seconds(12) {
                let wear = DispatchQueue.main.sync { Self.earPlacement(for: name, data: snapshot.data) }
                let reading = Self.batterySummary(snapshot.data, for: name, wear: wear)
                if !reading.isEmpty, placementByName[name] == wear || placementByName[name] == nil {
                    placementByName[name] = wear
                    reply(reading)
                    return
                }
            }

            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            process.arguments = ["SPBluetoothDataType", "-json", "-timeout", "5"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { reply(""); return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0, !data.isEmpty else { reply(""); return }
            let wear = DispatchQueue.main.sync { Self.earPlacement(for: name, data: data) }
            snapshot = (data, .now)
            placementByName = [name: wear]
            reply(Self.batterySummary(data, for: name, wear: wear))
        }
    }

    // Optional IOBluetooth getters. The profiler can retain a battery value
    // for a bud already back in its case, so check the live connection too.
    private static func earPlacement(for name: String, data: Data) -> Wear {
        guard !name.localizedCaseInsensitiveContains("AirPods Max") else { return .unknown }
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let radios = root?["SPBluetoothDataType"] as? [[String: Any]] ?? []
        let devices = radios.flatMap { $0["device_connected"] as? [[String: [String: Any]]] ?? [] }
        let address = devices.compactMap { $0[name]?["device_address"] as? String }.first
        let normalize = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let connected = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter { $0.isConnected() }
        let pods = connected.filter { $0.name?.localizedCaseInsensitiveContains("AirPods") == true }
        let onlyPair = pods.count == 1 && devices.flatMap({ $0.keys }).filter({ $0.localizedCaseInsensitiveContains("AirPods") }).count == 1
        if let device = connected.first(where: { d in
            guard let address, !address.isEmpty else { return false }
            return normalize(d.addressString ?? "") == normalize(address)
        }) ?? pods.first(where: { normalize($0.name ?? "") == normalize(name) }) ?? (onlyPair ? pods.first : nil) {
            let update = NSSelectorFromString("updateFromServer")
            if device.responds(to: update) { _ = device.perform(update) }
            func field(_ key: String) -> Int? {
                guard device.responds(to: NSSelectorFromString(key)) else { return nil }
                return (device.value(forKey: key) as? NSNumber)?.intValue
            }
            let live = livePlacement(field("batteryPercentLeft"), field("batteryPercentRight"))
            guard field("isInEarDetectionSupported") == 1,
                  let side = field("primaryBud"), let primary = field("primaryInEar"),
                  let secondary = field("secondaryInEar") else { return live }
            let detected = placement(side, primary, secondary)
            return detected == .unknown ? live : detected
        }
        return .unknown
    }

    enum Wear { case left, right, both, neither, unknown }

    static func livePlacement(_ left: Int?, _ right: Int?) -> Wear {
        guard let left, let right else { return .unknown }
        switch ((1...100).contains(left), (1...100).contains(right)) {
        case (true, false): return .left
        case (false, true): return .right
        case (true, true): return .both
        default: return .unknown
        }
    }

    static func placement(_ side: Int, _ primary: Int, _ secondary: Int) -> Wear {
        // IOBluetooth encodes in-ear as zero. The primary bud can change sides.
        guard (1...2).contains(side), (0...3).contains(primary), (0...3).contains(secondary) else { return .unknown }
        switch (primary == 0, secondary == 0) {
        case (true, true): return .both
        case (false, false): return .neither
        case (true, false): return side == 1 ? .left : .right
        case (false, true): return side == 1 ? .right : .left
        }
    }

    static func batterySummary(_ data: Data, for name: String, wear: Wear = .unknown) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let radios = root["SPBluetoothDataType"] as? [[String: Any]] else { return "" }
        for radio in radios {
            let devices = radio["device_connected"] as? [[String: [String: Any]]] ?? []
            for device in devices {
                guard let info = device[name] else { continue }
                func level(_ key: String) -> Int? {
                    guard let value = info["device_batteryLevel" + key],
                          let n = Int(String(describing: value).trimmingCharacters(in: CharacterSet(charactersIn: "% "))),
                          (0...100).contains(n) else { return nil }
                    return n
                }
                let left = level("Left"), right = level("Right")
                let headset: String
                let main = (level("Main") ?? level("")).map { "\($0)%" } ?? ""
                // Single-ear mode keeps both levels in fixed left/right order.
                // The inactive bud may only have a last reported reading.
                if wear == .both, let left, let right {
                    headset = "\(min(left, right))%"
                } else if wear == .left || wear == .right ||
                            (wear != .both && (left != nil || right != nil)) {
                    headset = [left, right].map { $0.map { "\($0)%" } ?? "" }.joined(separator: ",")
                } else {
                    headset = main
                }
                let chargingCase = level("Case") ?? level("ChargingCase")
                guard let chargingCase else { return headset }
                return headset + "|\(chargingCase)%"
            }
        }
        return ""
    }

    @objc func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void) {
        reply(AXIsProcessTrusted())
    }

    @objc func requestAccessibilityAuthorization() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    @objc func ensureAccessibilityAuthorization(_ promptIfNeeded: Bool, with reply: @escaping (Bool) -> Void) {
        if AXIsProcessTrusted() {
            reply(true)
            return
        }

        if promptIfNeeded {
            requestAccessibilityAuthorization()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            reply(AXIsProcessTrusted())
        }
    }
    
    private class KeyboardBrightnessClient {
        private static let keyboardID: UInt64 = 1
        private var clientInstance: NSObject?
        private let getSelector = NSSelectorFromString("brightnessForKeyboard:")
        private let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

        init() {
            var loaded = false
            let bundlePaths = [
                "/System/Library/PrivateFrameworks/CoreBrightness.framework",
                "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
            ]
            for path in bundlePaths where !loaded {
                if let bundle = Bundle(path: path) {
                    loaded = bundle.load()
                }
            }
            if loaded, let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
                clientInstance = cls.init()
            }
        }

        var isAvailable: Bool { clientInstance != nil }

        func currentBrightness() -> Float? {
            guard let clientInstance,
                  let fn: BrightnessGetter = methodIMP(on: clientInstance, selector: getSelector, as: BrightnessGetter.self)
            else { return nil }
            return fn(clientInstance, getSelector, Self.keyboardID)
        }

        func setBrightness(_ value: Float) -> Bool {
            guard let clientInstance,
                  let fn: BrightnessSetter = methodIMP(on: clientInstance, selector: setSelector, as: BrightnessSetter.self)
            else { return false }
            return fn(clientInstance, setSelector, value, Self.keyboardID).boolValue
        }

        private typealias BrightnessGetter = @convention(c) (NSObject, Selector, UInt64) -> Float
        private typealias BrightnessSetter = @convention(c) (NSObject, Selector, Float, UInt64) -> ObjCBool

        private func methodIMP<T>(on object: NSObject, selector: Selector, as type: T.Type) -> T? {
            guard let cls = object_getClass(object),
                  let method = class_getInstanceMethod(cls, selector)
            else { return nil }
            let imp = method_getImplementation(method)
            return unsafeBitCast(imp, to: type)
        }
    }

    private static let keyboardClient = KeyboardBrightnessClient()

    @objc func isKeyboardBrightnessAvailable(with reply: @escaping (Bool) -> Void) {
        reply(Self.keyboardClient.isAvailable)
    }

    @objc func currentKeyboardBrightness(with reply: @escaping (NSNumber?) -> Void) {
        reply(Self.keyboardClient.currentBrightness().map { NSNumber(value: $0) })
    }

    @objc func setKeyboardBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        reply(Self.keyboardClient.setBrightness(value))
    }
    // MARK: - Screen Brightness (moved from client app into helper)

    @objc func isScreenBrightnessAvailable(with reply: @escaping (Bool) -> Void) {
        var b: Float = 0
        reply(displayServicesGetBrightness(displayID: CGMainDisplayID(), out: &b) || ioServiceFor(displayID: CGMainDisplayID()) != nil)
    }

    @objc func currentScreenBrightness(with reply: @escaping (NSNumber?) -> Void) {
        var b: Float = 0
        if displayServicesGetBrightness(displayID: CGMainDisplayID(), out: &b) {
            reply(NSNumber(value: b))
            return
        }
        if let io = ioServiceFor(displayID: CGMainDisplayID()) {
            var level: Float = 0
            if IODisplayGetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, &level) == kIOReturnSuccess {
                IOObjectRelease(io)
                reply(NSNumber(value: level))
                return
            }
            IOObjectRelease(io)
        }
        reply(nil)
    }

    @objc func setScreenBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        let clamped = max(0, min(1, value))
        if displayServicesSetBrightness(displayID: CGMainDisplayID(), value: clamped) {
            reply(true)
            return
        }
        if let io = ioServiceFor(displayID: CGMainDisplayID()) {
            let ok = IODisplaySetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, clamped) == kIOReturnSuccess
            IOObjectRelease(io)
            reply(ok)
            return
        }
        reply(false)
    }

    // MARK: - Private helpers for DisplayServices / IOKit access
    private func displayServicesGetBrightness(displayID: CGDirectDisplayID, out: inout Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesGetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        var tmp: Float = 0
        let r = fn(displayID, &tmp)
        if r == 0 { out = tmp; return true }
        return false
    }

    private func displayServicesSetBrightness(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesSetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(displayID, value) == 0
    }

    private func ioServiceFor(displayID: CGDirectDisplayID) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            let info = IODisplayCreateInfoDictionary(service, 0).takeRetainedValue() as NSDictionary
            if let vendorID = info[kDisplayVendorID] as? UInt32,
               let productID = info[kDisplayProductID] as? UInt32,
               vendorID == CGDisplayVendorNumber(displayID),
               productID == CGDisplayModelNumber(displayID) {
                return service
            }
            IOObjectRelease(service)
        }
        return nil
    }

    // MARK: - Helper handle for private framework
    private enum DisplayServicesHandle {
        static let handle: UnsafeMutableRawPointer? = {
            let paths = [
                "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                "/System/Library/PrivateFrameworks/DisplayServices.framework/Versions/Current/DisplayServices"
            ]
            for p in paths {
                if let h = dlopen(p, RTLD_LAZY) { return h }
            }
            return nil
        }()
    }
}
