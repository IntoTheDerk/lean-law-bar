import Foundation

public enum ProviderID: String, CaseIterable, Codable, CodingKeyRepresentable, Identifiable, Sendable {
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

public enum ReasoningEffort: String, CaseIterable, Codable, Identifiable, Sendable {
    case `default`
    case low
    case medium
    case high
    case xhigh
    case max

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: return "Default"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "XHigh"
        case .max: return "Max"
        }
    }
}

public enum ExecutionStrategy: String, CaseIterable, Codable, Identifiable, Sendable {
    case direct
    case orchestrator
    case workerPlusAdvisor

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .direct: return "Direct"
        case .orchestrator: return "Orchestrator"
        case .workerPlusAdvisor: return "Worker + Advisor"
        }
    }

    public var subtitle: String {
        switch self {
        case .direct:
            return "Single-session direct execution using the selected model"
        case .orchestrator:
            return "Uses an orchestrator model or coordinator to route sub-tasks efficiently"
        case .workerPlusAdvisor:
            return "Lightweight worker executes checks & drafts, escalating hard legal calls to an Advisor"
        }
    }
}

public enum EfficiencyPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case balanced
    case quotaSaver
    case maxRigor
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .balanced: return "Balanced"
        case .quotaSaver: return "Quota Saver"
        case .maxRigor: return "Max Rigor"
        case .custom: return "Custom"
        }
    }

    public var description: String {
        switch self {
        case .balanced:
            return "Haiku + Sonnet advisors (Claude), Hydrogen + Neon orch (Gemini), Luna + Sol advisor (Codex)"
        case .quotaSaver:
            return "Lightweight workers & lower reasoning effort to stretch weekly quota"
        case .maxRigor:
            return "Flagship models & High/XHigh reasoning across drafting, judging, and review"
        case .custom:
            return "Per-provider & per-role settings customized manually"
        }
    }
}

public enum TaskRole: String, CaseIterable, Codable, CodingKeyRepresentable, Identifiable, Sendable {
    case drafting
    case judging
    case prMaintenance
    case advisor

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .drafting: return "Drafting / Encoding"
        case .judging: return "Judging / Audits"
        case .prMaintenance: return "PR Maintenance"
        case .advisor: return "Advisor"
        }
    }
}

public struct RoleModelOverride: Codable, Equatable, Sendable {
    public var model: String
    public var effort: ReasoningEffort

    public init(model: String = "", effort: ReasoningEffort = .default) {
        self.model = model
        self.effort = effort
    }

    enum CodingKeys: String, CodingKey {
        case model
        case effort
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        self.effort = try c.decodeIfPresent(ReasoningEffort.self, forKey: .effort) ?? .default
    }
}

public struct ModelCatalogEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var isOrchestrator: Bool

    public init(id: String, displayName: String, isOrchestrator: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.isOrchestrator = isOrchestrator
    }
}

public enum PromptRole: String, CaseIterable, Codable, Identifiable, Sendable {
    case sharedRules
    case crossFamilyJudge
    case claimAndEncode
    case activeClaim
    case prFeedback
    case advisor
    case blindSecondReader
    case flawFinding
    case roadmapProposal
    case findingDetermination
    case adversarialBilingual
    case provincialBuild
    case billLint
    case showcaseSubmission

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sharedRules: return "Shared Rules"
        case .crossFamilyJudge: return "Cross-Family Judge"
        case .claimAndEncode: return "Claim & Encode"
        case .activeClaim: return "Active Claim"
        case .prFeedback: return "PR Follow-up"
        case .advisor: return "Legal Advisor"
        case .blindSecondReader: return "Blind Second Reader"
        case .flawFinding: return "Flaw Audit"
        case .roadmapProposal: return "Proposal"
        case .findingDetermination: return "Finding Review & Fix"
        case .adversarialBilingual: return "Adversarial & EN/FR"
        case .provincialBuild: return "Provincial Build"
        case .billLint: return "Bill Linter"
        case .showcaseSubmission: return "Showcase"
        }
    }

    public var filename: String {
        switch self {
        case .sharedRules: return "shared-rules.md"
        case .crossFamilyJudge: return "cross-family-judge.md"
        case .claimAndEncode: return "claim-and-encode.md"
        case .activeClaim: return "active-claim.md"
        case .prFeedback: return "pr-feedback.md"
        case .advisor: return "legal-advisor.md"
        case .blindSecondReader: return "blind-second-reader.md"
        case .flawFinding: return "flaw-finding.md"
        case .roadmapProposal: return "roadmap-proposal.md"
        case .findingDetermination: return "finding-determination.md"
        case .adversarialBilingual: return "adversarial-bilingual.md"
        case .provincialBuild: return "provincial-build.md"
        case .billLint: return "bill-lint.md"
        case .showcaseSubmission: return "showcase-submission.md"
        }
    }

    public var description: String {
        switch self {
        case .sharedRules:
            return "Injected into every prompt via {{shared_rules}} (join.txt, zero sorry, zero AI attribution)"
        case .crossFamilyJudge:
            return "Packet-only Layers 0–7 cross-family lawyer-agent verification on done blocks"
        case .claimAndEncode:
            return "Claim issue, statement hash, definition closure, goldens, rules_<block>.py draft, second reading & PR"
        case .activeClaim:
            return "Resumes an open Claim issue to renew the 48h lease (14d max ceiling) and finish the PR"
        case .prFeedback:
            return "Answers Steward PR feedback within 48h, runs tools/resolve_conflicts.py, and fixes CI"
        case .advisor:
            return "Escalated specialist prompt embedded in Worker + Advisor runs and Claude --agents"
        case .blindSecondReader:
            return "Blind Layer 3 verification seeing only draft data, statutory text, and rule-shape.md"
        case .flawFinding:
            return "Follows report.txt Steps 1–4 to split, self-verify, file Findings, and draft fixes"
        case .roadmapProposal:
            return "Prepares one-page layout or machinery proposals under CONTRIBUTING.md"
        case .findingDetermination:
            return "Gate 3 cross-family reproducer review on open Findings and Gate 4 fix claims"
        case .adversarialBilingual:
            return "Layer 5 adversarial error-pattern audit, EN/FR bilingual Daoust parity, and adjudication"
        case .provincialBuild:
            return "Provincial structural build: licence gate first, repo-first Lean 4.23.0 + cross-ref proofs"
        case .billLint:
            return "Runs tools/lint_bill.py (L1/L2/L3 amendment checks) on pending federal bills"
        case .showcaseSubmission:
            return "Prepares a verified Showcase: <project name> issue per law.nshipyard.com/showcase.txt"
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
    public var strategy: ExecutionStrategy
    public var effort: ReasoningEffort
    public var advisorModel: String
    public var advisorEffort: ReasoningEffort
    public var fallbackModel: String
    public var roleOverrides: [TaskRole: RoleModelOverride]
    public var maxConcurrentRuns: Int
    public var allowFreePlan: Bool
    public var profileHomeOverride: String
    public var useCreditsOverPlanLimits: Bool
    public var creditBudgetTotal: Double
    public var creditStartDate: Date?
    public var creditExpiresAt: Date?

    enum CodingKeys: String, CodingKey {
        case enabled
        case runOnlyWhenUnderPace
        case resetWeekday
        case resetHour
        case weeklyBudgetUnits
        case reserveHeadroomPct
        case paceSlackPct
        case overrideState
        case reportedUsage
        case modelOverride
        case cliPathOverride
        case permissionProfile
        case strategy
        case effort
        case advisorModel
        case advisorEffort
        case fallbackModel
        case roleOverrides
        case maxConcurrentRuns
        case allowFreePlan
        case profileHomeOverride
        case useCreditsOverPlanLimits
        case creditBudgetTotal
        case creditStartDate
        case creditExpiresAt
    }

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
        permissionProfile: PermissionProfile = .auto,
        strategy: ExecutionStrategy = .direct,
        effort: ReasoningEffort = .default,
        advisorModel: String = "",
        advisorEffort: ReasoningEffort = .high,
        fallbackModel: String = "",
        roleOverrides: [TaskRole: RoleModelOverride] = [:],
        maxConcurrentRuns: Int = 1,
        allowFreePlan: Bool = false,
        profileHomeOverride: String = "",
        useCreditsOverPlanLimits: Bool = true,
        creditBudgetTotal: Double = 0.0,
        creditStartDate: Date? = nil,
        creditExpiresAt: Date? = nil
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
        self.strategy = strategy
        self.effort = effort
        self.advisorModel = advisorModel
        self.advisorEffort = advisorEffort
        self.fallbackModel = fallbackModel
        self.roleOverrides = roleOverrides
        self.maxConcurrentRuns = min(8, max(1, maxConcurrentRuns))
        self.allowFreePlan = allowFreePlan
        self.profileHomeOverride = profileHomeOverride
        self.useCreditsOverPlanLimits = useCreditsOverPlanLimits
        self.creditBudgetTotal = max(0.0, creditBudgetTotal)
        self.creditStartDate = creditStartDate
        self.creditExpiresAt = creditExpiresAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.runOnlyWhenUnderPace = try c.decodeIfPresent(Bool.self, forKey: .runOnlyWhenUnderPace) ?? true
        self.resetWeekday = try c.decodeIfPresent(Weekday.self, forKey: .resetWeekday) ?? .monday
        let rawHour = try c.decodeIfPresent(Int.self, forKey: .resetHour) ?? 0
        self.resetHour = min(23, max(0, rawHour))
        let rawBudget = try c.decodeIfPresent(Double.self, forKey: .weeklyBudgetUnits) ?? 100.0
        self.weeklyBudgetUnits = max(1.0, rawBudget)
        let rawReserve = try c.decodeIfPresent(Double.self, forKey: .reserveHeadroomPct) ?? 15.0
        self.reserveHeadroomPct = min(90.0, max(0.0, rawReserve))
        let rawSlack = try c.decodeIfPresent(Double.self, forKey: .paceSlackPct) ?? 0.0
        self.paceSlackPct = min(50.0, max(-25.0, rawSlack))
        self.overrideState = try c.decodeIfPresent(OverrideState.self, forKey: .overrideState) ?? .none
        self.reportedUsage = try c.decodeIfPresent(ReportedUsageSnapshot.self, forKey: .reportedUsage)
        self.modelOverride = try c.decodeIfPresent(String.self, forKey: .modelOverride) ?? ""
        self.cliPathOverride = try c.decodeIfPresent(String.self, forKey: .cliPathOverride) ?? ""
        self.permissionProfile = try c.decodeIfPresent(PermissionProfile.self, forKey: .permissionProfile) ?? .auto
        self.strategy = try c.decodeIfPresent(ExecutionStrategy.self, forKey: .strategy) ?? .direct
        self.effort = try c.decodeIfPresent(ReasoningEffort.self, forKey: .effort) ?? .default
        self.advisorModel = try c.decodeIfPresent(String.self, forKey: .advisorModel) ?? ""
        self.advisorEffort = try c.decodeIfPresent(ReasoningEffort.self, forKey: .advisorEffort) ?? .high
        self.fallbackModel = try c.decodeIfPresent(String.self, forKey: .fallbackModel) ?? ""
        if let strMap = try? c.decodeIfPresent([String: RoleModelOverride].self, forKey: .roleOverrides) {
            var parsed: [TaskRole: RoleModelOverride] = [:]
            for (k, v) in strMap {
                if let role = TaskRole(rawValue: k) {
                    parsed[role] = v
                }
            }
            self.roleOverrides = parsed
        } else {
            self.roleOverrides = (try? c.decodeIfPresent([TaskRole: RoleModelOverride].self, forKey: .roleOverrides)) ?? [:]
        }
        let rawRuns = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentRuns) ?? 1
        self.maxConcurrentRuns = min(8, max(1, rawRuns))
        self.allowFreePlan = try c.decodeIfPresent(Bool.self, forKey: .allowFreePlan) ?? false
        self.profileHomeOverride = try c.decodeIfPresent(String.self, forKey: .profileHomeOverride) ?? ""
        self.useCreditsOverPlanLimits = try c.decodeIfPresent(Bool.self, forKey: .useCreditsOverPlanLimits) ?? true
        let rawCreditTotal = try c.decodeIfPresent(Double.self, forKey: .creditBudgetTotal) ?? 0.0
        self.creditBudgetTotal = max(0.0, rawCreditTotal)
        self.creditStartDate = try c.decodeIfPresent(Date.self, forKey: .creditStartDate)
        self.creditExpiresAt = try c.decodeIfPresent(Date.self, forKey: .creditExpiresAt)
    }

    public static func defaultConfig(for provider: ProviderID) -> ProviderConfig {
        switch provider {
        case .claude:
            return ProviderConfig(
                weeklyBudgetUnits: 500_000_000,
                modelOverride: "haiku",
                strategy: .workerPlusAdvisor,
                effort: .medium,
                advisorModel: "sonnet",
                advisorEffort: .high,
                roleOverrides: [:],
                maxConcurrentRuns: 1
            )
        case .gemini:
            return ProviderConfig(
                weeklyBudgetUnits: 250.0,
                modelOverride: "gemini-4-hydrogen-high",
                strategy: .workerPlusAdvisor,
                effort: .default,
                advisorModel: "gemini-pro-orchestrator-neon",
                advisorEffort: .default,
                roleOverrides: [:],
                maxConcurrentRuns: 1
            )
        case .codex:
            return ProviderConfig(
                weeklyBudgetUnits: 100.0,
                modelOverride: "gpt-6-luna",
                strategy: .workerPlusAdvisor,
                effort: .medium,
                advisorModel: "gpt-6.2-sol",
                advisorEffort: .high,
                roleOverrides: [:],
                maxConcurrentRuns: 1
            )
        }
    }
}

