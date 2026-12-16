import Foundation
import IOKit
import IOKit.ps
import notify

enum AdapterKind: Equatable {
    case none
    case usbCPowerDelivery
    case usbCBasic
    case other

    static let familyUSBCTypeC: UInt32 = 0xE000_4009
    static let familyUSBCPowerDelivery: UInt32 = 0xE000_400A

    init(familyCode: UInt32?) {
        switch familyCode {
        case nil, 0: self = .none
        case Self.familyUSBCPowerDelivery: self = .usbCPowerDelivery
        case Self.familyUSBCTypeC: self = .usbCBasic
        default: self = .other
        }
    }

    var label: String? {
        switch self {
        case .none: return nil
        case .usbCPowerDelivery: return "USB-C Power Delivery"
        case .usbCBasic: return "basic USB-C power, no Power Delivery"
        case .other: return nil
        }
    }
}

struct PowerSnapshot {
    var time = Date()
    var onAC = false
    var adapterName: String?
    var adapterWatts: Int?
    var adapterVoltageMV: Int?
    var adapterCurrentMA: Int?
    var adapterFamily: UInt32?
    var batteryPresent = false
    var percent: Int?
    var isCharging = false
    var fullyCharged = false
    var batteryCurrentMA: Int?
    var batteryVoltageMV: Int?
    var systemPowerInMW: Int?
    var systemLoadMW: Int?
    var minutesToFull: Int?
    var notChargingReason: Int?

    static let chargeLimitHoldFlag = 0x0100_0000

    var adapterKind: AdapterKind { AdapterKind(familyCode: adapterFamily) }

    var heldByChargeLimit: Bool { (notChargingReason ?? 0) & Self.chargeLimitHoldFlag != 0 }

    var batteryWatts: Double? {
        guard let current = batteryCurrentMA, let voltage = batteryVoltageMV else { return nil }
        return Double(current) * Double(voltage) / 1_000_000
    }

    var powerInWatts: Double? { systemPowerInMW.map { Double($0) / 1000 } }
    var systemLoadWatts: Double? { systemLoadMW.map { Double($0) / 1000 } }
}

enum PowerReader {
    static func read() -> PowerSnapshot {
        var snapshot = PowerSnapshot()
        snapshot.onAC = (IOPSGetProvidingPowerSourceType(nil)?.takeUnretainedValue() as String?) == kIOPSACPowerValue
        readAdapter(into: &snapshot)
        readPowerSources(into: &snapshot)
        readSmartBattery(into: &snapshot)
        return snapshot
    }

    private static func readAdapter(into snapshot: inout PowerSnapshot) {
        guard let details = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] else { return }
        snapshot.adapterName = details["Name"] as? String
        snapshot.adapterWatts = int(details[kIOPSPowerAdapterWattsKey])
        snapshot.adapterVoltageMV = int(details["AdapterVoltage"])
        snapshot.adapterCurrentMA = int(details[kIOPSPowerAdapterCurrentKey])
        if let family = details[kIOPSPowerAdapterFamilyKey] as? NSNumber {
            snapshot.adapterFamily = UInt32(truncatingIfNeeded: family.int64Value)
        }
    }

    private static func readPowerSources(into snapshot: inout PowerSnapshot) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() else { return }
        for source in sources as [CFTypeRef] {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            snapshot.batteryPresent = (description[kIOPSIsPresentKey] as? Bool) ?? true
            snapshot.percent = int(description[kIOPSCurrentCapacityKey])
            snapshot.isCharging = (description[kIOPSIsChargingKey] as? Bool) ?? false
            snapshot.fullyCharged = (description[kIOPSIsChargedKey] as? Bool) ?? false
            if let minutes = int(description[kIOPSTimeToFullChargeKey]), minutes > 0 {
                snapshot.minutesToFull = minutes
            }
        }
    }

    private static func readSmartBattery(into snapshot: inout PowerSnapshot) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }

        snapshot.batteryCurrentMA = int(property("InstantAmperage"))
        snapshot.batteryVoltageMV = int(property("Voltage"))
        if let telemetry = property("PowerTelemetryData") as? [String: Any] {
            snapshot.systemPowerInMW = int(telemetry["SystemPowerIn"])
            snapshot.systemLoadMW = int(telemetry["SystemLoad"])
        }
        if let charger = property("ChargerData") as? [String: Any] {
            snapshot.notChargingReason = int(charger["NotChargingReason"])
        }
    }

    private static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        return Int(truncatingIfNeeded: number.int64Value)
    }
}

final class PowerEvents {
    enum Kind {
        case powerSource
        case adapter
    }

    static let adapterChangedNotification = "com.apple.system.powermanagement.poweradapter"

    private var tokens: [Int32] = []

    init(handler: @escaping (Kind) -> Void) {
        register(kIOPSNotifyPowerSource) { handler(.powerSource) }
        register(Self.adapterChangedNotification) { handler(.adapter) }
    }

    deinit {
        tokens.forEach { notify_cancel($0) }
    }

    private func register(_ name: String, _ callback: @escaping () -> Void) {
        var token: Int32 = 0
        let status = notify_register_dispatch(name, &token, DispatchQueue.main) { _ in callback() }
        if status == NOTIFY_STATUS_OK {
            tokens.append(token)
        }
    }
}
