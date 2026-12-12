import Foundation

public struct ClaudeBurnStatus: Equatable, Sendable {
    public var mode: String
    public var currentSummary: String
    public var claimURL: String?

    public init(mode: String, currentSummary: String, claimURL: String? = nil) {
        self.mode = mode
        self.currentSummary = currentSummary
        self.claimURL = claimURL
    }
}

public struct ClaudeUsageBridgePayload: Codable, Equatable, Sendable {
    public var weeklyPercent: Double
    public var weeklyResetsAt: Date?
    public var fiveHourPercent: Double?
    public var fiveHourResetsAt: Date?
    public var updatedAt: Date
    public var source: String?

    public init(
        weeklyPercent: Double,
        weeklyResetsAt: Date? = nil,
        fiveHourPercent: Double? = nil,
        fiveHourResetsAt: Date? = nil,
        updatedAt: Date = Date(),
        source: String? = nil
    ) {
        self.weeklyPercent = weeklyPercent
        self.weeklyResetsAt = weeklyResetsAt
        self.fiveHourPercent = fiveHourPercent
        self.fiveHourResetsAt = fiveHourResetsAt
        self.updatedAt = updatedAt
        self.source = source
    }
}

public enum UsageTelemetry {
    public static func defaultClaudeProjectsDir(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)
    }

    public static func defaultClaudeBurnDir(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".claude/burn", isDirectory: true)
    }

    public static func resolvedCustomCodexHome(overridePath: String) -> URL? {
        let trimmed = overridePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    public static func codexHomeDirectory(
        overridePath: String = "",
        fileManager: FileManager = .default
    ) -> URL {
        resolvedCustomCodexHome(overridePath: overridePath)
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }

    public static func codexSessionsDir(
        overridePath: String = "",
        fileManager: FileManager = .default
    ) -> URL {
        codexHomeDirectory(overridePath: overridePath, fileManager: fileManager)
            .appendingPathComponent("sessions", isDirectory: true)
    }

    public static func codexAuthURL(
        overridePath: String = "",
        fileManager: FileManager = .default
    ) -> URL {
        codexHomeDirectory(overridePath: overridePath, fileManager: fileManager)
            .appendingPathComponent("auth.json", isDirectory: false)
    }

    public static func codexModelsCacheURL(
        overridePath: String = "",
        fileManager: FileManager = .default
    ) -> URL {
        codexHomeDirectory(overridePath: overridePath, fileManager: fileManager)
            .appendingPathComponent("models_cache.json", isDirectory: false)
    }

    public static func defaultCodexSessionsDir(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions", isDirectory: true)
    }

    public static func defaultCodexAuthURL(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json", isDirectory: false)
    }

    public static func isFreePlanName(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        if ["free", "free_tier", "free tier", "none", "unsubscribed", "expired"].contains(trimmed) {
            return true
        }
        let tokens = trimmed.components(separatedBy: CharacterSet(charactersIn: " _-./()"))
            .filter { !$0.isEmpty }
        return tokens.contains("free")
    }

    public static func formatPlanDisplayName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch trimmed.lowercased() {
        case "free", "free_tier", "free tier": return "Free"
        case "promax": return "Pro Max"
        case "pro": return "Pro"
        case "plus": return "Plus"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        case "ultra": return "Ultra"
        case "max": return "Max"
        case "api key": return "API Key"
        default: return trimmed.capitalized
        }
    }

    public static func defaultAntigravityBrainDir(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
    }

    public static func defaultClaudeUsageBridgeURL(fileManager: FileManager = .default) -> URL {
        ConfigStore.defaultBaseDirectory(fileManager: fileManager)
            .appendingPathComponent("claude-usage-bridge.json", isDirectory: false)
    }

    public static func defaultClaudeConfigURL(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json", isDirectory: false)
    }

    public static func parseClaudeUsageBridge(_ data: Data) -> ClaudeUsageBridgePayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let weeklyPct = obj["weeklyPercent"] as? Double ?? (obj["weeklyPercent"] as? NSNumber)?.doubleValue,
              let updatedStr = obj["updatedAt"] as? String,
              let updatedAt = parseISO8601(updatedStr) else {
            return nil
        }

        let weeklyResetsAt = parseISO8601(obj["weeklyResetsAt"] as? String)
        let fiveHourPct = obj["fiveHourPercent"] as? Double ?? (obj["fiveHourPercent"] as? NSNumber)?.doubleValue
        let fiveHourResetsAt = parseISO8601(obj["fiveHourResetsAt"] as? String)
        let source = obj["source"] as? String

        return ClaudeUsageBridgePayload(
            weeklyPercent: weeklyPct,
            weeklyResetsAt: weeklyResetsAt,
            fiveHourPercent: fiveHourPct,
            fiveHourResetsAt: fiveHourResetsAt,
            updatedAt: updatedAt,
            source: source
        )
    }

    // MARK: - Antigravity CLI (`agy usage --json`)

    private struct AgyUsageEnvelope: Decodable {
        let status: String?
        let command: AgyCommand?
    }

    private struct AgyCommand: Decodable {
        let name: String?
        let data: AgyUsageData?
    }

    private struct AgyUsageData: Decodable {
        let groups: [AgyGroup]?
        let plan: String?
        let tier: String?
    }

    private struct AgyGroup: Decodable {
        let name: String
        let buckets: [AgyBucket]
    }

    private struct AgyBucket: Decodable {
        let id: String?
        let name: String?
        let window: String?
        let remaining_fraction: Double?
        let reset_time: String?
    }

    public static func parseAgyUsageJSON(_ data: Data, now: Date = Date()) -> UsageSnapshot? {
        guard let envelope = try? JSONDecoder().decode(AgyUsageEnvelope.self, from: data),
              let groups = envelope.command?.data?.groups,
              !groups.isEmpty else {
            return nil
        }

        let targetGroup = groups.first(where: { $0.name.localizedCaseInsensitiveContains("gemini") }) ?? groups[0]
        let weeklyBucket = targetGroup.buckets.first(where: { $0.window == "weekly" || ($0.id?.contains("weekly") ?? false) })
        let fiveHourBucket = targetGroup.buckets.first(where: { $0.window == "5h" || ($0.id?.contains("5h") ?? false) })

        guard let weekly = weeklyBucket, let remaining = weekly.remaining_fraction else {
            return nil
        }

        let burnPct = round2(min(100.0, max(0.0, (1.0 - remaining) * 100.0)))
        let resetsAt = parseISO8601(weekly.reset_time)
        let elapsedPct: Double
        if let resetsAt {
            elapsedPct = PaceEngine.elapsedPercent(resetsAt: resetsAt, windowSeconds: PaceEngine.weekSeconds, now: now)
        } else {
            elapsedPct = 50.0
        }

        var fiveHourBurn: Double?
        var fiveHourReset: Date?
        if let fh = fiveHourBucket, let fhRem = fh.remaining_fraction {
            fiveHourBurn = round2(min(100.0, max(0.0, (1.0 - fhRem) * 100.0)))
            fiveHourReset = parseISO8601(fh.reset_time)
        }

        let fiveHourNote = fiveHourBurn.map { String(format: " · 5h %.0f%%", $0) } ?? ""
        let detail = String(format: "%@: %.1f%% weekly used%@", targetGroup.name, burnPct, fiveHourNote)

        let rawPlan = envelope.command?.data?.tier ?? envelope.command?.data?.plan
        let isFree = isFreePlanName(rawPlan)
        let planLabel = isFree ? "Free" : formatPlanDisplayName(rawPlan)

        return UsageSnapshot(
            provider: .gemini,
            burnPct: burnPct,
            elapsedPct: elapsedPct,
            resetsAt: resetsAt,
            fiveHourBurnPct: fiveHourBurn,
            fiveHourResetsAt: fiveHourReset,
            source: .liveServerQuota,
            rawUnitsThisWeek: burnPct,
            detailLine: detail,
            measuredAt: now,
            planLabel: planLabel,
            isFreePlan: isFree
        )
    }

    public static func scanAntigravityTranscriptMB(
        brainDir: URL = defaultAntigravityBrainDir(),
        providerConfig: ProviderConfig,
        timeZone: TimeZone,
        now: Date = Date()
    ) -> UsageSnapshot {
        let window = PaceEngine.weekWindow(
            resetWeekday: providerConfig.resetWeekday,
            resetHour: providerConfig.resetHour,
            timeZone: timeZone,
            now: now
        )
        let fm = FileManager.default
        var totalBytes: UInt64 = 0
        var convCount = 0

        if let convDirs = try? fm.contentsOfDirectory(
            at: brainDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for convDir in convDirs {
                let logFile = convDir
                    .appendingPathComponent(".system_generated/logs/transcript_full.jsonl", isDirectory: false)
                guard let attrs = try? fm.attributesOfItem(atPath: logFile.path),
                      let mtime = attrs[.modificationDate] as? Date,
                      mtime >= window.weekStart,
                      let size = attrs[.size] as? NSNumber else {
                    continue
                }
                totalBytes += size.uint64Value
                convCount += 1
            }
        }

        let mb = round2(Double(totalBytes) / (1024.0 * 1024.0))
        let budget = max(1.0, providerConfig.weeklyBudgetUnits)
        let (burnPct, source): (Double, UsageSource) = computeLocalBurn(
            rawUnits: mb,
            budget: budget,
            weekID: window.weekID,
            reported: providerConfig.reportedUsage
        )

        return UsageSnapshot(
            provider: .gemini,
            burnPct: burnPct,
            elapsedPct: window.elapsedPct,
            resetsAt: window.weekEnd,
            source: source,
            rawUnitsThisWeek: mb,
            detailLine: String(format: "%.1f MiB transcripts (%d convs)", mb, convCount),
            measuredAt: now
        )
    }

    // MARK: - Codex Sessions (`~/.codex/sessions/**/*.jsonl` & `~/.codex/auth.json`)

    public struct CodexRateLimitParsed: Equatable, Sendable {
        public var timestamp: Date
        public var usedPercent: Double
        public var windowMinutes: Double
        public var resetsAt: Date
        public var planType: String?
        public var creditsPresent: Bool
        public var hasCredits: Bool
        public var creditsUnlimited: Bool
        public var creditsBalance: Double?
        public var spendControlReached: Bool

        public init(
            timestamp: Date,
            usedPercent: Double,
            windowMinutes: Double,
            resetsAt: Date,
            planType: String? = nil,
            creditsPresent: Bool = false,
            hasCredits: Bool = false,
            creditsUnlimited: Bool = false,
            creditsBalance: Double? = nil,
            spendControlReached: Bool = false
        ) {
            self.timestamp = timestamp
            self.usedPercent = usedPercent
            self.windowMinutes = windowMinutes
            self.resetsAt = resetsAt
            self.planType = planType
            self.creditsPresent = creditsPresent
            self.hasCredits = hasCredits
            self.creditsUnlimited = creditsUnlimited
            self.creditsBalance = creditsBalance
            self.spendControlReached = spendControlReached
        }
    }

    public struct CodexAuthPlanInfo: Equatable, Sendable {
        public var planType: String?
        public var isFreeOrExpired: Bool
        public var subscriptionEndedAt: Date?

        public init(planType: String?, isFreeOrExpired: Bool, subscriptionEndedAt: Date? = nil) {
            self.planType = planType
            self.isFreeOrExpired = isFreeOrExpired
            self.subscriptionEndedAt = subscriptionEndedAt
        }
    }

    private struct CodexLineEnvelope: Decodable {
        let timestamp: String?
        let payload: CodexPayload?
    }

    private struct CodexPayload: Decodable {
        let type: String?
        let rate_limits: CodexRateLimits?
    }

    private struct CodexCredits: Decodable {
        let has_credits: Bool?
        let unlimited: Bool?
        let balance: Double?

        enum CodingKeys: String, CodingKey {
            case has_credits
            case unlimited
            case balance
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.has_credits = try c.decodeIfPresent(Bool.self, forKey: .has_credits)
            self.unlimited = try c.decodeIfPresent(Bool.self, forKey: .unlimited)
            if let num = try? c.decodeIfPresent(Double.self, forKey: .balance) {
                self.balance = num
            } else if let str = try? c.decodeIfPresent(String.self, forKey: .balance),
                      let num = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
                self.balance = num
            } else {
                self.balance = nil
            }
        }
    }

    private struct CodexRateLimits: Decodable {
        let primary: CodexWindow?
        let credits: CodexCredits?
        let spend_control_reached: Bool?
        let plan_type: String?
    }

    private struct CodexWindow: Decodable {
        let used_percent: Double?
        let window_minutes: Double?
        let resets_at: Double?
    }

    public static func parseCodexAuthPlan(_ data: Data, now: Date = Date()) -> CodexAuthPlanInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let authMode = (root["auth_mode"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let apiKey = (root["OPENAI_API_KEY"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if authMode == "api_key" || (!apiKey.isEmpty && authMode != "chatgpt") {
            return CodexAuthPlanInfo(planType: "API Key", isFreeOrExpired: false, subscriptionEndedAt: nil)
        }

        guard let tokens = root["tokens"] as? [String: Any] else {
            return nil
        }
        let jwtCandidates = [tokens["id_token"] as? String, tokens["access_token"] as? String]
        for jwt in jwtCandidates {
            guard let jwt, !jwt.isEmpty else { continue }
            let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }
            var b64 = String(parts[1])
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            let rem = b64.count % 4
            if rem != 0 {
                b64 += String(repeating: "=", count: 4 - rem)
            }
            guard let payloadData = Data(base64Encoded: b64),
                  let claims = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
                  let authObj = claims["https://api.openai.com/auth"] as? [String: Any] else {
                continue
            }
            let planType = authObj["chatgpt_plan_type"] as? String
            let endedAt = parseISO8601(authObj["chatgpt_subscription_active_until"] as? String)
            let isFree = isFreePlanName(planType) || (endedAt != nil && endedAt! <= now)
            return CodexAuthPlanInfo(
                planType: planType,
                isFreeOrExpired: isFree,
                subscriptionEndedAt: endedAt
            )
        }
        return nil
    }

    private struct FileFingerprint: Hashable {
        let path: String
        let size: Int64
        let mtimeMillis: Int64

        init(url: URL, size: Int64, mtime: Date) {
            self.path = url.standardizedFileURL.path
            self.size = size
            self.mtimeMillis = Int64((mtime.timeIntervalSince1970 * 1000.0).rounded())
        }
    }

    private struct WeightedTokensKey: Hashable {
        let file: FileFingerprint
        let weekStartSec: Int64
        let strictlyAfterSec: Int64?
    }

    private struct CachedWeightedTokens {
        let weightedTokens: Double
        let records: Int
    }

    private final class TelemetryParseCache: @unchecked Sendable {
        static let shared = TelemetryParseCache()
        private let lock = NSLock()
        private var codexRateLimits: [FileFingerprint: CodexRateLimitParsed?] = [:]
        private var claudePlanUsage: [FileFingerprint: ClaudePlanUsageParsed?] = [:]
        private var claudeWeightedTokens: [WeightedTokensKey: CachedWeightedTokens] = [:]
        private var codexHits = 0
        private var claudePlanHits = 0
        private var claudeTokenHits = 0

        func clear() {
            lock.lock()
            codexRateLimits.removeAll()
            claudePlanUsage.removeAll()
            claudeWeightedTokens.removeAll()
            codexHits = 0
            claudePlanHits = 0
            claudeTokenHits = 0
            lock.unlock()
        }

        func hitCounts() -> (codexHits: Int, claudePlanHits: Int, claudeTokenHits: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (codexHits, claudePlanHits, claudeTokenHits)
        }

        func getCodexRateLimit(for key: FileFingerprint) -> CodexRateLimitParsed?? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry = codexRateLimits[key] else { return nil }
            codexHits += 1
            return entry
        }

        func setCodexRateLimit(_ value: CodexRateLimitParsed?, for key: FileFingerprint) {
            lock.lock()
            if codexRateLimits.count > 512 { codexRateLimits.removeAll() }
            codexRateLimits[key] = value
            lock.unlock()
        }

        func getClaudePlanUsage(for key: FileFingerprint) -> ClaudePlanUsageParsed?? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry = claudePlanUsage[key] else { return nil }
            claudePlanHits += 1
            return entry
        }

        func setClaudePlanUsage(_ value: ClaudePlanUsageParsed?, for key: FileFingerprint) {
            lock.lock()
            if claudePlanUsage.count > 512 { claudePlanUsage.removeAll() }
            claudePlanUsage[key] = value
            lock.unlock()
        }

        func getClaudeWeightedTokens(for key: WeightedTokensKey) -> CachedWeightedTokens? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry = claudeWeightedTokens[key] else { return nil }
            claudeTokenHits += 1
            return entry
        }

        func setClaudeWeightedTokens(_ value: CachedWeightedTokens, for key: WeightedTokensKey) {
            lock.lock()
            if claudeWeightedTokens.count > 512 { claudeWeightedTokens.removeAll() }
            claudeWeightedTokens[key] = value
            lock.unlock()
        }
    }

    public static func clearParseCacheForTesting() {
        TelemetryParseCache.shared.clear()
    }

    public static func parseCacheHitCountsForTesting() -> (codexHits: Int, claudePlanHits: Int, claudeTokenHits: Int) {
        TelemetryParseCache.shared.hitCounts()
    }

    private static func forEachLine(in data: Data, _ body: (Data.SubSequence) -> Void) {
        let newline: UInt8 = 0x0A
        var start = data.startIndex
        let end = data.endIndex
        while start < end {
            let next = data[start..<end].firstIndex(of: newline) ?? end
            if next > start {
                body(data[start..<next])
            }
            start = next < end ? data.index(after: next) : end
        }
    }

    public static func parseCodexRateLimits(fromJSONLData data: Data, fallbackTimestamp: Date = Date()) -> CodexRateLimitParsed? {
        let tokenCountMarker = Data("token_count".utf8)
        guard data.range(of: tokenCountMarker) != nil else { return nil }
        var latest: CodexRateLimitParsed?
        let decoder = JSONDecoder()
        let fractional = makeISOFormatter(fractional: true)
        let basic = makeISOFormatter(fractional: false)

        forEachLine(in: data) { lineSlice in
            guard lineSlice.range(of: tokenCountMarker) != nil,
                  let env = try? decoder.decode(CodexLineEnvelope.self, from: Data(lineSlice)),
                  env.payload?.type == "token_count",
                  let rateLimits = env.payload?.rate_limits else {
                return
            }
            let primary = rateLimits.primary
            let hasPrimary = primary?.used_percent != nil && primary?.resets_at != nil
            let creditsObj = rateLimits.credits
            guard hasPrimary || creditsObj != nil else {
                return
            }
            let ts = parseISO8601(env.timestamp, fractional: fractional, basic: basic) ?? fallbackTimestamp
            let used = primary?.used_percent ?? 100.0
            let windowMinutes = primary?.window_minutes ?? 10080.0
            let resetsAt = (primary?.resets_at).map { Date(timeIntervalSince1970: $0) } ?? ts
            let parsed = CodexRateLimitParsed(
                timestamp: ts,
                usedPercent: used,
                windowMinutes: windowMinutes,
                resetsAt: resetsAt,
                planType: rateLimits.plan_type,
                creditsPresent: creditsObj != nil,
                hasCredits: creditsObj?.has_credits ?? false,
                creditsUnlimited: creditsObj?.unlimited ?? false,
                creditsBalance: creditsObj?.balance,
                spendControlReached: rateLimits.spend_control_reached ?? false
            )
            if let existing = latest {
                if parsed.timestamp >= existing.timestamp {
                    latest = parsed
                }
            } else {
                latest = parsed
            }
        }
        return latest
    }

    public static func scanCodexSessions(
        sessionsDir: URL? = nil,
        authURL: URL? = nil,
        providerConfig: ProviderConfig,
        timeZone: TimeZone,
        now: Date = Date(),
        maxFilesToInspect: Int = 20
    ) -> UsageSnapshot {
        let fm = FileManager.default
        let customHome = resolvedCustomCodexHome(overridePath: providerConfig.profileHomeOverride)
        let effectiveSessionsDir = sessionsDir ?? codexSessionsDir(overridePath: providerConfig.profileHomeOverride)
        let effectiveAuthURL: URL?
        if let authURL {
            effectiveAuthURL = authURL
        } else if sessionsDir == nil {
            effectiveAuthURL = codexAuthURL(overridePath: providerConfig.profileHomeOverride)
        } else if sessionsDir!.standardizedFileURL == defaultCodexSessionsDir().standardizedFileURL {
            effectiveAuthURL = defaultCodexAuthURL()
        } else {
            effectiveAuthURL = nil
        }

        let authFileExists = effectiveAuthURL.map { fm.fileExists(atPath: $0.path) } ?? false
        var authPlan: CodexAuthPlanInfo?
        var authMTime: Date?
        if let effectiveAuthURL,
           let authData = try? Data(contentsOf: effectiveAuthURL) {
            authPlan = parseCodexAuthPlan(authData, now: now)
            authMTime = (try? effectiveAuthURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }

        let fallbackWindow = PaceEngine.weekWindow(
            resetWeekday: providerConfig.resetWeekday,
            resetHour: providerConfig.resetHour,
            timeZone: timeZone,
            now: now
        )

        var filesWithDates: [(url: URL, mtime: Date, size: Int64)] = []
        if let enumerator = fm.enumerator(
            at: effectiveSessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "jsonl" else { continue }
                if let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]),
                   vals.isRegularFile == true {
                    filesWithDates.append((
                        fileURL,
                        vals.contentModificationDate ?? .distantPast,
                        Int64(vals.fileSize ?? 0)
                    ))
                }
            }
        }

        filesWithDates.sort { $0.mtime > $1.mtime }
        var newestRateLimit: CodexRateLimitParsed?
        let cache = TelemetryParseCache.shared

        for entry in filesWithDates.prefix(maxFilesToInspect) {
            let fingerprint = FileFingerprint(url: entry.url, size: entry.size, mtime: entry.mtime)
            let parsed: CodexRateLimitParsed?
            if let cached = cache.getCodexRateLimit(for: fingerprint) {
                parsed = cached
            } else if let data = try? Data(contentsOf: entry.url, options: .mappedIfSafe) {
                parsed = parseCodexRateLimits(fromJSONLData: data, fallbackTimestamp: entry.mtime)
                cache.setCodexRateLimit(parsed, for: fingerprint)
            } else {
                continue
            }
            guard let parsed else { continue }
            if let existing = newestRateLimit {
                if parsed.timestamp > existing.timestamp {
                    newestRateLimit = parsed
                }
            } else {
                newestRateLimit = parsed
            }
        }

        if providerConfig.useCreditsOverPlanLimits {
            let isFree: Bool
            if let rl = newestRateLimit {
                if let sessionPlan = rl.planType {
                    if isFreePlanName(sessionPlan) {
                        isFree = true
                    } else if let authPlan, authPlan.isFreeOrExpired {
                        let authNewer = (authMTime == nil || authMTime! >= rl.timestamp)
                        let subAlreadyExpired = (authPlan.subscriptionEndedAt != nil && authPlan.subscriptionEndedAt! <= now && rl.timestamp <= authPlan.subscriptionEndedAt!)
                        isFree = authNewer || subAlreadyExpired
                    } else {
                        isFree = false
                    }
                } else {
                    isFree = authPlan?.isFreeOrExpired ?? false
                }
            } else {
                isFree = authPlan?.isFreeOrExpired ?? false
            }

            let creditElapsed: Double
            let daysLeftSuffix: String
            if let exp = providerConfig.creditExpiresAt {
                if exp <= now {
                    return UsageSnapshot(
                        provider: .codex,
                        burnPct: 100.0,
                        elapsedPct: 100.0,
                        resetsAt: exp,
                        source: newestRateLimit != nil ? .liveServerQuota : .unavailable,
                        rawUnitsThisWeek: newestRateLimit?.creditsBalance ?? 0.0,
                        detailLine: "Codex credit window expired",
                        measuredAt: now,
                        planLabel: "Credits",
                        isFreePlan: isFree,
                        hasCredits: false,
                        creditsUnlimited: newestRateLimit?.creditsUnlimited ?? false,
                        creditsBalance: newestRateLimit?.creditsBalance ?? 0.0,
                        creditsExhausted: true,
                        isCreditBurnTracking: true
                    )
                }
                let start = min(providerConfig.creditStartDate ?? now, exp.addingTimeInterval(-3600))
                let windowSecs = max(3600.0, exp.timeIntervalSince(start))
                creditElapsed = PaceEngine.elapsedPercent(resetsAt: exp, windowSeconds: windowSecs, now: now)
                let daysLeft = max(1, Int(ceil(exp.timeIntervalSince(now) / 86400.0)))
                daysLeftSuffix = " · \(daysLeft)d left"
            } else {
                creditElapsed = fallbackWindow.elapsedPct
                daysLeftSuffix = ""
            }

            guard let rl = newestRateLimit else {
                let detail: String
                if let customHome, !authFileExists {
                    detail = "Codex profile not signed in yet (\(customHome.lastPathComponent)) — sign in via Settings"
                } else if providerConfig.creditBudgetTotal > 0 {
                    detail = "Codex Credits (\(formatCredits(providerConfig.creditBudgetTotal)) cr target\(daysLeftSuffix) · awaiting first session)"
                } else {
                    detail = "Codex Credits mode active (awaiting first session)"
                }
                return UsageSnapshot(
                    provider: .codex,
                    burnPct: 0.0,
                    elapsedPct: creditElapsed,
                    resetsAt: providerConfig.creditExpiresAt ?? fallbackWindow.weekEnd,
                    source: .unavailable,
                    rawUnitsThisWeek: providerConfig.creditBudgetTotal,
                    detailLine: detail,
                    measuredAt: now,
                    planLabel: isFree ? "Free + Credits" : "Credits",
                    isFreePlan: isFree,
                    hasCredits: true,
                    creditsUnlimited: false,
                    creditsBalance: providerConfig.creditBudgetTotal > 0 ? providerConfig.creditBudgetTotal : nil,
                    creditsExhausted: false,
                    isCreditBurnTracking: true
                )
            }

            let exhausted = rl.spendControlReached
                || (rl.creditsPresent && !rl.creditsUnlimited && (!rl.hasCredits || (rl.creditsBalance ?? 0.0) <= 0.0))
            if exhausted {
                return UsageSnapshot(
                    provider: .codex,
                    burnPct: 100.0,
                    elapsedPct: creditElapsed,
                    resetsAt: providerConfig.creditExpiresAt ?? rl.resetsAt,
                    source: .liveServerQuota,
                    rawUnitsThisWeek: rl.creditsBalance ?? 0.0,
                    detailLine: rl.spendControlReached
                        ? "Codex spend control reached"
                        : "Codex credits exhausted (0 cr remaining)",
                    measuredAt: now,
                    planLabel: "Credits",
                    isFreePlan: isFree,
                    hasCredits: false,
                    creditsUnlimited: rl.creditsUnlimited,
                    creditsBalance: rl.creditsBalance ?? 0.0,
                    creditsExhausted: true,
                    isCreditBurnTracking: true
                )
            }

            let burnPct: Double
            if let bal = rl.creditsBalance, !rl.creditsUnlimited, providerConfig.creditBudgetTotal > 0 {
                let effectiveTotal = max(providerConfig.creditBudgetTotal, bal)
                burnPct = round2(min(100.0, max(0.0, ((effectiveTotal - bal) / effectiveTotal) * 100.0)))
            } else {
                burnPct = 0.0
            }

            let basePlan = isFree ? "Free" : (formatPlanDisplayName(rl.planType ?? authPlan?.planType) ?? "Paid")
            let planPctStr = "plan \(Int(round(rl.usedPercent)))%"
            let detail: String
            if rl.creditsUnlimited {
                detail = "Codex Unlimited Credits\(daysLeftSuffix) (\(planPctStr))"
            } else if let bal = rl.creditsBalance {
                if providerConfig.creditBudgetTotal > 0 {
                    let effectiveTotal = max(providerConfig.creditBudgetTotal, bal)
                    detail = "Codex Credits: \(formatCredits(bal)) / \(formatCredits(effectiveTotal)) cr left\(daysLeftSuffix) (\(planPctStr))"
                } else {
                    detail = "Codex Credits: \(formatCredits(bal)) cr left\(daysLeftSuffix) (\(planPctStr))"
                }
            } else {
                detail = "Codex Credits mode\(daysLeftSuffix) (\(planPctStr))"
            }

            return UsageSnapshot(
                provider: .codex,
                burnPct: burnPct,
                elapsedPct: creditElapsed,
                resetsAt: providerConfig.creditExpiresAt ?? rl.resetsAt,
                fiveHourBurnPct: nil,
                source: .liveServerQuota,
                rawUnitsThisWeek: rl.creditsBalance ?? burnPct,
                detailLine: detail,
                measuredAt: now,
                planLabel: "\(basePlan) + Credits",
                isFreePlan: isFree,
                hasCredits: rl.hasCredits || !rl.creditsPresent,
                creditsUnlimited: rl.creditsUnlimited,
                creditsBalance: rl.creditsBalance,
                creditsExhausted: false,
                isCreditBurnTracking: true
            )
        }

        guard let rl = newestRateLimit else {
            if let authPlan, authPlan.isFreeOrExpired {
                return UsageSnapshot(
                    provider: .codex,
                    burnPct: 0.0,
                    elapsedPct: fallbackWindow.elapsedPct,
                    resetsAt: fallbackWindow.weekEnd,
                    source: .unavailable,
                    rawUnitsThisWeek: 0.0,
                    detailLine: "Codex Free plan (no active paid subscription) — skipped",
                    measuredAt: now,
                    planLabel: "Free",
                    isFreePlan: true
                )
            }
            if let customHome, !authFileExists {
                return UsageSnapshot(
                    provider: .codex,
                    burnPct: 0.0,
                    elapsedPct: fallbackWindow.elapsedPct,
                    resetsAt: fallbackWindow.weekEnd,
                    source: .unavailable,
                    rawUnitsThisWeek: 0.0,
                    detailLine: "Codex profile not signed in yet (\(customHome.lastPathComponent))",
                    measuredAt: now
                )
            }
            return UsageSnapshot(
                provider: .codex,
                burnPct: 0.0,
                elapsedPct: fallbackWindow.elapsedPct,
                resetsAt: fallbackWindow.weekEnd,
                source: .unavailable,
                rawUnitsThisWeek: 0.0,
                detailLine: "No Codex token_count rate_limits found",
                measuredAt: now
            )
        }

        let isFree: Bool
        if let sessionPlan = rl.planType {
            if isFreePlanName(sessionPlan) {
                isFree = true
            } else if let authPlan, authPlan.isFreeOrExpired {
                // If auth.json was updated at or after the stale session, or the JWT sub expiry timestamp already passed, trust auth.json
                let authNewer = (authMTime == nil || authMTime! >= rl.timestamp)
                let subAlreadyExpired = (authPlan.subscriptionEndedAt != nil && authPlan.subscriptionEndedAt! <= now && rl.timestamp <= authPlan.subscriptionEndedAt!)
                isFree = authNewer || subAlreadyExpired
            } else {
                isFree = false
            }
        } else {
            isFree = authPlan?.isFreeOrExpired ?? false
        }

        let planLabel = isFree ? "Free" : formatPlanDisplayName(rl.planType ?? authPlan?.planType)

        if rl.resetsAt <= now {
            let detail: String
            if isFree {
                if rl.hasCredits, let bal = rl.creditsBalance, bal > 0 {
                    detail = "Codex Free plan (\(formatCredits(bal)) cr available — enable Credit Burn in Settings)"
                } else {
                    detail = "Codex Free plan (window reset) — skipped"
                }
            } else {
                detail = "Codex window reset (0.0% used)"
            }
            return UsageSnapshot(
                provider: .codex,
                burnPct: 0.0,
                elapsedPct: 0.0,
                resetsAt: rl.resetsAt.addingTimeInterval(rl.windowMinutes * 60.0),
                source: .liveServerQuota,
                rawUnitsThisWeek: 0.0,
                detailLine: detail,
                measuredAt: now,
                planLabel: planLabel,
                isFreePlan: isFree,
                hasCredits: rl.hasCredits,
                creditsUnlimited: rl.creditsUnlimited,
                creditsBalance: rl.creditsBalance
            )
        }

        let elapsed = PaceEngine.elapsedPercent(
            resetsAt: rl.resetsAt,
            windowSeconds: max(60.0, rl.windowMinutes * 60.0),
            now: now
        )
        let burn = round2(min(100.0, max(0.0, rl.usedPercent)))
        let days = rl.windowMinutes / 1440.0
        let detail: String
        if isFree {
            if rl.hasCredits, let bal = rl.creditsBalance, bal > 0 {
                detail = "Codex Free plan (\(formatCredits(bal)) cr available — enable Credit Burn in Settings)"
            } else {
                detail = String(format: "Codex Free plan: %.1f%% used (%.0fd window) — skipped", burn, days)
            }
        } else if let planLabel {
            detail = String(format: "Codex %@: %.1f%% used (%.0fd window)", planLabel, burn, days)
        } else {
            detail = String(format: "Codex server limit: %.1f%% used (%.0fd window)", burn, days)
        }
        return UsageSnapshot(
            provider: .codex,
            burnPct: burn,
            elapsedPct: elapsed,
            resetsAt: rl.resetsAt,
            source: .liveServerQuota,
            rawUnitsThisWeek: burn,
            detailLine: detail,
            measuredAt: now,
            planLabel: planLabel,
            isFreePlan: isFree,
            hasCredits: rl.hasCredits,
            creditsUnlimited: rl.creditsUnlimited,
            creditsBalance: rl.creditsBalance
        )
    }

    // MARK: - Claude Projects (`~/.claude/projects/*/*.jsonl`)

    public struct ClaudePlanUsageParsed: Equatable, Sendable {
        public var timestamp: Date
        public var planName: String?
        public var weeklyPercent: Double
        public var weeklyResetsAt: Date?
        public var fiveHourPercent: Double?
        public var fiveHourResetsAt: Date?
    }

    private struct ClaudeLineEnvelope: Decodable {
        let timestamp: String?
        let message: ClaudeMessage?
    }

    private struct ClaudeMessage: Decodable {
        let usage: ClaudeUsage?
    }

    private struct ClaudeUsage: Decodable {
        let input_tokens: Double?
        let output_tokens: Double?
        let cache_creation_input_tokens: Double?
        let cache_read_input_tokens: Double?
    }

    public static func parseClaudeConfigPlan(_ data: Data) -> (planName: String?, isFree: Bool)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oa = root["oauthAccount"] as? [String: Any] else {
            return nil
        }
        let display = (oa["planDisplayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let orgType = (oa["organizationType"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let billingType = (oa["billingType"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isFree = isFreePlanName(display)
            || orgType.lowercased().contains("free")
            || billingType.lowercased() == "free"
        let formatted = formatPlanDisplayName((display?.isEmpty == false) ? display : (isFree ? "free" : nil))
        return (formatted, isFree)
    }

    public static func parseClaudeCachedUsageUtilization(_ data: Data) -> ClaudePlanUsageParsed? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cached = root["cachedUsageUtilization"] as? [String: Any],
              let fetchedAtMs = (cached["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let utilization = cached["utilization"] as? [String: Any] else {
            return nil
        }

        let fetchedAt = Date(timeIntervalSince1970: fetchedAtMs / 1000.0)
        var weeklyPct: Double?
        var weeklyResetsAt: Date?
        if let sevenDay = utilization["seven_day"] as? [String: Any],
           let pct = (sevenDay["utilization"] as? NSNumber)?.doubleValue {
            weeklyPct = pct
            weeklyResetsAt = parseISO8601(sevenDay["resets_at"] as? String)
        } else if let limits = utilization["limits"] as? [[String: Any]],
                  let weeklyAll = limits.first(where: { ($0["kind"] as? String) == "weekly_all" }),
                  let pct = (weeklyAll["percent"] as? NSNumber)?.doubleValue {
            weeklyPct = pct
            weeklyResetsAt = parseISO8601(weeklyAll["resets_at"] as? String)
        }

        guard let weeklyPct else { return nil }

        var fiveHourPct: Double?
        var fiveHourResetsAt: Date?
        if let fiveHour = utilization["five_hour"] as? [String: Any],
           let pct = (fiveHour["utilization"] as? NSNumber)?.doubleValue {
            fiveHourPct = pct
            fiveHourResetsAt = parseISO8601(fiveHour["resets_at"] as? String)
        }

        return ClaudePlanUsageParsed(
            timestamp: fetchedAt,
            planName: nil,
            weeklyPercent: weeklyPct,
            weeklyResetsAt: weeklyResetsAt,
            fiveHourPercent: fiveHourPct,
            fiveHourResetsAt: fiveHourResetsAt
        )
    }

    public static func parseClaudePlanUsage(fromJSONLData data: Data, fallbackTimestamp: Date = Date()) -> ClaudePlanUsageParsed? {
        let percentUsedMarker = Data("percentUsed".utf8)
        let windowsMarker = Data("windows".utf8)
        guard data.range(of: percentUsedMarker) != nil,
              data.range(of: windowsMarker) != nil else {
            return nil
        }
        var latest: ClaudePlanUsageParsed?
        let fractional = makeISOFormatter(fractional: true)
        let basic = makeISOFormatter(fractional: false)

        forEachLine(in: data) { lineSlice in
            guard lineSlice.range(of: percentUsedMarker) != nil,
                  lineSlice.range(of: windowsMarker) != nil,
                  let root = try? JSONSerialization.jsonObject(with: Data(lineSlice)) as? [String: Any],
                  (root["type"] as? String) != "api-request-blob",
                  let message = root["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else {
                return
            }

            let lineTimestamp = parseISO8601(root["timestamp"] as? String, fractional: fractional, basic: basic) ?? fallbackTimestamp

            for block in content where (block["type"] as? String) == "tool_result" {
                var candidateTexts: [String] = []
                if let rawStr = block["content"] as? String {
                    candidateTexts.append(rawStr)
                } else if let parts = block["content"] as? [[String: Any]] {
                    for part in parts {
                        if let t = part["text"] as? String {
                            candidateTexts.append(t)
                        }
                    }
                }

                for jsonText in candidateTexts where jsonText.contains("\"percentUsed\"") {
                    guard let payloadData = jsonText.data(using: .utf8),
                          let payloadObj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
                          let plan = payloadObj["plan"] as? [String: Any],
                          (plan["status"] as? String)?.lowercased() == "ok",
                          let windows = plan["windows"] as? [[String: Any]] else {
                        continue
                    }

                    let planName = plan["plan"] as? String
                    var weeklyPct: Double?
                    var weeklyResetsAt: Date?
                    var fiveHourPct: Double?
                    var fiveHourResetsAt: Date?

                    for win in windows {
                        let label = (win["label"] as? String ?? "").lowercased()
                        guard let pct = (win["percentUsed"] as? NSNumber)?.doubleValue else { continue }
                        let resets = parseISO8601(win["resetsAt"] as? String, fractional: fractional, basic: basic)
                        if label.contains("weekly") && label.contains("all") {
                            weeklyPct = pct
                            weeklyResetsAt = resets
                        } else if label.contains("weekly") && weeklyPct == nil {
                            weeklyPct = pct
                            weeklyResetsAt = resets
                        } else if (label.contains("5") || label.contains("hour") || label.contains("session")) && fiveHourPct == nil {
                            fiveHourPct = pct
                            fiveHourResetsAt = resets
                        }
                    }

                    guard let weeklyPct else { continue }
                    let parsed = ClaudePlanUsageParsed(
                        timestamp: lineTimestamp,
                        planName: planName,
                        weeklyPercent: weeklyPct,
                        weeklyResetsAt: weeklyResetsAt,
                        fiveHourPercent: fiveHourPct,
                        fiveHourResetsAt: fiveHourResetsAt
                    )
                    if let existing = latest {
                        if parsed.timestamp >= existing.timestamp {
                            latest = parsed
                        }
                    } else {
                        latest = parsed
                    }
                }
            }
        }
        return latest
    }

    public static func parseClaudeWeightedTokens(
        fromJSONLData data: Data,
        weekStart: Date,
        strictlyAfter: Date? = nil
    ) -> (weightedTokens: Double, records: Int) {
        let usageMarker = Data("\"usage\"".utf8)
        guard data.range(of: usageMarker) != nil else { return (0, 0) }
        let decoder = JSONDecoder()
        let fractional = makeISOFormatter(fractional: true)
        let basic = makeISOFormatter(fractional: false)
        var weighted = 0.0
        var count = 0

        forEachLine(in: data) { lineSlice in
            guard lineSlice.range(of: usageMarker) != nil,
                  let env = try? decoder.decode(ClaudeLineEnvelope.self, from: Data(lineSlice)),
                  let usage = env.message?.usage else {
                return
            }
            let ts = parseISO8601(env.timestamp, fractional: fractional, basic: basic)
            if let after = strictlyAfter {
                guard let ts, ts > after else { return }
            } else if let ts, ts < weekStart {
                return
            }
            let input = usage.input_tokens ?? 0
            let output = usage.output_tokens ?? 0
            let cacheCreate = usage.cache_creation_input_tokens ?? 0
            let cacheRead = usage.cache_read_input_tokens ?? 0
            weighted += input + (output * 5.0) + (cacheCreate * 1.25) + (cacheRead * 0.1)
            count += 1
        }
        return (weighted, count)
    }

    private static func cachedClaudeWeightedTokens(
        entry: (url: URL, mtime: Date, size: Int64),
        weekStart: Date,
        strictlyAfter: Date? = nil
    ) -> (weightedTokens: Double, records: Int) {
        let fingerprint = FileFingerprint(url: entry.url, size: entry.size, mtime: entry.mtime)
        let key = WeightedTokensKey(
            file: fingerprint,
            weekStartSec: Int64(weekStart.timeIntervalSince1970.rounded()),
            strictlyAfterSec: strictlyAfter.map { Int64($0.timeIntervalSince1970.rounded()) }
        )
        let cache = TelemetryParseCache.shared
        if let cached = cache.getClaudeWeightedTokens(for: key) {
            return (cached.weightedTokens, cached.records)
        }
        guard let data = try? Data(contentsOf: entry.url, options: .mappedIfSafe) else {
            return (0, 0)
        }
        let parsed = parseClaudeWeightedTokens(
            fromJSONLData: data,
            weekStart: weekStart,
            strictlyAfter: strictlyAfter
        )
        cache.setClaudeWeightedTokens(
            CachedWeightedTokens(weightedTokens: parsed.weightedTokens, records: parsed.records),
            for: key
        )
        return parsed
    }

    public static func scanClaudeUsage(
        projectsDir: URL = defaultClaudeProjectsDir(),
        providerConfig: ProviderConfig,
        timeZone: TimeZone,
        now: Date = Date(),
        bridgeURL: URL = defaultClaudeUsageBridgeURL(),
        claudeConfigURL: URL? = nil
    ) -> UsageSnapshot {
        let window = PaceEngine.weekWindow(
            resetWeekday: providerConfig.resetWeekday,
            resetHour: providerConfig.resetHour,
            timeZone: timeZone,
            now: now
        )
        let effectiveClaudeConfigURL = claudeConfigURL
            ?? (projectsDir.standardizedFileURL == defaultClaudeProjectsDir().standardizedFileURL ? defaultClaudeConfigURL() : nil)

        let fm = FileManager.default
        var jsonlFiles: [(url: URL, mtime: Date, size: Int64)] = []

        if let enumerator = fm.enumerator(
            at: projectsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true {
                    let dirName = fileURL.lastPathComponent
                    if dirName == "subagents" || dirName == "workflows" {
                        enumerator.skipDescendants()
                        continue
                    }
                }
                guard fileURL.pathExtension == "jsonl",
                      vals?.isRegularFile == true,
                      let mtime = vals?.contentModificationDate else {
                    continue
                }
                jsonlFiles.append((fileURL, mtime, Int64(vals?.fileSize ?? 0)))
            }
            jsonlFiles.sort { $0.mtime > $1.mtime }
        }

        // Gather all live candidates without retaining 100s of MB in RAM:
        // 1) Top-level session JSONLs (`percentUsed` byte pre-check + fingerprint cache skips unchanged files cleanly)
        let topEntries = Array(jsonlFiles.prefix(80))
        var candidates: [ClaudePlanUsageParsed] = []
        let cache = TelemetryParseCache.shared
        for entry in topEntries {
            let fingerprint = FileFingerprint(url: entry.url, size: entry.size, mtime: entry.mtime)
            let parsed: ClaudePlanUsageParsed?
            if let cached = cache.getClaudePlanUsage(for: fingerprint) {
                parsed = cached
            } else if let data = try? Data(contentsOf: entry.url, options: .mappedIfSafe) {
                parsed = parseClaudePlanUsage(fromJSONLData: data, fallbackTimestamp: entry.mtime)
                cache.setClaudePlanUsage(parsed, for: fingerprint)
            } else {
                continue
            }
            if let parsed {
                candidates.append(parsed)
            }
        }

        // 2) LeanLawBar fresh usage bridge
        if let bridgeData = try? Data(contentsOf: bridgeURL),
           let bridge = parseClaudeUsageBridge(bridgeData) {
            let notExpired = bridge.weeklyResetsAt == nil || bridge.weeklyResetsAt! > now
            let ageSeconds = now.timeIntervalSince(bridge.updatedAt)
            if notExpired && ageSeconds >= -300 && ageSeconds <= 3 * 3600 {
                candidates.append(ClaudePlanUsageParsed(
                    timestamp: bridge.updatedAt,
                    planName: bridge.source ?? "bridge",
                    weeklyPercent: bridge.weeklyPercent,
                    weeklyResetsAt: bridge.weeklyResetsAt,
                    fiveHourPercent: bridge.fiveHourPercent,
                    fiveHourResetsAt: bridge.fiveHourResetsAt
                ))
            }
        }

        // 3) ~/.claude.json cachedUsageUtilization + account plan
        var claudeConfigPlan: (planName: String?, isFree: Bool)?
        if let cfgURL = effectiveClaudeConfigURL,
           let cfgData = try? Data(contentsOf: cfgURL) {
            claudeConfigPlan = parseClaudeConfigPlan(cfgData)
            if let cached = parseClaudeCachedUsageUtilization(cfgData) {
                candidates.append(cached)
            }
        }

        let activeCandidates = candidates.filter { c in
            if let resetsAt = c.weeklyResetsAt {
                return resetsAt > now
            }
            return now.timeIntervalSince(c.timestamp) <= 36 * 3600
        }

        if let live = activeCandidates.max(by: { $0.timestamp < $1.timestamp }) {
            // Only inspect top-level session JSONLs modified after `live.timestamp` for post-snapshot token delta.
            var deltaTokens = 0.0
            for entry in topEntries where entry.mtime > live.timestamp {
                deltaTokens += cachedClaudeWeightedTokens(
                    entry: entry,
                    weekStart: window.weekStart,
                    strictlyAfter: live.timestamp
                ).weightedTokens
            }
            let inferredCapacity = 500_000_000.0
            let deltaPct = deltaTokens > 0
                ? min(8.0, (deltaTokens / inferredCapacity) * 100.0)
                : 0.0
            let burn = round2(min(100.0, max(0.0, live.weeklyPercent + deltaPct)))
            let elapsed: Double
            if let resetsAt = live.weeklyResetsAt {
                elapsed = PaceEngine.elapsedPercent(
                    resetsAt: resetsAt,
                    windowSeconds: PaceEngine.weekSeconds,
                    now: now
                )
            } else {
                elapsed = window.elapsedPct
            }
            let effectivePlanName = live.planName ?? claudeConfigPlan?.planName
            let isFree = isFreePlanName(effectivePlanName) || (claudeConfigPlan?.isFree ?? false)
            let planLabel = isFree ? "Free" : formatPlanDisplayName(effectivePlanName)
            let planTitle = effectivePlanName.map { "Claude \($0)" } ?? "Claude"
            let resetNote: String
            if let resetsAt = live.weeklyResetsAt {
                let hrsLeft = max(0, Int((resetsAt.timeIntervalSince(now) / 3600.0).rounded()))
                resetNote = hrsLeft >= 24 ? " · resets in \(hrsLeft / 24)d \(hrsLeft % 24)h" : " · resets in \(hrsLeft)h"
            } else {
                resetNote = ""
            }
            let fh = live.fiveHourPercent.map { round2(min(100.0, max(0.0, $0))) }
            let fhNote = fh.map { String(format: " · 5h %.0f%%", $0) } ?? ""
            let detail = String(format: "%@: %.1f%% weekly%@%@", planTitle, burn, resetNote, fhNote)

            return UsageSnapshot(
                provider: .claude,
                burnPct: burn,
                elapsedPct: elapsed,
                resetsAt: live.weeklyResetsAt ?? window.weekEnd,
                fiveHourBurnPct: fh,
                fiveHourResetsAt: live.fiveHourResetsAt,
                source: .liveServerQuota,
                rawUnitsThisWeek: deltaTokens,
                detailLine: detail,
                measuredAt: now,
                planLabel: planLabel,
                isFreePlan: isFree
            )
        }

        // Check if we crossed a recent reset boundary (< 7 days old) with no newer live reading yet.
        let recentlyExpired = candidates.filter { c in
            guard let resetsAt = c.weeklyResetsAt, resetsAt <= now else { return false }
            return now.timeIntervalSince(resetsAt) < PaceEngine.weekSeconds
        }
        var weightedTokens = 0.0
        var sessionFiles = 0
        if let expired = recentlyExpired.max(by: { ($0.weeklyResetsAt ?? $0.timestamp) < ($1.weeklyResetsAt ?? $1.timestamp) }),
           let resetsAt = expired.weeklyResetsAt {
            var postResetTokens = 0.0
            for entry in topEntries where entry.mtime > resetsAt {
                let parsed = cachedClaudeWeightedTokens(
                    entry: entry,
                    weekStart: window.weekStart,
                    strictlyAfter: resetsAt
                )
                if parsed.records > 0 {
                    postResetTokens += parsed.weightedTokens
                    sessionFiles += 1
                }
            }
            if postResetTokens == 0 {
                let isFree = claudeConfigPlan?.isFree ?? false
                let planLabel = isFree ? "Free" : claudeConfigPlan?.planName
                return UsageSnapshot(
                    provider: .claude,
                    burnPct: 0.0,
                    elapsedPct: 0.0,
                    resetsAt: resetsAt.addingTimeInterval(PaceEngine.weekSeconds),
                    source: .liveServerQuota,
                    rawUnitsThisWeek: 0.0,
                    detailLine: "Claude window reset (0.0% used)",
                    measuredAt: now,
                    planLabel: planLabel,
                    isFreePlan: isFree
                )
            }
            weightedTokens = postResetTokens
        } else {
            for entry in jsonlFiles.prefix(60) where entry.mtime >= window.weekStart {
                let parsed = cachedClaudeWeightedTokens(entry: entry, weekStart: window.weekStart)
                if parsed.records > 0 {
                    weightedTokens += parsed.weightedTokens
                    sessionFiles += 1
                }
            }
        }

        let budget = max(1.0, providerConfig.weeklyBudgetUnits)
        let (burnPct, source) = computeLocalBurn(
            rawUnits: weightedTokens,
            budget: budget,
            weekID: window.weekID,
            reported: providerConfig.reportedUsage
        )

        let millions = weightedTokens / 1_000_000.0
        let suffix = source == .calibratedLocal ? " · calibrated" : " · uncalibrated"
        let isFree = claudeConfigPlan?.isFree ?? false
        let planLabel = isFree ? "Free" : claudeConfigPlan?.planName
        return UsageSnapshot(
            provider: .claude,
            burnPct: burnPct,
            elapsedPct: window.elapsedPct,
            resetsAt: window.weekEnd,
            source: sessionFiles == 0 && providerConfig.reportedUsage?.weekID != window.weekID ? .localTokenLog : source,
            rawUnitsThisWeek: weightedTokens,
            detailLine: String(format: "%.2fM weighted tok (%d files%@)", millions, sessionFiles, suffix),
            measuredAt: now,
            planLabel: planLabel,
            isFreePlan: isFree
        )
    }

    public static func readClaudeBurnSummary(burnDir: URL = defaultClaudeBurnDir()) -> ClaudeBurnStatus? {
        let currentURL = burnDir.appendingPathComponent("current.md", isDirectory: false)
        let stateURL = burnDir.appendingPathComponent("state.json", isDirectory: false)
        let fm = FileManager.default
        guard fm.fileExists(atPath: currentURL.path) || fm.fileExists(atPath: stateURL.path) else {
            return nil
        }

        var mode = "unknown"
        if let stateData = try? Data(contentsOf: stateURL),
           let obj = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any],
           let m = obj["mode"] as? String {
            mode = m
        }

        let currentText = (try? String(contentsOf: currentURL, encoding: .utf8)) ?? ""
        let firstLine = currentText
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? "No active current.md"

        var claimURL: String?
        if let range = currentText.range(of: #"https://github\.com/[^\s)]+"#, options: .regularExpression) {
            claimURL = String(currentText[range])
        }

        return ClaudeBurnStatus(mode: mode, currentSummary: firstLine, claimURL: claimURL)
    }

    // MARK: - Helpers

    private static func computeLocalBurn(
        rawUnits: Double,
        budget: Double,
        weekID: String,
        reported: ReportedUsageSnapshot?
    ) -> (Double, UsageSource) {
        if let reported, reported.weekID == weekID {
            let delta = max(0.0, rawUnits - reported.baselineRawUnits)
            let est = reported.pct + (delta / budget) * 100.0
            return (round2(min(100.0, max(0.0, est))), .calibratedLocal)
        }
        let est = (rawUnits / budget) * 100.0
        return (round2(min(100.0, max(0.0, est))), .localTokenLog)
    }

    private static func makeISOFormatter(fractional: Bool) -> ISO8601DateFormatter {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return fmt
    }

    private static func parseISO8601(
        _ value: String?,
        fractional: ISO8601DateFormatter,
        basic: ISO8601DateFormatter
    ) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return fractional.date(from: value) ?? basic.date(from: value)
    }

    public static func parseISO8601(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return makeISOFormatter(fractional: true).date(from: value)
            ?? makeISOFormatter(fractional: false).date(from: value)
    }

    public static func formatCredits(_ value: Double) -> String {
        let rounded = Int(max(0.0, value).rounded())
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        fmt.usesGroupingSeparator = true
        fmt.locale = Locale(identifier: "en_US")
        return fmt.string(from: NSNumber(value: rounded)) ?? String(rounded)
    }

    private static func round2(_ v: Double) -> Double {
        (v * 100.0).rounded() / 100.0
    }
}
