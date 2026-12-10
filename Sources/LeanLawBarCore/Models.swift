import Foundation

public enum ProviderID: String, CaseIterable, Codable, Identifiable, Sendable {
    case claude
    case gemini
    case codex

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .gemini: return "Gemini (AGY)"
        case .codex: return "Codex"
        }
    }

    public var modelFamily: String {
        switch self {
        case .claude: return "Anthropic Claude"
        case .gemini: return "Google Gemini"
        case .codex: return "OpenAI Codex"
        }
    }

    public var verificationKeywords: [String] {
        switch self {
        case .claude: return ["anthropic", "claude"]
        case .gemini: return ["google", "gemini"]
        case .codex: return ["openai", "codex", "gpt"]
        }
    }

    public var symbolName: String {
        switch self {
        case .claude: return "sparkles"
        case .gemini: return "diamond.fill"
        case .codex: return "terminal.fill"
        }
    }

    public var defaultExecutableName: String {
        switch self {
        case .claude: return "claude"
        case .gemini: return "agy"
        case .codex: return "codex"
        }
    }
}

public enum Weekday: String, CaseIterable, Codable, Identifiable, Sendable {
    case monday
    case tuesday
    case wednesday
    case thursday
    case friday
    case saturday
    case sunday

    public var id: String { rawValue }

    public var displayName: String {
        rawValue.capitalized
    }

    /// Calendar weekday index (1 = Sunday, 2 = Monday, ... 7 = Saturday)
    public var calendarWeekday: Int {
        switch self {
        case .sunday: return 1
        case .monday: return 2
        case .tuesday: return 3
        case .wednesday: return 4
        case .thursday: return 5
        case .friday: return 6
        case .saturday: return 7
        }
    }
}

public enum OverrideState: Codable, Equatable, Sendable {
    case none
    case until(Date)
    case permanent

    public func isActive(at now: Date = Date()) -> Bool {
        switch self {
        case .none: return false
        case .permanent: return true
        case .until(let date): return date > now
        }
    }

    public var label: String {
        switch self {
        case .none:
            return "Off"
        case .permanent:
            return "Always"
        case .until(let date):
            let remaining = max(0, Int(date.timeIntervalSinceNow.rounded()))
            let hours = remaining / 3600
            let mins = (remaining % 3600) / 60
            if hours > 0 {
                return "\(hours)h \(mins)m"
            }
            return "\(mins)m"
        }
    }
}

public struct ReportedUsageSnapshot: Codable, Equatable, Sendable {
    public var pct: Double
    public var recordedAt: Date
    public var weekID: String
    public var baselineRawUnits: Double

    public init(pct: Double, recordedAt: Date, weekID: String, baselineRawUnits: Double) {
        self.pct = pct
        self.recordedAt = recordedAt
        self.weekID = weekID
        self.baselineRawUnits = baselineRawUnits
    }
}

public enum PermissionProfile: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case acceptEdits

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto (Sandboxed)"
        case .acceptEdits: return "Accept Edits"
        }
    }
}

public struct ProviderConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var runOnlyWhenUnderPace: Bool
    public var resetWeekday: Weekday
    public var resetHour: Int
    public var weeklyBudgetUnits: Double
    public var reserveHeadroomPct: Double
    public var paceSlackPct: Double
    public var overrideState: OverrideState
    public var reportedUsage: ReportedUsageSnapshot?
    public var modelOverride: String
    public var cliPathOverride: String
    public var permissionProfile: PermissionProfile

    public init(
        enabled: Bool = true,
        runOnlyWhenUnderPace: Bool = true,
        resetWeekday: Weekday = .monday,
        resetHour: Int = 0,
        weeklyBudgetUnits: Double = 100.0,
        reserveHeadroomPct: Double = 15.0,
        paceSlackPct: Double = 0.0,
        overrideState: OverrideState = .none,
        reportedUsage: ReportedUsageSnapshot? = nil,
        modelOverride: String = "",
        cliPathOverride: String = "",
        permissionProfile: PermissionProfile = .auto
    ) {
        self.enabled = enabled
        self.runOnlyWhenUnderPace = runOnlyWhenUnderPace
        self.resetWeekday = resetWeekday
        self.resetHour = min(23, max(0, resetHour))
        self.weeklyBudgetUnits = max(1.0, weeklyBudgetUnits)
        self.reserveHeadroomPct = min(90.0, max(0.0, reserveHeadroomPct))
        self.paceSlackPct = min(50.0, max(-25.0, paceSlackPct))
        self.overrideState = overrideState
        self.reportedUsage = reportedUsage
        self.modelOverride = modelOverride
        self.cliPathOverride = cliPathOverride
        self.permissionProfile = permissionProfile
    }

    public static func defaultConfig(for provider: ProviderID) -> ProviderConfig {
        switch provider {
        case .claude:
            return ProviderConfig(weeklyBudgetUnits: 20_000_000)
        case .gemini:
            return ProviderConfig(weeklyBudgetUnits: 250.0)
        case .codex:
            return ProviderConfig(weeklyBudgetUnits: 100.0)
        }
    }
}

