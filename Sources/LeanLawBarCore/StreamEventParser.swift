import Foundation

public struct ParsedStreamUpdate: Equatable, Sendable {
    public var phase: String?
    public var detailLine: String?
    public var finalSummary: String?
    public var logLine: String?
    public var waitingOnLakeLock: Bool?

    public init(
        phase: String? = nil,
        detailLine: String? = nil,
        finalSummary: String? = nil,
        logLine: String? = nil,
        waitingOnLakeLock: Bool? = nil
    ) {
        self.phase = phase
        self.detailLine = detailLine
        self.finalSummary = finalSummary
        self.logLine = logLine
        self.waitingOnLakeLock = waitingOnLakeLock
    }
}

public enum StreamEventParser {
    public static func stripANSI(_ raw: String) -> String {
        var result = ""
        var i = raw.startIndex
        while i < raw.endIndex {
            let ch = raw[i]
            if ch == "\u{1B}" {
                let next = raw.index(after: i)
                if next < raw.endIndex, raw[next] == "[" {
                    var j = raw.index(after: next)
                    while j < raw.endIndex {
                        let c = raw[j]
                        if let v = c.unicodeScalars.first?.value, v >= 0x40 && v <= 0x7E {
                            j = raw.index(after: j)
                            break
                        }
                        j = raw.index(after: j)
                    }
                    i = j
                    continue
                }
            }
            result.append(ch)
            i = raw.index(after: i)
        }
        return result
    }

    public static func parseLine(_ rawLine: String, provider: ProviderID) -> ParsedStreamUpdate {
        let stripped = stripANSI(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else {
            return ParsedStreamUpdate()
        }

        // Shim lock visibility takes precedence across all providers
        if stripped.contains("[LeanLawBar] Waiting for lake build slot") {
            return ParsedStreamUpdate(
                phase: "Waiting on Lean build lock",
                detailLine: stripped,
                logLine: stripped,
                waitingOnLakeLock: true
            )
        }
        if stripped.contains("[LeanLawBar] Acquired lake build slot") {
            return ParsedStreamUpdate(
                phase: "Building Lean (CaLaw)",
                detailLine: stripped,
                logLine: stripped,
                waitingOnLakeLock: false
            )
        }

        if stripped.hasPrefix("{"), let data = stripped.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let event = obj["event"] as? String {
                return parseAgyEvent(event: event, obj: obj)
            }
            if let type = obj["type"] as? String {
                return parseClaudeEvent(type: type, obj: obj)
            }
        }

        let phase = inferPhaseFromText(stripped)
        return ParsedStreamUpdate(
            phase: phase,
            detailLine: String(stripped.prefix(160)),
            logLine: stripped,
            waitingOnLakeLock: phase == "Building Lean" ? false : nil
        )
    }

