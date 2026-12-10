import Darwin
import Foundation

public enum ExternalRunnerKind: String, Codable, Sendable {
    case claudeBurnState
    case claudeBurnSkill
    case claudeDesktopSession
    case claudeScheduledTask
    case geminiSidecar
    case codexAutomation
    case launchAgent
}

public enum ExternalRunnerSeverity: String, Codable, Sendable {
    case conflict
    case hubManaged
    case info
}

public struct ExternalRunnerItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var provider: ProviderID?
    public var kind: ExternalRunnerKind
    public var severity: ExternalRunnerSeverity
    public var title: String
    public var detail: String
    public var path: String?
    public var canAutoPause: Bool

    public init(
        id: String,
        provider: ProviderID? = nil,
        kind: ExternalRunnerKind,
        severity: ExternalRunnerSeverity,
        title: String,
        detail: String,
        path: String? = nil,
        canAutoPause: Bool = false
    ) {
        self.id = id
        self.provider = provider
        self.kind = kind
        self.severity = severity
        self.title = title
        self.detail = detail
        self.path = path
        self.canAutoPause = canAutoPause
    }
}

public struct HubAuditReport: Equatable, Sendable {
    public var items: [ExternalRunnerItem]
    public var burnHasWorkToAdopt: Bool
    public var claudeBridgeFresh: Bool
    public var busyNativeSessionCount: Int

    public init(
        items: [ExternalRunnerItem],
        burnHasWorkToAdopt: Bool,
        claudeBridgeFresh: Bool,
        busyNativeSessionCount: Int = 0
    ) {
        self.items = items
        self.burnHasWorkToAdopt = burnHasWorkToAdopt
        self.claudeBridgeFresh = claudeBridgeFresh
        self.busyNativeSessionCount = busyNativeSessionCount
    }

    public var activeConflicts: [ExternalRunnerItem] {
        items.filter { $0.severity == .conflict }
    }

    public var isUnifiedHub: Bool {
        activeConflicts.isEmpty
    }

    public var summaryLine: String {
        let conflicts = activeConflicts
        if conflicts.isEmpty {
            let managed = items.filter { $0.severity == .hubManaged }.count
            if managed > 0 {
                return "Unified under LeanLawBar (\(managed) external hook\(managed == 1 ? "" : "s") parked)"
            }
            return "Unified under LeanLawBar (no competing runners detected)"
        }
        let names = conflicts.map(\.title).joined(separator: ", ")
        return "\(conflicts.count) external runner conflict\(conflicts.count == 1 ? "" : "s"): \(names)"
    }
}

public struct HubTakeoverResult: Equatable, Sendable {
    public var actionsTaken: [String]
    public var warnings: [String]

    public init(actionsTaken: [String] = [], warnings: [String] = []) {
        self.actionsTaken = actionsTaken
        self.warnings = warnings
    }
}

public enum HubControl {
    public static func defaultProcessAlive(_ pid: Int32) -> Bool {
        pid > 0 && kill(pid, 0) == 0
    }

