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

    public static func isWithinActiveWindow(
        policy: AutoDragPolicy,
        timeZone: TimeZone,
        now: Date = Date()
    ) -> Bool {
        if !policy.onlyRunDuringActiveHours {
            return true
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.weekday, .hour], from: now)
        let weekday = comps.weekday ?? 2
        if policy.allowWeekendsAnytime && (weekday == 1 || weekday == 7) {
            return true
        }
        let hour = comps.hour ?? 12
        let start = min(23, max(0, policy.activeStartHour))
        let end = min(23, max(0, policy.activeEndHour))
        if start == end {
            return true
        }
        if start < end {
            return hour >= start && hour < end
        }
        // Overnight wrap (e.g., 22 -> 8)
        return hour >= start || hour < end
    }

    public static func minutesRemainingInActiveWindow(
        policy: AutoDragPolicy,
        timeZone: TimeZone,
        now: Date = Date()
    ) -> Int? {
        guard policy.onlyRunDuringActiveHours else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        let weekday = comps.weekday ?? 2
        if policy.allowWeekendsAnytime && (weekday == 1 || weekday == 7) {
            return nil
        }
        let start = min(23, max(0, policy.activeStartHour))
        let end = min(23, max(0, policy.activeEndHour))
        if start == end { return nil }
        guard isWithinActiveWindow(policy: policy, timeZone: timeZone, now: now) else { return nil }

        let currentHour = comps.hour ?? 0
        let currentMinute = comps.minute ?? 0
        let currentTotal = currentHour * 60 + currentMinute
        let endTotal = end * 60
        if start < end {
            return max(0, endTotal - currentTotal)
        }
        if currentHour >= start {
            return max(0, (24 * 60 - currentTotal) + endTotal)
        }
        return max(0, endTotal - currentTotal)
    }

    public static func assessRunway(
        reason: PaceReason,
        providerConfig: ProviderConfig,
        usage: UsageSnapshot,
        activeCapPct: Double,
        policy: AutoDragPolicy,
        timeZone: TimeZone,
        now: Date = Date()
    ) -> (mode: RunwayMode, reason: String?) {
        guard reason != .overrideActive else {
            return (.normal, nil)
        }
        let weeklyHeadroom = max(0.0, activeCapPct - usage.burnPct)
        let fiveHourHeadroom = usage.fiveHourBurnPct.map { max(0.0, policy.maxFiveHourBurnPct - $0) } ?? 100.0
        let paceHeadroom: Double
        if providerConfig.runOnlyWhenUnderPace && reason != .endOfWeekSweep {
            paceHeadroom = max(0.0, (usage.elapsedPct + providerConfig.paceSlackPct) - usage.burnPct)
        } else {
            paceHeadroom = 100.0
        }
        let activeWindowMinutesLeft = minutesRemainingInActiveWindow(policy: policy, timeZone: timeZone, now: now)
        let hoursToReset = usage.resetsAt.map { max(0.0, $0.timeIntervalSince(now) / 3600.0) }

        if weeklyHeadroom <= 10.0 {
            return (.wrapUp, "\(Int(ceil(weeklyHeadroom)))% weekly runway")
        }
        if fiveHourHeadroom <= 15.0 {
            return (.wrapUp, "\(Int(ceil(fiveHourHeadroom)))% 5h runway")
        }
        if paceHeadroom <= 5.0 {
            return (.wrapUp, "near weekly pace")
        }
        if let mins = activeWindowMinutesLeft, mins <= 90 {
            return (.wrapUp, "\(mins)m left in schedule")
        }
        if let hrs = hoursToReset, hrs <= 6.0 {
            return (.wrapUp, "\(max(1, Int(ceil(hrs))))h to reset")
        }

        if weeklyHeadroom <= 18.0 {
            return (.taper, "\(Int(round(weeklyHeadroom)))% weekly runway")
        }
        if fiveHourHeadroom <= 28.0 {
            return (.taper, "\(Int(round(fiveHourHeadroom)))% 5h runway")
        }
        if paceHeadroom <= 12.0 {
            return (.taper, "approaching pace")
        }
        if let mins = activeWindowMinutesLeft, mins <= 180 {
            return (.taper, "\(max(1, mins / 60))h left in schedule")
        }
        return (.normal, nil)
    }

    public static func isInEndOfWeekSweep(
        policy: AutoDragPolicy,
        usage: UsageSnapshot,
        now: Date = Date()
    ) -> Bool {
        guard policy.endOfWeekSweepEnabled,
              let resetsAt = usage.resetsAt else {
            return false
        }
        let hoursRemaining = resetsAt.timeIntervalSince(now) / 3600.0
        guard hoursRemaining > 0, hoursRemaining <= Double(policy.endOfWeekSweepHours) else {
            return false
        }
        return usage.burnPct < policy.endOfWeekMaxBurnPct
    }

    public static func isBlockedByFreePlan(
        providerConfig: ProviderConfig,
        usage: UsageSnapshot
    ) -> Bool {
        guard usage.isFreePlan else { return false }
        if providerConfig.allowFreePlan { return false }
        if providerConfig.useCreditsOverPlanLimits && usage.hasCredits && !usage.creditsExhausted { return false }
        return true
    }

    public static func evaluate(
        masterEnabled: Bool,
        providerConfig: ProviderConfig,
        usage: UsageSnapshot,
        now: Date = Date(),
        policy: AutoDragPolicy = AutoDragPolicy.forPreset(.steadyPace),
        timeZone: TimeZone = .current,
        onACPower: Bool = true,
        inFailureBackoff: Bool = false,
        closeOutRequested: Bool = false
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

        if providerConfig.useCreditsOverPlanLimits && usage.creditsExhausted {
            return PaceDecision(
                canRun: false,
                reason: .creditsExhausted,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: overrideActive
            )
        }

        if isBlockedByFreePlan(providerConfig: providerConfig, usage: usage) {
            return PaceDecision(
                canRun: false,
                reason: .freePlanBlocked,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: overrideActive
            )
        }

        if inFailureBackoff {
            return PaceDecision(
                canRun: false,
                reason: .failureBackoff,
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
                overrideActive: true,
                runwayMode: closeOutRequested ? .wrapUp : .normal,
                runwayReason: closeOutRequested ? "manual close-out" : nil
            )
        }

        if policy.requireACPower && !onACPower {
            return PaceDecision(
                canRun: false,
                reason: .onBatteryPower,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: false
            )
        }

        if !closeOutRequested && policy.onlyRunDuringActiveHours && !isWithinActiveWindow(policy: policy, timeZone: timeZone, now: now) {
            return PaceDecision(
                canRun: false,
                reason: .outsideActiveHours,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: false
            )
        }

        if providerConfig.useCreditsOverPlanLimits && usage.isCreditBurnTracking && usage.hasCredits && !usage.creditsExhausted {
            return PaceDecision(
                canRun: true,
                reason: .usingCredits,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: 100.0,
                overrideActive: false,
                runwayMode: closeOutRequested ? .wrapUp : .normal,
                runwayReason: closeOutRequested ? "manual close-out" : nil
            )
        }

        if let fiveHour = usage.fiveHourBurnPct, fiveHour >= policy.maxFiveHourBurnPct {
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

        let inSweep = isInEndOfWeekSweep(policy: policy, usage: usage, now: now)
        if closeOutRequested {
            let effectiveCap = inSweep ? policy.endOfWeekMaxBurnPct : reserveCap
            if usage.burnPct >= effectiveCap {
                return PaceDecision(
                    canRun: false,
                    reason: .reserveCapReached,
                    burnPct: usage.burnPct,
                    elapsedPct: usage.elapsedPct,
                    deltaPct: delta,
                    reserveCapPct: effectiveCap,
                    overrideActive: false
                )
            }
            let closeReason: PaceReason = inSweep
                ? .endOfWeekSweep
                : (providerConfig.runOnlyWhenUnderPace ? .underWeeklyPace : .freeRunAllowed)
            return PaceDecision(
                canRun: true,
                reason: closeReason,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: effectiveCap,
                overrideActive: false,
                runwayMode: .wrapUp,
                runwayReason: "manual close-out"
            )
        }

        if inSweep {
            let runway = assessRunway(
                reason: .endOfWeekSweep,
                providerConfig: providerConfig,
                usage: usage,
                activeCapPct: policy.endOfWeekMaxBurnPct,
                policy: policy,
                timeZone: timeZone,
                now: now
            )
            return PaceDecision(
                canRun: true,
                reason: .endOfWeekSweep,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: policy.endOfWeekMaxBurnPct,
                overrideActive: false,
                runwayMode: runway.mode,
                runwayReason: runway.reason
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
            let runway = assessRunway(
                reason: .freeRunAllowed,
                providerConfig: providerConfig,
                usage: usage,
                activeCapPct: reserveCap,
                policy: policy,
                timeZone: timeZone,
                now: now
            )
            return PaceDecision(
                canRun: true,
                reason: .freeRunAllowed,
                burnPct: usage.burnPct,
                elapsedPct: usage.elapsedPct,
                deltaPct: delta,
                reserveCapPct: reserveCap,
                overrideActive: false,
                runwayMode: runway.mode,
                runwayReason: runway.reason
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

        let runway = assessRunway(
            reason: .underWeeklyPace,
            providerConfig: providerConfig,
            usage: usage,
            activeCapPct: reserveCap,
            policy: policy,
            timeZone: timeZone,
            now: now
        )
        return PaceDecision(
            canRun: true,
            reason: .underWeeklyPace,
            burnPct: usage.burnPct,
            elapsedPct: usage.elapsedPct,
            deltaPct: delta,
            reserveCapPct: reserveCap,
            overrideActive: false,
            runwayMode: runway.mode,
            runwayReason: runway.reason
        )
    }
}
