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
                ModelCatalogEntry(id: "gpt-6-luna", displayName: "GPT-6 Luna"),
                ModelCatalogEntry(id: "gpt-6.2-sol", displayName: "GPT-6.2 Sol"),
                ModelCatalogEntry(id: "gpt-6.2-astra", displayName: "GPT-6.2 Astra"),
                ModelCatalogEntry(id: "gpt-6.1-terra", displayName: "GPT-6.1 Terra"),
                ModelCatalogEntry(id: "gpt-6-sol", displayName: "GPT-6 Sol")
            ]
        }
    }

    public static func defaultCodexModelsCacheURL(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".codex/models_cache.json", isDirectory: false)
    }

    public static func parseCodexModelsCache(_ data: Data) -> [ModelCatalogEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else {
            return []
        }
        var entries: [ModelCatalogEntry] = [
            ModelCatalogEntry(id: "", displayName: "CLI Default (config.toml)")
        ]
        var seen = Set<String>([""])
        for item in models {
            let visibility = (item["visibility"] as? String ?? "list").lowercased()
            guard visibility == "list" else { continue }
            guard let slug = (item["slug"] as? String ?? item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !slug.isEmpty,
                  seen.insert(slug).inserted else {
                continue
            }
            let display = (item["display_name"] as? String ?? item["title"] as? String ?? slug)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append(ModelCatalogEntry(id: slug, displayName: display.isEmpty ? slug : display))
        }
        return entries.count > 1 ? entries : []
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
            gemini.strategy = .workerPlusAdvisor
            gemini.modelOverride = "gemini-4-hydrogen-high"
            gemini.effort = .default
            gemini.advisorModel = "gemini-4-neon-high"
            gemini.advisorEffort = .default
            gemini.roleOverrides = [.judging: RoleModelOverride(model: "gemini-4-neon-high", effort: .default)]

            claude.strategy = .workerPlusAdvisor
            claude.modelOverride = "haiku"
            claude.effort = .medium
            claude.advisorModel = "sonnet"
            claude.advisorEffort = .high
            claude.roleOverrides = [.judging: RoleModelOverride(model: "sonnet", effort: .high)]

            codex.strategy = .workerPlusAdvisor
            codex.modelOverride = "gpt-6-luna"
            codex.effort = .medium
            codex.advisorModel = "gpt-6.2-sol"
            codex.advisorEffort = .high
            codex.roleOverrides = [.judging: RoleModelOverride(model: "gpt-6.2-sol", effort: .high)]

            config.enableAdvisorSubagents = true
            config.crossFamilyAdvisorEnabled = true

        case .quotaSaver:
            gemini.strategy = .workerPlusAdvisor
            gemini.modelOverride = "gemini-4-hydrogen-medium"
            gemini.effort = .default
            gemini.advisorModel = "gemini-4-neon-medium"
            gemini.advisorEffort = .default
            gemini.roleOverrides = [.judging: RoleModelOverride(model: "gemini-4-neon-medium", effort: .default)]

            claude.strategy = .workerPlusAdvisor
            claude.modelOverride = "haiku"
            claude.effort = .low
            claude.advisorModel = "sonnet"
            claude.advisorEffort = .medium
            claude.roleOverrides = [.judging: RoleModelOverride(model: "sonnet", effort: .medium)]

            codex.strategy = .workerPlusAdvisor
            codex.modelOverride = "gpt-6-luna"
            codex.effort = .low
            codex.advisorModel = "gpt-6.2-sol"
            codex.advisorEffort = .medium
            codex.roleOverrides = [.judging: RoleModelOverride(model: "gpt-6.2-sol", effort: .medium)]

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
        case .claimAndEncode, .activeClaim, .findingFix, .provincialBuild:
            return .drafting
        case .crossFamilyJudge, .findingDetermination, .adversarialBilingual, .flawFinding, .billLint, .roadmapProposal:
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
        let primaryShort = compactModelName(primaryModel, fallback: "default")
        if strategy == .workerPlusAdvisor, !advisorModel.isEmpty {
            let advisorShort = compactModelName(advisorModel, fallback: advisorModel)
            return "\(primaryShort) · \(advisorShort) advisor"
        }
        if primaryEffort != .default {
            return "\(primaryShort) · \(primaryEffort.rawValue)"
        }
        return primaryShort
    }

    private static func compactModelName(_ modelID: String, fallback: String) -> String {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let lower = trimmed.lowercased()
        if lower == "haiku" { return "Haiku" }
        if lower == "sonnet" { return "Sonnet" }
        if lower == "opus" { return "Opus" }
        if lower.contains("hydrogen") { return "Hydrogen" }
        if lower.contains("neon") { return lower.contains("orchestrator") ? "Orch Neon" : "Neon" }
        if lower.contains("carbon") { return lower.contains("orchestrator") ? "Orch Carbon" : "Carbon" }
        if lower.contains("argon") { return lower.contains("orchestrator") ? "Orch Argon" : "Argon" }
        if lower.contains("luna") { return "Luna" }
        if lower.contains("sol") { return "Sol" }
        if lower.contains("astra") { return "Astra" }
        if lower.contains("terra") { return "Terra" }
        if let known = curatedModels(for: .gemini).first(where: { $0.id == trimmed })
            ?? curatedModels(for: .claude).first(where: { $0.id == trimmed })
            ?? curatedModels(for: .codex).first(where: { $0.id == trimmed }) {
            return known.displayName
        }
        return trimmed
    }
}
