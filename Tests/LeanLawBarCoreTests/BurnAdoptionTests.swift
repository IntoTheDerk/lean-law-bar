import Foundation
import LeanLawBarCore
import XCTest

final class BurnAdoptionTests: XCTestCase {
    func testSanitizedImportBranchName() {
        XCTAssertEqual(
            BurnAdoption.sanitizedImportBranchName("poc/ita-nrc-basic-personal-amount"),
            "poc-ita-nrc-basic-personal-amount"
        )
        XCTAssertEqual(
            BurnAdoption.sanitizedImportBranchName("refs/heads/feat/my branch"),
            "feat-my-branch"
        )
        XCTAssertEqual(
            BurnAdoption.sanitizedImportBranchName("burn-import/already-safe"),
            "already-safe"
        )
    }

    func testShouldResumeFromBurnImportByKind() {
        XCTAssertTrue(BurnAdoption.shouldResumeFromBurnImport(for: .activeClaim))
        XCTAssertTrue(BurnAdoption.shouldResumeFromBurnImport(for: .claimAndEncode))
        XCTAssertTrue(BurnAdoption.shouldResumeFromBurnImport(for: .findingFix))
        XCTAssertTrue(BurnAdoption.shouldResumeFromBurnImport(for: .provincialBuild))
        XCTAssertTrue(BurnAdoption.shouldResumeFromBurnImport(for: .billLint))
        XCTAssertTrue(BurnAdoption.shouldResumeFromBurnImport(for: .roadmapProposal))

        XCTAssertFalse(BurnAdoption.shouldResumeFromBurnImport(for: .crossFamilyJudge))
        XCTAssertFalse(BurnAdoption.shouldResumeFromBurnImport(for: .findingDetermination))
        XCTAssertFalse(BurnAdoption.shouldResumeFromBurnImport(for: .adversarialBilingual))
        XCTAssertFalse(BurnAdoption.shouldResumeFromBurnImport(for: .flawFinding))
        XCTAssertFalse(BurnAdoption.shouldResumeFromBurnImport(for: .prFeedback))
    }

    func testContainsBlockIDBoundaries() {
        XCTAssertTrue(BurnAdoption.containsBlockID("ita-non-refundable-credits", in: "results/ita-non-refundable-credits-rules.json"))
        XCTAssertTrue(BurnAdoption.containsBlockID("ita-non-refundable-credits", in: "ita-non-refundable-credits: fix pass D"))
        XCTAssertTrue(BurnAdoption.containsBlockID("ita-non-refundable-credits", in: "# ITA ss. 118 (block ita-non-refundable-credits)"))
        XCTAssertFalse(BurnAdoption.containsBlockID("ita-cwb", in: "results/ita-cwb2-rules.json"))
        XCTAssertFalse(BurnAdoption.containsBlockID("pilot-ita", in: "results/xpilot-ita.json"))
        XCTAssertFalse(BurnAdoption.containsBlockID("", in: "anything"))
    }

    func testSelectMatchingBurnImportMatchesSubjectsAndPathsAndPrefersRecency() {
        let realWorldCandidate = BurnImportCandidate(
            refName: "burn-import/poc-ita-nrc-basic-personal-amount",
            shortSHA: "6eed767",
            committerTimestamp: 1796924000,
            aheadCount: 9,
            commitSubjects: [
                "ita-non-refundable-credits: fix pass D after second re-reading",
                "PoC: ita-non-refundable-credits basic personal amount"
            ],
            changedPaths: [
                "CaLaw/Rules/NonRefundableCredits.lean",
                "results/ita-non-refundable-credits-rules.json"
            ]
        )
        let olderMatch = BurnImportCandidate(
            refName: "burn-import/ita-non-refundable-credits-old",
            shortSHA: "1111111",
            committerTimestamp: 1796800000,
            aheadCount: 12,
            commitSubjects: ["old try"],
            changedPaths: []
        )
        let zeroAhead = BurnImportCandidate(
            refName: "burn-import/ita-non-refundable-credits-empty",
            shortSHA: "2222222",
            committerTimestamp: 1796999999,
            aheadCount: 0,
            commitSubjects: ["ita-non-refundable-credits"],
            changedPaths: []
        )
        let otherBlock = BurnImportCandidate(
            refName: "burn-import/ita-corp-basics",
            shortSHA: "3333333",
            committerTimestamp: 1796999999,
            aheadCount: 4,
            commitSubjects: ["ita-corp-basics"],
            changedPaths: ["results/ita-corp-basics-rules.json"]
        )

        let selected = BurnAdoption.selectMatchingBurnImport(
            for: "ita-non-refundable-credits",
            candidates: [olderMatch, zeroAhead, otherBlock, realWorldCandidate]
        )
        XCTAssertEqual(selected, realWorldCandidate)
        XCTAssertNil(BurnAdoption.selectMatchingBurnImport(for: "bia-discharge", candidates: [realWorldCandidate, otherBlock]))
    }

