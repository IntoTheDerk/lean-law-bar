import Foundation

public struct HostLoadSnapshot: Equatable, Sendable {
    public var loadAvg1m: Double
    public var logicalCores: Int
    public var physicalMemoryGB: Double

    public init(
        loadAvg1m: Double,
        logicalCores: Int,
        physicalMemoryGB: Double
    ) {
        self.loadAvg1m = max(0.0, loadAvg1m)
        self.logicalCores = max(1, logicalCores)
        self.physicalMemoryGB = max(1.0, physicalMemoryGB)
    }

    public var softLoadLimit: Double {
        max(4.0, Double(logicalCores) * 0.85)
    }
}

public struct ActiveRunDescriptor: Equatable, Sendable {
    public var id: UUID
    public var provider: ProviderID
    public var startedAt: Date

    public init(id: UUID, provider: ProviderID, startedAt: Date) {
        self.id = id
        self.provider = provider
        self.startedAt = startedAt
    }
}

public struct ProviderConcurrencyTarget: Equatable, Sendable {
    public var provider: ProviderID
    public var configuredMax: Int
    public var effectiveTarget: Int
    public var activeCount: Int
    public var drainingCount: Int
    public var reason: String

    public init(
        provider: ProviderID,
        configuredMax: Int,
        effectiveTarget: Int,
        activeCount: Int,
        drainingCount: Int,
        reason: String
    ) {
        self.provider = provider
        self.configuredMax = configuredMax
        self.effectiveTarget = effectiveTarget
        self.activeCount = activeCount
        self.drainingCount = drainingCount
        self.reason = reason
    }
}

public struct ConcurrencyPlan: Equatable, Sendable {
    public var configuredGlobalMax: Int
    public var effectiveGlobalTarget: Int
    public var activeCount: Int
    public var hostThrottled: Bool
    public var hostLoadReason: String?
    public var providerTargets: [ProviderID: ProviderConcurrencyTarget]
    public var drainingRunIDs: Set<UUID>

    public init(
        configuredGlobalMax: Int,
        effectiveGlobalTarget: Int,
        activeCount: Int,
        hostThrottled: Bool,
        hostLoadReason: String?,
        providerTargets: [ProviderID: ProviderConcurrencyTarget],
        drainingRunIDs: Set<UUID>
    ) {
        self.configuredGlobalMax = configuredGlobalMax
        self.effectiveGlobalTarget = effectiveGlobalTarget
        self.activeCount = activeCount
        self.hostThrottled = hostThrottled
        self.hostLoadReason = hostLoadReason
        self.providerTargets = providerTargets
        self.drainingRunIDs = drainingRunIDs
    }

    public var isDraining: Bool {
        !drainingRunIDs.isEmpty
    }

    public var excessCount: Int {
        drainingRunIDs.count
    }
}