public enum JurisdictionStatus: String, Codable, Sendable {
    case rulesActive
    case structuralDone
    case notStarted

    public var badgeText: String {
        switch self {
        case .rulesActive: return "Rules Active"
        case .structuralDone: return "Structural Only"
        case .notStarted: return "Not Started"
        }
    }
}

public enum JurisdictionID: String, CaseIterable, Codable, Identifiable, Sendable {
    case federal
    case ontario
    case alberta
    case britishColumbia
    case manitoba
    case saskatchewan
    case novaScotia
    case newBrunswick
    case newfoundland
    case pei
    case yukon
    case nwt
    case nunavut

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .federal: return "Federal (Canada)"
        case .ontario: return "Ontario"
        case .alberta: return "Alberta"
        case .britishColumbia: return "British Columbia"
        case .manitoba: return "Manitoba"
        case .saskatchewan: return "Saskatchewan"
        case .novaScotia: return "Nova Scotia"
        case .newBrunswick: return "New Brunswick"
        case .newfoundland: return "Newfoundland & Labrador"
        case .pei: return "Prince Edward Island"
        case .yukon: return "Yukon"
        case .nwt: return "Northwest Territories"
        case .nunavut: return "Nunavut"
        }
    }

    public var repoSlug: String {
        switch self {
        case .federal: return "richardsondx/lean-canadian-law"
        case .ontario: return "richardsondx/lean-ontario-law"
        case .alberta: return "richardsondx/lean-alberta-law"
        case .britishColumbia: return "richardsondx/lean-british-columbia-law"
        case .manitoba: return "richardsondx/lean-manitoba-law"
        case .saskatchewan: return "richardsondx/lean-saskatchewan-law"
        case .novaScotia: return "richardsondx/lean-nova-scotia-law"
        case .newBrunswick: return "richardsondx/lean-new-brunswick-law"
        case .newfoundland: return "richardsondx/lean-newfoundland-law"
        case .pei: return "richardsondx/lean-pei-law"
        case .yukon: return "richardsondx/lean-yukon-law"
        case .nwt: return "richardsondx/lean-northwest-territories-law"
        case .nunavut: return "richardsondx/lean-nunavut-law"
        }
    }

    public var status: JurisdictionStatus {
        switch self {
        case .federal: return .rulesActive
        case .ontario, .alberta, .britishColumbia: return .structuralDone
        default: return .notStarted
        }
    }

    public var lawFocusNote: String {
        switch self {
        case .federal:
            return "50-block rules registry active (ITA, ETA, BIA, OAS, EI, CPP, CSFA, Criminal Code)"
        case .ontario:
            return "Structural layer complete (Ontario Securities Act, OBCA); no rules registry yet"
        case .alberta:
            return "Structural layer complete (Alberta Securities Act, ABCA); no rules registry yet"
        case .britishColumbia:
            return "Structural layer complete (BC Securities Act, BCBCA); no rules registry yet"
        default:
            return "Jurisdiction build not started yet (follows federal order)"
        }
    }
}

