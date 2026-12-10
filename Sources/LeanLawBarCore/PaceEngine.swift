import Foundation

public struct WeekWindow: Equatable, Sendable {
    public let weekStart: Date
    public let weekEnd: Date
    public let weekID: String
    public let elapsedPct: Double
}

public enum PaceEngine {
    public static let weekSeconds: TimeInterval = 7 * 24 * 60 * 60

    public static func weekWindow(
        resetWeekday: Weekday,
        resetHour: Int,
        timeZone: TimeZone,
        now: Date = Date()
    ) -> WeekWindow {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let hour = min(23, max(0, resetHour))
        let nowComponents = calendar.dateComponents([.year, .month, .day, .weekday], from: now)
        let currentWeekday = nowComponents.weekday ?? 2
        let targetWeekday = resetWeekday.calendarWeekday
        let daysSince = (currentWeekday - targetWeekday + 7) % 7

        var startOfToday = calendar.dateComponents([.year, .month, .day], from: now)
        startOfToday.hour = hour
        startOfToday.minute = 0
        startOfToday.second = 0

        let todayAtReset = calendar.date(from: startOfToday) ?? now
        var candidate = calendar.date(byAdding: .day, value: -daysSince, to: todayAtReset) ?? todayAtReset
        if candidate > now {
            candidate = calendar.date(byAdding: .day, value: -7, to: candidate) ?? candidate
        }

        let weekEnd = calendar.date(byAdding: .day, value: 7, to: candidate) ?? candidate.addingTimeInterval(weekSeconds)
        let total = max(1.0, weekEnd.timeIntervalSince(candidate))
        let elapsed = max(0.0, min(total, now.timeIntervalSince(candidate)))
        let elapsedPct = (elapsed / total) * 100.0

        let fmt = DateFormatter()
        fmt.calendar = calendar
        fmt.timeZone = timeZone
        fmt.dateFormat = "yyyy-MM-dd"
        let weekID = fmt.string(from: candidate)

        return WeekWindow(
            weekStart: candidate,
            weekEnd: weekEnd,
            weekID: weekID,
            elapsedPct: (elapsedPct * 100.0).rounded() / 100.0
        )
    }

    public static func elapsedPercent(
        resetsAt: Date,
        windowSeconds: TimeInterval = weekSeconds,
        now: Date = Date()
    ) -> Double {
        let total = max(1.0, windowSeconds)
        let remaining = resetsAt.timeIntervalSince(now)
        if remaining <= 0 {
            return 100.0
        }
        let elapsed = max(0.0, total - remaining)
        let pct = min(100.0, max(0.0, (elapsed / total) * 100.0))
        return (pct * 100.0).rounded() / 100.0
    }

    public static func evaluate(
        masterEnabled: Bool,
        providerConfig: ProviderConfig,
        usage: UsageSnapshot,
        now: Date = Date()
    ) -> PaceDecision {
        let reserveCap = max(0.0, 100.0 - providerConfig.reserveHeadroomPct)
        let delta = ((usage.burnPct - usage.elapsedPct) * 100.0).rounded() / 100.0
        let overrideActive = providerConfig.overrideState.isActive(at: now)

        if !masterEnabled {
            return PaceDecision(
                canRun: false,
                reason: .masterPaused,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: overrideActive
            )
        }

        if !providerConfig.enabled {
            return PaceDecision(
                canRun: false,
                reason: .providerDisabled,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: overrideActive
            )
        }

        if overrideActive {
            return PaceDecision(
                canRun: true,
                reason: .overrideActive,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: true
            )
        }

        if let fiveHour = usage.fiveHourBurnPct, fiveHour >= 92.0 {
            return PaceDecision(
                canRun: false,
                reason: .fiveHourWindowHot,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: false
            )
        }

        if usage.burnPct >= reserveCap {
            return PaceDecision(
                canRun: false,
                reason: .reserveCapReached,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: false
            )
        }

        if !providerConfig.runOnlyWhenUnderPace {
            return PaceDecision(
                canRun: true,
                reason: .freeRunAllowed,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: false
            )
        }

        if usage.burnPct > (usage.elapsedPct + providerConfig.paceSlackPct) {
            return PaceDecision(
                canRun: false,
                reason: .aheadOfWeeklyPace,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: false
            )
        }

        return PaceDecision(
            canRun: true,
            reason: .underWeeklyPace,
            burnPct: usage.burnPct,
            elapsedPct: usage.elapsedPct,
            deltaPct: delta,
            reserveCapPct: reserveCap,
            overrideActive: false
        )
    }
}