public enum JurisdictionStatus: String, Codable, Sendable {
    case rulesActive
    case structuralDone
    case inProgress
    case claimed
    case notStarted
    case skipped

    public var badgeText: String {
        switch self {
        case .rulesActive: return "Rules Active"
        case .structuralDone: return "Structural Done"
        case .inProgress: return "In Progress"
        case .claimed: return "Claimed"
        case .notStarted: return "Not Started"
        case .skipped: return "Skipped"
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

    public var siteSlug: String {
        switch self {
        case .federal: return "federal"
        case .ontario: return "ontario"
        case .alberta: return "alberta"
        case .britishColumbia: return "british-columbia"
        case .manitoba: return "manitoba"
        case .saskatchewan: return "saskatchewan"
        case .novaScotia: return "nova-scotia"
        case .newBrunswick: return "new-brunswick"
        case .newfoundland: return "newfoundland-and-labrador"
        case .pei: return "prince-edward-island"
        case .yukon: return "yukon"
        case .nwt: return "northwest-territories"
        case .nunavut: return "nunavut"
        }
    }

    public var siteURL: String {
        "https://law.nshipyard.com/jurisdictions/\(siteSlug)/"
    }

    public var status: JurisdictionStatus {
        switch self {
        case .federal: return .rulesActive
        case .ontario, .alberta, .britishColumbia, .manitoba: return .structuralDone
        case .saskatchewan: return .claimed
        default: return .notStarted
        }
    }

    public var lawFocusNote: String {
        switch self {
        case .federal:
            return "50-block rules registry active (ITA, ETA, BIA, OAS, EI, CPP, CSFA, Criminal Code)"
        case .ontario:
            return "Structural layer complete (Ontario statutes & regulations); findings & rules work open"
        case .alberta:
            return "Structural layer complete (Alberta Acts & regulations); findings & rules work open"
        case .britishColumbia:
            return "Structural layer complete (BC CiviX XML); findings & rules work open"
        case .manitoba:
            return "Structural layer complete (Manitoba C.C.S.M. Acts & regulations, EN/FR)"
        case .saskatchewan:
            return "Claimed & in progress (Publications Saskatchewan Freelaw)"
        default:
            return "Jurisdiction build not started yet (claim in richardsondx/lean-canadian-law)"
        }
    }
}

public struct JudgementQueueItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: String
    public var title: String
    public var writer: String?
    public var writerFamily: String?
    public var sinceDate: String?
    public var briefUrl: String?

    public init(
        id: String,
        kind: String = "block",
        title: String,
        writer: String? = nil,
        writerFamily: String? = nil,
        sinceDate: String? = nil,
        briefUrl: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.writer = writer
        self.writerFamily = writerFamily
        self.sinceDate = sinceDate
        self.briefUrl = briefUrl
    }
}

public struct SiteFindingItem: Codable, Equatable, Identifiable, Sendable {
    public struct FindingCommentSummary: Equatable, Sendable {
        public var reporterFamily: String?
        public var hasDetermination: Bool
        public var determinationCommenters: [String]
        public var determinationFamilies: [String]
        public var isConfirmed: Bool
        public var negativeVerdict: String?
        public var confirmedAt: Date?

        public init(
            reporterFamily: String? = nil,
            hasDetermination: Bool = false,
            determinationCommenters: [String] = [],
            determinationFamilies: [String] = [],
            isConfirmed: Bool = false,
            negativeVerdict: String? = nil,
            confirmedAt: Date? = nil
        ) {
            self.reporterFamily = reporterFamily
            self.hasDetermination = hasDetermination
            self.determinationCommenters = determinationCommenters
            self.determinationFamilies = determinationFamilies
            self.isConfirmed = isConfirmed
            self.negativeVerdict = negativeVerdict
            self.confirmedAt = confirmedAt
        }
    }

    public var id: String
    public var claimText: String
    public var repo: String
    public var repoFullName: String
    public var jurisdiction: String
    public var reporterGithub: String?
    public var reporterFamily: String?
    public var status: String
    public var issueNumber: Int?
    public var issueUrl: String?
    public var briefUrl: String?
    public var hasExistingDetermination: Bool
    public var determinationCommenters: [String]
    public var determinationFamilies: [String]
    public var confirmedAt: Date?

    public var uniqueKey: String { "\(repoFullName)#\(id)" }

    enum CodingKeys: String, CodingKey {
        case id, claimText, repo, repoFullName, jurisdiction
        case reporterGithub, reporterFamily, status, issueNumber, issueUrl, briefUrl
        case hasExistingDetermination, determinationCommenters, determinationFamilies, confirmedAt
    }

    public init(
        id: String,
        claimText: String,
        repo: String = "lean-canadian-law",
        repoFullName: String = "richardsondx/lean-canadian-law",
        jurisdiction: String = "Federal",
        reporterGithub: String? = nil,
        reporterFamily: String? = nil,
        status: String = "awaiting-validation",
        issueNumber: Int? = nil,
        issueUrl: String? = nil,
        briefUrl: String? = nil,
        hasExistingDetermination: Bool = false,
        determinationCommenters: [String] = [],
        determinationFamilies: [String] = [],
        confirmedAt: Date? = nil
    ) {
        self.id = id
        self.claimText = claimText
        self.repo = repo
        self.repoFullName = repoFullName
        self.jurisdiction = jurisdiction
        self.reporterGithub = reporterGithub
        self.reporterFamily = reporterFamily
        self.status = status
        self.issueNumber = issueNumber
        self.issueUrl = issueUrl
        self.briefUrl = briefUrl
        self.hasExistingDetermination = hasExistingDetermination
        self.determinationCommenters = determinationCommenters
        self.determinationFamilies = determinationFamilies
        self.confirmedAt = confirmedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        claimText = try container.decode(String.self, forKey: .claimText)
        repo = try container.decodeIfPresent(String.self, forKey: .repo) ?? "lean-canadian-law"
        repoFullName = try container.decodeIfPresent(String.self, forKey: .repoFullName) ?? "richardsondx/lean-canadian-law"
        jurisdiction = try container.decodeIfPresent(String.self, forKey: .jurisdiction) ?? "Federal"
        reporterGithub = try container.decodeIfPresent(String.self, forKey: .reporterGithub)
        reporterFamily = try container.decodeIfPresent(String.self, forKey: .reporterFamily)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "awaiting-validation"
        issueNumber = try container.decodeIfPresent(Int.self, forKey: .issueNumber)
        issueUrl = try container.decodeIfPresent(String.self, forKey: .issueUrl)
        briefUrl = try container.decodeIfPresent(String.self, forKey: .briefUrl)
        hasExistingDetermination = try container.decodeIfPresent(Bool.self, forKey: .hasExistingDetermination) ?? false
        determinationCommenters = try container.decodeIfPresent([String].self, forKey: .determinationCommenters) ?? []
        determinationFamilies = try container.decodeIfPresent([String].self, forKey: .determinationFamilies) ?? []
        confirmedAt = try container.decodeIfPresent(Date.self, forKey: .confirmedAt)
    }

    private static func detectModelFamilies(in text: String) -> [String] {
        let lower = text.lowercased()
        let mappings: [(String, [String])] = [
            ("Anthropic Claude", ["anthropic", "claude"]),
            ("Google Gemini", ["google", "gemini"]),
            ("OpenAI", ["openai", "codex", "gpt-"]),
        ]
        var hits: [(String.Index, String)] = []
        for (family, needles) in mappings {
            if let earliest = needles.compactMap({ lower.range(of: $0)?.lowerBound }).min() {
                hits.append((earliest, family))
            }
        }
        hits.sort { $0.0 < $1.0 }
        return hits.map(\.1)
    }

    private static func detectReporterFamily(in text: String) -> String? {
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.range(
                of: #"(?i)(reviewer of record|reported by|reporter|model family|model:|who:|audit(?:ed)?\s+by|filed\s+by|authored\s+by|agent:)"#,
                options: .regularExpression
            ) != nil,
               let family = detectModelFamilies(in: line).first {
                return family
            }
        }
        return detectModelFamilies(in: text).first
    }

    private static func isWithdrawalComment(_ body: String) -> Bool {
        body.range(
            of: #"(?im)^\s*(?:#{1,4}\s+)?(?:correction\b[^\n]*(?:withdrawn|withdraw|retract)|withdrawn\b)"#,
            options: .regularExpression
        ) != nil
            || body.range(
                of: #"(?i)\b(?:prior|preceding|initial)\s+(?:gate\s*3\s+)?(?:determination|comment|verdict)\s+(?:is\s+)?(?:withdrawn|retracted|rescinded)\b"#,
                options: .regularExpression
            ) != nil
            || body.range(
                of: #"(?i)\b(?:i\s+)?(?:withdraw|retract|rescind)\s+(?:the|my)\s+(?:prior\s+|preceding\s+|initial\s+)?(?:\*\*|__|`)?(?:confirmed|gate\s*3|above)?(?:\*\*|__|`)?\s*(?:determination|verdict|comment)\b"#,
                options: .regularExpression
            ) != nil
    }

    private static func isNonVerdictBlockerComment(_ body: String) -> Bool {
        body.range(
            of: #"(?i)\b(?:do not treat this as a verdict|this is not a verdict|no verdict issued|cannot issue (?:one of the four |a (?:compliant )?)?(?:gate\s*3 |protocol )?verdict|unable to issue a protocol verdict|non-verdict)\b"#,
            options: .regularExpression
        ) != nil
            || body.range(
                of: #"(?im)^\s*#{1,4}\s*gate\s*3\s+(?:review\s+)?(?:status|handoff|sampling\s+blocker)\b"#,
                options: .regularExpression
            ) != nil
            || body.range(
                of: #"(?im)^\s*#{1,4}[^\n]*\b(?:blocked\s+by\s+exhausted|fresh-sample\s+blocker|sampling\s+blocker|blocked;\s*no\s+verdict)\b"#,
                options: .regularExpression
            ) != nil
    }

