import Foundation
import Testing
@testable import ChargeWatch

private let start = Date(timeIntervalSince1970: 1_700_000_000)

private func reading(
    at seconds: TimeInterval,
    onAC: Bool = true,
    family: UInt32? = AdapterKind.familyUSBCPowerDelivery,
    adapterWatts: Int? = 96,
    percent: Int? = 50,
    batteryPresent: Bool = true,
    isCharging: Bool = true,
    fullyCharged: Bool = false,
    currentMA: Int? = 2000,
    notChargingReason: Int? = nil
) -> PowerSnapshot {
    var s = PowerSnapshot()
    s.time = start.addingTimeInterval(seconds)
    s.onAC = onAC
    s.adapterFamily = onAC ? family : nil
    s.adapterWatts = onAC ? adapterWatts : nil
    s.percent = percent
    s.batteryPresent = batteryPresent
    s.isCharging = onAC && isCharging
    s.fullyCharged = fullyCharged
    s.batteryCurrentMA = currentMA
    s.batteryVoltageMV = 12_000
    s.notChargingReason = notChargingReason
    return s
}

@Suite struct ChargeRulesTests {
    @Test func onBatteryIsNeutral() {
        var rules = ChargeRules()
        let v = rules.evaluate(reading(at: 0, onAC: false, currentMA: -800))
        #expect(v.level == .neutral)
        #expect(v.title == "On battery")
        #expect(v.problem == nil)
    }

    @Test func noBatteryIsNeutral() {
        var rules = ChargeRules()
        let v = rules.evaluate(reading(at: 0, percent: nil, batteryPresent: false))
        #expect(v.title == "No battery found")
    }

    @Test func chargingNormally() {
        var rules = ChargeRules()
        let v = rules.evaluate(reading(at: 0))
        #expect(v.level == .ok)
        #expect(v.title == "Charging normally")
    }

    @Test func fullyCharged() {
        var rules = ChargeRules()
        let v = rules.evaluate(reading(at: 0, percent: 100, isCharging: false, fullyCharged: true, currentMA: 0))
        #expect(v.level == .ok)
        #expect(v.title == "Fully charged")
    }

    @Test func basicUSBCBecomesFallbackAfterDelay() {
        var rules = ChargeRules()
        let basic = AdapterKind.familyUSBCTypeC
        #expect(rules.evaluate(reading(at: 0, family: basic, adapterWatts: 15, currentMA: 200)).problem == nil)
        #expect(rules.evaluate(reading(at: 10, family: basic, adapterWatts: 15, currentMA: 200)).problem == nil)
        let v = rules.evaluate(reading(at: ChargeRules.fallbackDelay, family: basic, adapterWatts: 15, currentMA: 200))
        #expect(v.level == .problem)
        #expect(v.problem == .fallback)
        #expect(v.notificationBody != nil)
    }

    @Test func repeatedDropOutsAreUnstable() {
        var rules = ChargeRules()
        var v = rules.evaluate(reading(at: 0))
        for i in 1...8 {
            v = rules.evaluate(reading(at: TimeInterval(i) * 5, onAC: i % 2 == 0))
        }
        #expect(v.level == .problem)
        #expect(v.problem == .unstable)
        #expect(v.detail == "8 connection changes in the last 45 seconds")
    }

    @Test func dropOutsStayVisibleAcrossOneTimerTick() {
        var rules = ChargeRules()
        _ = rules.evaluate(reading(at: 0))
        for i in 1...8 {
            _ = rules.evaluate(reading(at: TimeInterval(i) * 4, onAC: i % 2 == 0))
        }
        #expect(rules.evaluate(reading(at: 32 + 12)).problem == .unstable)
        #expect(rules.evaluate(reading(at: 32 + 16)).problem == nil)
    }

    @Test func drainingOnWeakChargerIsAProblem() {
        var rules = ChargeRules()
        #expect(rules.evaluate(reading(at: 0, adapterWatts: 30, isCharging: false, currentMA: -500)).problem == nil)
        let v = rules.evaluate(reading(at: ChargeRules.drainDelay, adapterWatts: 30, isCharging: false, currentMA: -500))
        #expect(v.level == .problem)
        #expect(v.problem == .draining)
        #expect(v.detail == "Battery -6 W")
    }

