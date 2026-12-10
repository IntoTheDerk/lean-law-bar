import Foundation

public struct BurnImportCandidate: Equatable, Sendable {
    public var refName: String
    public var shortSHA: String
    public var committerTimestamp: Int
    public var aheadCount: Int
    public var commitSubjects: [String]
    public var changedPaths: [String]

    public init(
        refName: String,
        shortSHA: String,
        committerTimestamp: Int,
        aheadCount: Int,
        commitSubjects: [String] = [],
        changedPaths: [String] = []
    ) {
        self.refName = refName
        self.shortSHA = shortSHA
        self.committerTimestamp = committerTimestamp
        self.aheadCount = aheadCount
        self.commitSubjects = commitSubjects
        self.changedPaths = changedPaths
    }
}

public struct AdoptedWIPMetadata: Codable, Equatable, Sendable {
    public var sourceBranch: String
    public var safeBranch: String
    public var headSHA: String
    public var capturedAt: Date
    public var hasTrackedPatch: Bool
    public var untrackedFiles: [String]

    public init(
        sourceBranch: String,
        safeBranch: String,
        headSHA: String,
        capturedAt: Date = Date(),
        hasTrackedPatch: Bool,
        untrackedFiles: [String]
    ) {
        self.sourceBranch = sourceBranch
        self.safeBranch = safeBranch
        self.headSHA = headSHA
        self.capturedAt = capturedAt
        self.hasTrackedPatch = hasTrackedPatch
        self.untrackedFiles = untrackedFiles
    }
}

public struct ParsedWIPStatus: Equatable, Sendable {
    public var hasTrackedChanges: Bool
    public var untrackedRelativePaths: [String]

    public init(hasTrackedChanges: Bool = false, untrackedRelativePaths: [String] = []) {
        self.hasTrackedChanges = hasTrackedChanges
        self.untrackedRelativePaths = untrackedRelativePaths
    }
}