public enum AreaOfInterest: String, CaseIterable, Codable, Identifiable, Sendable {
    case corporateBusinessTax
    case securitiesCapitalMarkets
    case gstHstExcise
    case bankruptcyInsolvency
    case personalTaxBenefits
    case employmentInsurance
    case cppOas
    case studentLoans
    case criminalCode

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .corporateBusinessTax: return "Corporate & Business Tax (ITA)"
        case .securitiesCapitalMarkets: return "Securities & Corporate Statutes"
        case .gstHstExcise: return "GST/HST & Excise Tax (ETA)"
        case .bankruptcyInsolvency: return "Bankruptcy & Insolvency (BIA)"
        case .personalTaxBenefits: return "Personal Tax & Credits (ITA)"
        case .employmentInsurance: return "Employment Insurance (EI)"
        case .cppOas: return "CPP & Old Age Security"
        case .studentLoans: return "Student Financial Assistance"
        case .criminalCode: return "Criminal Code"
        }
    }

    public var subtitle: String {
        switch self {
        case .corporateBusinessTax:
            return "Corp basics, CCA, SR&ED, dividends, losses, partnerships, GAAR, international"
        case .securitiesCapitalMarkets:
            return "CBCA / Securities Act proposals & provincial corporate/securities readiness"
        case .gstHstExcise:
            return "Place of supply, ITCs, rebates, registration, imports"
        case .bankruptcyInsolvency:
            return "Proposals, property exemptions, surplus income, discharge, priorities"
        case .personalTaxBenefits:
            return "CWB, CCB, income basics, non-refundable credits, capital gains, registered plans"
        case .employmentInsurance:
            return "Regular, special, self-employed/fishing benefits, premiums, appeals"
        case .cppOas:
            return "CPP contributions, retirement, disability, OAS pension, GIS, Allowance"
        case .studentLoans:
            return "CSFA loans, repayment, forgiveness and recovery"
        case .criminalCode:
            return "Foundations, offences, procedure and sentencing"
        }
    }

    public func matches(blockID: String) -> Bool {
        switch self {
        case .corporateBusinessTax:
            return [
                "ita-corp-basics", "ita-cca", "ita-sred", "ita-losses",
                "ita-dividends-integration", "ita-partnerships-trusts",
                "ita-anti-avoidance", "ita-administration", "ita-international"
            ].contains(blockID)
        case .securitiesCapitalMarkets:
            return ["ita-dividends-integration", "ita-partnerships-trusts", "ita-international"].contains(blockID)
        case .gstHstExcise:
            return blockID.hasPrefix("eta-")
        case .bankruptcyInsolvency:
            return blockID.hasPrefix("bia-")
        case .personalTaxBenefits:
            return [
                "pilot-ita", "ita-cwb", "ita-ccb", "ita-gst-credit",
                "ita-income-basics", "ita-non-refundable-credits",
                "ita-capital-gains", "ita-registered-plans", "ita-seniors-families"
            ].contains(blockID)
        case .employmentInsurance:
            return blockID.hasPrefix("ei-")
        case .cppOas:
            return blockID.hasPrefix("cpp-") || blockID.hasPrefix("oas-")
        case .studentLoans:
            return blockID.hasPrefix("csfa-")
        case .criminalCode:
            return blockID == "pilot-cc" || blockID.hasPrefix("cc-")
        }
    }
}

