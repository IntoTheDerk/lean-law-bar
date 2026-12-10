import Foundation
import LeanLawBarCore
import XCTest

final class ActivityAggregatorTests: XCTestCase {
    func testCompletedPRKindLabelClassification() {
        XCTAssertEqual(CompletedPRInfo(number: 1, title: "Verification: ita-corp-basics").kindLabel, "Verification")
        XCTAssertEqual(CompletedPRInfo(number: 2, title: "Rules block ita-dividends-integration", headRefName: "rules/ita-dividends").kindLabel, "Rules Block")
        XCTAssertEqual(CompletedPRInfo(number: 3, title: "Fix fault edge in CC-46-2", headRefName: "fix/cc-46-2").kindLabel, "Fix / Finding")
        XCTAssertEqual(CompletedPRInfo(number: 4, title: "Update docs").kindLabel, "Pull Request")
    }

    func testFormatDuration() {
        XCTAssertEqual(ActivityAggregator.formatDuration(42), "42s")
        XCTAssertEqual(ActivityAggregator.formatDuration(252), "4m 12s")
        XCTAssertEqual(ActivityAggregator.formatDuration(3900), "1h 05m")
    }

    func testSummarizeCountsAndDeduplicatesActiveWorktree() {
        let blocks = [
            RulesBlock(id: "ita-corp-basics", title: "Corp", act: "ITA", status: "done", holder: "@IntoTheDerk"),
            RulesBlock(id: "ita-sred", title: "SR&ED", act: "ITA", status: "done", holder: "IntoTheDerk"),
            RulesBlock(id: "ita-cwb", title: "CWB", act: "ITA", status: "done", holder: "@someoneelse"),
            RulesBlock(id: "ita-cca", title: "CCA", act: "ITA", status: "unclaimed")
        ]
        let worktrees = [
            // Matches activeRunBlockIDs -> deduplicated from inProgressCount
            LocalWorktreeProgress(path: "/tmp/wt1", sourceLabel: "LeanLawBar", branch: "judge/ita-corp-basics", blockID: "ita-corp-basics", commitsAhead: 1, dirtyFileCount: 0),
            // Does not match activeRunBlockIDs -> counted
            LocalWorktreeProgress(path: "/tmp/wt2", sourceLabel: "Claude Burn", branch: "rules/ita-non-refundable-credits", blockID: "ita-non-refundable-credits", commitsAhead: 0, dirtyFileCount: 2)
        ]
        let history = [
            RunLogEntry(provider: .gemini, assignmentKind: .crossFamilyJudge, blockID: "ita-corp-basics", succeeded: true, durationSeconds: 120, summary: "ok", logFilePath: "/tmp/1.log"),
            RunLogEntry(provider: .claude, assignmentKind: .claimAndEncode, blockID: "ita-cca", succeeded: false, durationSeconds: 30, summary: "err", logFilePath: "/tmp/2.log")
        ]

        let summary = ActivityAggregator.summarize(
            activeRunBlockIDs: ["ita-corp-basics"],
            myOpenClaims: [GitHubClaimInfo(number: 63, title: "Claim: ita-non-refundable-credits", authorLogin: "IntoTheDerk")],
            myOpenPRs: [GitHubPRInfo(number: 70, title: "Verification", authorLogin: "IntoTheDerk")],
            localWorktrees: worktrees,
            myMergedPRs: [CompletedPRInfo(number: 55, title: "Verification: ita-sred")],
            myClosedClaims: [CompletedClaimInfo(number: 40, title: "Claim: ita-cca")],
            runHistory: history,
            blocks: blocks,
            githubLogin: "IntoTheDerk"
        )

        // 1 active run + 1 open claim + 1 open PR + 1 extra worktree = 4
        XCTAssertEqual(summary.inProgressCount, 4)
        XCTAssertEqual(summary.mergedPRCount, 1)
        XCTAssertEqual(summary.closedClaimCount, 1)
        XCTAssertEqual(summary.successfulLocalRuns, 1)
        XCTAssertEqual(summary.failedLocalRuns, 1)
        XCTAssertEqual(summary.projectDoneBlocks, 3)
        XCTAssertEqual(summary.projectTotalBlocks, 4)
        XCTAssertEqual(summary.userCreditedBlocks.map(\.id), ["ita-corp-basics", "ita-sred"])
    }
}