    func testDraftMatchesBlockByFilenameOrHeader() {
        XCTAssertTrue(BurnAdoption.draftMatchesBlock(
            fileName: "ita-non-refundable-credits-stage1.md",
            headerText: "# Stage 1 notes",
            blockID: "ita-non-refundable-credits"
        ))
        XCTAssertTrue(BurnAdoption.draftMatchesBlock(
            fileName: "ita-nrc-coverage.md",
            headerText: "# ITA ss. 118 to 118.95: coverage audit (block ita-non-refundable-credits)",
            blockID: "ita-non-refundable-credits"
        ))
        XCTAssertFalse(BurnAdoption.draftMatchesBlock(
            fileName: "other-notes.md",
            headerText: "# Unrelated header",
            blockID: "ita-non-refundable-credits"
        ))
    }

    func testParsePorcelainZStatusHandlesExclusionsRenamesAndTraversal() {
        let entries = [
            " M CaLaw/Rules/My File.lean",
            "R  CaLaw/NewName.lean",
            "CaLaw/OldName.lean",
            "?? docs/drafts/ita-nrc-coverage.md",
            "?? .leanlawbar-handoff.md",
            "?? .lake/build/foo",
            "?? src-data/cache.json",
            "?? ../../etc/passwd",
            "?? CaLaw/Rules/Extra Helper.lean",
            ""
        ]
        let parsed = BurnAdoption.parsePorcelainZStatus(entries.joined(separator: "\0"))
        XCTAssertTrue(parsed.hasTrackedChanges)
        XCTAssertEqual(parsed.untrackedRelativePaths, ["CaLaw/Rules/Extra Helper.lean"])

        let excludedOnly = [
            "?? docs/drafts/note.md",
            "?? .DS_Store",
            " M .leanlawbar-handoff.md",
            ""
        ]
        let parsedExcluded = BurnAdoption.parsePorcelainZStatus(excludedOnly.joined(separator: "\0"))
        XCTAssertFalse(parsedExcluded.hasTrackedChanges)
        XCTAssertTrue(parsedExcluded.untrackedRelativePaths.isEmpty)
    }

    func testRenderAdoptedHandoffMarkdownIncludesKeyContext() {
        let candidate = BurnImportCandidate(
            refName: "burn-import/poc-ita-nrc-basic-personal-amount",
            shortSHA: "6eed767",
            committerTimestamp: 1796924000,
            aheadCount: 9
        )
        let assignment = WorkAssignment(
            kind: .activeClaim,
            blockID: "ita-non-refundable-credits",
            blockTitle: "Non-refundable tax credits",
            reason: "Open claim #63",
            branchName: "claude/ita-non-refundable-credits",
            claimIssueNumber: 63
        )
        let md = BurnAdoption.renderAdoptedHandoffMarkdown(
            assignment: assignment,
            candidate: candidate,
            aheadCommitsLog: "6eed767 fix pass D",
            appliedWIPSummary: "applied tracked WIP patch",
            copiedDrafts: ["ita-nrc-coverage.md"]
        )
        XCTAssertTrue(md.contains("burn-import/poc-ita-nrc-basic-personal-amount"))
        XCTAssertTrue(md.contains("6eed767"))
        XCTAssertTrue(md.contains("applied tracked WIP patch"))
        XCTAssertTrue(md.contains("ita-nrc-coverage.md"))
        XCTAssertTrue(md.contains(RelayHandoff.handoffFileName))
    }

    func testTempGitFetchForceUpdateAndWorktreeContinuity() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leanlawbar-adoption-git-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let burnRepo = root.appendingPathComponent("burn-repo", isDirectory: true)
        let hubRepo = root.appendingPathComponent("hub-repo", isDirectory: true)
        let worktreeDir = root.appendingPathComponent("wt-claim", isDirectory: true)