public enum WorkMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case prFeedbackAndClaims
    case crossFamilyJudging
    case claimAndEncode
    case flawFindings
    case roadmapProposals

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .prFeedbackAndClaims: return "Protect Active Claims & PRs (48h Lease)"
        case .crossFamilyJudging: return "Cross-Family Judging (Done Blocks)"
        case .claimAndEncode: return "Claim & Encode Unclaimed Blocks"
        case .flawFindings: return "Audit Published Outputs (Findings)"
        case .roadmapProposals: return "Draft Scope / Machinery Proposals"
        }
    }

    public var subtitle: String {
        switch self {
        case .prFeedbackAndClaims:
            return "Highest priority: keep open claims renewed and respond to Steward PR reviews"
        case .crossFamilyJudging:
            return "No claim lease needed; judges done blocks with a different model family"
        case .claimAndEncode:
            return "Opens 1 Claim: <block-id> issue, encodes block, runs blind second reading, opens PR"
        case .flawFindings:
            return "Checks published outputs and files verified findings with validation packs"
        case .roadmapProposals:
            return "Prepares one-page proposals (e.g. CBCA or provincial Securities Acts)"
        }
    }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var masterEnabled: Bool
    public var runIntervalMinutes: Int
    public var maxConcurrentProviders: Int
    public var repoDirectory: String
    public var selectedJurisdictions: [JurisdictionID]
    public var areasOfInterest: [AreaOfInterest]
    public var enabledWorkModes: [WorkMode]
    public var pinnedBlockID: String?
    public var timezoneIdentifier: String
    public var syncClaudeBurnDir: Bool
    public var providers: [ProviderID: ProviderConfig]

    public static func defaultRepoDirectory(fileManager: FileManager = .default) -> String {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/GitHub/lean-canadian-law", isDirectory: true)
            .path
    }

    public static func `default`(fileManager: FileManager = .default) -> AppConfig {
        var providerMap: [ProviderID: ProviderConfig] = [:]
        for p in ProviderID.allCases {
            providerMap[p] = ProviderConfig.defaultConfig(for: p)
        }
        return AppConfig(
            masterEnabled: false,
            runIntervalMinutes: 30,
            maxConcurrentProviders: 1,
            repoDirectory: defaultRepoDirectory(fileManager: fileManager),
            selectedJurisdictions: [.federal],
            areasOfInterest: [
                .corporateBusinessTax,
                .securitiesCapitalMarkets,
                .gstHstExcise,
                .bankruptcyInsolvency
            ],
            enabledWorkModes: [
                .prFeedbackAndClaims,
                .crossFamilyJudging,
                .claimAndEncode
            ],
            pinnedBlockID: nil,
            timezoneIdentifier: TimeZone.current.identifier,
            syncClaudeBurnDir: true,
            providers: providerMap
        )
    }

    public init(
        masterEnabled: Bool = false,
        runIntervalMinutes: Int = 30,
        maxConcurrentProviders: Int = 1,
        repoDirectory: String = AppConfig.defaultRepoDirectory(),
        selectedJurisdictions: [JurisdictionID] = [.federal],
        areasOfInterest: [AreaOfInterest] = [.corporateBusinessTax, .securitiesCapitalMarkets, .gstHstExcise, .bankruptcyInsolvency],
        enabledWorkModes: [WorkMode] = [.prFeedbackAndClaims, .crossFamilyJudging, .claimAndEncode],
        pinnedBlockID: String? = nil,
        timezoneIdentifier: String = TimeZone.current.identifier,
        syncClaudeBurnDir: Bool = true,
        providers: [ProviderID: ProviderConfig]? = nil
    ) {
        self.masterEnabled = masterEnabled
        self.runIntervalMinutes = min(240, max(5, runIntervalMinutes))
        self.maxConcurrentProviders = min(3, max(1, maxConcurrentProviders))
        self.repoDirectory = repoDirectory
        self.selectedJurisdictions = selectedJurisdictions.isEmpty ? [.federal] : selectedJurisdictions
        self.areasOfInterest = areasOfInterest
        self.enabledWorkModes = enabledWorkModes
        self.pinnedBlockID = pinnedBlockID
        self.timezoneIdentifier = timezoneIdentifier
        self.syncClaudeBurnDir = syncClaudeBurnDir
        var map = providers ?? [:]
        for p in ProviderID.allCases where map[p] == nil {
            map[p] = ProviderConfig.defaultConfig(for: p)
        }
        self.providers = map
    }

    public func normalized() -> AppConfig {
        var copy = self
        copy.runIntervalMinutes = min(240, max(5, copy.runIntervalMinutes))
        copy.maxConcurrentProviders = min(3, max(1, copy.maxConcurrentProviders))
        if copy.selectedJurisdictions.isEmpty {
            copy.selectedJurisdictions = [.federal]
        }
        if copy.repoDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.repoDirectory = AppConfig.defaultRepoDirectory()
        }
        for p in ProviderID.allCases {
            var pc = copy.providers[p] ?? ProviderConfig.defaultConfig(for: p)
            pc.resetHour = min(23, max(0, pc.resetHour))
            pc.weeklyBudgetUnits = max(1.0, pc.weeklyBudgetUnits)
            pc.reserveHeadroomPct = min(90.0, max(0.0, pc.reserveHeadroomPct))
            pc.paceSlackPct = min(50.0, max(-25.0, pc.paceSlackPct))
            copy.providers[p] = pc
        }
        return copy
    }
}

public enum UsageSource: String, Codable, Sendable {
    case liveServerQuota
    case calibratedLocal
    case localTokenLog
    case localTranscriptProxy
    case unavailable

    public var badgeText: String {
        switch self {
        case .liveServerQuota: return "Live Quota"
        case .calibratedLocal: return "Calibrated"
        case .localTokenLog: return "Token Log"
        case .localTranscriptProxy: return "Local Proxy"
        case .unavailable: return "No Data"
        }
    }
}