    @Test func drainingOnStrongChargerIsOnlyAWarning() {
        var rules = ChargeRules()
        _ = rules.evaluate(reading(at: 0, adapterWatts: 96, isCharging: false, currentMA: -500))
        let v = rules.evaluate(reading(at: ChargeRules.drainDelay, adapterWatts: 96, isCharging: false, currentMA: -500))
        #expect(v.level == .warning)
        #expect(v.title == "Using more power than the charger gives")
        #expect(v.problem == nil)
    }

    @Test func notChargingBelowHoldPercentWarnsAfterDelay() {
        var rules = ChargeRules()
        #expect(rules.evaluate(reading(at: 0, isCharging: false, currentMA: 0)).title == "Connected")
        let v = rules.evaluate(reading(at: ChargeRules.notChargingDelay, isCharging: false, currentMA: 0))
        #expect(v.level == .warning)
        #expect(v.title == "Plugged in but not charging")
    }

    @Test func notChargingAtHoldPercentIsNormal() {
        var rules = ChargeRules()
        _ = rules.evaluate(reading(at: 0, percent: 80, isCharging: false, currentMA: 0))
        let v = rules.evaluate(reading(at: ChargeRules.notChargingDelay, percent: 80, isCharging: false, currentMA: 0))
        #expect(v.level == .ok)
        #expect(v.title == "Charge held at 80%")
    }

    @Test func chargeLimitHoldIsNormalAtAnyPercent() {
        var rules = ChargeRules()
        let flag = PowerSnapshot.chargeLimitHoldFlag
        _ = rules.evaluate(reading(at: 0, percent: 50, isCharging: false, currentMA: 0, notChargingReason: flag))
        let v = rules.evaluate(reading(at: ChargeRules.notChargingDelay, percent: 50, isCharging: false, currentMA: 0, notChargingReason: flag))
        #expect(v.level == .ok)
        #expect(v.title == "Charge held at 50% (charge limit)")
    }

    @Test func slowChargingWarnsAfterDelay() {
        var rules = ChargeRules()
        #expect(rules.evaluate(reading(at: 0, currentMA: 500)).level == .ok)
        let v = rules.evaluate(reading(at: ChargeRules.slowDelay, currentMA: 500))
        #expect(v.level == .warning)
        #expect(v.title == "Charging slowly")
        #expect(v.detail == "+6 W into the battery")
    }

    @Test func plugInGraceThenConnected() {
        var rules = ChargeRules()
        _ = rules.evaluate(reading(at: 0, onAC: false, currentMA: -800))
        #expect(rules.evaluate(reading(at: 1, isCharging: false, currentMA: 0)).title == "Connecting…")
        #expect(rules.evaluate(reading(at: 1 + ChargeRules.plugInGrace, isCharging: false, currentMA: 0)).title == "Connected")
    }

    @Test func alreadyPluggedInAtLaunchSkipsGrace() {
        var rules = ChargeRules()
        #expect(rules.evaluate(reading(at: 0, isCharging: false, currentMA: 0)).title == "Connected")
    }

    @Test func longGapBetweenReadingsRestartsTheClocks() {
        var rules = ChargeRules()
        _ = rules.evaluate(reading(at: 0, adapterWatts: 30, isCharging: false, currentMA: -500))
        _ = rules.evaluate(reading(at: 30, adapterWatts: 30, isCharging: false, currentMA: -500))
        let afterSleep = 30 + ChargeRules.readingGap + 1
        #expect(rules.evaluate(reading(at: afterSleep, adapterWatts: 30, isCharging: false, currentMA: -500)).problem == nil)
        #expect(rules.connectionChanges.isEmpty)
        let v = rules.evaluate(reading(at: afterSleep + ChargeRules.drainDelay, adapterWatts: 30, isCharging: false, currentMA: -500))
        #expect(v.problem == .draining)
    }
}