    private static func isValidationPackComment(_ body: String) -> Bool {
        body.range(of: #"(?i)##[^\n]*validation\s+pack"#, options: .regularExpression) != nil
            || body.localizedCaseInsensitiveContains("## validation pack")
    }

    private static func isDeterminationComment(_ body: String) -> Bool {
        let lower = body.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("linked draft fix pr") || isValidationPackComment(body) {
            return false
        }
        return body.range(of: #"(?i)##[^\n]*determination"#, options: .regularExpression) != nil
            || body.range(of: #"(?i)##[^\n]*gate\s*3"#, options: .regularExpression) != nil
            || lower.contains("## gate 3")
            || body.range(of: #"(?i)\bindependent\s+(?:gate\s*3\s+)?(?:reproducer|determiner|reviewer)\b"#, options: .regularExpression) != nil
            || body.range(of: #"(?i)\bindependent\s+determination\s+for\s+this\s+finding\b"#, options: .regularExpression) != nil
            || body.range(of: #"(?i)(?<!awaiting\s)gate\s*3\s+independent\s+determin"#, options: .regularExpression) != nil
            || body.range(of: #"(?i)\bgate\s*3\s+(?:independent\s+)?determination(?:\s+posted)?\s*:"#, options: .regularExpression) != nil
            || body.range(
                of: #"(?im)^\s*(?:#{1,4}\s+|[-*]\s+)?(?:\*\*|__|`)?(?:(?:gate\s*3\s+)?(?:independent\s+)?determination(?:\s*\(gate\s*3\))?(?:\s+posted)?|verdict)(?:\s|\*\*|__|`)?[:—–\-]+(?:\s|\*\*|__|`)*(partially\s+confirmed|confirmed|not\s+reproduced|already\s+known|out\s+of\s+scope)\b"#,
                options: .regularExpression
            ) != nil
    }

    private static func firstCaptureGroup(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1 else {
            return nil
        }
        let captureRange = match.range(at: 1)
        guard captureRange.location != NSNotFound else { return nil }
        return nsText.substring(with: captureRange)
    }

    private static func normalizeVerdictToken(_ raw: String) -> String? {
        let normalized = raw
            .split(whereSeparator: \.isWhitespace)
            .map { $0.lowercased() }
            .joined(separator: " ")
        switch normalized {
        case "confirmed": return "confirmed"
        case "not reproduced": return "not-reproduced"
        case "already known": return "already-known"
        case "out of scope": return "out-of-scope"
        default: return nil
        }
    }

    private static func detectExplicitVerdict(in body: String) -> String? {
        // Check 1: Explicit labeled verdict ("Verdict: ...", "## Gate 3 Determination: ...").
        // Match `partially confirmed` here first so it short-circuits before sub-claim headings.
        let labeledPattern = #"(?im)(?:^|#{1,4}\s+|[-*]\s+|\*\*|__|`)?(?:(?:gate\s*3\s+)?(?:independent\s+)?determination(?:\s*\(gate\s*3\))?(?:\s+posted)?|verdict)(?:\s|\*\*|__|`)?[:—–\-]+(?:\s|\*\*|__|`)*(partially\s+confirmed|confirmed|not\s+reproduced|already\s+known|out\s+of\s+scope)\b"#
        if let raw = firstCaptureGroup(pattern: labeledPattern, in: body) {
            return normalizeVerdictToken(raw)
        }

        // Check 2: Standalone markdown heading verdict (e.g., "## Confirmed").
        let headingPattern = #"(?im)^\s*#{1,4}\s*(?:\*\*|__|`)?\s*(confirmed|not\s+reproduced|already\s+known|out\s+of\s+scope)(?:\*\*|__|`)?[.!]?\s*$"#
        if let raw = firstCaptureGroup(pattern: headingPattern, in: body) {
            return normalizeVerdictToken(raw)
        }

        // Check 3: Standalone or paragraph-leading verdict line (e.g., "**Confirmed for ...**").
        let linePattern = #"(?im)^\s*(?:[-*]\s+)?(?:\*\*|__|`)?\s*(confirmed|not\s+reproduced|already\s+known|out\s+of\s+scope)\b"#
        if let raw = firstCaptureGroup(pattern: linePattern, in: body) {
            return normalizeVerdictToken(raw)
        }

        return nil
    }

    public static func summarizeFindingComments(
        _ comments: [PRFeedbackEvent],
        issueBody: String? = nil,
        reporterLogin: String? = nil
    ) -> FindingCommentSummary {
        var reporterFamily: String?
        var hasDetermination = false
        var determinationCommenters: [String] = []
        var determinationFamilies: [String] = []
        var isConfirmed = false
        var negativeVerdict: String?
        var confirmedAt: Date?

        for comment in comments {
            let body = comment.body
            if isValidationPackComment(body), reporterFamily == nil {
                reporterFamily = detectReporterFamily(in: body)
            }

            if isWithdrawalComment(body) {
                hasDetermination = false
                isConfirmed = false
                confirmedAt = nil
                negativeVerdict = nil
                let login = comment.authorLogin.trimmingCharacters(in: .whitespacesAndNewlines)
                if !login.isEmpty && !determinationCommenters.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
                    determinationCommenters.append(login)
                }
                if let replacement = detectExplicitVerdict(in: body), replacement != "confirmed" {
                    hasDetermination = true
                    negativeVerdict = replacement
                }
                continue
            }

            if isNonVerdictBlockerComment(body) {
                let login = comment.authorLogin.trimmingCharacters(in: .whitespacesAndNewlines)
                if !login.isEmpty && !determinationCommenters.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
                    determinationCommenters.append(login)
                }
                continue
            }

            if isDeterminationComment(body) {
                hasDetermination = true
                let login = comment.authorLogin.trimmingCharacters(in: .whitespacesAndNewlines)
                if !login.isEmpty && !determinationCommenters.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
                    determinationCommenters.append(login)
                }
                for family in detectModelFamilies(in: body) where !determinationFamilies.contains(family) {
                    determinationFamilies.append(family)
                }
                if let verdict = detectExplicitVerdict(in: body) {
                    if verdict == "confirmed" {
                        isConfirmed = true
                        negativeVerdict = nil
                        if let d = comment.date {
                            if let existing = confirmedAt {
                                if d > existing { confirmedAt = d }
                            } else {
                                confirmedAt = d
                            }
                        }
                    } else {
                        negativeVerdict = verdict
                    }
                }
            }
        }

        if reporterFamily == nil,
           let issueBody = issueBody?.trimmingCharacters(in: .whitespacesAndNewlines),
           !issueBody.isEmpty {
            reporterFamily = detectReporterFamily(in: issueBody)
        }

        if reporterFamily == nil,
           let login = reporterLogin?.trimmingCharacters(in: .whitespacesAndNewlines),
           !login.isEmpty {
            for comment in comments where comment.authorLogin.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(login) == .orderedSame {
                let body = comment.body
                if !isDeterminationComment(body) && !isWithdrawalComment(body) && !isNonVerdictBlockerComment(body),
                   let family = detectReporterFamily(in: body) {
                    reporterFamily = family
                    break
                }
            }
        }

        return FindingCommentSummary(
            reporterFamily: reporterFamily,
            hasDetermination: hasDetermination,
            determinationCommenters: determinationCommenters,
            determinationFamilies: determinationFamilies,
            isConfirmed: isConfirmed,
            negativeVerdict: isConfirmed ? nil : negativeVerdict,
            confirmedAt: isConfirmed ? confirmedAt : nil
        )
    }

    private struct ClosedFindingsGraphQLResponse: Decodable {
        struct DataContainer: Decodable {
            let repository: [String: ClosedIssueNode?]?
        }
        struct ClosedIssueNode: Decodable {
            struct Author: Decodable { let login: String? }
            struct CommentNode: Decodable {
                let author: Author?
                let body: String?
                let createdAt: String?
            }
            struct CommentsConnection: Decodable {
                let nodes: [CommentNode?]?
            }
            let number: Int?
            let title: String?
            let body: String?
            let state: String?
            let url: String?
            let author: Author?
            let comments: CommentsConnection?
        }
        let data: DataContainer?
    }

    public static func parseClosedConfirmedFindingsGraphQL(
        _ data: Data,
        repoSlug: String = "richardsondx/lean-canadian-law"
    ) -> [SiteFindingItem] {
        guard let decoded = try? JSONDecoder().decode(ClosedFindingsGraphQLResponse.self, from: data),
              let repoDict = decoded.data?.repository else {
            return []
        }

        let repoName = repoSlug.split(separator: "/").last.map(String.init) ?? "lean-canadian-law"
        var parsed: [SiteFindingItem] = []
        var seenNumbers = Set<Int>()

        for maybeNode in repoDict.values {
            guard let node = maybeNode,
                  let number = node.number,
                  let title = node.title,
                  title.hasPrefix("Finding:"),
                  seenNumbers.insert(number).inserted else {
                continue
            }

            let commentEvents = (node.comments?.nodes ?? []).compactMap { $0 }.map { comment in
                PRFeedbackEvent(
                    authorLogin: comment.author?.login ?? "",
                    body: comment.body ?? "",
                    date: UsageTelemetry.parseISO8601(comment.createdAt)
                )
            }
            let summary = summarizeFindingComments(
                commentEvents,
                issueBody: node.body,
                reporterLogin: node.author?.login
            )
            guard summary.isConfirmed else { continue }

            let claimBody = String(title.dropFirst("Finding:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            parsed.append(
                SiteFindingItem(
                    id: "gh-\(number)",
                    claimText: claimBody,
                    repo: repoName,
                    repoFullName: repoSlug,
                    jurisdiction: "Federal",
                    reporterGithub: node.author?.login,
                    reporterFamily: summary.reporterFamily,
                    status: "confirmed",
                    issueNumber: number,
                    issueUrl: node.url,
                    briefUrl: "https://law.nshipyard.com/report.txt",
                    hasExistingDetermination: summary.hasDetermination,
                    determinationCommenters: summary.determinationCommenters,
                    determinationFamilies: summary.determinationFamilies,
                    confirmedAt: summary.confirmedAt
                )
            )
        }

        return parsed.sorted { ($0.issueNumber ?? 0) < ($1.issueNumber ?? 0) }
    }
}

public struct SiteJurisdictionInfo: Codable, Equatable, Identifiable, Sendable {
    public var slug: String
    public var status: String
    public var repoUrl: String?
    public var claimedBy: String?
    public var sectionsCount: Int?

    public var id: String { slug }

    public init(
        slug: String,
        status: String,
        repoUrl: String? = nil,
        claimedBy: String? = nil,
        sectionsCount: Int? = nil
    ) {
        self.slug = slug
        self.status = status
        self.repoUrl = repoUrl
        self.claimedBy = claimedBy
        self.sectionsCount = sectionsCount
    }
}

public struct SiteDataSnapshot: Equatable, Sendable {
    public var generatedAt: String?
    public var judgementQueue: [JudgementQueueItem]
    public var findings: [SiteFindingItem]
    public var jurisdictions: [SiteJurisdictionInfo]
    public var blocks: [RulesBlock]

    public init(
        generatedAt: String? = nil,
        judgementQueue: [JudgementQueueItem] = [],
        findings: [SiteFindingItem] = [],
        jurisdictions: [SiteJurisdictionInfo] = [],
        blocks: [RulesBlock] = []
    ) {
        self.generatedAt = generatedAt
        self.judgementQueue = judgementQueue
        self.findings = findings
        self.jurisdictions = jurisdictions
        self.blocks = blocks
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
    case findingDetermination
    case claimAndEncode
    case adversarialBilingual
    case flawFindings
    case provincialBuilds
    case billLinting
    case roadmapProposals

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .prFeedbackAndClaims: return "Protect Active Claims & PRs (48h Lease)"
        case .crossFamilyJudging: return "Judgement Queue & Cross-Family Judging"
        case .findingDetermination: return "Finding Review & Fixes (Gates 3–4)"
        case .claimAndEncode: return "Claim & Encode Unclaimed Blocks"
        case .adversarialBilingual: return "Adversarial & Bilingual EN/FR Audits"
        case .flawFindings: return "Audit Published Outputs (File Findings)"
        case .provincialBuilds: return "Provincial & Territorial Structural Builds"
        case .billLinting: return "Pending Bill Linting (L1–L3)"
        case .roadmapProposals: return "Draft Scope & Machinery Proposals"
        }
    }

    public var subtitle: String {
        switch self {
        case .prFeedbackAndClaims:
            return "Highest priority: renew 48h claim leases and answer Steward reviews inside 48h"
        case .crossFamilyJudging:
            return "No claim needed; drains docs/judgement-queue.json and done blocks (Layers 0–7)"
        case .findingDetermination:
            return "Cross-family Gate 3 reproduction on open Findings and Gate 4 fix PRs"
        case .claimAndEncode:
            return "Opens Claim: <block-id>, drafts rules_<block>.py, blind 2nd reading, and PR"
        case .adversarialBilingual:
            return "Checks error-patterns (Layer 5), EN/FR Daoust parity, and disputing adjudications"
        case .flawFindings:
            return "Samples federal or provincial outputs against official law & files validation packs"
        case .provincialBuilds:
            return "Claims unbuilt non-Quebec jurisdictions (licence gate first, Lean 4.23.0 structure)"
        case .billLinting:
            return "Runs tools/lint_bill.py checks on pending Parliament bills"
        case .roadmapProposals:
            return "Prepares one-page layout or machinery proposals in CONTRIBUTING.md format"
        }
    }
}

public enum AutoDragPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case steadyPace
    case endOfWeekSweep
    case nightOwl
    case continuousDrain
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .steadyPace: return "Steady Pace"
        case .endOfWeekSweep: return "End-of-Week Sweep"
        case .nightOwl: return "Night Owl"
        case .continuousDrain: return "Continuous Drain"
        case .custom: return "Custom"
        }
    }

    public var subtitle: String {
        switch self {
        case .steadyPace:
            return "Drains spare compute whenever burn <= weekly pace (15% reserve)"
        case .endOfWeekSweep:
            return "Conservative early week, then sweeps expiring quota in final 24h"
        case .nightOwl:
            return "Auto-drags quietly overnight (22:00–08:00) and weekends only"
        case .continuousDrain:
            return "Chains runs every 5m whenever under pace and below 5h cap"
        case .custom:
            return "Custom auto-drag window, sweep, and cooldown rules"
        }
    }
}

public struct AutoDragPolicy: Codable, Equatable, Sendable {
    public var preset: AutoDragPreset
    public var onlyRunDuringActiveHours: Bool
    public var activeStartHour: Int
    public var activeEndHour: Int
    public var allowWeekendsAnytime: Bool
    public var endOfWeekSweepEnabled: Bool
    public var endOfWeekSweepHours: Int
    public var endOfWeekMaxBurnPct: Double
    public var maxFiveHourBurnPct: Double
    public var requireACPower: Bool
    public var chainDelayMinutes: Int
    public var maxRunMinutes: Int
    public var maxConsecutiveFailures: Int
    public var failureBackoffMinutes: Int
    public var autoMaintainRepo: Bool