    private static func parseAgyEvent(event: String, obj: [String: Any]) -> ParsedStreamUpdate {
        switch event {
        case "init":
            let initDict = obj["init"] as? [String: Any]
            let model = (initDict?["model"] as? String) ?? "gemini"
            let line = "Initialized session (\(model))"
            return ParsedStreamUpdate(
                phase: "Initialized",
                detailLine: line,
                logLine: "[init] \(line)"
            )

        case "step_update":
            guard let step = obj["step_update"] as? [String: Any] else {
                return ParsedStreamUpdate()
            }
            let stepType = (step["step_type"] as? String) ?? ""
            let state = (step["state"] as? String) ?? ""
            let stepIndex = step["step_index"] as? Int
            let textDelta = (step["text_delta"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            let friendlyType = friendlyStepLabel(stepType)
            let phasePrefix = stepIndex.map { "Step \($0) · \(friendlyType)" } ?? friendlyType

            // Ignore noisy empty ACTIVE heartbeat for agent_response without text
            if state == "DONE" && (stepType == "user_input") {
                return ParsedStreamUpdate(phase: "Prompting agent", detailLine: "Prompt submitted to runner")
            }

            if stepType == "tool" || ((step["tool_name"] as? String)?.isEmpty == false) {
                let toolInfo = step["tool_info"] as? [String: Any]
                let toolName = (step["tool_name"] as? String)
                    ?? (toolInfo?["name"] as? String)
                    ?? "tool"
                let params = toolInfo?["parameters"] as? [String: Any] ?? [:]
                let rawArg = extractAgyToolParamSummary(params: params)
                let shortArg = shortenPathIfNeeded(rawArg)
                let basePhase = friendlyToolLabel(toolName, arg: rawArg)
                let fullPhase = stepIndex.map { "Step \($0) · \(basePhase)" } ?? basePhase
                let detail = shortArg.isEmpty ? toolName : "\(toolName): \(shortArg)"
                let outputNote = (toolInfo?["output"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                let logLine: String?
                if state == "ACTIVE" {
                    logLine = "[step \(stepIndex ?? 0)] \(detail)"
                } else if state == "DONE", let outputNote, !outputNote.isEmpty {
                    logLine = "[step \(stepIndex ?? 0) done] \(detail) -> \(String(outputNote.prefix(100)))"
                } else {
                    logLine = nil
                }

                return ParsedStreamUpdate(
                    phase: fullPhase,
                    detailLine: String(detail.prefix(160)),
                    logLine: logLine,
                    waitingOnLakeLock: (basePhase == "Building Lean") ? false : nil
                )
            }

            if let textDelta, !textDelta.isEmpty {
                let firstLine = lastMeaningfulLine(textDelta)
                let inferred = inferPhaseFromText(firstLine) ?? phasePrefix
                let lockCleared: Bool? = inferred.contains("Building Lean") ? false : nil
                return ParsedStreamUpdate(
                    phase: inferred,
                    detailLine: String(firstLine.prefix(160)),
                    logLine: "[\(phasePrefix)] \(firstLine)",
                    waitingOnLakeLock: lockCleared
                )
            }

            return ParsedStreamUpdate(
                phase: phasePrefix,
                detailLine: "\(phasePrefix) (\(state.isEmpty ? "active" : state.lowercased()))",
                logLine: state == "ACTIVE" ? nil : "[\(phasePrefix)] \(state)"
            )

        case "result":
            let resDict = obj["result"] as? [String: Any]
            let status = (resDict?["status"] as? String) ?? "DONE"
            let response = (resDict?["response"] as? String) ?? ""
            let turns = resDict?["num_turns"] as? Int
            let summaryLine = lastMeaningfulLine(response)
            let finalText = summaryLine.isEmpty ? "Completed (\(status))" : String(summaryLine.prefix(160))
            let logMsg = turns.map { "[result] \(status) (\($0) turns): \(finalText)" } ?? "[result] \(status): \(finalText)"
            return ParsedStreamUpdate(
                phase: "Finished",
                detailLine: finalText,
                finalSummary: finalText,
                logLine: logMsg,
                waitingOnLakeLock: false
            )

        default:
            return ParsedStreamUpdate()
        }
    }

    private static func parseClaudeEvent(type: String, obj: [String: Any]) -> ParsedStreamUpdate {
        switch type {
        case "system":
            let subtype = (obj["subtype"] as? String) ?? ""
            if subtype == "init" {
                let model = (obj["model"] as? String) ?? "claude"
                let msg = "Initialized session (\(model))"
                return ParsedStreamUpdate(phase: "Initialized", detailLine: msg, logLine: "[init] \(msg)")
            }
            return ParsedStreamUpdate()

        case "assistant":
            let msg = obj["message"] as? [String: Any]
            let content = msg?["content"] as? [[String: Any]] ?? []
            var latestPhase: String?
            var latestDetail: String?
            var logParts: [String] = []

            for block in content {
                let bType = block["type"] as? String
                if bType == "tool_use" {
                    let name = (block["name"] as? String) ?? "Tool"
                    let input = block["input"] as? [String: Any] ?? [:]
                    let argSummary = extractClaudeToolArgSummary(input: input)
                    let mappedPhase = friendlyToolLabel(name, arg: argSummary)
                    latestPhase = mappedPhase
                    let detail = argSummary.isEmpty ? name : "\(name): \(argSummary)"
                    latestDetail = String(detail.prefix(160))
                    logParts.append("[tool:\(name)] \(argSummary)")
                } else if bType == "text", let txt = block["text"] as? String {
                    let line = lastMeaningfulLine(txt)
                    if !line.isEmpty {
                        if latestPhase == nil { latestPhase = "Writing response" }
                        latestDetail = String(line.prefix(160))
                        logParts.append(line)
                    }
                }
            }

            guard let detail = latestDetail else {
                return ParsedStreamUpdate()
            }
            return ParsedStreamUpdate(
                phase: latestPhase,
                detailLine: detail,
                logLine: logParts.joined(separator: "\n"),
                waitingOnLakeLock: (latestPhase?.contains("Building Lean") == true) ? false : nil
            )

        case "result":
            let resText = (obj["result"] as? String) ?? ""
            let isError = (obj["is_error"] as? Bool) ?? false
            let line = lastMeaningfulLine(resText)
            let finalText = line.isEmpty ? (isError ? "Failed" : "Completed") : String(line.prefix(160))
            return ParsedStreamUpdate(
                phase: "Finished",
                detailLine: finalText,
                finalSummary: finalText,
                logLine: "[result] \(finalText)",
                waitingOnLakeLock: false
            )

        default:
            return ParsedStreamUpdate()
        }
    }

    private static func extractClaudeToolArgSummary(input: [String: Any]) -> String {
        for key in ["command", "file_path", "path", "pattern", "query", "description", "subagent_type"] {
            if let v = input[key] as? String, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return v.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    private static func extractAgyToolParamSummary(params: [String: Any]) -> String {
        for key in ["CommandLine", "command", "Path", "TargetFile", "file_path", "DirectoryPath", "SearchPath", "Query", "Pattern", "Url", "Role"] {
            if let v = params[key] as? String {
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return ""
    }

    private static func shortenPathIfNeeded(_ raw: String) -> String {
        guard raw.hasPrefix("/"), !raw.contains(" ") else {
            return raw
        }
        let comps = raw.split(separator: "/")
        if comps.count <= 2 {
            return raw
        }
        return comps.suffix(2).joined(separator: "/")
    }

    private static func friendlyToolLabel(_ name: String, arg: String) -> String {
        if let inferred = inferPhaseFromText("\(name) \(arg)") {
            return inferred
        }
        switch name.lowercased() {
        case "read", "read_file", "view_file", "list_dir": return "Reading files"
        case "edit", "edit_file", "write", "write_file", "multiedit", "write_to_file", "replace_file_content", "multi_replace_file_content", "sed_file": return "Editing code"
        case "grep", "grep_search", "glob", "find_by_name": return "Searching repo"
        case "bash", "run_command", "command_status": return "Running command"
        case "agent", "task", "invoke_subagent", "send_message": return "Consulting advisor"
        default: return "Tool: \(name)"
        }
    }

    private static func friendlyStepLabel(_ stepType: String) -> String {
        switch stepType {
        case "run_command", "command_status", "send_command_input": return "Running command"
        case "view_file", "list_dir", "view_file_outline": return "Reading files"
        case "write_to_file", "replace_file_content", "multi_replace_file_content": return "Editing code"
        case "grep_search", "find_by_name": return "Searching repo"
        case "invoke_subagent", "send_message": return "Consulting advisor"
        case "agent_response": return "Responding"
        case "thinking", "planner_response": return "Reasoning"
        case "finish": return "Finishing"
        default:
            return stepType.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private static func inferPhaseFromText(_ text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("lake build") || lower.contains("lake env lean") {
            return "Building Lean"
        }
        if lower.contains("check_golden.py") || lower.contains("check_counts.py") || lower.contains("accounting.py") || lower.contains("comparators.py") || lower.contains("boundary.py") {
            return "Running checks"
        }
        if lower.contains("fetch-source.sh") || lower.contains("generate.py") || lower.contains("laws-lois-xml") {
            return "Inspecting XML"
        }
        if lower.contains("gh pr create") || lower.contains("gh issue create") || lower.contains("gh pr ") || lower.contains("gh issue ") {
            return "Updating GitHub"
        }
        if lower.contains("git push") || lower.contains("git commit") {
            return "Committing & pushing"
        }
        return nil
    }

    private static func lastMeaningfulLine(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last(where: { !$0.isEmpty }) ?? ""
    }

    public static func shouldTerminateForSilentStall(
        now: Date,
        lastOutputAt: Date,
        waitingOnLakeLock: Bool,
        hasActiveBuildChild: Bool,
        idleStallSeconds: TimeInterval = 720
    ) -> Bool {
        if waitingOnLakeLock || hasActiveBuildChild || idleStallSeconds <= 0 {
            return false
        }
        return now.timeIntervalSince(lastOutputAt) >= idleStallSeconds
    }

    public static func bestSummaryLine(from lines: [String], explicitFinalSummary: String?) -> String? {
        if let explicit = explicitFinalSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }

        var lastNonEmpty: String?
        for raw in lines.reversed() {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if lastNonEmpty == nil {
                lastNonEmpty = trimmed
            }
            if trimmed.caseInsensitiveCompare("tokens used") == .orderedSame {
                continue
            }
            if trimmed.range(of: #"^\d[\d,]*$"#, options: .regularExpression) != nil {
                continue
            }
            if trimmed.range(of: #"^[-=]{3,}$"#, options: .regularExpression) != nil {
                continue
            }
            if trimmed.range(of: #"^[\}\]\),;]+$"#, options: .regularExpression) != nil {
                continue
            }
            return trimmed
        }
        return lastNonEmpty
    }
}
