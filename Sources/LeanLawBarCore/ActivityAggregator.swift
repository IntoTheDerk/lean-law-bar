import Foundation

public enum ActivityAggregator {
    public static func inferBlockID(from text: String) -> String? {
        guard !text.isEmpty,
              let range = text.range(
                of: #"(pilot|ita|cc|ei|cpp|oas|eta|csfa|bia)-[a-z0-9-]+"#,
                options: .regularExpression
              ) else {
            return nil
        }
        return String(text[range])
    }

    public static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%dh %02dm", hrs, mins)
        }
        if mins > 0 {
            return String(format: "%dm %02ds", mins, secs)
        }
        return "\(secs)s"
    }

    public static func summarize(
        activeRunBlockIDs: Set<String>,
        myOpenClaims: [GitHubClaimInfo],
        myOpenPRs: [GitHubPRInfo],
        localWorktrees: [LocalWorktreeProgress],
        myMergedPRs: [CompletedPRInfo],
        myClosedClaims: [CompletedClaimInfo],
        runHistory: [RunLogEntry],
        blocks: [RulesBlock],
        githubLogin: String?
    ) -> ActivitySummary {
        let extraWorktrees = localWorktrees.filter { wt in
            if let bid = wt.blockID, activeRunBlockIDs.contains(bid) {
                return false
            }
            return true
        }
        let inProgressCount = activeRunBlockIDs.count + myOpenClaims.count + myOpenPRs.count + extraWorktrees.count

        let successfulLocalRuns = runHistory.filter(\.succeeded).count
        let failedLocalRuns = runHistory.count - successfulLocalRuns

        let doneBlocks = blocks.filter { $0.status == "done" }
        let userCredited: [RulesBlock]
        if let login = githubLogin?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !login.isEmpty {
            let normalizedLogin = login.hasPrefix("@") ? String(login.dropFirst()) : login
            userCredited = doneBlocks.filter { block in
                guard let rawHolder = block.holder?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                      !rawHolder.isEmpty else {
                    return false
                }
                let normalizedHolder = rawHolder.hasPrefix("@") ? String(rawHolder.dropFirst()) : rawHolder
                return normalizedHolder == normalizedLogin
            }
        } else {
            userCredited = []
        }

        return ActivitySummary(
            inProgressCount: inProgressCount,
            mergedPRCount: myMergedPRs.count,
            closedClaimCount: myClosedClaims.count,
            successfulLocalRuns: successfulLocalRuns,
            failedLocalRuns: failedLocalRuns,
            projectDoneBlocks: doneBlocks.count,
            projectTotalBlocks: blocks.count,
            userCreditedBlocks: userCredited
        )
    }
}