    enum CodingKeys: String, CodingKey {
        case preset
        case onlyRunDuringActiveHours
        case activeStartHour
        case activeEndHour
        case allowWeekendsAnytime
        case endOfWeekSweepEnabled
        case endOfWeekSweepHours
        case endOfWeekMaxBurnPct
        case maxFiveHourBurnPct
        case requireACPower
        case chainDelayMinutes
        case maxRunMinutes
        case maxConsecutiveFailures
        case failureBackoffMinutes
        case autoMaintainRepo
    }

    public init(
        preset: AutoDragPreset = .steadyPace,
        onlyRunDuringActiveHours: Bool = false,
        activeStartHour: Int = 22,
        activeEndHour: Int = 8,
        allowWeekendsAnytime: Bool = true,
        endOfWeekSweepEnabled: Bool = true,
        endOfWeekSweepHours: Int = 24,
        endOfWeekMaxBurnPct: Double = 92.0,
        maxFiveHourBurnPct: Double = 82.0,
        requireACPower: Bool = false,
        chainDelayMinutes: Int = 10,
        maxRunMinutes: Int = 45,
        maxConsecutiveFailures: Int = 3,
        failureBackoffMinutes: Int = 60,
        autoMaintainRepo: Bool = true
    ) {
        self.preset = preset
        self.onlyRunDuringActiveHours = onlyRunDuringActiveHours
        self.activeStartHour = min(23, max(0, activeStartHour))
        self.activeEndHour = min(23, max(0, activeEndHour))
        self.allowWeekendsAnytime = allowWeekendsAnytime
        self.endOfWeekSweepEnabled = endOfWeekSweepEnabled
        self.endOfWeekSweepHours = min(72, max(6, endOfWeekSweepHours))
        self.endOfWeekMaxBurnPct = min(98.0, max(70.0, endOfWeekMaxBurnPct))
        self.maxFiveHourBurnPct = min(98.0, max(50.0, maxFiveHourBurnPct))
        self.requireACPower = requireACPower
        self.chainDelayMinutes = min(120, max(2, chainDelayMinutes))
        self.maxRunMinutes = min(180, max(10, maxRunMinutes))
        self.maxConsecutiveFailures = min(10, max(1, maxConsecutiveFailures))
        self.failureBackoffMinutes = min(360, max(10, failureBackoffMinutes))
        self.autoMaintainRepo = autoMaintainRepo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.preset = try c.decodeIfPresent(AutoDragPreset.self, forKey: .preset) ?? .steadyPace
        self.onlyRunDuringActiveHours = try c.decodeIfPresent(Bool.self, forKey: .onlyRunDuringActiveHours) ?? false
        self.activeStartHour = min(23, max(0, try c.decodeIfPresent(Int.self, forKey: .activeStartHour) ?? 22))
        self.activeEndHour = min(23, max(0, try c.decodeIfPresent(Int.self, forKey: .activeEndHour) ?? 8))
        self.allowWeekendsAnytime = try c.decodeIfPresent(Bool.self, forKey: .allowWeekendsAnytime) ?? true
        self.endOfWeekSweepEnabled = try c.decodeIfPresent(Bool.self, forKey: .endOfWeekSweepEnabled) ?? true
        self.endOfWeekSweepHours = min(72, max(6, try c.decodeIfPresent(Int.self, forKey: .endOfWeekSweepHours) ?? 24))
        self.endOfWeekMaxBurnPct = min(98.0, max(70.0, try c.decodeIfPresent(Double.self, forKey: .endOfWeekMaxBurnPct) ?? 92.0))
        self.maxFiveHourBurnPct = min(98.0, max(50.0, try c.decodeIfPresent(Double.self, forKey: .maxFiveHourBurnPct) ?? 82.0))
        self.requireACPower = try c.decodeIfPresent(Bool.self, forKey: .requireACPower) ?? false
        self.chainDelayMinutes = min(120, max(2, try c.decodeIfPresent(Int.self, forKey: .chainDelayMinutes) ?? 10))
        self.maxRunMinutes = min(180, max(10, try c.decodeIfPresent(Int.self, forKey: .maxRunMinutes) ?? 45))
        self.maxConsecutiveFailures = min(10, max(1, try c.decodeIfPresent(Int.self, forKey: .maxConsecutiveFailures) ?? 3))
        self.failureBackoffMinutes = min(360, max(10, try c.decodeIfPresent(Int.self, forKey: .failureBackoffMinutes) ?? 60))
        self.autoMaintainRepo = try c.decodeIfPresent(Bool.self, forKey: .autoMaintainRepo) ?? true
    }

    public static func forPreset(_ preset: AutoDragPreset) -> AutoDragPolicy {
        switch preset {
        case .steadyPace:
            return AutoDragPolicy(
                preset: .steadyPace,
                onlyRunDuringActiveHours: false,
                endOfWeekSweepEnabled: true,
                endOfWeekSweepHours: 24,
                endOfWeekMaxBurnPct: 90.0,
                maxFiveHourBurnPct: 82.0,
                chainDelayMinutes: 10
            )
        case .endOfWeekSweep:
            return AutoDragPolicy(
                preset: .endOfWeekSweep,
                onlyRunDuringActiveHours: false,
                endOfWeekSweepEnabled: true,
                endOfWeekSweepHours: 24,
                endOfWeekMaxBurnPct: 94.0,
                maxFiveHourBurnPct: 88.0,
                chainDelayMinutes: 5
            )
        case .nightOwl:
            return AutoDragPolicy(
                preset: .nightOwl,
                onlyRunDuringActiveHours: true,
                activeStartHour: 22,
                activeEndHour: 8,
                allowWeekendsAnytime: true,
                endOfWeekSweepEnabled: true,
                endOfWeekSweepHours: 24,
                endOfWeekMaxBurnPct: 92.0,
                maxFiveHourBurnPct: 85.0,
                chainDelayMinutes: 10
            )
        case .continuousDrain:
            return AutoDragPolicy(
                preset: .continuousDrain,
                onlyRunDuringActiveHours: false,
                endOfWeekSweepEnabled: true,
                endOfWeekSweepHours: 36,
                endOfWeekMaxBurnPct: 95.0,
                maxFiveHourBurnPct: 90.0,
                chainDelayMinutes: 5
            )
        case .custom:
            return AutoDragPolicy(preset: .custom)
        }
    }

    public func normalized() -> AutoDragPolicy {
        AutoDragPolicy(
            preset: preset,
            onlyRunDuringActiveHours: onlyRunDuringActiveHours,
            activeStartHour: activeStartHour,
            activeEndHour: activeEndHour,
            allowWeekendsAnytime: allowWeekendsAnytime,
            endOfWeekSweepEnabled: endOfWeekSweepEnabled,
            endOfWeekSweepHours: endOfWeekSweepHours,
            endOfWeekMaxBurnPct: endOfWeekMaxBurnPct,
            maxFiveHourBurnPct: maxFiveHourBurnPct,
            requireACPower: requireACPower,
            chainDelayMinutes: chainDelayMinutes,
            maxRunMinutes: maxRunMinutes,
            maxConsecutiveFailures: maxConsecutiveFailures,
            failureBackoffMinutes: failureBackoffMinutes,
            autoMaintainRepo: autoMaintainRepo
        )
    }
}

public enum WorkBias: String, CaseIterable, Codable, Identifiable, Sendable {
    case balanced
    case judgingHeavy
    case encodingHeavy
    case maintenanceOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .balanced: return "Balanced (Judge + Encode)"
        case .judgingHeavy: return "Judging First (Zero Claim Risk)"
        case .encodingHeavy: return "Encoding First (Ship New Blocks)"
        case .maintenanceOnly: return "Maintenance Only (Claims & PRs)"
        }
    }
}

public enum SteeringPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case universal
    case corporateTax
    case personalBenefits
    case criminalPublic
    case provincialAudits
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .universal: return "Universal (All Project Work)"
        case .corporateTax: return "Corporate & Tax"
        case .personalBenefits: return "Personal & Benefits"
        case .criminalPublic: return "Criminal & Public Law"
        case .provincialAudits: return "Provincial & Audits"
        case .custom: return "Custom"
        }
    }
}