        @discardableResult
        func runGit(_ args: [String], cwd: String? = nil) throws -> String {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            proc.arguments = args
            if let cwd {
                proc.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true)
            }
            let out = Pipe()
            let err = Pipe()
            proc.standardOutput = out
            proc.standardError = err
            try proc.run()
            proc.waitUntilExit()
            let stdout = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let stderr = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if proc.terminationStatus != 0 {
                XCTFail("git \(args.joined(separator: " ")) failed (\(proc.terminationStatus)): \(stderr)")
            }
            return stdout
        }

        try runGit(["init", "-b", "main", burnRepo.path])
        try runGit(["-C", burnRepo.path, "config", "user.email", "test@example.com"])
        try runGit(["-C", burnRepo.path, "config", "user.name", "Test User"])
        try "initial\n".write(to: burnRepo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try runGit(["-C", burnRepo.path, "add", "README.md"])
        try runGit(["-C", burnRepo.path, "commit", "-m", "initial commit"])

        try runGit(["clone", burnRepo.path, hubRepo.path])
        try runGit(["-C", hubRepo.path, "config", "user.email", "test@example.com"])
        try runGit(["-C", hubRepo.path, "config", "user.name", "Test User"])

        // Create in-progress burn branch with 2 commits
        try runGit(["-C", burnRepo.path, "checkout", "-b", "poc/ita-nrc-basic-personal-amount"])
        try "chunk1\n".write(to: burnRepo.appendingPathComponent("NonRefundableCredits.lean"), atomically: true, encoding: .utf8)
        try runGit(["-C", burnRepo.path, "add", "NonRefundableCredits.lean"])
        try runGit(["-C", burnRepo.path, "commit", "-m", "ita-non-refundable-credits: chunk 1"])

        try FileManager.default.createDirectory(at: burnRepo.appendingPathComponent("results"), withIntermediateDirectories: true)
        try "{}".write(to: burnRepo.appendingPathComponent("results/ita-non-refundable-credits-rules.json"), atomically: true, encoding: .utf8)
        try runGit(["-C", burnRepo.path, "add", "results/ita-non-refundable-credits-rules.json"])
        try runGit(["-C", burnRepo.path, "commit", "-m", "ita-non-refundable-credits: chunk 2"])

        let safeBranch = BurnAdoption.sanitizedImportBranchName("poc/ita-nrc-basic-personal-amount")
        let targetRef = "refs/heads/burn-import/\(safeBranch)"
        try runGit(["-C", hubRepo.path, "fetch", burnRepo.path, "+refs/heads/poc/ita-nrc-basic-personal-amount:\(targetRef)"])

        // Advance burnRepo by a 3rd commit + uncommitted tracked edit, then force-update mirror ref and capture diff
        try "chunk1\nchunk3\n".write(to: burnRepo.appendingPathComponent("NonRefundableCredits.lean"), atomically: true, encoding: .utf8)
        try runGit(["-C", burnRepo.path, "add", "NonRefundableCredits.lean"])
        try runGit(["-C", burnRepo.path, "commit", "-m", "ita-non-refundable-credits: fix pass D"])

        try "initial\nuncommitted wip edit\n".write(to: burnRepo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let patch = try runGit([
            "-C", burnRepo.path,
            "diff", "--binary", "HEAD", "--", ".",
            ":(exclude)docs/drafts"
        ])
        XCTAssertTrue(patch.contains("uncommitted wip edit"))

        try runGit(["-C", hubRepo.path, "fetch", burnRepo.path, "+refs/heads/poc/ita-nrc-basic-personal-amount:\(targetRef)"])
        let aheadStr = try runGit(["-C", hubRepo.path, "rev-list", "--count", "main..\(targetRef)"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(aheadStr, "3")

        try runGit(["-C", hubRepo.path, "worktree", "add", "-b", "gemini/ita-non-refundable-credits", worktreeDir.path, targetRef])
        let patchFile = root.appendingPathComponent("tracked.patch")
        try patch.write(to: patchFile, atomically: true, encoding: .utf8)
        try runGit(["-C", worktreeDir.path, "apply", "--3way", patchFile.path])

        let wtAhead = try runGit(["-C", worktreeDir.path, "rev-list", "--count", "main..HEAD"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(wtAhead, "3")
        let readmeText = try String(contentsOf: worktreeDir.appendingPathComponent("README.md"), encoding: .utf8)
        XCTAssertTrue(readmeText.contains("uncommitted wip edit"))
    }
}
