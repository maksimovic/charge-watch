import Foundation

enum ProblemKind: Equatable {
    case unstable
    case fallback
    case draining
}

struct Verdict: Equatable {
    enum Level: Equatable {
        case neutral
        case ok
        case warning
        case problem
    }

    var level: Level
    var title: String
    var detail: String?
    var problem: ProblemKind?
    var notificationBody: String?
}

struct ChargeRules {
    static let changeWindow: TimeInterval = 45
    static let unstableMinChanges = 8
    static let unstableMinDuration: TimeInterval = 30
    static let unstableStillGoing: TimeInterval = 15
    static let fallbackDelay: TimeInterval = 20
    static let drainDelay: TimeInterval = 60
    static let drainCurrentMA = -150
    static let notChargingDelay: TimeInterval = 60
    static let slowDelay: TimeInterval = 120
    static let slowWatts = 15.0
    static let slowBelowPercent = 80
    static let holdPercent = 79
    static let plugInGrace: TimeInterval = 15
    static let fullPowerWatts = 45
    static let readingGap: TimeInterval = 180

    private struct Connection: Equatable {
        var onAC: Bool
        var family: UInt32?
    }

    private var lastReadingAt: Date?
    private var lastConnection: Connection?
    private(set) var connectionChanges: [Date] = []
    private var acSince: Date?
    private var fallbackSince: Date?
    private var drainSince: Date?
    private var notChargingSince: Date?
    private var slowSince: Date?

    mutating func evaluate(_ s: PowerSnapshot) -> Verdict {
        let now = s.time
        if let lastReadingAt, now.timeIntervalSince(lastReadingAt) > Self.readingGap {
            let connection = lastConnection
            self = ChargeRules()
            self.lastConnection = connection
        }
        lastReadingAt = now
        let connection = Connection(onAC: s.onAC, family: s.adapterFamily)
        let firstReading = lastConnection == nil
        if let lastConnection, lastConnection != connection {
            connectionChanges.append(now)
        }
        lastConnection = connection
        connectionChanges.removeAll { now.timeIntervalSince($0) > Self.changeWindow }

        if s.onAC {
            acSince = acSince ?? (firstReading ? .distantPast : now)
        } else {
            acSince = nil
        }

        let percent = s.percent ?? 100
        fallbackSince = since(fallbackSince, s.onAC && s.adapterKind == .usbCBasic, now)
        drainSince = since(drainSince, s.onAC && !s.fullyCharged && (s.batteryCurrentMA ?? 0) < Self.drainCurrentMA, now)
        notChargingSince = since(notChargingSince, s.onAC && !s.isCharging && !s.fullyCharged && !s.heldByChargeLimit && percent < Self.holdPercent, now)
        slowSince = since(slowSince, s.onAC && s.isCharging && percent < Self.slowBelowPercent && (s.batteryWatts ?? .infinity) < Self.slowWatts, now)

        guard s.batteryPresent, s.percent != nil else {
            return Verdict(level: .neutral, title: "No battery found")
        }

        if lasted(fallbackSince, Self.fallbackDelay, now) {
            let watts = s.adapterWatts.map { "\($0) W" } ?? "15 W or less"
            return Verdict(
                level: .problem,
                title: "Charger fell back to basic power (\(watts))",
                detail: "The full-power handshake failed, so the battery barely charges",
                problem: .fallback,
                notificationBody: "The charger is giving only basic USB-C power (\(watts)) instead of its full power, so the battery isn't really charging. Unplug it and plug it back in, or flip the cable."
            )
        }

        if let changes = unstableChangeCount(now) {
            return Verdict(
                level: .problem,
                title: "Charger keeps dropping out",
                detail: "\(changes) connection changes in the last \(Int(Self.changeWindow)) seconds",
                problem: .unstable,
                notificationBody: "The charger connected and dropped out \(changes) times in the last \(Int(Self.changeWindow)) seconds, so the battery is barely charging. Unplug it and plug it back in, or flip the cable."
            )
        }

        if lasted(drainSince, Self.drainDelay, now) {
            let battery = s.batteryWatts.map(signedWatts) ?? "draining"
            if let watts = s.adapterWatts, watts >= Self.fullPowerWatts, s.adapterKind != .usbCBasic {
                return Verdict(
                    level: .warning,
                    title: "Using more power than the charger gives",
                    detail: "Battery \(battery) with a \(watts) W charger"
                )
            }
            return Verdict(
                level: .problem,
                title: "Plugged in but losing charge",
                detail: "Battery \(battery)",
                problem: .draining,
                notificationBody: "The battery is draining even though the charger is connected. Unplug it and plug it back in, or flip the cable."
            )
        }

        guard s.onAC else {
            return Verdict(level: .neutral, title: "On battery")
        }

        if let acSince, now.timeIntervalSince(acSince) < Self.plugInGrace, !s.isCharging, !s.heldByChargeLimit {
            return Verdict(level: .ok, title: "Connecting…")
        }

        if lasted(notChargingSince, Self.notChargingDelay, now) {
            return Verdict(level: .warning, title: "Plugged in but not charging", detail: "Battery at \(percent)%")
        }

        if lasted(slowSince, Self.slowDelay, now) {
            var detail = s.batteryWatts.map { "\(signedWatts($0)) into the battery" } ?? "Little power reaches the battery"
            if let load = s.systemLoadWatts {
                detail += ", laptop uses \(Int(load.rounded())) W"
            }
            return Verdict(level: .warning, title: "Charging slowly", detail: detail)
        }

        if s.fullyCharged {
            return Verdict(level: .ok, title: "Fully charged")
        }
        if s.heldByChargeLimit {
            return Verdict(level: .ok, title: "Charge held at \(percent)% (charge limit)")
        }
        if !s.isCharging {
            return Verdict(level: .ok, title: percent >= Self.holdPercent ? "Charge held at \(percent)%" : "Connected")
        }
        return Verdict(level: .ok, title: "Charging normally")
    }

    private func unstableChangeCount(_ now: Date) -> Int? {
        if connectionChanges.count >= Self.unstableMinChanges,
           let first = connectionChanges.first, let last = connectionChanges.last,
           now.timeIntervalSince(first) >= Self.unstableMinDuration,
           now.timeIntervalSince(last) <= Self.unstableStillGoing {
            return connectionChanges.count
        }
        return nil
    }

    private func since(_ start: Date?, _ condition: Bool, _ now: Date) -> Date? {
        condition ? (start ?? now) : nil
    }

    private func lasted(_ start: Date?, _ duration: TimeInterval, _ now: Date) -> Bool {
        guard let start else { return false }
        return now.timeIntervalSince(start) >= duration
    }
}

func signedWatts(_ watts: Double) -> String {
    let rounded = Int(watts.rounded())
    return rounded > 0 ? "+\(rounded) W" : "\(rounded) W"
}