public struct SteeringProfile: Codable, Equatable, Sendable {
    public var steeringPreset: SteeringPreset
    public var workBias: WorkBias
    public var focusKeywords: [String]
    public var preferredActs: [String]
    public var excludedBlockIDs: [String]
    public var steeringDirective: String
    public var allowOpeningNewClaims: Bool
    public var openDraftPRsOnly: Bool
    public var includeManagerLinkInIssuesAndPRs: Bool
    public var managerRepoURL: String

    public static let availableActs: [String] = [
        "Income Tax Act (I-3.3)",
        "Excise Tax Act (E-15)",
        "Bankruptcy and Insolvency Act (B-3)",
        "Old Age Security Act (O-9)",
        "Employment Insurance Act (E-5.6)",
        "Canada Pension Plan (C-8)",
        "Canada Student Financial Assistance Act (S-22.7)",
        "Criminal Code (C-46)"
    ]

    public static let defaultKeywords: [String] = []
    public static let defaultPreferredActs: [String] = []
    public static let defaultDirective = ""
    public static let defaultManagerRepoURL = "https://github.com/IntoTheDerk/lean-law-bar"

    enum CodingKeys: String, CodingKey {
        case steeringPreset
        case workBias
        case focusKeywords
        case preferredActs
        case excludedBlockIDs
        case steeringDirective
        case allowOpeningNewClaims
        case openDraftPRsOnly
        case includeManagerLinkInIssuesAndPRs
        case managerRepoURL
    }

    public init(
        steeringPreset: SteeringPreset = .universal,
        workBias: WorkBias = .balanced,
        focusKeywords: [String] = SteeringProfile.defaultKeywords,
        preferredActs: [String] = SteeringProfile.defaultPreferredActs,
        excludedBlockIDs: [String] = [],
        steeringDirective: String = SteeringProfile.defaultDirective,
        allowOpeningNewClaims: Bool = true,
        openDraftPRsOnly: Bool = false,
        includeManagerLinkInIssuesAndPRs: Bool = true,
        managerRepoURL: String = SteeringProfile.defaultManagerRepoURL
    ) {
        self.steeringPreset = steeringPreset
        self.workBias = workBias
        self.focusKeywords = focusKeywords
        self.preferredActs = preferredActs
        self.excludedBlockIDs = excludedBlockIDs
        self.steeringDirective = steeringDirective
        self.allowOpeningNewClaims = allowOpeningNewClaims
        self.openDraftPRsOnly = openDraftPRsOnly
        self.includeManagerLinkInIssuesAndPRs = includeManagerLinkInIssuesAndPRs
        self.managerRepoURL = managerRepoURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.steeringPreset = try c.decodeIfPresent(SteeringPreset.self, forKey: .steeringPreset) ?? .custom
        self.workBias = try c.decodeIfPresent(WorkBias.self, forKey: .workBias) ?? .balanced
        self.focusKeywords = try c.decodeIfPresent([String].self, forKey: .focusKeywords) ?? SteeringProfile.defaultKeywords
        self.preferredActs = try c.decodeIfPresent([String].self, forKey: .preferredActs) ?? SteeringProfile.defaultPreferredActs
        self.excludedBlockIDs = try c.decodeIfPresent([String].self, forKey: .excludedBlockIDs) ?? []
        self.steeringDirective = try c.decodeIfPresent(String.self, forKey: .steeringDirective) ?? SteeringProfile.defaultDirective
        self.allowOpeningNewClaims = try c.decodeIfPresent(Bool.self, forKey: .allowOpeningNewClaims) ?? true
        self.openDraftPRsOnly = try c.decodeIfPresent(Bool.self, forKey: .openDraftPRsOnly) ?? false
        self.includeManagerLinkInIssuesAndPRs = try c.decodeIfPresent(Bool.self, forKey: .includeManagerLinkInIssuesAndPRs) ?? true
        self.managerRepoURL = try c.decodeIfPresent(String.self, forKey: .managerRepoURL) ?? SteeringProfile.defaultManagerRepoURL
    }

    public static func applyPreset(_ preset: SteeringPreset, to config: inout AppConfig) {
        config.steeringProfile.steeringPreset = preset
        switch preset {
        case .universal:
            config.selectedJurisdictions = [.federal]
            config.areasOfInterest = AreaOfInterest.allCases
            config.enabledWorkModes = [
                .prFeedbackAndClaims, .crossFamilyJudging, .findingDetermination,
                .claimAndEncode, .adversarialBilingual
            ]
            config.steeringProfile.preferredActs = []
            config.steeringProfile.focusKeywords = []
            config.steeringProfile.steeringDirective = ""
            config.steeringProfile.workBias = .balanced
        case .corporateTax:
            config.selectedJurisdictions = [.federal, .ontario, .alberta, .britishColumbia]
            config.areasOfInterest = [.corporateBusinessTax, .securitiesCapitalMarkets, .gstHstExcise, .bankruptcyInsolvency]
            config.enabledWorkModes = [
                .prFeedbackAndClaims, .crossFamilyJudging, .findingDetermination,
                .claimAndEncode, .adversarialBilingual
            ]
            config.steeringProfile.preferredActs = [
                "Income Tax Act (I-3.3)", "Excise Tax Act (E-15)", "Bankruptcy and Insolvency Act (B-3)"
            ]
            config.steeringProfile.focusKeywords = ["corporate", "dividend", "business", "securities", "insolvency", "capital"]
            config.steeringProfile.steeringDirective = "Prioritize corporate tax, GST/HST, and commercial insolvency blocks."
        case .personalBenefits:
            config.selectedJurisdictions = [.federal]
            config.areasOfInterest = [.personalTaxBenefits, .employmentInsurance, .cppOas, .studentLoans]
            config.enabledWorkModes = [
                .prFeedbackAndClaims, .crossFamilyJudging, .findingDetermination, .claimAndEncode
            ]
            config.steeringProfile.preferredActs = [
                "Income Tax Act (I-3.3)", "Employment Insurance Act (E-5.6)", "Old Age Security Act (O-9)",
                "Canada Pension Plan (C-8)", "Canada Student Financial Assistance Act (S-22.7)"
            ]
            config.steeringProfile.focusKeywords = ["credit", "benefit", "pension", "allowance", "loan"]
            config.steeringProfile.steeringDirective = ""
        case .criminalPublic:
            config.selectedJurisdictions = [.federal]
            config.areasOfInterest = [.criminalCode]
            config.enabledWorkModes = [
                .prFeedbackAndClaims, .crossFamilyJudging, .findingDetermination,
                .claimAndEncode, .adversarialBilingual
            ]
            config.steeringProfile.preferredActs = ["Criminal Code (C-46)"]
            config.steeringProfile.focusKeywords = ["offence", "defence", "sentencing", "procedure", "fault"]
            config.steeringProfile.steeringDirective = ""
        case .provincialAudits:
            config.selectedJurisdictions = [.federal, .ontario, .alberta, .britishColumbia, .manitoba, .saskatchewan, .novaScotia]
            config.areasOfInterest = AreaOfInterest.allCases
            config.enabledWorkModes = [
                .prFeedbackAndClaims, .findingDetermination, .crossFamilyJudging,
                .provincialBuilds, .flawFindings
            ]
            config.steeringProfile.preferredActs = []
            config.steeringProfile.focusKeywords = []
            config.steeringProfile.steeringDirective = ""
        case .custom:
            break
        }
    }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var masterEnabled: Bool
    public var runIntervalMinutes: Int
    public var maxConcurrentProviders: Int
    public var autoScaleConcurrency: Bool
    public var hostLoadGuardEnabled: Bool
    public var maxHostCPUPct: Double
    public var maxHostMemoryPct: Double
    public var maxConcurrentLakeBuilds: Int
    public var maxConcurrentLeanProcs: Int
    public var leanThreadsPerProcess: Int
    public var repoDirectory: String
    public var selectedJurisdictions: [JurisdictionID]
    public var areasOfInterest: [AreaOfInterest]
    public var enabledWorkModes: [WorkMode]
    public var pinnedBlockID: String?
    public var timezoneIdentifier: String
    public var syncClaudeBurnDir: Bool
    public var enforceSingleHub: Bool
    public var efficiencyPreset: EfficiencyPreset
    public var enableAdvisorSubagents: Bool
    public var crossFamilyAdvisorEnabled: Bool
    public var autoSecondReaderPass: Bool
    public var autoRelayOnFailure: Bool
    public var autoDragPolicy: AutoDragPolicy
    public var steeringProfile: SteeringProfile
    public var updateConfig: UpdateConfig
    public var providers: [ProviderID: ProviderConfig]