public struct UsageSnapshot: Equatable, Sendable {
    public var provider: ProviderID
    public var burnPct: Double
    public var elapsedPct: Double
    public var resetsAt: Date?
    public var fiveHourBurnPct: Double?
    public var fiveHourResetsAt: Date?
    public var source: UsageSource
    public var rawUnitsThisWeek: Double
    public var detailLine: String
    public var measuredAt: Date

    public init(
        provider: ProviderID,
        burnPct: Double,
        elapsedPct: Double,
        resetsAt: Date? = nil,
        fiveHourBurnPct: Double? = nil,
        fiveHourResetsAt: Date? = nil,
        source: UsageSource,
        rawUnitsThisWeek: Double = 0,
        detailLine: String,
        measuredAt: Date = Date()
    ) {
        self.provider = provider
        self.burnPct = max(0.0, burnPct)
        self.elapsedPct = min(100.0, max(0.0, elapsedPct))
        self.resetsAt = resetsAt
        self.fiveHourBurnPct = fiveHourBurnPct
        self.fiveHourResetsAt = fiveHourResetsAt
        self.source = source
        self.rawUnitsThisWeek = max(0.0, rawUnitsThisWeek)
        self.detailLine = detailLine
        self.measuredAt = measuredAt
    }
}

public enum PaceReason: String, Codable, Sendable {
    case masterPaused
    case providerDisabled
    case overrideActive
    case fiveHourWindowHot
    case reserveCapReached
    case freeRunAllowed
    case aheadOfWeeklyPace
    case underWeeklyPace

    public var displayLabel: String {
        switch self {
        case .masterPaused: return "Master paused"
        case .providerDisabled: return "Provider off"
        case .overrideActive: return "Override active"
        case .fiveHourWindowHot: return "5h limit >= 92%"
        case .reserveCapReached: return "Reserve headroom cap"
        case .freeRunAllowed: return "Pace check disabled"
        case .aheadOfWeeklyPace: return "Ahead of weekly pace"
        case .underWeeklyPace: return "Under pace (spare compute)"
        }
    }
}

public struct PaceDecision: Equatable, Sendable {
    public var canRun: Bool
    public var reason: PaceReason
    public var burnPct: Double
    public var elapsedPct: Double
    public var deltaPct: Double
    public var reserveCapPct: Double
    public var overrideActive: Bool

    public init(
        canRun: Bool,
        reason: PaceReason,
        burnPct: Double,
        elapsedPct: Double,
        deltaPct: Double,
        reserveCapPct: Double,
        overrideActive: Bool
    ) {
        self.canRun = canRun
        self.reason = reason
        self.burnPct = burnPct
        self.elapsedPct = elapsedPct
        self.deltaPct = deltaPct
        self.reserveCapPct = reserveCapPct
        self.overrideActive = overrideActive
    }
}

public struct BlockVerification: Codable, Equatable, Sendable {
    public var who: String
    public var layer: String?
    public var date: String?

    public init(who: String, layer: String? = nil, date: String? = nil) {
        self.who = who
        self.layer = layer
        self.date = date
    }
}

public struct RulesBlock: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var act: String
    public var status: String
    public var scope: String?
    public var statementHash: String?
    public var holder: String?
    public var dependsOn: [String]
    public var verifications: [BlockVerification]

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case act
        case status
        case scope
        case statementHash = "statement_hash"
        case statementHashCamel = "statementHash"
        case holder
        case dependsOn
        case dependsOnSnake = "depends_on"
        case verifications
    }

    public init(
        id: String,
        title: String,
        act: String,
        status: String,
        scope: String? = nil,
        statementHash: String? = nil,
        holder: String? = nil,
        dependsOn: [String] = [],
        verifications: [BlockVerification] = []
    ) {
        self.id = id
        self.title = title
        self.act = act
        self.status = status
        self.scope = scope
        self.statementHash = statementHash
        self.holder = holder
        self.dependsOn = dependsOn
        self.verifications = verifications
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? id
        self.act = try c.decodeIfPresent(String.self, forKey: .act) ?? ""
        self.status = try c.decodeIfPresent(String.self, forKey: .status) ?? "unclaimed"
        self.scope = try c.decodeIfPresent(String.self, forKey: .scope)
        self.statementHash =
            try c.decodeIfPresent(String.self, forKey: .statementHash)
            ?? c.decodeIfPresent(String.self, forKey: .statementHashCamel)
        self.holder = try c.decodeIfPresent(String.self, forKey: .holder)
        self.dependsOn =
            try c.decodeIfPresent([String].self, forKey: .dependsOn)
            ?? c.decodeIfPresent([String].self, forKey: .dependsOnSnake)
            ?? []
        self.verifications = try c.decodeIfPresent([BlockVerification].self, forKey: .verifications) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(act, forKey: .act)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(scope, forKey: .scope)
        try c.encodeIfPresent(statementHash, forKey: .statementHashCamel)
        try c.encodeIfPresent(holder, forKey: .holder)
        try c.encode(dependsOn, forKey: .dependsOn)
        try c.encode(verifications, forKey: .verifications)
    }
}

