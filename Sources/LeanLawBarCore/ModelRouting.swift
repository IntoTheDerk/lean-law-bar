import Foundation

public struct ResolvedExecutionPlan: Equatable, Sendable {
    public var provider: ProviderID
    public var strategy: ExecutionStrategy
    public var primaryModel: String
    public var primaryEffort: ReasoningEffort
    public var fallbackModel: String
    public var advisorModel: String
    public var advisorEffort: ReasoningEffort
    public var claudeAgentsJSON: String?
    public var secondReaderProvider: ProviderID?
    public var secondReaderModel: String?
    public var secondReaderEffort: ReasoningEffort
    public var shortBadgeLabel: String

    public init(
        provider: ProviderID,
        strategy: ExecutionStrategy,
        primaryModel: String,
        primaryEffort: ReasoningEffort,
        fallbackModel: String,
        advisorModel: String,
        advisorEffort: ReasoningEffort,
        claudeAgentsJSON: String? = nil,
        secondReaderProvider: ProviderID? = nil,
        secondReaderModel: String? = nil,
        secondReaderEffort: ReasoningEffort = .high,
        shortBadgeLabel: String
    ) {
        self.provider = provider
        self.strategy = strategy
        self.primaryModel = primaryModel
        self.primaryEffort = primaryEffort
        self.fallbackModel = fallbackModel
        self.advisorModel = advisorModel
        self.advisorEffort = advisorEffort
        self.claudeAgentsJSON = claudeAgentsJSON
        self.secondReaderProvider = secondReaderProvider
        self.secondReaderModel = secondReaderModel
        self.secondReaderEffort = secondReaderEffort
        self.shortBadgeLabel = shortBadgeLabel
    }
}

public enum ModelRouting {
    public static func curatedModels(for provider: ProviderID) -> [ModelCatalogEntry] {
        switch provider {
        case .gemini:
            return [
                ModelCatalogEntry(id: "gemini-pro-orchestrator-neon", displayName: "Orchestrator (Neon)", isOrchestrator: true),
                ModelCatalogEntry(id: "gemini-pro-orchestrator", displayName: "Orchestrator (Carbon)", isOrchestrator: true),
                ModelCatalogEntry(id: "gemini-pro-orchestrator-argon", displayName: "Orchestrator (Argon)", isOrchestrator: true),
                ModelCatalogEntry(id: "gemini-4-neon-xhigh", displayName: "Gemini 4 Neon (XHigh)"),
                ModelCatalogEntry(id: "gemini-4-neon-high", displayName: "Gemini 4 Neon (High)"),
                ModelCatalogEntry(id: "gemini-4-neon-medium", displayName: "Gemini 4 Neon (Medium)"),
                ModelCatalogEntry(id: "gemini-4-carbon-high", displayName: "Gemini 4 Carbon (High)"),
                ModelCatalogEntry(id: "gemini-4-carbon-medium", displayName: "Gemini 4 Carbon (Medium)"),
                ModelCatalogEntry(id: "gemini-4-hydrogen-high", displayName: "Gemini 4 Hydrogen (High)"),
                ModelCatalogEntry(id: "gemini-4-hydrogen-medium", displayName: "Gemini 4 Hydrogen (Medium)")
            ]
        case .claude:
            return [
                ModelCatalogEntry(id: "", displayName: "CLI Default"),
                ModelCatalogEntry(id: "sonnet", displayName: "Sonnet (alias)"),
                ModelCatalogEntry(id: "opus", displayName: "Opus (alias)"),
                ModelCatalogEntry(id: "haiku", displayName: "Haiku (alias)"),
                ModelCatalogEntry(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5"),
                ModelCatalogEntry(id: "claude-opus-5-5", displayName: "Claude Opus 5.5")
            ]
        case .codex:
            return [
                ModelCatalogEntry(id: "", displayName: "CLI Default (config.toml)"),
                ModelCatalogEntry(id: "gpt-6.2-sol", displayName: "gpt-6.2-sol"),
                ModelCatalogEntry(id: "gpt-5.4", displayName: "gpt-5.4"),
                ModelCatalogEntry(id: "o3", displayName: "o3")
            ]
        }
    }

    public static func parseAgyModelsOutput(_ raw: String) -> [ModelCatalogEntry] {
        // Strip ANSI escape sequences first
        let stripped = raw.replacingOccurrences(
            of: #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#,
            with: "",
            options: .regularExpression
        )

        var entries: [ModelCatalogEntry] = []
        var seenIDs = Set<String>()

        for rawLine in stripped.components(separatedBy: .newlines) {
            // Spinner updates use \r on the same line before the first real model row
            let segments = rawLine.components(separatedBy: "\r")
            for seg in segments {
                let line = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }
                if line.contains("Fetching available models") || line.hasPrefix("Available") {
                    continue
                }
                guard let firstSpace = line.firstIndex(where: { $0.isWhitespace }) else {
                    continue
                }
                let id = String(line[..<firstSpace]).trimmingCharacters(in: .whitespacesAndNewlines)
                let displayName = String(line[firstSpace...]).trimmingCharacters(in: .whitespacesAndNewlines)

                guard !id.isEmpty, !displayName.isEmpty,
                      id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else {
                    continue
                }

                if seenIDs.insert(id).inserted {
                    let isOrch = id.lowercased().contains("orchestrator")
                        || displayName.lowercased().contains("orchestrator")
                    entries.append(ModelCatalogEntry(id: id, displayName: displayName, isOrchestrator: isOrch))
                }
            }
        }
        return entries
    }