    enum CodingKeys: String, CodingKey {
        case masterEnabled
        case runIntervalMinutes
        case maxConcurrentProviders
        case autoScaleConcurrency
        case hostLoadGuardEnabled
        case maxHostCPUPct
        case maxHostMemoryPct
        case maxConcurrentLakeBuilds
        case maxConcurrentLeanProcs
        case leanThreadsPerProcess
        case repoDirectory
        case selectedJurisdictions
        case areasOfInterest
        case enabledWorkModes
        case pinnedBlockID
        case timezoneIdentifier
        case syncClaudeBurnDir
        case enforceSingleHub
        case efficiencyPreset
        case enableAdvisorSubagents
        case crossFamilyAdvisorEnabled
        case autoSecondReaderPass
        case autoRelayOnFailure
        case autoDragPolicy
        case steeringProfile
        case updateConfig
        case providers
    }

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
            autoScaleConcurrency: true,
            hostLoadGuardEnabled: true,
            maxHostCPUPct: 75.0,
            maxHostMemoryPct: 85.0,
            maxConcurrentLakeBuilds: 1,
            maxConcurrentLeanProcs: 1,
            leanThreadsPerProcess: 1,
            repoDirectory: defaultRepoDirectory(fileManager: fileManager),
            selectedJurisdictions: [.federal],
            areasOfInterest: AreaOfInterest.allCases,
            enabledWorkModes: [
                .prFeedbackAndClaims,
                .crossFamilyJudging,
                .findingDetermination,
                .claimAndEncode,
                .adversarialBilingual
            ],
            pinnedBlockID: nil,
            timezoneIdentifier: TimeZone.current.identifier,
            syncClaudeBurnDir: true,
            enforceSingleHub: true,
            efficiencyPreset: .balanced,
            enableAdvisorSubagents: true,
            crossFamilyAdvisorEnabled: true,
            autoSecondReaderPass: false,
            autoRelayOnFailure: true,
            autoDragPolicy: AutoDragPolicy.forPreset(.steadyPace),
            steeringProfile: SteeringProfile(),
            updateConfig: UpdateConfig(),
            providers: providerMap
        )
    }

    public init(
        masterEnabled: Bool = false,
        runIntervalMinutes: Int = 30,
        maxConcurrentProviders: Int = 1,
        autoScaleConcurrency: Bool = true,
        hostLoadGuardEnabled: Bool = true,
        maxHostCPUPct: Double = 75.0,
        maxHostMemoryPct: Double = 85.0,
        maxConcurrentLakeBuilds: Int = 1,
        maxConcurrentLeanProcs: Int = 1,
        leanThreadsPerProcess: Int = 1,
        repoDirectory: String = AppConfig.defaultRepoDirectory(),
        selectedJurisdictions: [JurisdictionID] = [.federal],
        areasOfInterest: [AreaOfInterest] = AreaOfInterest.allCases,
        enabledWorkModes: [WorkMode] = [.prFeedbackAndClaims, .crossFamilyJudging, .findingDetermination, .claimAndEncode, .adversarialBilingual],
        pinnedBlockID: String? = nil,
        timezoneIdentifier: String = TimeZone.current.identifier,
        syncClaudeBurnDir: Bool = true,
        enforceSingleHub: Bool = true,
        efficiencyPreset: EfficiencyPreset = .balanced,
        enableAdvisorSubagents: Bool = true,
        crossFamilyAdvisorEnabled: Bool = true,
        autoSecondReaderPass: Bool = false,
        autoRelayOnFailure: Bool = true,
        autoDragPolicy: AutoDragPolicy = AutoDragPolicy.forPreset(.steadyPace),
        steeringProfile: SteeringProfile = SteeringProfile(),
        updateConfig: UpdateConfig = UpdateConfig(),
        providers: [ProviderID: ProviderConfig]? = nil
    ) {
        self.masterEnabled = masterEnabled
        self.runIntervalMinutes = min(240, max(5, runIntervalMinutes))
        self.maxConcurrentProviders = min(12, max(1, maxConcurrentProviders))
        self.autoScaleConcurrency = autoScaleConcurrency
        self.hostLoadGuardEnabled = hostLoadGuardEnabled
        self.maxHostCPUPct = min(95.0, max(40.0, maxHostCPUPct))
        self.maxHostMemoryPct = min(95.0, max(60.0, maxHostMemoryPct))
        self.maxConcurrentLakeBuilds = min(4, max(1, maxConcurrentLakeBuilds))
        self.maxConcurrentLeanProcs = min(4, max(1, maxConcurrentLeanProcs))
        self.leanThreadsPerProcess = min(4, max(1, leanThreadsPerProcess))
        self.repoDirectory = repoDirectory
        self.selectedJurisdictions = selectedJurisdictions.isEmpty ? [.federal] : selectedJurisdictions
        self.areasOfInterest = areasOfInterest
        self.enabledWorkModes = enabledWorkModes
        self.pinnedBlockID = pinnedBlockID
        self.timezoneIdentifier = timezoneIdentifier
        self.syncClaudeBurnDir = syncClaudeBurnDir
        self.enforceSingleHub = enforceSingleHub
        self.efficiencyPreset = efficiencyPreset
        self.enableAdvisorSubagents = enableAdvisorSubagents
        self.crossFamilyAdvisorEnabled = crossFamilyAdvisorEnabled
        self.autoSecondReaderPass = autoSecondReaderPass
        self.autoRelayOnFailure = autoRelayOnFailure
        self.autoDragPolicy = autoDragPolicy.normalized()
        self.steeringProfile = steeringProfile
        self.updateConfig = updateConfig.normalized()
        var map = providers ?? [:]
        for p in ProviderID.allCases where map[p] == nil {
            map[p] = ProviderConfig.defaultConfig(for: p)
        }
        self.providers = map
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.masterEnabled = try c.decodeIfPresent(Bool.self, forKey: .masterEnabled) ?? false
        let rawInterval = try c.decodeIfPresent(Int.self, forKey: .runIntervalMinutes) ?? 30
        self.runIntervalMinutes = min(240, max(5, rawInterval))
        let rawConcurrent = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentProviders) ?? 1
        self.maxConcurrentProviders = min(12, max(1, rawConcurrent))
        self.autoScaleConcurrency = try c.decodeIfPresent(Bool.self, forKey: .autoScaleConcurrency) ?? true
        self.hostLoadGuardEnabled = try c.decodeIfPresent(Bool.self, forKey: .hostLoadGuardEnabled) ?? true
        let rawCPUBudget = try c.decodeIfPresent(Double.self, forKey: .maxHostCPUPct) ?? 75.0
        self.maxHostCPUPct = min(95.0, max(40.0, rawCPUBudget))
        let rawMemBudget = try c.decodeIfPresent(Double.self, forKey: .maxHostMemoryPct) ?? 85.0
        self.maxHostMemoryPct = min(95.0, max(60.0, rawMemBudget))
        let rawLake = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentLakeBuilds) ?? 1
        self.maxConcurrentLakeBuilds = min(4, max(1, rawLake))
        let rawLeanProcs = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentLeanProcs) ?? 1
        self.maxConcurrentLeanProcs = min(4, max(1, rawLeanProcs))
        let rawLeanThreads = try c.decodeIfPresent(Int.self, forKey: .leanThreadsPerProcess) ?? 1
        self.leanThreadsPerProcess = min(4, max(1, rawLeanThreads))
        self.repoDirectory = try c.decodeIfPresent(String.self, forKey: .repoDirectory) ?? AppConfig.defaultRepoDirectory()
        let rawJurisdictions = try c.decodeIfPresent([JurisdictionID].self, forKey: .selectedJurisdictions) ?? [.federal]
        self.selectedJurisdictions = rawJurisdictions.isEmpty ? [.federal] : rawJurisdictions
        self.areasOfInterest = try c.decodeIfPresent([AreaOfInterest].self, forKey: .areasOfInterest)
            ?? AreaOfInterest.allCases
        self.enabledWorkModes = try c.decodeIfPresent([WorkMode].self, forKey: .enabledWorkModes)
            ?? [.prFeedbackAndClaims, .crossFamilyJudging, .findingDetermination, .claimAndEncode, .adversarialBilingual]
        self.pinnedBlockID = try c.decodeIfPresent(String.self, forKey: .pinnedBlockID)
        self.timezoneIdentifier = try c.decodeIfPresent(String.self, forKey: .timezoneIdentifier) ?? TimeZone.current.identifier
        self.syncClaudeBurnDir = try c.decodeIfPresent(Bool.self, forKey: .syncClaudeBurnDir) ?? true
        self.enforceSingleHub = try c.decodeIfPresent(Bool.self, forKey: .enforceSingleHub) ?? true
        self.efficiencyPreset = try c.decodeIfPresent(EfficiencyPreset.self, forKey: .efficiencyPreset) ?? .balanced
        self.enableAdvisorSubagents = try c.decodeIfPresent(Bool.self, forKey: .enableAdvisorSubagents) ?? true
        self.crossFamilyAdvisorEnabled = try c.decodeIfPresent(Bool.self, forKey: .crossFamilyAdvisorEnabled) ?? true
        self.autoSecondReaderPass = try c.decodeIfPresent(Bool.self, forKey: .autoSecondReaderPass) ?? false
        self.autoRelayOnFailure = try c.decodeIfPresent(Bool.self, forKey: .autoRelayOnFailure) ?? true
        self.autoDragPolicy = (try c.decodeIfPresent(AutoDragPolicy.self, forKey: .autoDragPolicy) ?? AutoDragPolicy.forPreset(.steadyPace)).normalized()
        self.steeringProfile = try c.decodeIfPresent(SteeringProfile.self, forKey: .steeringProfile) ?? SteeringProfile()
        self.updateConfig = (try c.decodeIfPresent(UpdateConfig.self, forKey: .updateConfig) ?? UpdateConfig()).normalized()
        var map: [ProviderID: ProviderConfig] = [:]
        if let strMap = try? c.decodeIfPresent([String: ProviderConfig].self, forKey: .providers) {
            for (k, v) in strMap {
                if let pid = ProviderID(rawValue: k) {
                    map[pid] = v
                }
            }
        } else if let directMap = try? c.decodeIfPresent([ProviderID: ProviderConfig].self, forKey: .providers) {
            map = directMap
        }
        for p in ProviderID.allCases where map[p] == nil {
            map[p] = ProviderConfig.defaultConfig(for: p)
        }
        self.providers = map
    }

    public func normalized() -> AppConfig {
        var copy = self
        copy.runIntervalMinutes = min(240, max(5, copy.runIntervalMinutes))
        copy.maxConcurrentProviders = min(12, max(1, copy.maxConcurrentProviders))
        copy.maxHostCPUPct = min(95.0, max(40.0, copy.maxHostCPUPct))
        copy.maxHostMemoryPct = min(95.0, max(60.0, copy.maxHostMemoryPct))
        copy.maxConcurrentLakeBuilds = min(4, max(1, copy.maxConcurrentLakeBuilds))
        copy.maxConcurrentLeanProcs = min(4, max(1, copy.maxConcurrentLeanProcs))
        copy.leanThreadsPerProcess = min(4, max(1, copy.leanThreadsPerProcess))
        if copy.selectedJurisdictions.isEmpty {
            copy.selectedJurisdictions = [.federal]
        }
        if copy.repoDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.repoDirectory = AppConfig.defaultRepoDirectory()
        }
        copy.autoDragPolicy = copy.autoDragPolicy.normalized()
        copy.updateConfig = copy.updateConfig.normalized()
        for p in ProviderID.allCases {
            var pc = copy.providers[p] ?? ProviderConfig.defaultConfig(for: p)
            pc.resetHour = min(23, max(0, pc.resetHour))
            pc.weeklyBudgetUnits = max(1.0, pc.weeklyBudgetUnits)
            pc.reserveHeadroomPct = min(90.0, max(0.0, pc.reserveHeadroomPct))
            pc.paceSlackPct = min(50.0, max(-25.0, pc.paceSlackPct))
            pc.maxConcurrentRuns = min(8, max(1, pc.maxConcurrentRuns))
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
    public var planLabel: String?
    public var isFreePlan: Bool
    public var hasCredits: Bool
    public var creditsUnlimited: Bool
    public var creditsBalance: Double?
    public var creditsExhausted: Bool
    public var isCreditBurnTracking: Bool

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
        measuredAt: Date = Date(),
        planLabel: String? = nil,
        isFreePlan: Bool = false,
        hasCredits: Bool = false,
        creditsUnlimited: Bool = false,
        creditsBalance: Double? = nil,
        creditsExhausted: Bool = false,
        isCreditBurnTracking: Bool = false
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
        self.planLabel = planLabel
        self.isFreePlan = isFreePlan
        self.hasCredits = hasCredits
        self.creditsUnlimited = creditsUnlimited
        self.creditsBalance = creditsBalance
        self.creditsExhausted = creditsExhausted
        self.isCreditBurnTracking = isCreditBurnTracking
    }
}

public enum PaceReason: String, Codable, Sendable {
    case masterPaused
    case providerDisabled
    case freePlanBlocked
    case creditsExhausted
    case usingCredits
    case failureBackoff
    case overrideActive
    case onBatteryPower
    case outsideActiveHours
    case fiveHourWindowHot
    case endOfWeekSweep
    case reserveCapReached
    case freeRunAllowed
    case aheadOfWeeklyPace
    case underWeeklyPace

    public var displayLabel: String {
        switch self {
        case .masterPaused: return "Master paused"
        case .providerDisabled: return "Provider off"
        case .freePlanBlocked: return "Free plan (blocked)"
        case .creditsExhausted: return "Credits exhausted"
        case .usingCredits: return "Using credits"
        case .failureBackoff: return "Cooling down after failures"
        case .overrideActive: return "Override active"
        case .onBatteryPower: return "Paused on battery"
        case .outsideActiveHours: return "Outside active window"
        case .fiveHourWindowHot: return "5h limit >= guard"
        case .endOfWeekSweep: return "End-of-week sweep active"
        case .reserveCapReached: return "Reserve headroom cap"
        case .freeRunAllowed: return "Pace check disabled"
        case .aheadOfWeeklyPace: return "Ahead of weekly pace"
        case .underWeeklyPace: return "Under pace (spare compute)"
        }
    }
}

public enum RunwayMode: String, Codable, Equatable, Sendable {
    case normal
    case taper
    case wrapUp