public enum ConcurrencyGovernor {
    /// Computes effective worker slots for one provider so spare quota is maximized safely under caps.
    public static func effectiveProviderTarget(
        provider: ProviderID,
        providerConfig: ProviderConfig,
        usage: UsageSnapshot?,
        decision: PaceDecision?,
        policy: AutoDragPolicy,
        autoScaleEnabled: Bool,
        now: Date = Date()
    ) -> (target: Int, reason: String) {
        let maxSlots = min(8, max(1, providerConfig.maxConcurrentRuns))

        guard let decision else {
            return (0, "Checking...")
        }
        guard decision.canRun else {
            return (0, decision.reason.displayLabel)
        }
        guard autoScaleEnabled else {
            return (maxSlots, "Manual \(maxSlots)")
        }

        let snap = usage ?? UsageSnapshot(
            provider: provider,
            burnPct: 0,
            elapsedPct: 0,
            source: .unavailable,
            detailLine: ""
        )

        let cap = (decision.reason == .endOfWeekSweep)
            ? policy.endOfWeekMaxBurnPct
            : max(0.0, 100.0 - providerConfig.reserveHeadroomPct)
        let weeklyRemaining = max(0.0, cap - snap.burnPct)
        let fiveHourHeadroom = snap.fiveHourBurnPct.map { max(0.0, policy.maxFiveHourBurnPct - $0) } ?? 100.0
        let behindPace = max(0.0, snap.elapsedPct - snap.burnPct)
        let hoursToReset = snap.resetsAt.map { max(0.5, $0.timeIntervalSince(now) / 3600.0) }
            ?? max(1.0, (1.0 - snap.elapsedPct / 100.0) * 168.0)

        let safetyCap: Int
        var safetyNote: String?
        if decision.reason == .overrideActive {
            safetyCap = maxSlots
            safetyNote = nil
        } else if fiveHourHeadroom < 15.0 {
            safetyCap = 1
            safetyNote = "5h warm"
        } else if weeklyRemaining < 8.0 {
            safetyCap = 1
            safetyNote = "near cap"
        } else if fiveHourHeadroom < 28.0 {
            safetyCap = min(maxSlots, 2)
            safetyNote = "5h warm"
        } else if weeklyRemaining < 16.0 {
            safetyCap = min(maxSlots, 2)
            safetyNote = "near cap"
        } else {
            safetyCap = maxSlots
            safetyNote = nil
        }

        if decision.reason == .overrideActive {
            return (maxSlots, "Override \(maxSlots)/\(maxSlots)")
        }

        if decision.reason == .endOfWeekSweep {
            let urgency = Int(ceil((weeklyRemaining / hoursToReset) / 1.5))
            let raw = (weeklyRemaining >= 20.0 && hoursToReset <= 18.0)
                ? maxSlots
                : min(maxSlots, max(2, urgency))
            let target = max(1, min(raw, safetyCap))
            let suffix = (target < raw && safetyNote != nil) ? " (\(safetyNote!))" : " (sweep)"
            return (target, "Auto \(target)/\(maxSlots)\(suffix)")
        }

        let raw: Int
        if behindPace >= 35.0 || (!providerConfig.runOnlyWhenUnderPace && weeklyRemaining >= 40.0) {
            raw = maxSlots
        } else if behindPace >= 20.0 {
            raw = min(maxSlots, max(2, Int(ceil(Double(maxSlots) * 0.75))))
        } else if behindPace >= 8.0 {
            raw = min(maxSlots, max(2, Int(ceil(Double(maxSlots) * 0.50))))
        } else {
            raw = 1
        }

        let target = max(1, min(raw, safetyCap))
        if target < raw, let safetyNote {
            return (target, "Auto \(target)/\(maxSlots) (\(safetyNote))")
        }
        return (target, "Auto \(target)/\(maxSlots) (\(Int(round(behindPace)))% spare)")
    }