    public static func applyPreset(_ preset: EfficiencyPreset, to config: inout AppConfig) {
        config.efficiencyPreset = preset
        guard preset != .custom else { return }

        var gemini = config.providers[.gemini] ?? ProviderConfig.defaultConfig(for: .gemini)
        var claude = config.providers[.claude] ?? ProviderConfig.defaultConfig(for: .claude)
        var codex = config.providers[.codex] ?? ProviderConfig.defaultConfig(for: .codex)

        switch preset {
        case .balanced:
            gemini.strategy = .orchestrator
            gemini.modelOverride = "gemini-pro-orchestrator-neon"
            gemini.effort = .default
            gemini.advisorModel = "gemini-4-neon-high"
            gemini.advisorEffort = .default
            gemini.roleOverrides = [.judging: RoleModelOverride(model: "gemini-4-neon-high", effort: .default)]

            claude.strategy = .workerPlusAdvisor
            claude.modelOverride = "sonnet"
            claude.effort = .medium
            claude.advisorModel = "opus"
            claude.advisorEffort = .high
            claude.roleOverrides = [.judging: RoleModelOverride(model: "opus", effort: .high)]

            codex.strategy = .direct
            codex.modelOverride = ""
            codex.effort = .medium
            codex.advisorModel = "gpt-6.2-sol"
            codex.advisorEffort = .high
            codex.roleOverrides = [.judging: RoleModelOverride(model: "", effort: .high)]

            config.enableAdvisorSubagents = true
            config.crossFamilyAdvisorEnabled = true

        case .quotaSaver:
            gemini.strategy = .orchestrator
            gemini.modelOverride = "gemini-pro-orchestrator-argon"
            gemini.effort = .default
            gemini.advisorModel = "gemini-4-carbon-high"
            gemini.advisorEffort = .default
            gemini.roleOverrides = [.judging: RoleModelOverride(model: "gemini-4-carbon-high", effort: .default)]

            claude.strategy = .workerPlusAdvisor
            claude.modelOverride = "sonnet"
            claude.effort = .low
            claude.advisorModel = "opus"
            claude.advisorEffort = .medium
            claude.roleOverrides = [.judging: RoleModelOverride(model: "sonnet", effort: .high)]

            codex.strategy = .direct
            codex.modelOverride = ""
            codex.effort = .low
            codex.advisorModel = "gpt-6.2-sol"
            codex.advisorEffort = .medium
            codex.roleOverrides = [.judging: RoleModelOverride(model: "", effort: .medium)]

            config.enableAdvisorSubagents = true

        case .maxRigor:
            gemini.strategy = .direct
            gemini.modelOverride = "gemini-4-neon-xhigh"
            gemini.effort = .default
            gemini.advisorModel = "gemini-4-neon-xhigh"
            gemini.advisorEffort = .default
            gemini.roleOverrides = [:]

            claude.strategy = .workerPlusAdvisor
            claude.modelOverride = "opus"
            claude.effort = .high
            claude.advisorModel = "opus"
            claude.advisorEffort = .xhigh
            claude.roleOverrides = [:]

            codex.strategy = .direct
            codex.modelOverride = ""
            codex.effort = .xhigh
            codex.advisorModel = "gpt-6.2-sol"
            codex.advisorEffort = .xhigh
            codex.roleOverrides = [:]

            config.enableAdvisorSubagents = true
            config.crossFamilyAdvisorEnabled = true

        case .custom:
            break
        }

        config.providers[.gemini] = gemini
        config.providers[.claude] = claude
        config.providers[.codex] = codex
    }

    public static func taskRole(for kind: AssignmentKind) -> TaskRole {
        switch kind {
        case .claimAndEncode, .activeClaim:
            return .drafting
        case .crossFamilyJudge, .flawFinding, .roadmapProposal:
            return .judging
        case .prFeedback:
            return .prMaintenance
        }
    }