public struct GitHubClaimInfo: Codable, Equatable, Identifiable, Sendable {
    public var number: Int
    public var title: String
    public var authorLogin: String
    public var updatedAt: Date?
    public var url: String

    public var id: Int { number }

    public var blockID: String? {
        guard title.hasPrefix("Claim:") else { return nil }
        return title.dropFirst("Claim:".count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(number: Int, title: String, authorLogin: String, updatedAt: Date? = nil, url: String = "") {
        self.number = number
        self.title = title
        self.authorLogin = authorLogin
        self.updatedAt = updatedAt
        self.url = url
    }
}

public struct GitHubPRInfo: Codable, Equatable, Identifiable, Sendable {
    public var number: Int
    public var title: String
    public var authorLogin: String
    public var headRefName: String
    public var updatedAt: Date?
    public var url: String

    public var id: Int { number }

    public init(
        number: Int,
        title: String,
        authorLogin: String,
        headRefName: String = "",
        updatedAt: Date? = nil,
        url: String = ""
    ) {
        self.number = number
        self.title = title
        self.authorLogin = authorLogin
        self.headRefName = headRefName
        self.updatedAt = updatedAt
        self.url = url
    }
}

public enum AssignmentKind: String, Codable, Sendable {
    case prFeedback
    case activeClaim
    case crossFamilyJudge
    case claimAndEncode
    case flawFinding
    case roadmapProposal

    public var label: String {
        switch self {
        case .prFeedback: return "PR Follow-up"
        case .activeClaim: return "Active Claim"
        case .crossFamilyJudge: return "Cross-Family Judge"
        case .claimAndEncode: return "Claim & Encode"
        case .flawFinding: return "Flaw Audit"
        case .roadmapProposal: return "Proposal"
        }
    }
}

public struct WorkAssignment: Equatable, Sendable {
    public var kind: AssignmentKind
    public var blockID: String
    public var blockTitle: String
    public var reason: String
    public var branchName: String
    public var claimIssueNumber: Int?
    public var prNumber: Int?
    public var existingHeadRef: String?

    public init(
        kind: AssignmentKind,
        blockID: String,
        blockTitle: String,
        reason: String,
        branchName: String,
        claimIssueNumber: Int? = nil,
        prNumber: Int? = nil,
        existingHeadRef: String? = nil
    ) {
        self.kind = kind
        self.blockID = blockID
        self.blockTitle = blockTitle
        self.reason = reason
        self.branchName = branchName
        self.claimIssueNumber = claimIssueNumber
        self.prNumber = prNumber
        self.existingHeadRef = existingHeadRef
    }
}

public struct RunLogEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var timestamp: Date
    public var provider: ProviderID
    public var assignmentKind: AssignmentKind
    public var blockID: String
    public var succeeded: Bool
    public var durationSeconds: Double
    public var summary: String
    public var logFilePath: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        provider: ProviderID,
        assignmentKind: AssignmentKind,
        blockID: String,
        succeeded: Bool,
        durationSeconds: Double,
        summary: String,
        logFilePath: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.provider = provider
        self.assignmentKind = assignmentKind
        self.blockID = blockID
        self.succeeded = succeeded
        self.durationSeconds = durationSeconds
        self.summary = summary
        self.logFilePath = logFilePath
    }
}

public struct SetupCheckItem: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var ready: Bool
    public var detail: String
    public var executablePath: String?

    public init(id: String, title: String, ready: Bool, detail: String, executablePath: String? = nil) {
        self.id = id
        self.title = title
        self.ready = ready
        self.detail = detail
        self.executablePath = executablePath
    }
}