    /// Deterministically marks newest excess runs draining while preserving oldest in-flight runs.
    public static func computeDrainingRunIDs(
        activeRuns: [ActiveRunDescriptor],
        globalCap: Int,
        providerCaps: [ProviderID: Int]
    ) -> Set<UUID> {
        let sortedOldestFirst = activeRuns.sorted {
            if $0.startedAt != $1.startedAt {
                return $0.startedAt < $1.startedAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }

        var draining = Set<UUID>()

        // Pass 1: per-provider cap reduction keeps oldest runs per provider
        for provider in ProviderID.allCases {
            let runs = sortedOldestFirst.filter { $0.provider == provider }
            let cap = max(0, providerCaps[provider] ?? 0)
            if runs.count > cap {
                let excess = runs.count - cap
                for run in runs.suffix(excess) {
                    draining.insert(run.id)
                }
            }
        }

        // Pass 2: global cap reduction trims newest remaining non-draining runs
        let remaining = sortedOldestFirst.filter { !draining.contains($0.id) }
        let clampedGlobal = max(0, globalCap)
        if remaining.count > clampedGlobal {
            let excess = remaining.count - clampedGlobal
            for run in remaining.suffix(excess) {
                draining.insert(run.id)
            }
        }

        return draining
    }

    public static func evaluate(
        config: AppConfig,
        usageSnapshots: [ProviderID: UsageSnapshot],
        paceDecisions: [ProviderID: PaceDecision],
        hostMetrics: HostLoadSnapshot,
        activeRuns: [ActiveRunDescriptor],
        now: Date = Date()
    ) -> ConcurrencyPlan {
        var perProviderTargets: [ProviderID: (target: Int, reason: String)] = [:]
        var providerCaps: [ProviderID: Int] = [:]

        for provider in ProviderID.allCases {
            let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            let res = effectiveProviderTarget(
                provider: provider,
                providerConfig: pcfg,
                usage: usageSnapshots[provider],
                decision: paceDecisions[provider],
                policy: config.autoDragPolicy,
                autoScaleEnabled: config.autoScaleConcurrency,
                now: now
            )
            perProviderTargets[provider] = res
            providerCaps[provider] = config.masterEnabled ? res.target : 0
        }

        let hostThrottled = config.hostLoadGuardEnabled && hostMetrics.loadAvg1m >= hostMetrics.softLoadLimit
        let hostLoadReason: String? = hostThrottled
            ? String(format: "Load %.1f >= %.1f soft cap (%d cores)", hostMetrics.loadAvg1m, hostMetrics.softLoadLimit, hostMetrics.logicalCores)
            : nil

        let sumProviderTargets = perProviderTargets.values.reduce(0) { $0 + $1.target }
        let effectiveGlobalTarget = config.masterEnabled
            ? min(config.maxConcurrentProviders, sumProviderTargets)
            : 0

        let draining = computeDrainingRunIDs(
            activeRuns: activeRuns,
            globalCap: config.masterEnabled ? config.maxConcurrentProviders : 0,
            providerCaps: providerCaps
        )

        var targetsMap: [ProviderID: ProviderConcurrencyTarget] = [:]
        for provider in ProviderID.allCases {
            let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            let activeForProvider = activeRuns.count { $0.provider == provider }
            let drainingForProvider = activeRuns.count { $0.provider == provider && draining.contains($0.id) }
            let computed = perProviderTargets[provider] ?? (0, "Paused")
            targetsMap[provider] = ProviderConcurrencyTarget(
                provider: provider,
                configuredMax: pcfg.maxConcurrentRuns,
                effectiveTarget: config.masterEnabled ? computed.target : 0,
                activeCount: activeForProvider,
                drainingCount: drainingForProvider,
                reason: computed.reason
            )
        }

        return ConcurrencyPlan(
            configuredGlobalMax: config.maxConcurrentProviders,
            effectiveGlobalTarget: effectiveGlobalTarget,
            activeCount: activeRuns.count,
            hostThrottled: hostThrottled,
            hostLoadReason: hostLoadReason,
            providerTargets: targetsMap,
            drainingRunIDs: draining
        )
    }

    public static func planLaunches(
        plan: ConcurrencyPlan,
        pendingStartsByProvider: [ProviderID: Int],
        cooldownReadyProviders: Set<ProviderID>
    ) -> [ProviderID: Int] {
        guard !plan.hostThrottled else { return [:] }
        guard plan.effectiveGlobalTarget > 0 else { return [:] }

        let totalPending = pendingStartsByProvider.values.reduce(0, +)
        var currentBusy = plan.activeCount + totalPending
        guard currentBusy < plan.effectiveGlobalTarget else { return [:] }

        var planned: [ProviderID: Int] = [:]
        var madeProgress = true

        while currentBusy < plan.effectiveGlobalTarget && madeProgress {
            madeProgress = false
            for provider in ProviderID.allCases {
                guard currentBusy < plan.effectiveGlobalTarget else { break }
                guard let pTarget = plan.providerTargets[provider], pTarget.effectiveTarget > 0 else { continue }
                let occupied = pTarget.activeCount + (pendingStartsByProvider[provider] ?? 0) + (planned[provider] ?? 0)
                guard occupied < pTarget.effectiveTarget else { continue }
                if occupied == 0 && !cooldownReadyProviders.contains(provider) {
                    continue
                }
                planned[provider, default: 0] += 1
                currentBusy += 1
                madeProgress = true
            }
        }

        return planned
    }
}