    public static func isCodexAutomationPaused(_ tomlText: String) -> Bool {
        let lines = tomlText.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let eqIdx = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var rawVal = trimmed[trimmed.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if let hashIdx = rawVal.firstIndex(of: "#"), !rawVal.hasPrefix("\"") && !rawVal.hasPrefix("'") {
                rawVal = rawVal[..<hashIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let unquoted = rawVal.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
            if key == "status" && unquoted == "paused" {
                return true
            }
            if key == "enabled" && unquoted == "false" {
                return true
            }
        }
        return false
    }

    public static func pauseCodexAutomationTOML(_ content: String) -> (updated: String, changed: Bool) {
        if isCodexAutomationPaused(content) {
            return (content, false)
        }
        let eol = content.contains("\r\n") ? "\r\n" : "\n"
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let hadTrailingNewline = normalized.hasSuffix("\n")
        var lines = normalized.components(separatedBy: "\n")
        if hadTrailingNewline, lines.last == "" {
            lines.removeLast()
        }

        var replaced = false
        for idx in lines.indices {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let eqIdx = line.firstIndex(of: "=") else { continue }
            let leftSide = String(line[..<eqIdx])
            let key = leftSide.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            if key == "status" {
                lines[idx] = "\(indent)status = \"PAUSED\""
                replaced = true
                break
            }
        }

        if !replaced {
            for idx in lines.indices {
                let line = lines[idx]
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                guard let eqIdx = line.firstIndex(of: "=") else { continue }
                let leftSide = String(line[..<eqIdx])
                let key = leftSide.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                if key == "enabled" {
                    lines[idx] = "\(indent)enabled = false"
                    replaced = true
                    break
                }
            }
        }

        if !replaced {
            lines.append(#"status = "PAUSED""#)
        }

        var joined = lines.joined(separator: eol)
        if hadTrailingNewline || normalized.isEmpty {
            joined += eol
        }
        return (joined, true)
    }

    public static func audit(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        bridgeURL: URL = UsageTelemetry.defaultClaudeUsageBridgeURL(),
        now: Date = Date(),
        isProcessAlive: (Int32) -> Bool = defaultProcessAlive
    ) -> HubAuditReport {
        let fm = FileManager.default
        var items: [ExternalRunnerItem] = []
        var busyNativeSessionCount = 0

        // 1. Claude /burn state.json
        let burnDir = homeDirectory.appendingPathComponent(".claude/burn", isDirectory: true)
        let burnStateURL = burnDir.appendingPathComponent("state.json", isDirectory: false)
        var burnStateIsActive = false

        if fm.fileExists(atPath: burnStateURL.path),
           let data = try? Data(contentsOf: burnStateURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let mode = (obj["mode"] as? String ?? "unknown").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let managedBy = obj["managedBy"] as? String
            if mode != "off" {
                burnStateIsActive = true
                items.append(ExternalRunnerItem(
                    id: "claude-burn-state",
                    provider: .claude,
                    kind: .claudeBurnState,
                    severity: .conflict,
                    title: "Claude /burn is active (\(mode))",
                    detail: "Independent Claude burn state in ~/.claude/burn/state.json can overlap with LeanLawBar.",
                    path: burnStateURL.path,
                    canAutoPause: true
                ))
            } else {
                let detail = (managedBy == "LeanLawBar")
                    ? "Parked by LeanLawBar (mode: off) so Claude /loop does not run independently."
                    : "Mode is off in ~/.claude/burn/state.json."
                items.append(ExternalRunnerItem(
                    id: "claude-burn-state",
                    provider: .claude,
                    kind: .claudeBurnState,
                    severity: .hubManaged,
                    title: "Claude /burn parked (off)",
                    detail: detail,
                    path: burnStateURL.path,
                    canAutoPause: false
                ))
            }
        }

        // 2. Claude /burn SKILL.md
        let burnSkillURL = homeDirectory.appendingPathComponent(".claude/skills/burn/SKILL.md", isDirectory: false)
        if fm.fileExists(atPath: burnSkillURL.path),
           let skillText = try? String(contentsOf: burnSkillURL, encoding: .utf8) {
            if skillText.contains("LeanLawBar") {
                items.append(ExternalRunnerItem(
                    id: "claude-burn-skill",
                    provider: .claude,
                    kind: .claudeBurnSkill,
                    severity: .hubManaged,
                    title: "Claude /burn skill integrated",
                    detail: "Configured to defer work execution to LeanLawBar and push live quota to the bridge.",
                    path: burnSkillURL.path,
                    canAutoPause: false
                ))
            } else {
                items.append(ExternalRunnerItem(
                    id: "claude-burn-skill",
                    provider: .claude,
                    kind: .claudeBurnSkill,
                    severity: .conflict,
                    title: "Claude /burn skill is standalone",
                    detail: "Standalone ~/.claude/skills/burn/SKILL.md can claim blocks and edit ~/.claude/burn/work/.",
                    path: burnSkillURL.path,
                    canAutoPause: true
                ))
            }
        }

        // 3. Claude Desktop / CLI live sessions matching burn or lean-canadian-law
        let sessionsDir = homeDirectory.appendingPathComponent(".claude/sessions", isDirectory: true)
        if let sessionFiles = try? fm.contentsOfDirectory(
            at: sessionsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for fileURL in sessionFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where fileURL.pathExtension == "json" {
                guard let data = try? Data(contentsOf: fileURL),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let pid = (obj["pid"] as? NSNumber)?.int32Value,
                      isProcessAlive(pid) else {
                    continue
                }
                let name = obj["name"] as? String ?? ""
                let cwd = obj["cwd"] as? String ?? ""
                guard matchesBurnSession(name: name, cwd: cwd) else {
                    continue
                }
                let displayName = name.isEmpty ? "PID \(pid)" : "\(name) (PID \(pid))"
                let statusStr = (obj["status"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let isBusy = (statusStr == "busy")
                if isBusy {
                    busyNativeSessionCount += 1
                }
                if burnStateIsActive {
                    let detailSuffix = isBusy ? " (currently executing a turn)" : ""
                    items.append(ExternalRunnerItem(
                        id: "claude-session-\(pid)",
                        provider: .claude,
                        kind: .claudeDesktopSession,
                        severity: .conflict,
                        title: "Claude session running: \(displayName)",
                        detail: "Live Claude Desktop/CLI session may execute /burn ticks while state is active\(detailSuffix).",
                        path: fileURL.path,
                        canAutoPause: false
                    ))
                } else {
                    items.append(ExternalRunnerItem(
                        id: "claude-session-\(pid)",
                        provider: .claude,
                        kind: .claudeDesktopSession,
                        severity: .info,
                        title: isBusy
                            ? "Claude session finishing current turn: \(displayName)"
                            : "Claude Desktop bridge/session open: \(displayName)",
                        detail: isBusy
                            ? "/burn is parked; current turn is finishing and will stop afterward (LeanLawBar auto-syncs work before starting its next worker)."
                            : "/burn is parked; this session will not execute blocks (you can close or keep it as a usage bridge).",
                        path: fileURL.path,
                        canAutoPause: false
                    ))
                }
            }
        }

        // 4. Claude scheduled tasks matching lean-canadian-law / law.nshipyard.com
        let claudeSchedDir = homeDirectory.appendingPathComponent(".claude/scheduled-tasks", isDirectory: true)
        if let taskDirs = try? fm.contentsOfDirectory(
            at: claudeSchedDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dir in taskDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                if directoryMentionsLeanLaw(dir, fileManager: fm) {
                    items.append(ExternalRunnerItem(
                        id: "claude-sched-\(dir.lastPathComponent)",
                        provider: .claude,
                        kind: .claudeScheduledTask,
                        severity: .conflict,
                        title: "Claude scheduled task: \(dir.lastPathComponent)",
                        detail: "Scheduled Claude task references lean-canadian-law outside LeanLawBar.",
                        path: dir.path,
                        canAutoPause: false
                    ))
                }
            }
        }

        // 5. Gemini / Antigravity sidecars matching lean-canadian-law / law.nshipyard.com
        let geminiSidecarsDir = homeDirectory.appendingPathComponent(".gemini/config/sidecars", isDirectory: true)
        let geminiConfigURL = homeDirectory.appendingPathComponent(".gemini/config/config.json", isDirectory: false)
        let geminiSidecarsConfig = readGeminiSidecarsConfig(configURL: geminiConfigURL)
        var inspectedSidecars = Set<String>()

        if let dirs = try? fm.contentsOfDirectory(
            at: geminiSidecarsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dir in dirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let name = dir.lastPathComponent
                guard matchesLeanLawKeyword(name) || directoryMentionsLeanLaw(dir, fileManager: fm) else {
                    continue
                }
                inspectedSidecars.insert(name)
                let entryEnabled = (geminiSidecarsConfig[name]?["enabled"] as? Bool) ?? true
                if entryEnabled {
                    items.append(ExternalRunnerItem(
                        id: "gemini-sidecar-\(name)",
                        provider: .gemini,
                        kind: .geminiSidecar,
                        severity: .conflict,
                        title: "Gemini sidecar enabled: \(name)",
                        detail: "Standalone Antigravity sidecar targets lean-canadian-law outside LeanLawBar.",
                        path: dir.path,
                        canAutoPause: true
                    ))
                } else {
                    items.append(ExternalRunnerItem(
                        id: "gemini-sidecar-\(name)",
                        provider: .gemini,
                        kind: .geminiSidecar,
                        severity: .hubManaged,
                        title: "Gemini sidecar disabled: \(name)",
                        detail: "Disabled in ~/.gemini/config/config.json so LeanLawBar manages Gemini runs.",
                        path: dir.path,
                        canAutoPause: false
                    ))
                }
            }
        }

        for (name, dict) in geminiSidecarsConfig where !inspectedSidecars.contains(name) {
            let serialized = (try? String(data: JSONSerialization.data(withJSONObject: dict), encoding: .utf8)) ?? ""
            guard matchesLeanLawKeyword(name) || matchesLeanLawKeyword(serialized) else { continue }
            let enabled = (dict["enabled"] as? Bool) ?? true
            items.append(ExternalRunnerItem(
                id: "gemini-sidecar-\(name)",
                provider: .gemini,
                kind: .geminiSidecar,
                severity: enabled ? .conflict : .hubManaged,
                title: enabled ? "Gemini sidecar enabled: \(name)" : "Gemini sidecar disabled: \(name)",
                detail: enabled
                    ? "Configured in ~/.gemini/config/config.json outside LeanLawBar."
                    : "Disabled in ~/.gemini/config/config.json.",
                path: geminiConfigURL.path,
                canAutoPause: enabled
            ))
        }

        // 6. Codex automations matching lean-canadian-law / law.nshipyard.com
        let codexAutoDir = homeDirectory.appendingPathComponent(".codex/automations", isDirectory: true)
        if let dirs = try? fm.contentsOfDirectory(
            at: codexAutoDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dir in dirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let tomlURL = dir.appendingPathComponent("automation.toml", isDirectory: false)
                let tomlText = (try? String(contentsOf: tomlURL, encoding: .utf8)) ?? ""
                guard matchesLeanLawKeyword(dir.lastPathComponent) || matchesLeanLawKeyword(tomlText) else {
                    continue
                }
                let paused = isCodexAutomationPaused(tomlText)
                items.append(ExternalRunnerItem(
                    id: "codex-auto-\(dir.lastPathComponent)",
                    provider: .codex,
                    kind: .codexAutomation,
                    severity: paused ? .hubManaged : .conflict,
                    title: paused ? "Codex automation paused: \(dir.lastPathComponent)" : "Codex automation active: \(dir.lastPathComponent)",
                    detail: paused
                        ? "Paused in ~/.codex/automations so LeanLawBar manages Codex runs."
                        : "Standalone Codex automation targets lean-canadian-law outside LeanLawBar.",
                    path: tomlURL.path,
                    canAutoPause: !paused
                ))
            }
        }

        // 7. Competing LaunchAgents
        let launchAgentsDir = homeDirectory.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        if let plists = try? fm.contentsOfDirectory(
            at: launchAgentsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for plistURL in plists.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where plistURL.pathExtension == "plist" {
                if plistURL.lastPathComponent == "com.intothederk.leanlawbar.plist" {
                    continue
                }
                let text = (try? String(contentsOf: plistURL, encoding: .utf8)) ?? ""
                if matchesLeanLawKeyword(text) || text.lowercased().contains("/.claude/burn") {
                    items.append(ExternalRunnerItem(
                        id: "launchagent-\(plistURL.lastPathComponent)",
                        provider: nil,
                        kind: .launchAgent,
                        severity: .conflict,
                        title: "Competing LaunchAgent: \(plistURL.lastPathComponent)",
                        detail: "Separate macOS LaunchAgent references lean-canadian-law or ~/.claude/burn.",
                        path: plistURL.path,
                        canAutoPause: false
                    ))
                }
            }
        }

        // Check draft work or non-main branches in ~/.claude/burn/work/lean-canadian-law
        let burnWorkRepo = burnDir.appendingPathComponent("work/lean-canadian-law", isDirectory: true)
        let burnDraftsDir = burnWorkRepo.appendingPathComponent("docs/drafts", isDirectory: true)
        var hasBurnWork = false
        if let draftFiles = try? fm.contentsOfDirectory(
            at: burnDraftsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            hasBurnWork = draftFiles.contains { url in
                (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
        }
        if !hasBurnWork {
            let gitDir = burnWorkRepo.appendingPathComponent(".git", isDirectory: true)
            let headURL = gitDir.appendingPathComponent("HEAD", isDirectory: false)
            if let headText = try? String(contentsOf: headURL, encoding: .utf8) {
                let trimmedHead = headText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedHead.hasPrefix("ref: refs/heads/") && trimmedHead != "ref: refs/heads/main" {
                    hasBurnWork = true
                }
            }
            if !hasBurnWork {
                let headsDir = gitDir.appendingPathComponent("refs/heads", isDirectory: true)
                let basePath = headsDir.standardizedFileURL.path
                if let enumerator = fm.enumerator(
                    at: headsDir,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for case let refURL as URL in enumerator {
                        guard (try? refURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                            continue
                        }
                        let fullPath = refURL.standardizedFileURL.path
                        let rel = fullPath.hasPrefix(basePath + "/")
                            ? String(fullPath.dropFirst(basePath.count + 1))
                            : refURL.lastPathComponent
                        if !rel.isEmpty && rel != "main" {
                            hasBurnWork = true
                            break
                        }
                    }
                }
            }
        }

        // Check Claude live usage bridge freshness (< 3h)
        var bridgeFresh = false
        if let data = try? Data(contentsOf: bridgeURL),
           let payload = UsageTelemetry.parseClaudeUsageBridge(data) {
            let notExpired = payload.weeklyResetsAt == nil || payload.weeklyResetsAt! > now
            let age = now.timeIntervalSince(payload.updatedAt)
            bridgeFresh = notExpired && age >= -300 && age <= 3 * 3600
        }

        return HubAuditReport(
            items: items,
            burnHasWorkToAdopt: hasBurnWork,
            claudeBridgeFresh: bridgeFresh,
            busyNativeSessionCount: busyNativeSessionCount
        )
    }

    @discardableResult
    public static func takeOverAsHub(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        bridgeURL: URL = UsageTelemetry.defaultClaudeUsageBridgeURL(),
        now: Date = Date()
    ) -> HubTakeoverResult {
        let fm = FileManager.default
        var actions: [String] = []
        var warnings: [String] = []

        // 1. Park ~/.claude/burn/state.json when ~/.claude/burn exists
        let burnDir = homeDirectory.appendingPathComponent(".claude/burn", isDirectory: true)
        if fm.fileExists(atPath: burnDir.path) {
            let stateURL = burnDir.appendingPathComponent("state.json", isDirectory: false)
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            let payload: [String: Any] = [
                "mode": "off",
                "managedBy": "LeanLawBar",
                "pausedAt": iso.string(from: now),
                "note": "Managed by LeanLawBar menu bar hub. Independent /burn loops are paused."
            ]
            do {
                let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: stateURL, options: .atomic)
                actions.append("Parked ~/.claude/burn/state.json (mode: off)")
            } catch {
                warnings.append("Failed to update ~/.claude/burn/state.json: \(error.localizedDescription)")
            }
        }

        // 2. Convert standalone ~/.claude/skills/burn/SKILL.md -> hub-integrated bridge mode
        let burnSkillURL = homeDirectory.appendingPathComponent(".claude/skills/burn/SKILL.md", isDirectory: false)
        if fm.fileExists(atPath: burnSkillURL.path) {
            let existing = (try? String(contentsOf: burnSkillURL, encoding: .utf8)) ?? ""
            if !existing.contains("LeanLawBar") {
                let backupURL = burnSkillURL.deletingLastPathComponent().appendingPathComponent("SKILL.md.pre-hub.bak", isDirectory: false)
                do {
                    if !fm.fileExists(atPath: backupURL.path) {
                        try fm.copyItem(at: burnSkillURL, to: backupURL)
                    }
                    let bridgeDir = bridgeURL.deletingLastPathComponent()
                    if !fm.fileExists(atPath: bridgeDir.path) {
                        try fm.createDirectory(at: bridgeDir, withIntermediateDirectories: true)
                    }
                    try hubIntegratedBurnSkillMarkdown().write(to: burnSkillURL, atomically: true, encoding: .utf8)
                    actions.append("Integrated ~/.claude/skills/burn/SKILL.md with LeanLawBar bridge")
                } catch {
                    warnings.append("Failed to update ~/.claude/skills/burn/SKILL.md: \(error.localizedDescription)")
                }
            }
        }

        // 3. Disable matching lean-canadian-law Gemini sidecars in ~/.gemini/config/config.json
        let geminiSidecarsDir = homeDirectory.appendingPathComponent(".gemini/config/sidecars", isDirectory: true)
        let geminiConfigURL = homeDirectory.appendingPathComponent(".gemini/config/config.json", isDirectory: false)
        var matchingSidecarNames: Set<String> = []
        if let dirs = try? fm.contentsOfDirectory(
            at: geminiSidecarsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dir in dirs {
                guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                if matchesLeanLawKeyword(dir.lastPathComponent) || directoryMentionsLeanLaw(dir, fileManager: fm) {
                    matchingSidecarNames.insert(dir.lastPathComponent)
                }
            }
        }

        if let cfgData = try? Data(contentsOf: geminiConfigURL),
           var root = (try? JSONSerialization.jsonObject(with: cfgData)) as? [String: Any] {
            var sidecars = (root["sidecars"] as? [String: Any]) ?? [:]
            for (name, val) in sidecars {
                if let serialized = try? String(data: JSONSerialization.data(withJSONObject: val), encoding: .utf8),
                   matchesLeanLawKeyword(name) || matchesLeanLawKeyword(serialized) {
                    matchingSidecarNames.insert(name)
                }
            }

            var updatedNames: [String] = []
            for name in matchingSidecarNames.sorted() {
                var entry = (sidecars[name] as? [String: Any]) ?? [:]
                let wasEnabled = (entry["enabled"] as? Bool) ?? true
                if wasEnabled || sidecars[name] == nil {
                    entry["enabled"] = false
                    sidecars[name] = entry
                    updatedNames.append(name)
                }
            }

            if !updatedNames.isEmpty {
                root["sidecars"] = sidecars
                do {
                    let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
                    try out.write(to: geminiConfigURL, options: .atomic)
                    actions.append("Disabled Gemini sidecar(s): \(updatedNames.joined(separator: ", "))")
                } catch {
                    warnings.append("Failed to update ~/.gemini/config/config.json: \(error.localizedDescription)")
                }
            }
        }

        // 4. Pause matching lean-canadian-law Codex automations in ~/.codex/automations/*/automation.toml
        let codexAutoDir = homeDirectory.appendingPathComponent(".codex/automations", isDirectory: true)
        if let dirs = try? fm.contentsOfDirectory(
            at: codexAutoDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dir in dirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let tomlURL = dir.appendingPathComponent("automation.toml", isDirectory: false)
                guard fm.fileExists(atPath: tomlURL.path),
                      let tomlText = try? String(contentsOf: tomlURL, encoding: .utf8),
                      matchesLeanLawKeyword(dir.lastPathComponent) || matchesLeanLawKeyword(tomlText) else {
                    continue
                }
                let paused = pauseCodexAutomationTOML(tomlText)
                guard paused.changed else { continue }
                let backupURL = dir.appendingPathComponent("automation.toml.pre-hub.bak", isDirectory: false)
                do {
                    if !fm.fileExists(atPath: backupURL.path) {
                        try fm.copyItem(at: tomlURL, to: backupURL)
                    }
                    try paused.updated.write(to: tomlURL, atomically: true, encoding: .utf8)
                    actions.append("Paused Codex automation: \(dir.lastPathComponent)")
                } catch {
                    warnings.append("Failed to pause Codex automation \(dir.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }

        return HubTakeoverResult(actionsTaken: actions, warnings: warnings)
    }

    public static func hubIntegratedBurnSkillMarkdown() -> String {
        """
        ---
        name: burn
        description: Managed by LeanLawBar hub. Parks autonomous /burn runs and syncs Claude weekly/5h usage into LeanLawBar's local usage bridge.
        ---

        # Burn switch (Integrated with LeanLawBar Hub)

        Work execution for Lean Canadian Law is centralized in **LeanLawBar** (`~/Applications/LeanLawBar.app`).

        State file: `~/.claude/burn/state.json`
        Bridge file: `~/Library/Application Support/LeanLawBar/claude-usage-bridge.json`
        Work log: `~/.claude/burn/log.md`

        ## Tick (when `/loop` or `/burn` runs inside Claude Desktop)
        1. Read `~/.claude/burn/state.json`.
        2. **If `mode` is `"off"` or `managedBy` is `"LeanLawBar"`**:
           - **STOP autonomous coding immediately**: do NOT claim blocks, invoke worker subagents, edit `~/.claude/burn/work/`, commit, or open PRs.
           - If `mcp__ccd_session_mgmt__get_usage` is available, read `"Weekly · all models"` (and the 5-hour window if present) and write JSON to `~/Library/Application Support/LeanLawBar/claude-usage-bridge.json`:
             ```json
             {
               "weeklyPercent": <number>,
               "weeklyResetsAt": "<ISO-8601 UTC timestamp>",
               "fiveHourPercent": <number or null>,
               "fiveHourResetsAt": "<ISO-8601 UTC timestamp or null>",
               "updatedAt": "<current ISO-8601 UTC timestamp>",
               "source": "claude-desktop-mcp"
             }
             ```
           - Append one brief line to `~/.claude/burn/log.md` (e.g. `<timestamp> hub-sync <weeklyPercent>%`) and stop.
        3. `/burn status` reports that LeanLawBar is the active hub along with the latest synced quota.
        4. `/burn on` or `/burn auto` should remind the user to control runs from **LeanLawBar** in the macOS menu bar instead of re-enabling standalone `/burn`.
        """
    }

    // MARK: - Private Helpers

    private static func matchesLeanLawKeyword(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("lean-canadian-law") || lower.contains("law.nshipyard.com")
    }

    private static func matchesBurnSession(name: String, cwd: String) -> Bool {
        let combined = "\(name) \(cwd)".lowercased()
        return combined.contains("lean-canadian-law")
            || combined.contains("nshipyard")
            || combined.contains("burn control")
            || combined.contains("/.claude/burn")
    }

    private static func directoryMentionsLeanLaw(_ dir: URL, fileManager: FileManager) -> Bool {
        guard let enumerator = fileManager.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  (vals.fileSize ?? 0) < 256_000 else {
                continue
            }
            if let text = try? String(contentsOf: fileURL, encoding: .utf8),
               matchesLeanLawKeyword(text) {
                return true
            }
        }
        return false
    }

    private static func readGeminiSidecarsConfig(configURL: URL) -> [String: [String: Any]] {
        guard let data = try? Data(contentsOf: configURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sidecars = root["sidecars"] as? [String: Any] else {
            return [:]
        }
        var result: [String: [String: Any]] = [:]
        for (key, value) in sidecars {
            if let dict = value as? [String: Any] {
                result[key] = dict
            }
        }
        return result
    }
}
