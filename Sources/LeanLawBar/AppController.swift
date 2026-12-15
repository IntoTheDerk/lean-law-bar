import AppKit
import Foundation
import LeanLawBarCore
import SwiftUI

@MainActor
final class AppController: ObservableObject {
    @Published var config: AppConfig
    @Published var usageSnapshots: [ProviderID: UsageSnapshot] = [:]
    @Published var paceDecisions: [ProviderID: PaceDecision] = [:]
    @Published var setupChecks: [SetupCheckItem] = []
    @Published var claudeBurnStatus: ClaudeBurnStatus?
    @Published var blocks: [RulesBlock] = []
    @Published var openClaims: [GitHubClaimInfo] = []
    @Published var openPRs: [GitHubPRInfo] = []
    @Published var openFindings: [SiteFindingItem] = []
    @Published var judgementQueue: [JudgementQueueItem] = []
    @Published var siteData: SiteDataSnapshot?
    @Published var myMergedPRs: [CompletedPRInfo] = []
    @Published var myClosedClaims: [CompletedClaimInfo] = []
    @Published var localWorktrees: [LocalWorktreeProgress] = []
    @Published var githubLogin: String?
    @Published var hasFork: Bool = false
    @Published var githubError: String?
    @Published var activeRuns: [UUID: ActiveRunState] = [:]
    @Published var runHistory: [RunLogEntry] = []
    @Published var launchAtLogin: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var isCloseOutModeActive: Bool = false
    @Published var isSettingUpRepo: Bool = false
    @Published var setupProgressMessage: String?
    @Published var hubTakeoverNotice: String?
    @Published var lastErrorMessage: String?
    @Published var lastRefreshAt: Date?
    @Published var discoveredAgyModels: [ModelCatalogEntry] = []
    @Published var discoveredCodexModels: [ModelCatalogEntry] = []
    @Published var onACPower: Bool = PowerMonitor.isOnACPower()
    @Published var hostMetrics: HostLoadSnapshot = HostMonitor.sample()
    @Published var concurrencyPlan: ConcurrencyPlan = ConcurrencyPlan(
        configuredGlobalMax: 1,
        effectiveGlobalTarget: 0,
        activeCount: 0,
        hostThrottleLevel: .none,
        hostLoadReason: nil,
        autoTrimRecommended: false,
        providerTargets: [:],
        drainingRunIDs: []
    )
    @Published var hubAudit: HubAuditReport = HubAuditReport(items: [], burnHasWorkToAdopt: false, claudeBridgeFresh: false)
    @Published var installedBuild: InstalledBuildInfo
    @Published var updateState: AppUpdateState = .idle
    @Published var dismissedUpdateSHA: String?

    private let configStore: ConfigStore
    private let promptStore: PromptStore
    private let launchAgentManager: LaunchAgentManager
    private var processHandles: [UUID: ActiveProcessHandle] = [:]
    private var pendingStartsByProvider: [ProviderID: Int] = [:]
    private var activeWorktreePathsByRun: [UUID: String] = [:]
    private var inFlightReservedBlockIDs: Set<String> = []
    private var inFlightClaimRunIDs: Set<UUID> = []
    private var hasLoadedOpenPRsOnce = false
    private var hasLoadedGitHubIssuesOnce = false
    private var checkpointRequestedRunIDs: Set<UUID> = []
    private var lastAutoRunAttempt: [ProviderID: Date] = [:]
    private var consecutiveFailures: [ProviderID: Int] = [:]
    private var failureBackoffUntil: [ProviderID: Date] = [:]
    private var lastRepoMaintenanceAt: Date?
    private var lastGitHubRefreshAt: Date?
    private var activeGitHubRefreshTask: Task<Void, Never>?
    private var lastUpdateCheckAt: Date?
    private var lastDisabledTelemetryScanAt: Date?
    private var openIssueNumbers: Set<Int> = []
    private var openIssuesComplete: Bool = false
    private var cachedGitHubOpenFindings: [SiteFindingItem] = []
    private var recentDraftPromotionCooldown: [Int: Date] = [:]
    private var recentFindingAttemptCooldown: [Int: Date] = [:]
    private var selectorVersion: Int = 0
    private var cachedSelectorVersion: Int = -1
    private var cachedNextAssignments: [ProviderID: WorkAssignment] = [:]
    private var cachedSuggestedQueue: [RulesBlock] = []
    private var lastStreamUIUpdateAt: [UUID: Date] = [:]
    private var consecutiveCriticalMemoryTicks: Int = 0
    private var telemetryTimer: Timer?
    private var githubTimer: Timer?
    private var hostMonitorTimer: Timer?