    public var displayLabel: String {
        switch self {
        case .normal: return "Normal"
        case .taper: return "Conserve"
        case .wrapUp: return "Wrap-up"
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
    public var runwayMode: RunwayMode
    public var runwayReason: String?

    public init(
        canRun: Bool,
        reason: PaceReason,
        burnPct: Double,
        elapsedPct: Double,
        deltaPct: Double,
        reserveCapPct: Double,
        overrideActive: Bool,
        runwayMode: RunwayMode = .normal,
        runwayReason: String? = nil
    ) {
        self.canRun = canRun
        self.reason = reason
        self.burnPct = burnPct
        self.elapsedPct = elapsedPct
        self.deltaPct = deltaPct
        self.reserveCapPct = reserveCapPct
        self.overrideActive = overrideActive
        self.runwayMode = runwayMode
        self.runwayReason = runwayReason
    }
}

public struct BlockVerification: Codable, Equatable, Sendable {
    public var who: String
    public var layer: String?
    public var date: String?
    public var artifact: String?
    public var notChecked: [String]

    enum CodingKeys: String, CodingKey {
        case who
        case layer
        case date
        case artifact
        case notChecked
        case notCheckedSnake = "not_checked"
    }

    public init(
        who: String,
        layer: String? = nil,
        date: String? = nil,
        artifact: String? = nil,
        notChecked: [String] = []
    ) {
        self.who = who
        self.layer = layer
        self.date = date
        self.artifact = artifact
        self.notChecked = notChecked
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.who = try c.decodeIfPresent(String.self, forKey: .who) ?? ""
        self.layer = try c.decodeIfPresent(String.self, forKey: .layer)
        self.date = try c.decodeIfPresent(String.self, forKey: .date)
        self.artifact = try c.decodeIfPresent(String.self, forKey: .artifact)
        self.notChecked =
            try c.decodeIfPresent([String].self, forKey: .notChecked)
            ?? c.decodeIfPresent([String].self, forKey: .notCheckedSnake)
            ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(who, forKey: .who)
        try c.encodeIfPresent(layer, forKey: .layer)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encodeIfPresent(artifact, forKey: .artifact)
        if !notChecked.isEmpty {
            try c.encode(notChecked, forKey: .notChecked)
        }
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
    public var isAwaitingSteward: Bool
    public var updatedAt: Date?
    public var url: String

    public var id: Int { number }

    public var blockID: String? {
        guard title.hasPrefix("Claim:") else { return nil }
        return title.dropFirst("Claim:".count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func hoursRemainingInLease(now: Date = Date()) -> Double? {
        guard let updatedAt else { return nil }
        let elapsedHours = now.timeIntervalSince(updatedAt) / 3600.0
        return max(0.0, 48.0 - elapsedHours)
    }

    enum CodingKeys: String, CodingKey {
        case number, title, authorLogin, isAwaitingSteward, updatedAt, url
    }

    public init(
        number: Int,
        title: String,
        authorLogin: String,
        isAwaitingSteward: Bool = false,
        updatedAt: Date? = nil,
        url: String = ""
    ) {
        self.number = number
        self.title = title
        self.authorLogin = authorLogin
        self.isAwaitingSteward = isAwaitingSteward
        self.updatedAt = updatedAt
        self.url = url
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        number = try container.decode(Int.self, forKey: .number)
        title = try container.decode(String.self, forKey: .title)
        authorLogin = try container.decode(String.self, forKey: .authorLogin)
        isAwaitingSteward = try container.decodeIfPresent(Bool.self, forKey: .isAwaitingSteward) ?? false
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
    }

    public static func evaluateAwaitingSteward(
        authorLogin: String,
        comments: [PRFeedbackEvent],
        issueBody: String? = nil
    ) -> Bool {
        let sorted = comments.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        guard let latest = sorted.last else {
            guard let issueBody = issueBody?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !issueBody.isEmpty else {
                return false
            }
            return issueBody.localizedCaseInsensitiveContains("pending steward split decision")
                || issueBody.localizedCaseInsensitiveContains("awaiting steward split decision")
                || issueBody.localizedCaseInsensitiveContains("waiting on steward")
                || issueBody.range(
                    of: #"(?im)steward\s+split\s+decision[^\n:]*:\s*(?:\*\*|__|`)?pending\b"#,
                    options: .regularExpression
                ) != nil
        }

        let authorLower = authorLogin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let latestAuthorLower = latest.authorLogin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !authorLower.isEmpty, latestAuthorLower == authorLower else {
            return false
        }

        let body = latest.body
        return body.localizedCaseInsensitiveContains("waiting on steward")
            || body.localizedCaseInsensitiveContains("pending steward")
            || body.localizedCaseInsensitiveContains("awaiting steward")
            || body.localizedCaseInsensitiveContains("wait for steward")
            || body.localizedCaseInsensitiveContains("requesting steward")
            || body.localizedCaseInsensitiveContains("please reconcile")
            || body.localizedCaseInsensitiveContains("reconcile/close")
            || body.localizedCaseInsensitiveContains("steward decision remains pending")
            || body.localizedCaseInsensitiveContains("split decision remains pending")
            || body.localizedCaseInsensitiveContains("remains pending steward")
            || (body.localizedCaseInsensitiveContains("already merged")
                && body.localizedCaseInsensitiveContains("close this"))
            || ((body.localizedCaseInsensitiveContains("paused")
                 || body.localizedCaseInsensitiveContains("holding")
                 || body.localizedCaseInsensitiveContains("no rules encoded"))
                && (body.localizedCaseInsensitiveContains("split decision")
                    || body.localizedCaseInsensitiveContains("until that decision")))
    }
}

public struct PRFeedbackEvent: Codable, Equatable, Sendable {
    public var authorLogin: String
    public var body: String
    public var date: Date?
    public var state: String?

    public init(authorLogin: String, body: String, date: Date? = nil, state: String? = nil) {
        self.authorLogin = authorLogin
        self.body = body
        self.date = date
        self.state = state
    }
}

public struct PRCheckResult: Codable, Equatable, Sendable {
    public var name: String?
    public var workflowName: String?
    public var conclusion: String?
    public var state: String?
    public var status: String?

    public init(
        name: String? = nil,
        workflowName: String? = nil,
        conclusion: String? = nil,
        state: String? = nil,
        status: String? = nil
    ) {
        self.name = name
        self.workflowName = workflowName
        self.conclusion = conclusion
        self.state = state
        self.status = status
    }
}

public struct PRStatusDetail: Equatable, Sendable {
    public var number: Int
    public var reviewDecision: String?
    public var mergeable: String?
    public var mergeStateStatus: String?
    public var checks: [PRCheckResult]

    public init(
        number: Int,
        reviewDecision: String? = nil,
        mergeable: String? = nil,
        mergeStateStatus: String? = nil,
        checks: [PRCheckResult] = []
    ) {
        self.number = number
        self.reviewDecision = reviewDecision
        self.mergeable = mergeable
        self.mergeStateStatus = mergeStateStatus
        self.checks = checks
    }
}

public struct GitHubPRInfo: Codable, Equatable, Identifiable, Sendable {
    public var number: Int
    public var title: String
    public var authorLogin: String
    public var headRefName: String
    public var isDraft: Bool
    public var reviewDecision: String?
    public var hasFailingChecks: Bool
    public var hasMergeConflicts: Bool
    public var hasUnaddressedFeedback: Bool
    public var referencedIssueNumbers: [Int]
    public var primaryLinkedIssueNumbers: [Int]
    public var updatedAt: Date?
    public var url: String

    public var id: Int { number }

    public var needsAttention: Bool {
        hasFailingChecks
            || reviewDecision?.uppercased() == "CHANGES_REQUESTED"
            || hasMergeConflicts
            || hasUnaddressedFeedback
    }

    public var statusBadgeText: String {
        if hasFailingChecks { return "CI Failing" }
        if hasMergeConflicts { return "Conflicts" }
        if reviewDecision?.uppercased() == "CHANGES_REQUESTED" { return "Changes Requested" }
        if hasUnaddressedFeedback { return "Feedback" }
        return "Awaiting Review"
    }

    enum CodingKeys: String, CodingKey {
        case number, title, authorLogin, headRefName, isDraft, reviewDecision
        case hasFailingChecks, hasMergeConflicts, hasUnaddressedFeedback
        case referencedIssueNumbers, primaryLinkedIssueNumbers
        case updatedAt, url
    }

    public init(
        number: Int,
        title: String,
        authorLogin: String,
        headRefName: String = "",
        isDraft: Bool = false,
        reviewDecision: String? = nil,
        hasFailingChecks: Bool = false,
        hasMergeConflicts: Bool = false,
        hasUnaddressedFeedback: Bool = false,
        referencedIssueNumbers: [Int] = [],
        primaryLinkedIssueNumbers: [Int] = [],
        updatedAt: Date? = nil,
        url: String = ""
    ) {
        self.number = number
        self.title = title
        self.authorLogin = authorLogin
        self.headRefName = headRefName
        self.isDraft = isDraft
        self.reviewDecision = reviewDecision
        self.hasFailingChecks = hasFailingChecks
        self.hasMergeConflicts = hasMergeConflicts
        self.hasUnaddressedFeedback = hasUnaddressedFeedback
        self.referencedIssueNumbers = referencedIssueNumbers
        self.primaryLinkedIssueNumbers = primaryLinkedIssueNumbers
        self.updatedAt = updatedAt
        self.url = url
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        number = try container.decode(Int.self, forKey: .number)
        title = try container.decode(String.self, forKey: .title)
        authorLogin = try container.decode(String.self, forKey: .authorLogin)
        headRefName = try container.decodeIfPresent(String.self, forKey: .headRefName) ?? ""
        isDraft = try container.decodeIfPresent(Bool.self, forKey: .isDraft) ?? false
        reviewDecision = try container.decodeIfPresent(String.self, forKey: .reviewDecision)
        hasFailingChecks = try container.decodeIfPresent(Bool.self, forKey: .hasFailingChecks) ?? false
        hasMergeConflicts = try container.decodeIfPresent(Bool.self, forKey: .hasMergeConflicts) ?? false
        hasUnaddressedFeedback = try container.decodeIfPresent(Bool.self, forKey: .hasUnaddressedFeedback) ?? false
        referencedIssueNumbers = try container.decodeIfPresent([Int].self, forKey: .referencedIssueNumbers) ?? []
        primaryLinkedIssueNumbers = try container.decodeIfPresent([Int].self, forKey: .primaryLinkedIssueNumbers) ?? []
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
    }

    public static func extractReferencedIssueNumbers(from text: String) -> [Int] {
        guard !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: #"#(\d+)"#) else {
            return []
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var numbers = Set<Int>()
        for match in matches where match.numberOfRanges > 1 {
            let numStr = nsText.substring(with: match.range(at: 1))
            if let value = Int(numStr) {
                numbers.insert(value)
            }
        }
        return numbers.sorted()
    }

    private static func captureNumbers(matching pattern: String, in text: String) -> [Int] {
        guard !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var numbers: [Int] = []
        var seen = Set<Int>()
        for match in matches where match.numberOfRanges > 1 {
            let numStr = nsText.substring(with: match.range(at: 1))
            if let value = Int(numStr), seen.insert(value).inserted {
                numbers.append(value)
            }
        }
        return numbers
    }

    public static func extractPrimaryLinkedIssueNumbers(
        title: String,
        headRefName: String,
        body: String
    ) -> [Int] {
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let strippedLeadBody: String
        if let range = trimmedBody.range(of: #"(?i)^##\s*finding\b[^\n]*\n*"#, options: .regularExpression) {
            strippedLeadBody = String(trimmedBody[range.upperBound...])
        } else {
            strippedLeadBody = trimmedBody
        }
        let leadBody: String
        if let headingRange = strippedLeadBody.range(of: #"\n#{2,3}\s+"#, options: .regularExpression) {
            leadBody = String(strippedLeadBody[..<headingRange.lowerBound])
        } else {
            leadBody = strippedLeadBody
        }

        let leadText = "\(title)\n\(leadBody)"
        let leadPattern = #"(?i)\b(?:closes?|fixes?|resolves?|related\s+to|fix\s+for|for\s+finding|finding)\s*(?:\[\s*)?(?:finding\s+|issue\s+)?#(\d+)"#
        var result = captureNumbers(matching: leadPattern, in: leadText)
        if result.isEmpty {
            result = captureNumbers(matching: #"(?i)\bfinding-(\d+)"#, in: headRefName)
        }
        if result.isEmpty {
            result = captureNumbers(matching: #"(?i)\b(?:closes?|fixes?|resolves?)\s*(?:\[\s*)?(?:finding\s+|issue\s+)?#(\d+)"#, in: body)
        }
        return result.sorted()
    }

    public static func evaluateUnaddressedFeedback(
        authorLogin: String,
        comments: [PRFeedbackEvent],
        reviews: [PRFeedbackEvent],
        latestCommitDate: Date?
    ) -> Bool {
        let authorLower = authorLogin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allEvents = comments + reviews

        let authorDates = allEvents.compactMap { event -> Date? in
            event.authorLogin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == authorLower
                ? event.date
                : nil
        }
        let latestAuthorActivityDate = ([latestCommitDate].compactMap { $0 } + authorDates).max()

        let externalEvents = allEvents.filter { event in
            let login = event.authorLogin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !login.isEmpty && login != authorLower
        }

        let newExternalEvents: [PRFeedbackEvent]
        if let latestAuthorActivityDate {
            newExternalEvents = externalEvents.filter { event in
                event.date.map { $0 > latestAuthorActivityDate } ?? false
            }
        } else {
            newExternalEvents = externalEvents
        }

        let sorted = newExternalEvents.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        guard let latest = sorted.last else { return false }

        if latest.body.localizedCaseInsensitiveContains("you do not need to do anything")
            || latest.body.localizedCaseInsensitiveContains("i am taking this fix on myself") {
            return false
        }

        if latest.state?.uppercased() == "APPROVED",
           latest.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }

        return true
    }

    public static func isNonCodeMaintenanceCheck(name: String?, workflowName: String?) -> Bool {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let w = (workflowName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if n == "publish" || w == "publish site data json" || w.contains("publish site data") {
            return true
        }
        if n == "readme-status" || w == "readme status" {
            return true
        }
        return false
    }

    public static func evaluateHasFailingChecks(_ checks: [PRCheckResult]) -> Bool {
        checks.contains { check in
            guard !isNonCodeMaintenanceCheck(name: check.name, workflowName: check.workflowName) else {
                return false
            }
            let c = (check.conclusion ?? check.state ?? "").uppercased()
            return c == "FAILURE" || c == "ERROR" || c == "TIMED_OUT" || c == "ACTION_REQUIRED"
        }
    }

    private struct GraphQLStatusPage: Decodable {
        let data: GraphQLStatusData?
    }

    private struct GraphQLStatusData: Decodable {
        let search: GraphQLStatusSearch?
    }

    private struct GraphQLStatusSearch: Decodable {
        let nodes: [GraphQLStatusPRNode?]?
    }

    private struct GraphQLStatusPRNode: Decodable {
        let number: Int?
        let reviewDecision: String?
        let mergeable: String?
        let mergeStateStatus: String?
        let commits: GraphQLStatusCommits?
    }

    private struct GraphQLStatusCommits: Decodable {
        let nodes: [GraphQLStatusCommitNode?]?
    }

    private struct GraphQLStatusCommitNode: Decodable {
        let commit: GraphQLStatusCommit?
    }

    private struct GraphQLStatusCommit: Decodable {
        let statusCheckRollup: GraphQLStatusRollup?
    }

    private struct GraphQLStatusRollup: Decodable {
        let contexts: GraphQLStatusContexts?
    }

    private struct GraphQLStatusContexts: Decodable {
        let nodes: [GraphQLStatusContextNode?]?
    }

    private struct GraphQLStatusContextNode: Decodable {
        let name: String?
        let context: String?
        let conclusion: String?
        let status: String?
        let state: String?
        let checkSuite: GraphQLStatusCheckSuite?
    }

    private struct GraphQLStatusCheckSuite: Decodable {
        let workflowRun: GraphQLStatusWorkflowRun?
    }

    private struct GraphQLStatusWorkflowRun: Decodable {
        let workflow: GraphQLStatusWorkflow?
    }

    private struct GraphQLStatusWorkflow: Decodable {
        let name: String?
    }

    public static func parsePaginatedGraphQLPRStatuses(_ data: Data) -> [Int: PRStatusDetail]? {
        let decoder = JSONDecoder()
        let pages: [GraphQLStatusPage]
        if let decodedPages = try? decoder.decode([GraphQLStatusPage].self, from: data) {
            pages = decodedPages
        } else if let singlePage = try? decoder.decode(GraphQLStatusPage.self, from: data) {
            pages = [singlePage]
        } else {
            return nil
        }

        var result: [Int: PRStatusDetail] = [:]
        for page in pages {
            guard let nodes = page.data?.search?.nodes else { continue }
            for node in nodes {
                guard let node, let number = node.number else { continue }
                let contextNodes = node.commits?.nodes?.compactMap { $0 }
                    .last?.commit?.statusCheckRollup?.contexts?.nodes?.compactMap { $0 } ?? []
                let checks = contextNodes.map { ctx in
                    PRCheckResult(
                        name: ctx.name ?? ctx.context,
                        workflowName: ctx.checkSuite?.workflowRun?.workflow?.name,
                        conclusion: ctx.conclusion,
                        state: ctx.state,
                        status: ctx.status
                    )
                }
                result[number] = PRStatusDetail(
                    number: number,
                    reviewDecision: node.reviewDecision,
                    mergeable: node.mergeable,
                    mergeStateStatus: node.mergeStateStatus,
                    checks: checks
                )
            }
        }
        return result
    }
}

public enum AssignmentKind: String, Codable, Sendable {
    case prFeedback
    case activeClaim
    case crossFamilyJudge
    case claimAndEncode
    case findingDetermination
    case findingFix
    case adversarialBilingual
    case flawFinding
    case provincialBuild
    case billLint
    case roadmapProposal

    public var label: String {
        switch self {
        case .prFeedback: return "PR Follow-up"
        case .activeClaim: return "Active Claim"
        case .crossFamilyJudge: return "Cross-Family Judge"
        case .claimAndEncode: return "Claim & Encode"
        case .findingDetermination: return "Finding Review"
        case .findingFix: return "Finding Fix"
        case .adversarialBilingual: return "Adversarial EN/FR"
        case .flawFinding: return "Flaw Audit"
        case .provincialBuild: return "Provincial Build"
        case .billLint: return "Bill Lint"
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
    public var targetRepoSlug: String
    public var briefURL: String?
    public var findingIssueNumber: Int?
    public var findingIssueURL: String?
    public var statementHash: String?

    public init(
        kind: AssignmentKind,
        blockID: String,
        blockTitle: String,
        reason: String,
        branchName: String,
        claimIssueNumber: Int? = nil,
        prNumber: Int? = nil,
        existingHeadRef: String? = nil,
        targetRepoSlug: String = "richardsondx/lean-canadian-law",
        briefURL: String? = nil,
        findingIssueNumber: Int? = nil,
        findingIssueURL: String? = nil,
        statementHash: String? = nil
    ) {
        self.kind = kind
        self.blockID = blockID
        self.blockTitle = blockTitle
        self.reason = reason
        self.branchName = branchName
        self.claimIssueNumber = claimIssueNumber
        self.prNumber = prNumber
        self.existingHeadRef = existingHeadRef
        self.targetRepoSlug = targetRepoSlug
        self.briefURL = briefURL
        self.findingIssueNumber = findingIssueNumber
        self.findingIssueURL = findingIssueURL
        self.statementHash = statementHash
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

public struct CompletedPRInfo: Codable, Equatable, Identifiable, Sendable {
    public var number: Int
    public var title: String
    public var headRefName: String
    public var body: String
    public var mergedAt: Date?
    public var url: String

    public var id: Int { number }

    private enum CodingKeys: String, CodingKey {
        case number, title, headRefName, body, mergedAt, url
    }

    public var kindLabel: String {
        let combined = "\(title) \(headRefName)".lowercased()
        if combined.contains("verification") || combined.contains("judge") || combined.contains("verif") {
            return "Verification"
        }
        if combined.contains("rules") || combined.contains("block") {
            return "Rules Block"
        }
        if combined.contains("fix") || combined.contains("finding") {
            return "Fix / Finding"
        }
        return "Pull Request"
    }

    public init(
        number: Int,
        title: String,
        headRefName: String = "",
        body: String = "",
        mergedAt: Date? = nil,
        url: String = ""
    ) {
        self.number = number
        self.title = title
        self.headRefName = headRefName
        self.body = body
        self.mergedAt = mergedAt
        self.url = url
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = try c.decode(Int.self, forKey: .number)
        title = try c.decode(String.self, forKey: .title)
        headRefName = try c.decodeIfPresent(String.self, forKey: .headRefName) ?? ""
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        mergedAt = try c.decodeIfPresent(Date.self, forKey: .mergedAt)
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
    }
}

public struct CompletedClaimInfo: Codable, Equatable, Identifiable, Sendable {
    public var number: Int
    public var title: String
    public var closedAt: Date?
    public var url: String

    public var id: Int { number }

    public var blockID: String? {
        guard title.hasPrefix("Claim:") else { return nil }
        return title.dropFirst("Claim:".count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(number: Int, title: String, closedAt: Date? = nil, url: String = "") {
        self.number = number
        self.title = title
        self.closedAt = closedAt
        self.url = url
    }
}

public struct LocalWorktreeProgress: Equatable, Identifiable, Sendable {
    public var id: String { path }
    public var path: String
    public var sourceLabel: String
    public var branch: String
    public var blockID: String?
    public var commitsAhead: Int
    public var dirtyFileCount: Int
    public var lastModified: Date?

    public init(
        path: String,
        sourceLabel: String,
        branch: String,
        blockID: String? = nil,
        commitsAhead: Int = 0,
        dirtyFileCount: Int = 0,
        lastModified: Date? = nil
    ) {
        self.path = path
        self.sourceLabel = sourceLabel
        self.branch = branch
        self.blockID = blockID
        self.commitsAhead = commitsAhead
        self.dirtyFileCount = dirtyFileCount
        self.lastModified = lastModified
    }
}

public struct ActivitySummary: Equatable, Sendable {
    public var inProgressCount: Int
    public var mergedPRCount: Int
    public var closedClaimCount: Int
    public var successfulLocalRuns: Int
    public var failedLocalRuns: Int
    public var projectDoneBlocks: Int
    public var projectTotalBlocks: Int
    public var userCreditedBlocks: [RulesBlock]

    public init(
        inProgressCount: Int,
        mergedPRCount: Int,
        closedClaimCount: Int,
        successfulLocalRuns: Int,
        failedLocalRuns: Int,
        projectDoneBlocks: Int,
        projectTotalBlocks: Int,
        userCreditedBlocks: [RulesBlock]
    ) {
        self.inProgressCount = inProgressCount
        self.mergedPRCount = mergedPRCount
        self.closedClaimCount = closedClaimCount
        self.successfulLocalRuns = successfulLocalRuns
        self.failedLocalRuns = failedLocalRuns
        self.projectDoneBlocks = projectDoneBlocks
        self.projectTotalBlocks = projectTotalBlocks
        self.userCreditedBlocks = userCreditedBlocks
    }
}