    public static func resolveExecutionPlan(
        for provider: ProviderID,
        assignment: WorkAssignment?,
        config: AppConfig,
        underPaceProviders: [ProviderID] = [],
        promptStore: PromptStore = PromptStore()
    ) -> ResolvedExecutionPlan {
        let pcfg = config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
        var primaryModel = pcfg.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        var primaryEffort = pcfg.effort

        if let assignment {
            let role = taskRole(for: assignment.kind)
            if let override = pcfg.roleOverrides[role] {
                let m = override.model.trimmingCharacters(in: .whitespacesAndNewlines)
                if !m.isEmpty {
                    primaryModel = m
                }
                if override.effort != .default {
                    primaryEffort = override.effort
                }
            }
        }

        let advisorModel = pcfg.advisorModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackModel = pcfg.fallbackModel.trimmingCharacters(in: .whitespacesAndNewlines)

        var claudeAgentsJSON: String?
        if provider == .claude, config.enableAdvisorSubagents, pcfg.strategy != .direct {
            claudeAgentsJSON = buildClaudeAgentsJSON(
                advisorModel: advisorModel,
                blockID: assignment?.blockID ?? "{{block_id}}",
                blockTitle: assignment?.blockTitle ?? "{{block_title}}",
                promptStore: promptStore
            )
        }

        let secondReaderProvider: ProviderID?
        let secondReaderModel: String?
        let secondReaderEffort: ReasoningEffort
        if config.crossFamilyAdvisorEnabled,
           let cross = underPaceProviders.first(where: { $0 != provider }) {
            secondReaderProvider = cross
            let crossCfg = config.providers[cross] ?? ProviderConfig.defaultConfig(for: cross)
            let crossJudgeModel = crossCfg.roleOverrides[.judging]?.model.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let crossAdvisor = crossCfg.advisorModel.trimmingCharacters(in: .whitespacesAndNewlines)
            secondReaderModel = !crossJudgeModel.isEmpty ? crossJudgeModel : (!crossAdvisor.isEmpty ? crossAdvisor : crossCfg.modelOverride)
            secondReaderEffort = crossCfg.advisorEffort
        } else {
            secondReaderProvider = provider
            secondReaderModel = advisorModel.isEmpty ? primaryModel : advisorModel
            secondReaderEffort = pcfg.advisorEffort
        }

        let shortLabel = buildShortBadgeLabel(
            provider: provider,
            strategy: pcfg.strategy,
            primaryModel: primaryModel,
            primaryEffort: primaryEffort,
            advisorModel: advisorModel
        )

        return ResolvedExecutionPlan(
            provider: provider,
            strategy: pcfg.strategy,
            primaryModel: primaryModel,
            primaryEffort: primaryEffort,
            fallbackModel: fallbackModel,
            advisorModel: advisorModel,
            advisorEffort: pcfg.advisorEffort,
            claudeAgentsJSON: claudeAgentsJSON,
            secondReaderProvider: secondReaderProvider,
            secondReaderModel: secondReaderModel,
            secondReaderEffort: secondReaderEffort,
            shortBadgeLabel: shortLabel
        )
    }

    public static func buildClaudeAgentsJSON(
        advisorModel: String,
        blockID: String,
        blockTitle: String,
        promptStore: PromptStore
    ) -> String? {
        let advisorPrompt = promptStore.template(for: .advisor)
            .replacingOccurrences(of: "{{block_id}}", with: blockID)
            .replacingOccurrences(of: "{{block_title}}", with: blockTitle)
        let readerPrompt = promptStore.template(for: .blindSecondReader)
            .replacingOccurrences(of: "{{block_id}}", with: blockID)
            .replacingOccurrences(of: "{{block_title}}", with: blockTitle)

        var advisorEntry: [String: String] = [
            "description": "Senior legal & Lean 4 formalization advisor for hard statutory interpretation calls and final rule shape checks.",
            "prompt": advisorPrompt
        ]
        var readerEntry: [String: String] = [
            "description": "Independent blind second reader (Layer 3) verifying rule fields against EN+FR XML and docs/rule-shape.md.",
            "prompt": readerPrompt
        ]
        if !advisorModel.isEmpty {
            advisorEntry["model"] = advisorModel
            readerEntry["model"] = advisorModel
        }

        let dict: [String: [String: String]] = [
            "legal-advisor": advisorEntry,
            "blind-second-reader": readerEntry
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        return json
    }

    private static func buildShortBadgeLabel(
        provider: ProviderID,
        strategy: ExecutionStrategy,
        primaryModel: String,
        primaryEffort: ReasoningEffort,
        advisorModel: String
    ) -> String {
        let prettyModel: String
        if primaryModel.isEmpty {
            prettyModel = "default"
        } else if let known = curatedModels(for: provider).first(where: { $0.id == primaryModel }) {
            prettyModel = known.displayName
        } else {
            prettyModel = primaryModel
        }

        if strategy == .workerPlusAdvisor, !advisorModel.isEmpty {
            return "\(prettyModel) + \(advisorModel) advisor"
        }
        if primaryEffort != .default {
            return "\(prettyModel) · \(primaryEffort.rawValue)"
        }
        return prettyModel
    }
}