    init(
        configStore: ConfigStore = ConfigStore(),
        launchAgentManager: LaunchAgentManager = LaunchAgentManager(),
        skipBackgroundRefresh: Bool = false
    ) {
        self.configStore = configStore
        self.promptStore = PromptStore(promptsDirectory: configStore.promptsDirectory)
        self.launchAgentManager = launchAgentManager
        self.config = (try? configStore.loadConfig()) ?? AppConfig.default()
        self.runHistory = (try? configStore.loadHistory()) ?? []
        self.launchAtLogin = launchAgentManager.isInstalled()
        HostMonitor.primeBaseline()
        self.installedBuild = GitUpdater.readInstalledBuildInfo(
            infoDictionary: Bundle.main.infoDictionary,
            bundleURL: Bundle.main.bundleURL
        )

        // Seed placeholder telemetry immediately so UI never flashes empty
        let tz = TimeZone(identifier: config.timezoneIdentifier) ?? .current
        for provider in ProviderID.allCases {
            let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            let win = PaceEngine.weekWindow(resetWeekday: pcfg.resetWeekday, resetHour: pcfg.resetHour, timeZone: tz)
            let snap = UsageSnapshot(
                provider: provider,
                burnPct: 0,
                elapsedPct: win.elapsedPct,
                resetsAt: win.weekEnd,
                source: .unavailable,
                detailLine: "Checking...",
                measuredAt: Date()
            )
            usageSnapshots[provider] = snap
            paceDecisions[provider] = PaceEngine.evaluate(masterEnabled: config.masterEnabled, providerConfig: pcfg, usage: snap)
        }
        recomputeConcurrencyPlan()

        if !skipBackgroundRefresh {
            reloadMergedBlocks()
            self.judgementQueue = SiteDataParser.loadLocalJudgementQueue(fromRepoDirectory: config.repoDirectory)

            startTimers()
            Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                await self.sampleHostAndMonitor()
            }
            Task {
                await refreshAll()
                await evaluateScheduleIfEnabled()
            }
            if config.updateConfig.autoCheckEnabled {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    await self?.checkForUpdates(manual: false)
                }
            }
        }
    }

    var hasPendingUpdate: Bool {
        switch updateState {
        case .available(let target):
            return dismissedUpdateSHA != target.commitSHA
        case .readyToInstall, .waitingForIdle:
            return true
        case .idle, .checking, .upToDate, .building, .installing, .failed:
            return false
        }
    }

    var shouldShowUpdateBanner: Bool {
        switch updateState {
        case .available(let target):
            return dismissedUpdateSHA != target.commitSHA
        case .building, .readyToInstall, .waitingForIdle, .installing:
            return true
        case .idle, .checking, .upToDate, .failed:
            return false
        }
    }

    var targetAppBundlePath: String {
        if let bundlePath = installedBuild.bundlePath {
            let parentPath = URL(fileURLWithPath: bundlePath).deletingLastPathComponent().path
            if FileManager.default.isWritableFile(atPath: parentPath) {
                return bundlePath
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/LeanLawBar.app", isDirectory: true)
            .path
    }

    var updaterLogURL: URL {
        configStore.logsDirectory.appendingPathComponent("updater.log", isDirectory: false)
    }

    var myOpenClaims: [GitHubClaimInfo] {
        guard let login = githubLogin?.lowercased() else { return [] }
        return openClaims.filter { $0.authorLogin.lowercased() == login }
    }

    var myOpenPRs: [GitHubPRInfo] {
        guard let login = githubLogin?.lowercased() else { return [] }
        return openPRs.filter { $0.authorLogin.lowercased() == login }
    }

    var activitySummary: ActivitySummary {
        ActivityAggregator.summarize(
            activeRunBlockIDs: Set(activeRuns.values.map(\.assignment.blockID)),
            myOpenClaims: myOpenClaims,
            myOpenPRs: myOpenPRs,
            localWorktrees: localWorktrees,
            myMergedPRs: myMergedPRs,
            myClosedClaims: myClosedClaims,
            runHistory: runHistory,
            blocks: blocks,
            githubLogin: githubLogin
        )
    }

    var hasIncompleteSetupChecks: Bool {
        setupChecks.contains { !$0.ready }
    }

    var idleStatusExplanation: String? {
        guard config.masterEnabled, activeRuns.isEmpty else { return nil }
        if isCloseOutModeActive {
            if totalPendingStarts > 0 {
                return "Close-Out active — starting wrap-up worker..."
            }
            return "Close-Out active — \(closeOutSummary.compactLabel)"
        }
        if totalPendingStarts > 0 {
            return "Preparing worktree & starting worker..."
        }
        if concurrencyPlan.hostThrottled {
            return concurrencyPlan.hostLoadReason ?? String(
                format: "Paused by host budget (CPU %.0f%%/%.0f%% · RAM %.0f%%/%.0f%%)",
                hostMetrics.cpuUsagePct,
                config.maxHostCPUPct,
                hostMetrics.memoryUsedPct,
                config.maxHostMemoryPct
            )
        }
        let enabledProviders = ProviderID.allCases.filter {
            (config.providers[$0]?.enabled ?? false)
        }
        if enabledProviders.isEmpty {
            return "No providers enabled — toggle Gemini, Claude, or Codex on"
        }
        let runnable = enabledProviders.filter { paceDecisions[$0]?.canRun == true }
        if runnable.isEmpty {
            let reasons = enabledProviders.compactMap { p -> String? in
                guard let d = paceDecisions[p] else { return nil }
                return "\(p.displayName): \(d.reason.displayLabel)"
            }
            return reasons.isEmpty ? "Waiting for provider eligibility" : reasons.joined(separator: " · ")
        }

        let now = Date()
        let cooldownSeconds = TimeInterval(min(config.runIntervalMinutes, config.autoDragPolicy.chainDelayMinutes) * 60)
        var minWaitSeconds: TimeInterval?
        for p in runnable {
            if let last = lastAutoRunAttempt[p] {
                let remaining = cooldownSeconds - now.timeIntervalSince(last)
                if remaining > 0 {
                    minWaitSeconds = min(minWaitSeconds ?? remaining, remaining)
                } else {
                    minWaitSeconds = 0
                }
            } else {
                minWaitSeconds = 0
            }
        }
        if let wait = minWaitSeconds, wait > 5 {
            let mins = max(1, Int(ceil(wait / 60.0)))
            return "Armed & ready · next auto-launch in ~\(mins)m (or click Run Now)"
        }
        return "Armed & ready — checking task queue..."
    }

    func shutdown() {
        telemetryTimer?.invalidate()
        githubTimer?.invalidate()
        hostMonitorTimer?.invalidate()
        for handle in processHandles.values {
            handle.terminateNow(waitSync: true)
        }
    }

    private func startTimers() {
        telemetryTimer?.invalidate()
        githubTimer?.invalidate()
        hostMonitorTimer?.invalidate()

        hostMonitorTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.sampleHostAndMonitor()
            }
        }

        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshTelemetryAndSetup(includeDisabledProviders: false)
                await self?.evaluateScheduleIfEnabled()
            }
        }

        githubTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshGitHub()
                await self?.maybeAutoCheckUpdates()
            }
        }
    }

    // MARK: - Refresh

    func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            lastRefreshAt = Date()
        }
        await refreshTelemetryAndSetup()
        await refreshGitHub()
    }

    func refreshTelemetryAndSetup(includeDisabledProviders: Bool = true) async {
        let currentConfig = config
        let tz = TimeZone(identifier: currentConfig.timezoneIdentifier) ?? .current
        let bridgeURL = configStore.claudeUsageBridgeURL
        let now = Date()
        let shouldScanDisabled = includeDisabledProviders
            || lastDisabledTelemetryScanAt == nil
            || now.timeIntervalSince(lastDisabledTelemetryScanAt!) >= 300
        if shouldScanDisabled {
            lastDisabledTelemetryScanAt = now
        }

        let scanGemini = (currentConfig.providers[.gemini]?.enabled ?? false)
            || shouldScanDisabled
            || usageSnapshots[.gemini] == nil
        let scanCodex = (currentConfig.providers[.codex]?.enabled ?? false)
            || shouldScanDisabled
            || usageSnapshots[.codex] == nil
        let scanClaude = (currentConfig.providers[.claude]?.enabled ?? false)
            || shouldScanDisabled
            || usageSnapshots[.claude] == nil

        async let geminiSnapTask: UsageSnapshot? = {
            guard scanGemini else { return nil }
            return await fetchGeminiUsage(config: currentConfig, timeZone: tz)
        }()
        async let codexSnapTask: UsageSnapshot? = {
            guard scanCodex else { return nil }
            return await Task.detached(priority: .utility) {
                UsageTelemetry.scanCodexSessions(
                    providerConfig: currentConfig.providers[.codex] ?? ProviderConfig.defaultConfig(for: .codex),
                    timeZone: tz
                )
            }.value
        }()
        async let claudeSnapTask: UsageSnapshot? = {
            guard scanClaude else { return nil }
            return await Task.detached(priority: .utility) {
                UsageTelemetry.scanClaudeUsage(
                    providerConfig: currentConfig.providers[.claude] ?? ProviderConfig.defaultConfig(for: .claude),
                    timeZone: tz,
                    bridgeURL: bridgeURL
                )
            }.value
        }()
        async let claudeBurnTask = Task.detached(priority: .utility) {
            UsageTelemetry.readClaudeBurnSummary()
        }.value
        async let hubAuditTask = Task.detached(priority: .utility) {
            HubControl.audit(bridgeURL: bridgeURL)
        }.value
        async let agyModelsTask = fetchAgyModels(config: currentConfig)
        async let codexModelsTask = Task.detached(priority: .utility) { () -> [ModelCatalogEntry] in
            let overrideHome = currentConfig.providers[.codex]?.profileHomeOverride ?? ""
            let customURL = UsageTelemetry.codexModelsCacheURL(overridePath: overrideHome)
            let cacheURL = FileManager.default.fileExists(atPath: customURL.path)
                ? customURL
                : ModelRouting.defaultCodexModelsCacheURL()
            guard let data = try? Data(contentsOf: cacheURL) else { return [] }
            return ModelRouting.parseCodexModelsCache(data)
        }.value
        let wtDir = configStore.worktreesDirectory
        let claudeBurnRepo = UsageTelemetry.defaultClaudeBurnDir()
            .appendingPathComponent("work/lean-canadian-law", isDirectory: true)
        async let worktreesTask = AgentRunner.inspectWorktrees(
            worktreesDirectory: wtDir,
            claudeBurnWorkDir: claudeBurnRepo
        )

        if let geminiSnap = await geminiSnapTask {
            usageSnapshots[.gemini] = geminiSnap
        }
        if let codexSnap = await codexSnapTask {
            usageSnapshots[.codex] = codexSnap
        }
        if let claudeSnap = await claudeSnapTask {
            usageSnapshots[.claude] = claudeSnap
        }

        var syncedResetConfig = config
        var resetConfigChanged = false
        let syncNow = Date()
        for provider in ProviderID.allCases {
            guard let snap = usageSnapshots[provider],
                  snap.source == .liveServerQuota,
                  !snap.isCreditBurnTracking,
                  !snap.isFreePlan,
                  let resetsAt = snap.resetsAt,
                  resetsAt > syncNow,
                  resetsAt.timeIntervalSince(syncNow) <= 8 * 86400,
                  let detected = UsageTelemetry.detectedResetSchedule(from: resetsAt, timeZone: tz) else {
                continue
            }
            var pcfg = syncedResetConfig.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            if pcfg.resetWeekday != detected.weekday || pcfg.resetHour != detected.hour {
                pcfg.resetWeekday = detected.weekday
                pcfg.resetHour = detected.hour
                syncedResetConfig.providers[provider] = pcfg
                resetConfigChanged = true
            }
        }
        if resetConfigChanged {
            config = syncedResetConfig.normalized()
            try? configStore.saveConfig(config)
        }
        self.claudeBurnStatus = await claudeBurnTask
        let audit = await hubAuditTask
        self.hubAudit = audit
        self.setupChecks = await computeSetupChecks(config: currentConfig, hubAudit: audit)
        let parsedModels = await agyModelsTask
        if !parsedModels.isEmpty {
            self.discoveredAgyModels = parsedModels
        }
        let parsedCodexModels = await codexModelsTask
        if !parsedCodexModels.isEmpty {
            self.discoveredCodexModels = parsedCodexModels
        }
        self.localWorktrees = await worktreesTask

        recomputePaceDecisions()
        reloadMergedBlocks()

        let isLowDisk = AgentRunner.availableDiskBytes(at: wtDir).map { $0 < 15 * 1024 * 1024 * 1024 } ?? false
        let maintInterval: TimeInterval = isLowDisk ? 300 : 1800
        if (currentConfig.autoDragPolicy.autoMaintainRepo || isLowDisk),
           (lastRepoMaintenanceAt == nil || Date().timeIntervalSince(lastRepoMaintenanceAt!) >= maintInterval) {
            lastRepoMaintenanceAt = Date()
            let repoDir = currentConfig.repoDirectory
            let allowMainSync = currentConfig.autoDragPolicy.autoMaintainRepo
            let shimsDir = configStore.shimsDirectory
            let locksDir = configStore.locksDirectory
            let maxLeanProcs = currentConfig.maxConcurrentLeanProcs
            let leanThreads = currentConfig.leanThreadsPerProcess
            let activePathsProvider: @Sendable () async -> Set<String> = { [weak self] in
                await MainActor.run { [weak self] in
                    guard let controller = self else { return [] }
                    return Set(controller.activeRuns.values.compactMap(\.worktreePath))
                        .union(controller.activeWorktreePathsByRun.values)
                }
            }
            Task.detached(priority: .background) {
                await AgentRunner.maintainRepository(
                    repoDirectory: repoDir,
                    worktreesDirectory: wtDir,
                    activeWorktreePathsProvider: activePathsProvider,
                    allowMainSync: allowMainSync,
                    shimsDirectory: shimsDir,
                    locksDirectory: locksDir,
                    maxConcurrentLeanProcs: maxLeanProcs,
                    leanThreadsPerProcess: leanThreads
                )
            }
        }
    }

    func refreshGitHubIfStale(maxAgeSeconds: TimeInterval = 15) async {
        if let last = lastGitHubRefreshAt, Date().timeIntervalSince(last) < maxAgeSeconds {
            return
        }
        if let existing = activeGitHubRefreshTask {
            await existing.value
            return
        }
        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshGitHub()
        }
        activeGitHubRefreshTask = task
        await task.value
        activeGitHubRefreshTask = nil
    }

    func refreshGitHub() async {
        defer { lastGitHubRefreshAt = Date() }
        async let ghTask = GitHubClient.fetchSnapshot()
        async let siteTask = GitHubClient.fetchSiteData()
        let gh = await ghTask
        let liveSite = await siteTask

        if let login = gh.login, !login.isEmpty {
            self.githubLogin = login
            self.hasFork = gh.hasFork
            self.myMergedPRs = gh.myMergedPRs
            self.myClosedClaims = gh.myClosedClaims
        }
        if gh.openClaimsLoaded {
            self.openClaims = gh.openClaims
            self.openIssueNumbers = gh.openIssueNumbers
            self.openIssuesComplete = gh.openIssuesComplete
            self.cachedGitHubOpenFindings = gh.openFindings
            self.hasLoadedGitHubIssuesOnce = true
        }
        if gh.openPRsLoaded {
            self.openPRs = gh.openPRs
            self.hasLoadedOpenPRsOnce = true
        }
        self.githubError = gh.error
        if let liveSite {
            self.siteData = liveSite
        }

        // Merge local docs/rules-blocks.json with live site-data blocks (retaining site verifications & status)
        reloadMergedBlocks()

        // Merge local docs/judgement-queue.json with live site-data queue
        let localQueue = SiteDataParser.loadLocalJudgementQueue(fromRepoDirectory: config.repoDirectory)
        var mergedQueue: [JudgementQueueItem] = []
        var seenQueueIDs = Set<String>()
        for q in (self.siteData?.judgementQueue ?? []) + localQueue {
            if seenQueueIDs.insert(q.id).inserted {
                mergedQueue.append(q)
            }
        }
        self.judgementQueue = mergedQueue

        // Merge GitHub open Finding issues + site-data findings (filtering closed primary-repo issues)
        self.openFindings = BlockSelector.mergeFindings(
            githubOpenFindings: self.cachedGitHubOpenFindings,
            siteFindings: self.siteData?.findings ?? [],
            openIssueNumbers: self.openIssueNumbers,
            githubIssuesLoaded: self.hasLoadedGitHubIssuesOnce
        )
        invalidateSelectorCache()
    }

    private func fetchAgyModels(config: AppConfig) async -> [ModelCatalogEntry] {
        let overridePath = config.providers[.gemini]?.cliPathOverride ?? ""
        guard let agyPath = ShellHelper.resolveExecutable(named: "agy", overridePath: overridePath) else {
            return []
        }
        let res = await ShellHelper.run(executable: agyPath, arguments: ["models"], timeoutSeconds: 10)
        guard res.succeeded else { return [] }
        return ModelRouting.parseAgyModelsOutput(res.stdout)
    }

    func refreshAgyModels() {
        let current = config
        Task {
            let models = await fetchAgyModels(config: current)
            if !models.isEmpty {
                self.discoveredAgyModels = models
            }
        }
    }

    private func fetchGeminiUsage(config: AppConfig, timeZone: TimeZone) async -> UsageSnapshot {
        let pcfg = config.providers[.gemini] ?? ProviderConfig.defaultConfig(for: .gemini)
        if let agyPath = ShellHelper.resolveExecutable(named: "agy", overridePath: pcfg.cliPathOverride) {
            let res = await ShellHelper.run(executable: agyPath, arguments: ["usage", "--json"], timeoutSeconds: 12)
            if res.succeeded, let data = res.stdout.data(using: .utf8),
               let parsed = UsageTelemetry.parseAgyUsageJSON(data, now: Date()) {
                return parsed
            }
        }
        return await Task.detached(priority: .utility) {
            UsageTelemetry.scanAntigravityTranscriptMB(providerConfig: pcfg, timeZone: timeZone)
        }.value
    }

    private func computeSetupChecks(config: AppConfig, hubAudit: HubAuditReport) async -> [SetupCheckItem] {
        var items: [SetupCheckItem] = []

        for provider in ProviderID.allCases {
            let overridePath = config.providers[provider]?.cliPathOverride ?? ""
            let path = ShellHelper.resolveExecutable(named: provider.defaultExecutableName, overridePath: overridePath)
            var detail = path ?? "Not found on PATH"
            if let path {
                let ver = await ShellHelper.run(executable: path, arguments: ["--version"], timeoutSeconds: 5)
                if ver.succeeded {
                    let first = ver.stdout.split(separator: "\n").first.map(String.init) ?? ""
                    detail = "\(first) (\(path))"
                }
            }
            if provider == .codex {
                let profile = codexProfileSignedInStatus(using: config)
                if profile.isCustom {
                    let authNote = profile.signedIn
                        ? "signed in\(profile.planLabel.map { " (\($0))" } ?? "")"
                        : "sign in needed"
                    detail += " · profile \(profile.displayPath) (\(authNote))"
                }
            }
            items.append(SetupCheckItem(
                id: "cli-\(provider.rawValue)",
                title: provider.displayName,
                ready: path != nil,
                detail: detail,
                executablePath: path
            ))
        }

        let ghPath = ShellHelper.resolveExecutable(named: "gh")
        let ghReady = ghPath != nil && githubLogin != nil
        let ghDetail: String
        if let login = githubLogin {
            ghDetail = "Signed in as @\(login)" + (hasFork ? " · fork ready" : " · no fork yet")
        } else if let ghPath {
            ghDetail = "Installed (\(ghPath)), sign-in needed"
        } else {
            ghDetail = "GitHub CLI (gh) not found"
        }
        items.append(SetupCheckItem(id: "gh", title: "GitHub CLI", ready: ghReady, detail: ghDetail, executablePath: ghPath))

        let lakePath = ShellHelper.resolveExecutable(named: "lake")
        var lakeReady = false
        var lakeDetail = "elan / lake not installed"
        if let lakePath {
            let ver = await ShellHelper.run(executable: lakePath, arguments: ["--version"], workingDirectory: FileManager.default.fileExists(atPath: config.repoDirectory) ? config.repoDirectory : nil, timeoutSeconds: 8)
            if ver.succeeded {
                lakeReady = true
                lakeDetail = ver.stdout.split(separator: "\n").first.map(String.init) ?? lakePath
            } else {
                lakeDetail = "Found at \(lakePath), check toolchain"
            }
        }
        items.append(SetupCheckItem(id: "lean", title: "Lean 4 / Lake", ready: lakeReady, detail: lakeDetail, executablePath: lakePath))

        let fm = FileManager.default
        let repoURL = URL(fileURLWithPath: config.repoDirectory, isDirectory: true)
        let registryExists = fm.fileExists(atPath: repoURL.appendingPathComponent("docs/rules-blocks.json").path)
        let cacheExists = fm.fileExists(atPath: repoURL.appendingPathComponent("src-data/cache.json").path)
        let buildExists = fm.fileExists(atPath: repoURL.appendingPathComponent(".lake/build/lib/lean/CaLaw.olean").path)
        let repoReady = registryExists && cacheExists && buildExists
        let repoDetail: String
        if !registryExists {
            repoDetail = "Repo not cloned at \(config.repoDirectory)"
        } else if !cacheExists {
            repoDetail = "XML cache missing (`fetch-source.sh` + `generate.py parse`)"
        } else if !buildExists {
            repoDetail = "XML cached; run `lake build CaLaw`"
        } else {
            repoDetail = "Cloned, XML parsed, CaLaw built"
        }
        items.append(SetupCheckItem(id: "repo", title: "lean-canadian-law Repo", ready: repoReady, detail: repoDetail, executablePath: config.repoDirectory))

        items.append(SetupCheckItem(
            id: "hub",
            title: "Single-Hub Control",
            ready: hubAudit.isUnifiedHub,
            detail: hubAudit.summaryLine,
            executablePath: nil
        ))

        let startupReady = launchAgentManager.isInstalled()
        items.append(SetupCheckItem(
            id: "startup",
            title: "Starts with macOS",
            ready: startupReady,
            detail: startupReady ? "LaunchAgent installed (RunAtLoad)" : "Not enabled — click Enable",
            executablePath: launchAgentManager.plistURL.path
        ))

        return items
    }

    private func recomputePaceDecisions() {
        let now = Date()
        let tz = TimeZone(identifier: config.timezoneIdentifier) ?? .current
        let acPower = PowerMonitor.isOnACPower()
        self.onACPower = acPower
        let previousRunwayModes = paceDecisions.mapValues(\.runwayMode)

        for provider in ProviderID.allCases {
            let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            guard let snap = usageSnapshots[provider] else { continue }
            let backoffUntil = failureBackoffUntil[provider]
            let inBackoff = backoffUntil.map { $0 > now } ?? false
            if !inBackoff && backoffUntil != nil {
                failureBackoffUntil.removeValue(forKey: provider)
                consecutiveFailures[provider] = 0
            }
            paceDecisions[provider] = PaceEngine.evaluate(
                masterEnabled: config.masterEnabled,
                providerConfig: pcfg,
                usage: snap,
                now: now,
                policy: config.autoDragPolicy,
                timeZone: tz,
                onACPower: acPower,
                inFailureBackoff: inBackoff,
                closeOutRequested: isCloseOutModeActive
            )
        }
        if paceDecisions.mapValues(\.runwayMode) != previousRunwayModes {
            invalidateSelectorCache()
        }
        recomputeConcurrencyPlan()
    }

    func recomputeConcurrencyPlan(freshSample: Bool = false) {
        let wasThrottled = concurrencyPlan.hostThrottled
        let host = freshSample ? HostMonitor.sample() : hostMetrics
        if freshSample {
            self.hostMetrics = host
        }
        let descriptors = activeRuns.values.map {
            ActiveRunDescriptor(id: $0.id, provider: $0.provider, startedAt: $0.startedAt)
        }
        self.concurrencyPlan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: usageSnapshots,
            paceDecisions: paceDecisions,
            hostMetrics: host,
            activeRuns: descriptors,
            wasHostThrottled: wasThrottled
        )
    }

    func sampleHostAndMonitor() async {
        let wasThrottled = concurrencyPlan.hostThrottled
        recomputeConcurrencyPlan(freshSample: true)

        if concurrencyPlan.autoTrimRecommended {
            consecutiveCriticalMemoryTicks += 1
            if consecutiveCriticalMemoryTicks >= 2 {
                consecutiveCriticalMemoryTicks = 0
                checkpointAndTrimNewestDrainingRun()
            }
        } else {
            consecutiveCriticalMemoryTicks = 0
        }

        if !activeRuns.isEmpty {
            let runSnapshots = activeRuns.values.map { (id: $0.id, path: $0.worktreePath) }.filter { !$0.path.isEmpty }
            if !runSnapshots.isEmpty {
                let stats = await Task.detached(priority: .utility) { () -> [UUID: (Int, Int)] in
                    var map: [UUID: (Int, Int)] = [:]
                    for item in runSnapshots {
                        map[item.id] = await AgentRunner.quickWorktreeStats(worktreePath: item.path)
                    }
                    return map
                }.value
                for (id, pair) in stats {
                    if var run = activeRuns[id],
                       run.changedFilesCount != pair.0 || run.commitsAhead != pair.1 {
                        run.changedFilesCount = pair.0
                        run.commitsAhead = pair.1
                        activeRuns[id] = run
                    }
                }
            }
        }

        if config.masterEnabled && !concurrencyPlan.hostThrottled && wasThrottled {
            await evaluateScheduleIfEnabled()
        }
    }

    private func applyStreamUpdate(_ update: ParsedStreamUpdate, to runID: UUID) {
        guard var run = activeRuns[runID] else { return }
        let phaseChanged = update.phase.map { !$0.isEmpty && $0 != run.currentPhase } ?? false
        let lockChanged = update.waitingOnLakeLock.map { $0 != run.waitingOnLakeLock } ?? false
        let now = Date()
        if !phaseChanged && !lockChanged,
           let last = lastStreamUIUpdateAt[runID],
           now.timeIntervalSince(last) < 0.5 {
            return
        }
        if let phase = update.phase, !phase.isEmpty {
            run.currentPhase = phase
        }
        if let detail = update.detailLine, !detail.isEmpty {
            run.lastOutputLine = detail
            if run.recentLines.last != detail {
                run.recentLines.append(detail)
                if run.recentLines.count > 6 {
                    run.recentLines.removeFirst(run.recentLines.count - 6)
                }
            }
        }
        if let waiting = update.waitingOnLakeLock {
            run.waitingOnLakeLock = waiting
        }
        run.lastActivityAt = now
        lastStreamUIUpdateAt[runID] = now
        activeRuns[runID] = run
    }

    // MARK: - Controls & Live Concurrency

    func isRunDraining(_ runID: UUID) -> Bool {
        concurrencyPlan.drainingRunIDs.contains(runID)
    }

    func updateConfig(_ mutate: (inout AppConfig) -> Void) {
        var copy = config
        mutate(&copy)
        config = copy.normalized()
        try? configStore.saveConfig(config)
        recomputePaceDecisions()
        invalidateSelectorCache()
    }

    func setGlobalMaxConcurrency(_ newValue: Int) {
        let clamped = min(12, max(1, newValue))
        let previous = config.maxConcurrentProviders
        updateConfig { $0.maxConcurrentProviders = clamped }
        if clamped > previous && config.masterEnabled {
            Task { @MainActor [weak self] in
                await self?.evaluateScheduleIfEnabled(bypassCooldown: true)
            }
        }
    }

    func setProviderMaxConcurrency(_ provider: ProviderID, _ newValue: Int) {
        let clamped = min(8, max(1, newValue))
        let previous = config.providers[provider]?.maxConcurrentRuns ?? 1
        updateConfig { cfg in
            var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            p.maxConcurrentRuns = clamped
            cfg.providers[provider] = p
            if clamped > cfg.maxConcurrentProviders {
                cfg.maxConcurrentProviders = min(12, clamped)
            }
        }
        if clamped > previous && config.masterEnabled {
            Task { @MainActor [weak self] in
                await self?.evaluateScheduleIfEnabled(bypassCooldown: true)
            }
        }
    }

    func toggleAutoScaleConcurrency() {
        updateConfig { $0.autoScaleConcurrency.toggle() }
        if config.masterEnabled {
            Task { @MainActor [weak self] in
                await self?.evaluateScheduleIfEnabled(bypassCooldown: true)
            }
        }
    }

    func checkpointAndStopRun(id: UUID) {
        checkpointRequestedRunIDs.insert(id)
        activeRuns[id]?.lastOutputLine = "Saving checkpoint & stopping..."
        processHandles[id]?.terminateNow()
    }

    func checkpointAndTrimDrainingRuns(provider: ProviderID? = nil) {
        let candidates = activeRunsList.filter { run in
            concurrencyPlan.drainingRunIDs.contains(run.id)
                && (provider == nil || run.provider == provider)
        }
        for run in candidates {
            checkpointAndStopRun(id: run.id)
        }
    }

    func checkpointAndTrimNewestDrainingRun() {
        guard let newest = activeRunsList.last(where: { concurrencyPlan.drainingRunIDs.contains($0.id) }) else {
            return
        }
        checkpointAndStopRun(id: newest.id)
    }

    func setMaxHostCPUPct(_ newValue: Double) {
        let clamped = min(95.0, max(40.0, newValue))
        let previous = config.maxHostCPUPct
        updateConfig { $0.maxHostCPUPct = clamped }
        if clamped > previous && config.masterEnabled {
            Task { @MainActor [weak self] in
                await self?.evaluateScheduleIfEnabled(bypassCooldown: true)
            }
        }
    }

    func setMaxHostMemoryPct(_ newValue: Double) {
        let clamped = min(95.0, max(60.0, newValue))
        let previous = config.maxHostMemoryPct
        updateConfig { $0.maxHostMemoryPct = clamped }
        if clamped > previous && config.masterEnabled {
            Task { @MainActor [weak self] in
                await self?.evaluateScheduleIfEnabled(bypassCooldown: true)
            }
        }
    }

    func toggleMaster() {
        updateConfig { $0.masterEnabled.toggle() }
        if !config.masterEnabled {
            if isCloseOutModeActive {
                isCloseOutModeActive = false
                recomputePaceDecisions()
                invalidateSelectorCache()
            }
            return
        }
        if config.masterEnabled {
            var takeoverRes: HubTakeoverResult?
            if config.enforceSingleHub && !hubAudit.isUnifiedHub {
                let res = HubControl.takeOverAsHub(bridgeURL: configStore.claudeUsageBridgeURL)
                takeoverRes = res
                if !res.warnings.isEmpty {
                    lastErrorMessage = res.warnings.joined(separator: "; ")
                }
                if !res.actionsTaken.isEmpty {
                    setupProgressMessage = res.actionsTaken.joined(separator: " · ")
                }
            }
            let repoDir = config.repoDirectory
            let wipDir = configStore.adoptedWIPDirectory
            Task { [weak self] in
                guard let self else { return }
                let imported = await AgentRunner.adoptBurnWork(
                    intoRepoDirectory: repoDir,
                    adoptedWIPDirectory: wipDir
                )
                let combined = (takeoverRes?.actionsTaken ?? []) + imported
                if !combined.isEmpty {
                    let msg = combined.joined(separator: " · ")
                    self.setupProgressMessage = msg
                    self.hubTakeoverNotice = msg
                }
                await self.refreshAll()
                await self.evaluateScheduleIfEnabled()
            }
        }
    }

    func takeOverAsHub() {
        let res = HubControl.takeOverAsHub(bridgeURL: configStore.claudeUsageBridgeURL)
        if !res.warnings.isEmpty {
            lastErrorMessage = res.warnings.joined(separator: "; ")
        }
        if !res.actionsTaken.isEmpty {
            setupProgressMessage = res.actionsTaken.joined(separator: " · ")
        }
        let repoDir = config.repoDirectory
        let wipDir = configStore.adoptedWIPDirectory
        Task { [weak self] in
            guard let self else { return }
            let imported = await AgentRunner.adoptBurnWork(
                intoRepoDirectory: repoDir,
                adoptedWIPDirectory: wipDir
            )
            await self.refreshTelemetryAndSetup()
            var parts = res.actionsTaken + imported
            if self.hubAudit.busyNativeSessionCount > 0 {
                parts.append("Active native turn finishing — work will auto-sync before next worker starts.")
            }
            let summary = parts.isEmpty
                ? "Verified: LeanLawBar is active hub (no new burn work to import)."
                : parts.joined(separator: " · ")
            self.setupProgressMessage = summary
            self.hubTakeoverNotice = summary
        }
    }

    func adoptClaudeBurnWork() {
        let repoDir = config.repoDirectory
        let wipDir = configStore.adoptedWIPDirectory
        Task { [weak self] in
            guard let self else { return }
            let imported = await AgentRunner.adoptBurnWork(
                intoRepoDirectory: repoDir,
                adoptedWIPDirectory: wipDir
            )
            let summary = imported.isEmpty
                ? "No new drafts or branches found in ~/.claude/burn/work/."
                : imported.joined(separator: " · ")
            self.setupProgressMessage = summary
            self.hubTakeoverNotice = summary
            await self.refreshTelemetryAndSetup()
        }
    }

    func toggleProviderEnabled(_ provider: ProviderID) {
        consecutiveFailures[provider] = 0
        failureBackoffUntil.removeValue(forKey: provider)
        updateConfig { cfg in
            var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            p.enabled.toggle()
            cfg.providers[provider] = p
        }
    }

    func applyAutoDragPreset(_ preset: AutoDragPreset) {
        updateConfig { cfg in
            if preset == .custom {
                cfg.autoDragPolicy.preset = .custom
                return
            }
            var policy = AutoDragPolicy.forPreset(preset)
            policy.requireACPower = cfg.autoDragPolicy.requireACPower
            policy.autoMaintainRepo = cfg.autoDragPolicy.autoMaintainRepo
            cfg.autoDragPolicy = policy

            let slack: Double
            switch preset {
            case .endOfWeekSweep: slack = -5.0
            case .continuousDrain: slack = 0.0
            case .steadyPace, .nightOwl, .custom: slack = 0.0
            }
            for p in ProviderID.allCases {
                var pc = cfg.providers[p] ?? ProviderConfig.defaultConfig(for: p)
                pc.paceSlackPct = slack
                cfg.providers[p] = pc
            }
            if preset == .continuousDrain {
                cfg.runIntervalMinutes = 10
            }
        }
    }

    func togglePreferredAct(_ act: String) {
        updateConfig { cfg in
            if let idx = cfg.steeringProfile.preferredActs.firstIndex(of: act) {
                cfg.steeringProfile.preferredActs.remove(at: idx)
            } else {
                cfg.steeringProfile.preferredActs.append(act)
            }
        }
    }

    func toggleExcludedBlock(_ blockID: String) {
        updateConfig { cfg in
            if let idx = cfg.steeringProfile.excludedBlockIDs.firstIndex(of: blockID) {
                cfg.steeringProfile.excludedBlockIDs.remove(at: idx)
            } else {
                cfg.steeringProfile.excludedBlockIDs.append(blockID)
            }
        }
    }

    func updateFocusKeywords(_ rawCommaSeparated: String) {
        let parsed = rawCommaSeparated
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        updateConfig { cfg in
            cfg.steeringProfile.focusKeywords = parsed
        }
    }

    func toggleRunOnlyUnderPace(_ provider: ProviderID) {
        updateConfig { cfg in
            var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            p.runOnlyWhenUnderPace.toggle()
            cfg.providers[provider] = p
        }
    }

    func setOverride(provider: ProviderID, state: OverrideState) {
        updateConfig { cfg in
            var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            p.overrideState = state
            cfg.providers[provider] = p
        }
    }

    func calibrateUsage(provider: ProviderID, percent: Double) {
        let clamped = min(100.0, max(0.0, percent))
        let tz = TimeZone(identifier: config.timezoneIdentifier) ?? .current
        let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
        let window = PaceEngine.weekWindow(resetWeekday: pcfg.resetWeekday, resetHour: pcfg.resetHour, timeZone: tz)
        let rawNow = usageSnapshots[provider]?.rawUnitsThisWeek ?? 0

        updateConfig { cfg in
            var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            p.reportedUsage = ReportedUsageSnapshot(
                pct: clamped,
                recordedAt: Date(),
                weekID: window.weekID,
                baselineRawUnits: rawNow
            )
            cfg.providers[provider] = p
        }
        Task {
            await refreshTelemetryAndSetup()
        }
    }

    func toggleArea(_ area: AreaOfInterest) {
        updateConfig { cfg in
            if let idx = cfg.areasOfInterest.firstIndex(of: area) {
                cfg.areasOfInterest.remove(at: idx)
            } else {
                cfg.areasOfInterest.append(area)
            }
        }
    }

    func toggleWorkMode(_ mode: WorkMode) {
        updateConfig { cfg in
            if let idx = cfg.enabledWorkModes.firstIndex(of: mode) {
                cfg.enabledWorkModes.remove(at: idx)
            } else {
                cfg.enabledWorkModes.append(mode)
            }
        }
    }

    func toggleJurisdiction(_ jurisdiction: JurisdictionID) {
        updateConfig { cfg in
            if let idx = cfg.selectedJurisdictions.firstIndex(of: jurisdiction) {
                if cfg.selectedJurisdictions.count > 1 {
                    cfg.selectedJurisdictions.remove(at: idx)
                }
            } else {
                cfg.selectedJurisdictions.append(jurisdiction)
            }
        }
    }

    func applySteeringPreset(_ preset: SteeringPreset) {
        updateConfig { cfg in
            SteeringProfile.applyPreset(preset, to: &cfg)
        }
    }

    func liveJurisdictionStatus(for jurisdiction: JurisdictionID) -> JurisdictionStatus {
        if let match = siteData?.jurisdictions.first(where: { $0.slug == jurisdiction.siteSlug }) {
            return SiteDataParser.jurisdictionStatus(fromSiteStatus: match.status, slug: jurisdiction.siteSlug)
        }
        return jurisdiction.status
    }

    func pinBlock(_ blockID: String?) {
        updateConfig { cfg in
            cfg.pinnedBlockID = (blockID?.isEmpty == true) ? nil : blockID
        }
    }

    // MARK: - Model Routing & Prompts

    func availableModels(for provider: ProviderID) -> [ModelCatalogEntry] {
        if provider == .gemini, !discoveredAgyModels.isEmpty {
            return discoveredAgyModels
        }
        if provider == .codex, !discoveredCodexModels.isEmpty {
            return discoveredCodexModels
        }
        return ModelRouting.curatedModels(for: provider)
    }

    func underPaceProviders() -> [ProviderID] {
        ProviderID.allCases.filter { paceDecisions[$0]?.canRun == true }
    }

    func resolvedPlan(for provider: ProviderID, assignment: WorkAssignment? = nil) -> ResolvedExecutionPlan {
        let targetAssignment = assignment ?? previewNextAssignment(for: provider)
        return ModelRouting.resolveExecutionPlan(
            for: provider,
            assignment: targetAssignment,
            config: config,
            underPaceProviders: underPaceProviders(),
            promptStore: promptStore
        )
    }

    func applyEfficiencyPreset(_ preset: EfficiencyPreset) {
        updateConfig { cfg in
            ModelRouting.applyPreset(preset, to: &cfg)
        }
    }

    func promptText(for role: PromptRole) -> String {
        promptStore.template(for: role)
    }

    func isPromptCustomized(_ role: PromptRole) -> Bool {
        promptStore.isCustomized(role)
    }

    func savePrompt(_ text: String, for role: PromptRole) {
        do {
            try promptStore.saveCustomTemplate(text, for: role)
            objectWillChange.send()
        } catch {
            lastErrorMessage = "Could not save prompt: \(error.localizedDescription)"
        }
    }

    func resetPrompt(for role: PromptRole) {
        do {
            try promptStore.resetTemplate(for: role)
            objectWillChange.send()
        } catch {
            lastErrorMessage = "Could not reset prompt: \(error.localizedDescription)"
        }
    }

    func resetAllPrompts() {
        do {
            try promptStore.resetAll()
            objectWillChange.send()
        } catch {
            lastErrorMessage = "Could not reset prompts: \(error.localizedDescription)"
        }
    }

    func previewPrompt(for role: PromptRole, provider: ProviderID) -> String {
        let sample = previewNextAssignment(for: provider) ?? WorkAssignment(
            kind: .crossFamilyJudge,
            blockID: "ita-corp-basics",
            blockTitle: "Corporate basics and rates",
            reason: "Preview",
            branchName: "preview/\(provider.rawValue)-ita-corp-basics",
            claimIssueNumber: 63,
            prNumber: 50
        )
        let plan = resolvedPlan(for: provider, assignment: sample)
        return PromptBuilder.renderTemplate(
            role: role,
            assignment: sample,
            provider: provider,
            config: config,
            plan: plan,
            promptStore: promptStore
        )
    }

    func openPromptInEditor(for role: PromptRole) {
        do {
            let url = try promptStore.ensureFileForEditing(role: role)
            NSWorkspace.shared.open(url)
        } catch {
            lastErrorMessage = "Could not open prompt file: \(error.localizedDescription)"
        }
    }

    func openPromptsFolder() {
        try? configStore.ensureDirectories()
        NSWorkspace.shared.open(promptStore.promptsDirectory)
    }

    // MARK: - Scheduling & Execution

    func maybeAutoCheckUpdates() async {
        guard config.updateConfig.autoCheckEnabled else { return }
        let interval = TimeInterval(config.updateConfig.checkIntervalHours * 3600)
        if let last = lastUpdateCheckAt, Date().timeIntervalSince(last) < interval {
            return
        }
        await checkForUpdates(manual: false)
    }

    func checkForUpdates(manual: Bool = false) async {
        guard !updateState.isBusy else { return }
        if case .readyToInstall = updateState, !manual { return }
        if case .waitingForIdle = updateState, !manual { return }

        lastUpdateCheckAt = Date()
        updateState = .checking
        let res = await AppUpdater.checkForUpdate(config: config.updateConfig, installed: installedBuild)
        switch res {
        case .success(let (maybeTarget, available)):
            if available, let target = maybeTarget {
                if dismissedUpdateSHA != target.commitSHA {
                    dismissedUpdateSHA = nil
                }
                updateState = .available(target)
                if config.updateConfig.autoInstallWhenIdle && !manual {
                    buildAndInstallUpdate(autoApply: true)
                }
            } else {
                updateState = .upToDate(checkedAt: Date())
            }
        case .failure(let err):
            if manual {
                updateState = .failed(err.localizedDescription)
            } else {
                updateState = .idle
            }
        }
    }

    func buildAndInstallUpdate(autoApply: Bool = true) {
        guard let target = updateState.target else { return }
        if case .readyToInstall(_, _) = updateState {
            if autoApply { applyPreparedUpdate() }
            return
        }
        if case .waitingForIdle(_, _) = updateState {
            if autoApply { applyPreparedUpdate() }
            return
        }
        guard !updateState.isBusy else { return }

        dismissedUpdateSHA = nil
        updateState = .building(target, step: "Starting isolated build...")
        let repoURL = config.updateConfig.repoURL
        let logURL = updaterLogURL

        Task { [weak self] in
            let res = await AppUpdater.stageUpdate(
                target: target,
                repoURL: repoURL,
                logURL: logURL,
                onStep: { [weak self] step in
                    Task { @MainActor [weak self] in
                        if case .building(let t, _) = self?.updateState {
                            self?.updateState = .building(t, step: step)
                        }
                    }
                }
            )
            guard let self else { return }
            switch res {
            case .success(let stagedAppPath):
                self.updateState = .readyToInstall(target, stagedAppPath: stagedAppPath)
                if autoApply {
                    self.applyPreparedUpdate()
                }
            case .failure(let err):
                self.updateState = .failed(err.localizedDescription)
            }
        }
    }

    func applyPreparedUpdate() {
        let target: GitRemoteTarget
        let stagedAppPath: String
        switch updateState {
        case .readyToInstall(let t, let path), .waitingForIdle(let t, let path):
            target = t
            stagedAppPath = path
        default:
            return
        }

        if !activeRuns.isEmpty || totalPendingStarts > 0 {
            updateState = .waitingForIdle(target, stagedAppPath: stagedAppPath)
            return
        }

        updateState = .installing(target)
        let targetPath = targetAppBundlePath
        let logURL = updaterLogURL
        let mainPlistPath = launchAgentManager.plistURL.path

        Task {
            let res = await AppUpdater.applyStagedUpdate(
                stagedAppPath: stagedAppPath,
                targetAppPath: targetPath,
                logURL: logURL,
                mainPlistPath: mainPlistPath
            )
            if case .failure(let err) = res {
                updateState = .failed(err.localizedDescription)
            }
        }
    }

    func dismissUpdateBanner() {
        if case .available(let target) = updateState {
            dismissedUpdateSHA = target.commitSHA
        }
    }

    func openUpdaterLog() {
        openLogFile(path: updaterLogURL.path)
    }

    var activeRunsList: [ActiveRunState] {
        activeRuns.values.sorted { $0.startedAt < $1.startedAt }
    }

    func activeRuns(for provider: ProviderID) -> [ActiveRunState] {
        activeRuns.values
            .filter { $0.provider == provider }
            .sorted { $0.startedAt < $1.startedAt }
    }

    func runningCount(for provider: ProviderID) -> Int {
        activeRuns.values.count { $0.provider == provider } + (pendingStartsByProvider[provider] ?? 0)
    }

    var totalPendingStarts: Int {
        pendingStartsByProvider.values.reduce(0, +)
    }

    var totalBusyRuns: Int {
        activeRuns.count + totalPendingStarts
    }

    var activeRunSummaryText: String {
        ProviderID.allCases.compactMap { provider in
            let count = activeRuns.values.count { $0.provider == provider }
            guard count > 0 else { return nil }
            return count > 1 ? "\(provider.displayName) ×\(count)" : provider.displayName
        }.joined(separator: ", ")
    }

    func canStartAdditionalRun(for provider: ProviderID, respectGlobalCap: Bool = true) -> Bool {
        let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
        guard pcfg.enabled else { return false }
        guard runningCount(for: provider) < pcfg.maxConcurrentRuns else { return false }
        if respectGlobalCap {
            return totalBusyRuns < config.maxConcurrentProviders
        }
        return true
    }

    private func invalidateSelectorCache() {
        selectorVersion &+= 1
    }

    private func currentReservedBlockIDs(now: Date = Date()) -> Set<String> {
        recentDraftPromotionCooldown = recentDraftPromotionCooldown.filter { $0.value > now }
        recentFindingAttemptCooldown = recentFindingAttemptCooldown.filter { $0.value > now }
        var reserved = Set(activeRuns.values.map(\.assignment.blockID)).union(inFlightReservedBlockIDs)
        for prNum in activeRuns.values.compactMap(\.assignment.prNumber) {
            reserved.insert("pr-\(prNum)")
        }
        for prNum in recentDraftPromotionCooldown.keys {
            reserved.insert("pr-\(prNum)")
        }
        for issueNum in activeRuns.values.compactMap(\.assignment.findingIssueNumber) {
            reserved.insert("finding-\(issueNum)")
        }
        for issueNum in recentFindingAttemptCooldown.keys {
            reserved.insert("finding-\(issueNum)")
        }
        reserved.formUnion(BlockSelector.recentPRFeedbackCooldownKeys(from: runHistory, now: now))
        reserved.formUnion(BlockSelector.recentBlockAttemptCooldownKeys(from: runHistory, now: now))
        reserved.formUnion(BlockSelector.recentActiveClaimCooldownKeys(from: runHistory, now: now))
        return reserved
    }

    var closeOutSummary: BlockSelector.CloseOutSummary {
        BlockSelector.summarizeCloseOutItems(
            config: config,
            blocks: blocks,
            openClaims: openClaims,
            openPRs: openPRs,
            githubUser: githubLogin,
            reservedBlockIDs: currentReservedBlockIDs(),
            openFindings: openFindings,
            openIssueNumbers: openIssueNumbers,
            openIssuesComplete: openIssuesComplete,
            myMergedPRs: myMergedPRs
        )
    }

    func startCloseOut() {
        isCloseOutModeActive = true
        hubTakeoverNotice = nil
        lastErrorMessage = nil
        if !config.masterEnabled {
            updateConfig { $0.masterEnabled = true }
        } else {
            recomputePaceDecisions()
            invalidateSelectorCache()
        }
        Task { @MainActor [weak self] in
            await self?.refreshAll()
            await self?.advanceCloseOutOrFinish()
        }
    }

    func cancelCloseOut() {
        isCloseOutModeActive = false
        recomputePaceDecisions()
        invalidateSelectorCache()
    }

    private func advanceCloseOutOrFinish() async {
        guard isCloseOutModeActive else { return }
        recomputePaceDecisions()
        invalidateSelectorCache()
        refreshSelectorCacheIfNeeded()

        let hasPendingCloseOutWork = ProviderID.allCases.contains { provider in
            paceDecisions[provider]?.canRun == true && cachedNextAssignments[provider] != nil
        }

        if hasPendingCloseOutWork {
            await evaluateScheduleIfEnabled(bypassCooldown: true)
        } else if activeRuns.isEmpty && totalPendingStarts == 0 {
            isCloseOutModeActive = false
            updateConfig { $0.masterEnabled = false }
            hubTakeoverNotice = "Close-out complete — no hanging items left. Hub paused (0 token burn)."
            if case .waitingForIdle = updateState {
                applyPreparedUpdate()
            }
        }
    }

    private func refreshSelectorCacheIfNeeded() {
        guard cachedSelectorVersion != selectorVersion else { return }
        cachedSelectorVersion = selectorVersion
        let now = Date()
        let reserved = currentReservedBlockIDs(now: now)
        var nextMap: [ProviderID: WorkAssignment] = [:]
        for provider in ProviderID.allCases {
            let runwayMode = paceDecisions[provider]?.runwayMode ?? .normal
            if let assignment = BlockSelector.selectNextAssignment(
                for: provider,
                config: config,
                blocks: blocks,
                openClaims: openClaims,
                openPRs: openPRs,
                githubUser: githubLogin,
                reservedBlockIDs: reserved,
                judgementQueue: judgementQueue,
                openFindings: openFindings,
                jurisdictions: siteData?.jurisdictions ?? [],
                myMergedPRs: myMergedPRs,
                openIssueNumbers: openIssueNumbers,
                openIssuesComplete: openIssuesComplete,
                runwayMode: runwayMode,
                now: now
            ) {
                nextMap[provider] = assignment
            }
        }
        cachedNextAssignments = nextMap
        cachedSuggestedQueue = BlockSelector.suggestedBlocks(
            config: config,
            blocks: blocks,
            openClaims: openClaims,
            openPRs: openPRs,
            limit: 8
        )
    }

    private func reloadMergedBlocks() {
        let localBlocks = BlockSelector.loadBlocks(fromRepoDirectory: config.repoDirectory)
        self.blocks = BlockSelector.mergeBlocks(local: localBlocks, liveSite: siteData?.blocks)
        invalidateSelectorCache()
    }

    func previewNextAssignment(for provider: ProviderID) -> WorkAssignment? {
        refreshSelectorCacheIfNeeded()
        return cachedNextAssignments[provider]
    }

    func suggestedQueue() -> [RulesBlock] {
        refreshSelectorCacheIfNeeded()
        return cachedSuggestedQueue
    }

    func evaluateScheduleIfEnabled(bypassCooldown: Bool = false) async {
        recomputeConcurrencyPlan()
        guard config.masterEnabled else { return }
        if case .installing = updateState { return }
        guard !concurrencyPlan.hostThrottled else { return }
        guard totalBusyRuns < concurrencyPlan.effectiveGlobalTarget else { return }

        let cooldownSeconds = TimeInterval(min(config.runIntervalMinutes, config.autoDragPolicy.chainDelayMinutes) * 60)
        let now = Date()
        var cooldownReady: Set<ProviderID> = []
        for provider in ProviderID.allCases {
            if bypassCooldown {
                cooldownReady.insert(provider)
            } else if let last = lastAutoRunAttempt[provider] {
                if now.timeIntervalSince(last) >= cooldownSeconds {
                    cooldownReady.insert(provider)
                }
            } else {
                cooldownReady.insert(provider)
            }
        }

        let plannedCounts = ConcurrencyGovernor.planLaunches(
            plan: concurrencyPlan,
            pendingStartsByProvider: pendingStartsByProvider,
            cooldownReadyProviders: cooldownReady
        )
        guard !plannedCounts.isEmpty else { return }

        let totalPlanned = plannedCounts.values.reduce(0, +)
        var launchIndex = 0
        for provider in ProviderID.allCases {
            let count = plannedCounts[provider] ?? 0
            guard count > 0 else { continue }
            lastAutoRunAttempt[provider] = now
            for _ in 0..<count {
                let staggerIdx = launchIndex
                launchIndex += 1
                pendingStartsByProvider[provider, default: 0] += 1
                Task { @MainActor [weak self] in
                    if totalPlanned > 1 && staggerIdx > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(staggerIdx) * 1_200_000_000)
                    }
                    await self?.startRun(for: provider)
                }
            }
        }
    }

    func triggerRunNow(for provider: ProviderID) {
        let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
        guard runningCount(for: provider) < pcfg.maxConcurrentRuns else { return }
        consecutiveFailures[provider] = 0
        failureBackoffUntil.removeValue(forKey: provider)
        pendingStartsByProvider[provider, default: 0] += 1
        Task { @MainActor [weak self] in
            await self?.startRun(for: provider, manualTrigger: true)
        }
    }

    func stopRun(id: UUID) {
        processHandles[id]?.terminateNow()
    }

    func stopRun(for provider: ProviderID) {
        for run in activeRuns(for: provider) {
            processHandles[run.id]?.terminateNow()
        }
    }

    private func startRun(for provider: ProviderID, manualTrigger: Bool = false) async {
        var pendingSlotReleased = false
        let releasePendingSlot = { [self] in
            guard !pendingSlotReleased else { return }
            pendingSlotReleased = true
            let current = self.pendingStartsByProvider[provider] ?? 0
            if current <= 1 {
                self.pendingStartsByProvider.removeValue(forKey: provider)
            } else {
                self.pendingStartsByProvider[provider] = current - 1
            }
        }
        defer { releasePendingSlot() }

        let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
        let activeForProvider = activeRuns.values.count { $0.provider == provider }
        guard activeForProvider < pcfg.maxConcurrentRuns else { return }

        if let snap = usageSnapshots[provider], PaceEngine.isBlockedByFreePlan(providerConfig: pcfg, usage: snap) {
            if manualTrigger {
                lastErrorMessage = "\(provider.displayName) is on a free/expired plan (\(snap.planLabel ?? "Free")). LeanLawBar skips free plans automatically."
            }
            return
        }
        if pcfg.useCreditsOverPlanLimits, let snap = usageSnapshots[provider], snap.creditsExhausted {
            if manualTrigger {
                lastErrorMessage = "\(provider.displayName) credits are exhausted or expired."
            }
            return
        }

        if !manualTrigger && paceDecisions[provider]?.canRun != true {
            return
        }
        if manualTrigger, let snap = usageSnapshots[provider] {
            let usingActiveCredits = pcfg.useCreditsOverPlanLimits
                && snap.isCreditBurnTracking
                && snap.hasCredits
                && !snap.creditsExhausted
            let reserveCap = max(0.0, 100.0 - pcfg.reserveHeadroomPct)
            if !usingActiveCredits && snap.burnPct >= reserveCap && !pcfg.overrideState.isActive() {
                lastErrorMessage = "\(provider.displayName) is at \(Int(snap.burnPct))% (>= \(Int(reserveCap))% reserve cap). Grant an Override to force run."
                return
            }
        }

        await refreshGitHubIfStale(maxAgeSeconds: manualTrigger ? 0 : 15)
        if githubLogin != nil && (!hasLoadedOpenPRsOnce || !hasLoadedGitHubIssuesOnce) {
            if manualTrigger {
                lastErrorMessage = githubError ?? "Waiting for GitHub open PRs and issues before starting workers."
            }
            return
        }
        reloadMergedBlocks()

        let now = Date()
        recentDraftPromotionCooldown = recentDraftPromotionCooldown.filter { $0.value > now }
        recentFindingAttemptCooldown = recentFindingAttemptCooldown.filter { $0.value > now }
        var reserved = Set(activeRuns.values.map(\.assignment.blockID)).union(inFlightReservedBlockIDs)
        for prNum in activeRuns.values.compactMap(\.assignment.prNumber) {
            reserved.insert("pr-\(prNum)")
        }
        for prNum in recentDraftPromotionCooldown.keys {
            reserved.insert("pr-\(prNum)")
        }
        for issueNum in activeRuns.values.compactMap(\.assignment.findingIssueNumber) {
            reserved.insert("finding-\(issueNum)")
        }
        for issueNum in recentFindingAttemptCooldown.keys {
            reserved.insert("finding-\(issueNum)")
        }
        reserved.formUnion(BlockSelector.recentPRFeedbackCooldownKeys(from: runHistory, now: now))
        reserved.formUnion(BlockSelector.recentBlockAttemptCooldownKeys(from: runHistory, now: now))
        reserved.formUnion(BlockSelector.recentActiveClaimCooldownKeys(from: runHistory, now: now))
        let hasClaimInFlight = activeRuns.values.contains(where: {
            $0.assignment.kind == .claimAndEncode || $0.assignment.kind == .activeClaim
        }) || !inFlightClaimRunIDs.isEmpty

        var selectionConfig = config
        if hasClaimInFlight {
            selectionConfig.steeringProfile.allowOpeningNewClaims = false
        }

        let currentDecision = paceDecisions[provider]
        let activeRunwayMode = manualTrigger ? .normal : (currentDecision?.runwayMode ?? .normal)
        let activeRunwayReason = manualTrigger ? nil : currentDecision?.runwayReason

        guard let assignment = BlockSelector.selectNextAssignment(
            for: provider,
            config: selectionConfig,
            blocks: blocks,
            openClaims: openClaims,
            openPRs: openPRs,
            githubUser: githubLogin,
            reservedBlockIDs: reserved,
            judgementQueue: judgementQueue,
            openFindings: openFindings,
            jurisdictions: siteData?.jurisdictions ?? [],
            myMergedPRs: myMergedPRs,
            openIssueNumbers: openIssueNumbers,
            openIssuesComplete: openIssuesComplete,
            runwayMode: activeRunwayMode,
            now: now
        ) else {
            if manualTrigger {
                lastErrorMessage = "No eligible block found for \(provider.displayName) under current Work & Steering settings."
            }
            return
        }

        if config.pinnedBlockID == assignment.blockID {
            pinBlock(nil)
        }

        let masterRunID = UUID()
        inFlightReservedBlockIDs.insert(assignment.blockID)
        if let prNum = assignment.prNumber {
            inFlightReservedBlockIDs.insert("pr-\(prNum)")
        }
        if let issueNum = assignment.findingIssueNumber {
            inFlightReservedBlockIDs.insert("finding-\(issueNum)")
        }
        invalidateSelectorCache()
        let isClaimKind = assignment.kind == .claimAndEncode || assignment.kind == .activeClaim
        if isClaimKind {
            inFlightClaimRunIDs.insert(masterRunID)
        }
        var reservationsReleased = false
        let releaseReservations = { [self] in
            guard !reservationsReleased else { return }
            reservationsReleased = true
            self.inFlightReservedBlockIDs.remove(assignment.blockID)
            if let prNum = assignment.prNumber {
                self.inFlightReservedBlockIDs.remove("pr-\(prNum)")
            }
            if let issueNum = assignment.findingIssueNumber {
                self.inFlightReservedBlockIDs.remove("finding-\(issueNum)")
            }
            self.inFlightClaimRunIDs.remove(masterRunID)
            self.invalidateSelectorCache()
        }
        defer { releaseReservations() }

        try? configStore.ensureDirectories()
        let occupiedWT = Set(activeWorktreePathsByRun.values)
        let wtResult = await AgentRunner.prepareWorktree(
            repoDirectory: config.repoDirectory,
            worktreesDirectory: configStore.worktreesDirectory,
            assignment: assignment,
            provider: provider,
            occupiedWorktreePaths: occupiedWT,
            adoptedWIPDirectory: configStore.adoptedWIPDirectory
        )

        let worktreePath: String
        switch wtResult {
        case .success(let path):
            worktreePath = path
        case .failure(let err):
            lastErrorMessage = "Worktree error: \(err.localizedDescription)"
            return
        }

        let existingHandoff = AgentRunner.readExistingHandoffFile(inWorktree: worktreePath)
        var currentProvider = provider
        var attemptedProviders: Set<ProviderID> = [provider]
        var priorContributors: [ProviderID] = []
        var relayHop = 0
        var pendingCheckpoint: RelayCheckpoint? = nil
        let maxRelays = 2
        var finalSucceeded = false
        var finalPlan = resolvedPlan(for: currentProvider, assignment: assignment)

        while true {
            let stepRunID = UUID()
            let stepConfig = config.providers[currentProvider] ?? ProviderConfig.defaultConfig(for: currentProvider)
            let plan = resolvedPlan(for: currentProvider, assignment: assignment)
            finalPlan = plan

            var prompt = PromptBuilder.buildPrompt(
                for: assignment,
                provider: currentProvider,
                config: config,
                plan: plan,
                promptStore: promptStore,
                runwayMode: activeRunwayMode,
                runwayReason: activeRunwayReason
            )
            if let checkpoint = pendingCheckpoint {
                prompt = RelayHandoff.wrapPromptWithRelayContext(basePrompt: prompt, checkpoint: checkpoint)
            } else if let leftover = existingHandoff, !leftover.isEmpty {
                prompt = """
                RESUMED PRIOR CHECKPOINT (`\(RelayHandoff.handoffFileName)` found in reused worktree):
                \(leftover)

                --- ORIGINAL ASSIGNMENT PROMPT ---
                \(prompt)
                """
            }

            let stamp = Int(Date().timeIntervalSince1970)
            let logURL = configStore.logsDirectory.appendingPathComponent(
                "\(currentProvider.rawValue)-\(assignment.blockID)-\(stamp)-\(stepRunID.uuidString.prefix(4).lowercased()).log"
            )
            let handle = ActiveProcessHandle()
            processHandles[stepRunID] = handle
            activeWorktreePathsByRun[stepRunID] = worktreePath
            let startedAt = Date()

            let initialStatusLine: String
            if let checkpoint = pendingCheckpoint {
                initialStatusLine = "Relay from \(checkpoint.fromProvider.displayName) -> \(currentProvider.displayName) on \(assignment.blockID)..."
            } else {
                initialStatusLine = "Starting \(currentProvider.displayName) (\(plan.shortBadgeLabel)) on \(assignment.blockID)..."
            }

            activeRuns[stepRunID] = ActiveRunState(
                id: stepRunID,
                provider: currentProvider,
                assignment: assignment,
                startedAt: startedAt,
                logFilePath: logURL.path,
                worktreePath: worktreePath,
                currentPhase: pendingCheckpoint != nil ? "Resuming relay" : "Starting",
                lastOutputLine: initialStatusLine
            )
            releasePendingSlot()
            invalidateSelectorCache()
            recomputeConcurrencyPlan()

            let effectiveMaxRunMinutes = (activeRunwayMode == .wrapUp)
                ? min(config.autoDragPolicy.maxRunMinutes, 25)
                : config.autoDragPolicy.maxRunMinutes
            let result = await AgentRunner.executeHeadless(
                provider: currentProvider,
                providerConfig: stepConfig,
                plan: plan,
                worktreePath: worktreePath,
                prompt: prompt,
                logURL: logURL,
                maxRunMinutes: effectiveMaxRunMinutes,
                shimsDirectory: configStore.shimsDirectory,
                locksDirectory: configStore.locksDirectory,
                maxConcurrentLakeBuilds: config.maxConcurrentLakeBuilds,
                maxConcurrentLeanProcs: config.maxConcurrentLeanProcs,
                leanThreadsPerProcess: config.leanThreadsPerProcess,
                handle: handle
            ) { [weak self] update in
                Task { @MainActor [weak self] in
                    self?.applyStreamUpdate(update, to: stepRunID)
                }
            }

            activeRuns.removeValue(forKey: stepRunID)
            lastStreamUIUpdateAt.removeValue(forKey: stepRunID)
            processHandles.removeValue(forKey: stepRunID)
            activeWorktreePathsByRun.removeValue(forKey: stepRunID)
            invalidateSelectorCache()
            recomputeConcurrencyPlan()

            if result.succeeded {
                consecutiveFailures[currentProvider] = 0
                failureBackoffUntil.removeValue(forKey: currentProvider)
                finalSucceeded = true

                let entry = RunLogEntry(
                    timestamp: startedAt,
                    provider: currentProvider,
                    assignmentKind: assignment.kind,
                    blockID: assignment.blockID,
                    succeeded: true,
                    durationSeconds: Date().timeIntervalSince(startedAt),
                    summary: pendingCheckpoint != nil ? "Relayed completion: \(result.summary)" : result.summary,
                    logFilePath: logURL.path
                )
                runHistory.insert(entry, at: 0)
                if runHistory.count > 100 {
                    runHistory = Array(runHistory.prefix(100))
                }
                try? configStore.saveHistory(runHistory)
                break
            }

            if result.cancelledByUser {
                let wasCheckpoint = checkpointRequestedRunIDs.remove(stepRunID) != nil
                let wtCheckpoint = await AgentRunner.inspectWorktreeCheckpoint(worktreePath: worktreePath)
                let pauseReason = wasCheckpoint ? "Scaled down / checkpointed by user" : "Stopped by user"
                if wasCheckpoint || wtCheckpoint.hasProgress {
                    let md = RelayHandoff.renderPauseCheckpointMarkdown(
                        provider: currentProvider,
                        modelLabel: plan.shortBadgeLabel,
                        assignment: assignment,
                        worktreePath: worktreePath,
                        statusShort: wtCheckpoint.statusShort,
                        diffStat: wtCheckpoint.diffStat,
                        aheadCommits: wtCheckpoint.aheadCommits,
                        recentLogLines: result.recentLines,
                        reason: pauseReason
                    )
                    await AgentRunner.writeHandoffFile(markdown: md, inWorktree: worktreePath)
                }

                let cancelSummary = (wasCheckpoint || wtCheckpoint.hasProgress)
                    ? "Paused & checkpointed (worktree preserved for resume)"
                    : "Stopped by user"
                let entry = RunLogEntry(
                    timestamp: startedAt,
                    provider: currentProvider,
                    assignmentKind: assignment.kind,
                    blockID: assignment.blockID,
                    succeeded: false,
                    durationSeconds: Date().timeIntervalSince(startedAt),
                    summary: cancelSummary,
                    logFilePath: logURL.path
                )
                runHistory.insert(entry, at: 0)
                if runHistory.count > 100 {
                    runHistory = Array(runHistory.prefix(100))
                }
                try? configStore.saveHistory(runHistory)
                break
            }

            let count = (consecutiveFailures[currentProvider] ?? 0) + 1
            consecutiveFailures[currentProvider] = count
            if count >= config.autoDragPolicy.maxConsecutiveFailures {
                failureBackoffUntil[currentProvider] = Date().addingTimeInterval(TimeInterval(config.autoDragPolicy.failureBackoffMinutes * 60))
            }

            var handoffNote = ""
            var nextTarget: ProviderID? = nil
            var nextCheckpoint: RelayCheckpoint? = nil

            recomputeConcurrencyPlan()
            let withinConcurrencyCap = !config.masterEnabled || (totalBusyRuns < concurrencyPlan.effectiveGlobalTarget)

            if config.autoRelayOnFailure && withinConcurrencyCap && relayHop < maxRelays && !result.cancelledByUser {
                let wtCheckpoint = await AgentRunner.inspectWorktreeCheckpoint(worktreePath: worktreePath)
                let trigger = RelayHandoff.classifyTrigger(
                    succeeded: result.succeeded,
                    timedOut: result.timedOut,
                    cancelledByUser: result.cancelledByUser,
                    summary: result.summary,
                    recentLines: result.recentLines,
                    hasWorktreeProgress: wtCheckpoint.hasProgress,
                    sourcePaceReason: paceDecisions[currentProvider]?.reason
                )
                if let trigger {
                    await refreshTelemetryAndSetup()
                    var runningCounts: [ProviderID: Int] = [:]
                    for p in ProviderID.allCases {
                        runningCounts[p] = runningCount(for: p)
                    }
                    if let targetProvider = RelayHandoff.selectRelayTarget(
                        from: currentProvider,
                        attemptedProviders: attemptedProviders,
                        assignment: assignment,
                        config: config,
                        usageSnapshots: usageSnapshots,
                        paceDecisions: paceDecisions,
                        runningCounts: runningCounts,
                        blocks: blocks,
                        judgementQueue: judgementQueue,
                        openFindings: openFindings
                    ) {
                        priorContributors.append(currentProvider)
                        let cp = RelayCheckpoint(
                            fromProvider: currentProvider,
                            fromModelLabel: plan.shortBadgeLabel,
                            toProvider: targetProvider,
                            reason: trigger,
                            assignment: assignment,
                            worktreePath: worktreePath,
                            statusShort: wtCheckpoint.statusShort,
                            diffStat: wtCheckpoint.diffStat,
                            aheadCommits: wtCheckpoint.aheadCommits,
                            recentLogLines: result.recentLines,
                            priorContributors: priorContributors,
                            relayHop: relayHop + 1
                        )
                        let md = RelayHandoff.renderHandoffMarkdown(checkpoint: cp)
                        await AgentRunner.writeHandoffFile(markdown: md, inWorktree: worktreePath)
                        handoffNote = " -> handed off to \(targetProvider.displayName) (\(trigger.label))"
                        nextTarget = targetProvider
                        nextCheckpoint = cp
                    }
                }
            }

            let entry = RunLogEntry(
                timestamp: startedAt,
                provider: currentProvider,
                assignmentKind: assignment.kind,
                blockID: assignment.blockID,
                succeeded: false,
                durationSeconds: Date().timeIntervalSince(startedAt),
                summary: result.summary + handoffNote,
                logFilePath: logURL.path
            )
            runHistory.insert(entry, at: 0)
            if runHistory.count > 100 {
                runHistory = Array(runHistory.prefix(100))
            }
            try? configStore.saveHistory(runHistory)

            if let nextTarget, let nextCheckpoint {
                currentProvider = nextTarget
                attemptedProviders.insert(nextTarget)
                relayHop += 1
                pendingCheckpoint = nextCheckpoint
                continue
            }

            break
        }

        // Optional Stage 2 blind second-reader pass for encoding runs (respects scale-down caps & skips during wrap-up)
        recomputeConcurrencyPlan()
        if finalSucceeded,
           activeRunwayMode != .wrapUp,
           config.autoSecondReaderPass,
           (assignment.kind == .claimAndEncode || assignment.kind == .activeClaim),
           let readerProvider = finalPlan.secondReaderProvider {
            var readerCfg = config.providers[readerProvider] ?? ProviderConfig.defaultConfig(for: readerProvider)
            let readerCap = concurrencyPlan.providerTargets[readerProvider]?.effectiveTarget ?? readerCfg.maxConcurrentRuns
            let globalOK = !config.masterEnabled || (totalBusyRuns < concurrencyPlan.effectiveGlobalTarget)
            let readerActive = activeRuns.values.count { $0.provider == readerProvider }
            if globalOK && readerActive < readerCap {
                if let readerModel = finalPlan.secondReaderModel, !readerModel.isEmpty {
                    readerCfg.modelOverride = readerModel
                }
                readerCfg.effort = finalPlan.secondReaderEffort
                readerCfg.strategy = .direct

                let readerPlan = ResolvedExecutionPlan(
                    provider: readerProvider,
                    strategy: .direct,
                    primaryModel: readerCfg.modelOverride,
                    primaryEffort: readerCfg.effort,
                    fallbackModel: "",
                    advisorModel: "",
                    advisorEffort: .default,
                    shortBadgeLabel: "Blind 2nd Reader"
                )
                let readerPrompt = PromptBuilder.buildSecondReaderPrompt(
                    for: assignment,
                    secondReaderProvider: readerProvider,
                    config: config,
                    promptStore: promptStore
                )
                let readerRunID = UUID()
                let readerStamp = Int(Date().timeIntervalSince1970)
                let readerLogURL = configStore.logsDirectory.appendingPathComponent("\(readerProvider.rawValue)-\(assignment.blockID)-second-reader-\(readerStamp).log")
                let readerHandle = ActiveProcessHandle()
                processHandles[readerRunID] = readerHandle
                activeWorktreePathsByRun[readerRunID] = worktreePath
                let readerStart = Date()

                activeRuns[readerRunID] = ActiveRunState(
                    id: readerRunID,
                    provider: readerProvider,
                    assignment: assignment,
                    startedAt: readerStart,
                    logFilePath: readerLogURL.path,
                    worktreePath: worktreePath,
                    currentPhase: "Blind 2nd reader",
                    lastOutputLine: "Blind second reading on \(assignment.blockID)..."
                )
                invalidateSelectorCache()
                recomputeConcurrencyPlan()

                let readerRes = await AgentRunner.executeHeadless(
                    provider: readerProvider,
                    providerConfig: readerCfg,
                    plan: readerPlan,
                    worktreePath: worktreePath,
                    prompt: readerPrompt,
                    logURL: readerLogURL,
                    maxRunMinutes: config.autoDragPolicy.maxRunMinutes,
                    shimsDirectory: configStore.shimsDirectory,
                    locksDirectory: configStore.locksDirectory,
                    maxConcurrentLakeBuilds: config.maxConcurrentLakeBuilds,
                    maxConcurrentLeanProcs: config.maxConcurrentLeanProcs,
                    leanThreadsPerProcess: config.leanThreadsPerProcess,
                    handle: readerHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.applyStreamUpdate(update, to: readerRunID)
                    }
                }

                activeRuns.removeValue(forKey: readerRunID)
                lastStreamUIUpdateAt.removeValue(forKey: readerRunID)
                processHandles.removeValue(forKey: readerRunID)
                activeWorktreePathsByRun.removeValue(forKey: readerRunID)
                invalidateSelectorCache()
                recomputeConcurrencyPlan()

                let readerEntry = RunLogEntry(
                    timestamp: readerStart,
                    provider: readerProvider,
                    assignmentKind: .crossFamilyJudge,
                    blockID: assignment.blockID,
                    succeeded: readerRes.succeeded,
                    durationSeconds: Date().timeIntervalSince(readerStart),
                    summary: "2nd Reader: \(readerRes.summary)",
                    logFilePath: readerLogURL.path
                )
                runHistory.insert(readerEntry, at: 0)
                if runHistory.count > 100 {
                    runHistory = Array(runHistory.prefix(100))
                }
                try? configStore.saveHistory(runHistory)
            }
        }

        releasePendingSlot()
        await refreshAll()
        let isDraftLifecycleRun = (assignment.kind == .findingFix)
            || (assignment.kind == .prFeedback && assignment.reason.localizedCaseInsensitiveContains("close Draft PR"))
        if isDraftLifecycleRun, let prNum = assignment.prNumber {
            if finalSucceeded && openPRs.first(where: { $0.number == prNum })?.isDraft == true {
                recentDraftPromotionCooldown[prNum] = Date().addingTimeInterval(4 * 3600)
            } else {
                recentDraftPromotionCooldown.removeValue(forKey: prNum)
            }
            invalidateSelectorCache()
        } else if assignment.kind == .prFeedback, let prNum = assignment.prNumber {
            if finalSucceeded && openPRs.first(where: { $0.number == prNum })?.needsAttention == true {
                recentDraftPromotionCooldown[prNum] = Date().addingTimeInterval(2 * 3600)
            } else {
                recentDraftPromotionCooldown.removeValue(forKey: prNum)
            }
            invalidateSelectorCache()
        }
        if assignment.kind == .findingFix, assignment.prNumber == nil,
           let issueNum = assignment.findingIssueNumber {
            let hasOpenFixPRNow = BlockSelector.hasOpenFixPR(forIssueNumber: issueNum, openPRs: openPRs)
            if finalSucceeded && !hasOpenFixPRNow {
                recentFindingAttemptCooldown[issueNum] = Date().addingTimeInterval(2 * 3600)
            } else {
                recentFindingAttemptCooldown.removeValue(forKey: issueNum)
            }
            invalidateSelectorCache()
        } else if assignment.kind == .findingDetermination,
                  let issueNum = assignment.findingIssueNumber {
            let loginLower = githubLogin?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let stillNeedsDetermination = openFindings.first(where: { $0.issueNumber == issueNum }).map { item in
                let st = item.status.lowercased()
                let alreadyCommented = loginLower.map { login in
                    item.determinationCommenters.contains(where: { $0.lowercased() == login })
                } ?? false
                return st != "confirmed" && !alreadyCommented
            } ?? false
            if finalSucceeded && stillNeedsDetermination {
                recentFindingAttemptCooldown[issueNum] = Date().addingTimeInterval(2 * 3600)
            } else {
                recentFindingAttemptCooldown.removeValue(forKey: issueNum)
            }
            invalidateSelectorCache()
        }
        releaseReservations()
        if isCloseOutModeActive {
            await advanceCloseOutOrFinish()
        } else if activeRuns.isEmpty && totalPendingStarts == 0, case .waitingForIdle = updateState {
            applyPreparedUpdate()
        } else if config.masterEnabled {
            await evaluateScheduleIfEnabled()
        }
    }

    // MARK: - Setup & Utility Actions

    func installAgyCLI() {
        guard !isSettingUpRepo else { return }
        isSettingUpRepo = true
        setupProgressMessage = "Installing Antigravity CLI (agy)..."
        Task {
            let res = await ShellHelper.run(
                executable: "/bin/bash",
                arguments: ["-lc", "curl -fsSL https://antigravity.google/cli/install.sh | bash"],
                timeoutSeconds: 120
            )
            setupProgressMessage = res.succeeded ? "Antigravity CLI installed." : "agy install failed: \(res.stderr.prefix(120))"
            isSettingUpRepo = false
            await refreshTelemetryAndSetup()
        }
    }

    func setupRepoAndXML() {
        guard !isSettingUpRepo else { return }
        isSettingUpRepo = true
        let repoDir = config.repoDirectory
        Task {
            defer { isSettingUpRepo = false }
            let fm = FileManager.default

            if !fm.fileExists(atPath: repoDir) {
                setupProgressMessage = "Forking & cloning richardsondx/lean-canadian-law..."
                _ = await ShellHelper.run(executable: "gh", arguments: ["repo", "fork", "richardsondx/lean-canadian-law", "--clone=false"], timeoutSeconds: 45)
                let parent = URL(fileURLWithPath: repoDir).deletingLastPathComponent().path
                try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
                let slug = githubLogin.map { "\($0)/lean-canadian-law" } ?? "richardsondx/lean-canadian-law"
                let cloneRes = await ShellHelper.run(executable: "gh", arguments: ["repo", "clone", slug, repoDir], timeoutSeconds: 180)
                if !cloneRes.succeeded {
                    setupProgressMessage = "Clone failed: \(cloneRes.stderr.prefix(120))"
                    return
                }
                _ = await ShellHelper.run(executable: "git", arguments: ["-C", repoDir, "remote", "add", "upstream", "https://github.com/richardsondx/lean-canadian-law.git"], timeoutSeconds: 10)
            }

            setupProgressMessage = "Fetching official Justice Canada XML..."
            let fetchRes = await ShellHelper.run(executable: "/bin/sh", arguments: ["tools/fetch-source.sh"], workingDirectory: repoDir, timeoutSeconds: 300)
            if !fetchRes.succeeded {
                setupProgressMessage = "XML fetch failed: \(fetchRes.stderr.prefix(120))"
                return
            }

            setupProgressMessage = "Parsing XML into src-data/cache.json..."
            let parseRes = await ShellHelper.run(executable: "python3", arguments: ["tools/generate.py", "parse"], workingDirectory: repoDir, timeoutSeconds: 180)
            if !parseRes.succeeded {
                setupProgressMessage = "Parse failed: \(parseRes.stderr.prefix(120))"
                return
            }

            setupProgressMessage = "Building CaLaw in Lean 4..."
            let buildRes = await ShellHelper.run(executable: "lake", arguments: ["build", "CaLaw"], workingDirectory: repoDir, timeoutSeconds: 300)
            setupProgressMessage = buildRes.succeeded ? "Repo, XML cache, and CaLaw build ready." : "lake build failed: \(buildRes.stderr.prefix(120))"
            await refreshAll()
        }
    }

    func openAuthTerminal(for id: String) {
        switch id {
        case "cli-claude":
            ShellHelper.openTerminalWithCommand("claude")
        case "cli-gemini":
            ShellHelper.openTerminalWithCommand("agy login")
        case "cli-codex":
            let overrideHome = config.providers[.codex]?.profileHomeOverride ?? ""
            if let customHome = UsageTelemetry.resolvedCustomCodexHome(overridePath: overrideHome) {
                let escaped = customHome.path.replacingOccurrences(of: "'", with: "'\\''")
                ShellHelper.openTerminalWithCommand("mkdir -p '\(escaped)' && CODEX_HOME='\(escaped)' codex login")
            } else {
                ShellHelper.openTerminalWithCommand("codex login")
            }
        case "gh":
            ShellHelper.openTerminalWithCommand("gh auth login")
        case "lean":
            ShellHelper.openTerminalWithCommand("curl -fsSL https://elan.lean-lang.org/elan-init.sh | sh -s -- -y --default-toolchain none")
        default:
            break
        }
    }

    func toggleLaunchAtLogin() {
        do {
            if launchAtLogin {
                try launchAgentManager.uninstall()
                launchAtLogin = false
            } else {
                try launchAgentManager.install()
                launchAtLogin = true
            }
        } catch {
            lastErrorMessage = "LaunchAgent error: \(error.localizedDescription)"
        }
    }

    func openConfigFolder() {
        try? configStore.ensureDirectories()
        NSWorkspace.shared.open(configStore.baseDirectory)
    }

    func openRepoFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: config.repoDirectory, isDirectory: true))
    }

    func openPath(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
    }

    func openLogFile(path: String? = nil) {
        let target = path.map { URL(fileURLWithPath: $0) } ?? launchAgentManager.logURL
        if FileManager.default.fileExists(atPath: target.path) {
            NSWorkspace.shared.open(target)
        } else {
            openConfigFolder()
        }
    }

    func openCodexProfileLogin() {
        openAuthTerminal(for: "cli-codex")
    }

    func codexProfileSignedInStatus(using targetConfig: AppConfig? = nil) -> (isCustom: Bool, displayPath: String, signedIn: Bool, planLabel: String?) {
        let cfg = targetConfig ?? config
        let overridePath = cfg.providers[.codex]?.profileHomeOverride ?? ""
        let customHome = UsageTelemetry.resolvedCustomCodexHome(overridePath: overridePath)
        let homeURL = UsageTelemetry.codexHomeDirectory(overridePath: overridePath)
        let authURL = UsageTelemetry.codexAuthURL(overridePath: overridePath)
        let fm = FileManager.default
        let authData = try? Data(contentsOf: authURL)
        let signedIn = authData != nil && fm.fileExists(atPath: authURL.path)
        let parsedPlan = authData.flatMap { UsageTelemetry.parseCodexAuthPlan($0) }
        let label = parsedPlan.flatMap { info -> String? in
            if info.isFreeOrExpired { return "Free" }
            return UsageTelemetry.formatPlanDisplayName(info.planType)
        }
        let userHome = fm.homeDirectoryForCurrentUser.path
        let displayPath = homeURL.path.hasPrefix(userHome)
            ? "~" + homeURL.path.dropFirst(userHome.count)
            : homeURL.path
        return (customHome != nil, displayPath, signedIn, label)
    }

    func openURL(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}