public enum BurnAdoption {
    public static func sanitizedImportBranchName(_ branch: String) -> String {
        var cleaned = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("refs/heads/") {
            cleaned = String(cleaned.dropFirst("refs/heads/".count))
        }
        if cleaned.hasPrefix("burn-import/") {
            cleaned = String(cleaned.dropFirst("burn-import/".count))
        }
        var mapped = ""
        mapped.reserveCapacity(cleaned.count)
        var lastWasDash = false
        for ch in cleaned {
            if ch == "/" || ch.isWhitespace {
                if !lastWasDash {
                    mapped.append("-")
                    lastWasDash = true
                }
            } else if ch == "-" {
                if !lastWasDash {
                    mapped.append("-")
                    lastWasDash = true
                }
            } else {
                mapped.append(ch)
                lastWasDash = false
            }
        }
        return mapped.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    public static func shouldResumeFromBurnImport(for kind: AssignmentKind) -> Bool {
        switch kind {
        case .activeClaim, .claimAndEncode, .findingFix, .provincialBuild, .billLint, .roadmapProposal:
            return true
        case .crossFamilyJudge, .findingDetermination, .adversarialBilingual, .flawFinding, .prFeedback:
            return false
        }
    }

    public static func containsBlockID(_ blockID: String, in text: String) -> Bool {
        let needle = blockID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return false }
        let haystack = text.lowercased()
        var searchStart = haystack.startIndex
        while searchStart < haystack.endIndex,
              let range = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            let leadingOK: Bool
            if range.lowerBound == haystack.startIndex {
                leadingOK = true
            } else {
                let prev = haystack[haystack.index(before: range.lowerBound)]
                leadingOK = !isASCIIAlphaNum(prev)
            }

            let trailingOK: Bool
            if range.upperBound == haystack.endIndex {
                trailingOK = true
            } else {
                let next = haystack[range.upperBound]
                trailingOK = !isASCIIAlphaNum(next)
            }

            if leadingOK && trailingOK {
                return true
            }
            searchStart = haystack.index(after: range.lowerBound)
        }
        return false
    }

    public static func selectMatchingBurnImport(
        for blockID: String,
        candidates: [BurnImportCandidate]
    ) -> BurnImportCandidate? {
        var best: (candidate: BurnImportCandidate, score: Int)?
        for candidate in candidates where candidate.aheadCount > 0 {
            let refMatch = containsBlockID(blockID, in: candidate.refName)
            let subjectMatch = candidate.commitSubjects.contains { containsBlockID(blockID, in: $0) }
            let pathMatch = candidate.changedPaths.contains { containsBlockID(blockID, in: $0) }
            let score = (refMatch ? 4 : 0) + (subjectMatch ? 2 : 0) + (pathMatch ? 1 : 0)
            guard score > 0 else { continue }

            if let current = best {
                if candidate.committerTimestamp != current.candidate.committerTimestamp {
                    if candidate.committerTimestamp > current.candidate.committerTimestamp {
                        best = (candidate, score)
                    }
                } else if candidate.aheadCount != current.candidate.aheadCount {
                    if candidate.aheadCount > current.candidate.aheadCount {
                        best = (candidate, score)
                    }
                } else if score > current.score {
                    best = (candidate, score)
                }
            } else {
                best = (candidate, score)
            }
        }
        return best?.candidate
    }

    public static func draftMatchesBlock(fileName: String, headerText: String, blockID: String) -> Bool {
        containsBlockID(blockID, in: fileName) || containsBlockID(blockID, in: headerText)
    }

    public static func isExcludedWIPPath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let components = trimmed.split(separator: "/").map(String.init)
        if trimmed == "docs/drafts" || trimmed.hasPrefix("docs/drafts/") {
            return true
        }
        if trimmed == RelayHandoff.handoffFileName || components.last == RelayHandoff.handoffFileName {
            return true
        }
        if components.contains(".lake") || components.contains("src-data") || components.contains(".git") {
            return true
        }
        if trimmed == ".DS_Store" || components.last == ".DS_Store" {
            return true
        }
        return false
    }

    public static func isSafeRelativeWIPPath(_ path: String) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\0") else {
            return false
        }
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/", omittingEmptySubsequences: false)
        if components.contains(".") || components.contains("..") || components.contains("") {
            return false
        }
        return !isExcludedWIPPath(normalized)
    }

    public static func parsePorcelainZStatus(_ raw: String) -> ParsedWIPStatus {
        let tokens = raw.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var hasTrackedChanges = false
        var untracked: [String] = []
        var idx = 0

        while idx < tokens.count {
            let entry = tokens[idx]
            idx += 1
            guard entry.count >= 4 else { continue }

            let chars = Array(entry)
            let x = chars[0]
            let y = chars[1]
            guard chars[2] == " " else { continue }
            let path = String(chars.dropFirst(3))

            // Rename/copy entries carry the original path in the next NUL-separated token
            if x == "R" || x == "C" || y == "R" || y == "C" {
                idx += 1
            }

            if x == "?" && y == "?" {
                if isSafeRelativeWIPPath(path) {
                    untracked.append(path)
                }
            } else if !isExcludedWIPPath(path) && !path.isEmpty {
                hasTrackedChanges = true
            }
        }

        return ParsedWIPStatus(
            hasTrackedChanges: hasTrackedChanges,
            untrackedRelativePaths: untracked
        )
    }

    public static func renderAdoptedHandoffMarkdown(
        assignment: WorkAssignment,
        candidate: BurnImportCandidate,
        aheadCommitsLog: String,
        appliedWIPSummary: String?,
        copiedDrafts: [String]
    ) -> String {
        let commitsBlock = aheadCommitsLog.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "(no commits ahead reported)"
            : aheadCommitsLog.trimmingCharacters(in: .whitespacesAndNewlines)
        let wipLine = appliedWIPSummary ?? "None (native branch was clean)."
        let draftsLine = copiedDrafts.isEmpty
            ? "None"
            : copiedDrafts.joined(separator: ", ")

        return """
        # LeanLawBar Native Burn Takeover Checkpoint

        - Assignment: \(assignment.kind.label) (`\(assignment.blockID)`) — \(assignment.blockTitle)
        - Source ref: `\(candidate.refName)` @ `\(candidate.shortSHA)` (+\(candidate.aheadCount) commit\(candidate.aheadCount == 1 ? "" : "s") ahead of main)
        - Uncommitted WIP applied: \(wipLine)
        - Carried-over drafts in `docs/drafts/`: \(draftsLine)

        ## Commits Already Completed Before Takeover
        ```text
        \(commitsBlock)
        ```

        ## Instructions for Resuming Worker
        1. Inspect `git log -n 10 --oneline`, `git status`, and any files in `docs/drafts/`.
        2. Verify what is already implemented, built, and verified rather than redoing completed chunks from scratch.
        3. Complete any remaining requirements cleanly, delete `\(RelayHandoff.handoffFileName)` once caught up, and NEVER leave or commit `\(RelayHandoff.handoffFileName)`.
        """
    }

    private static func isASCIIAlphaNum(_ ch: Character) -> Bool {
        ch.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || (scalar.value >= 65 && scalar.value <= 90) // A-Z
                || (scalar.value >= 97 && scalar.value <= 122) // a-z
        }
    }
}
