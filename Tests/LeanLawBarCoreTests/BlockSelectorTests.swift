import Foundation
import LeanLawBarCore
import XCTest

final class BlockSelectorTests: XCTestCase {
    private let sampleBlocks: [RulesBlock] = [
        RulesBlock(
            id: "ita-corp-basics",
            title: "Corporate basics and rates",
            act: "Income Tax Act",
            status: "done",
            verifications: [BlockVerification(who: "independent second reader (Muse family)")]
        ),
        RulesBlock(
            id: "ita-cwb",
            title: "Canada Workers Benefit",
            act: "Income Tax Act",
            status: "done",
            verifications: [BlockVerification(who: "google/gemini-4-neon")]
        ),
        RulesBlock(
            id: "ita-dividends-integration",
            title: "Dividends and integration",
            act: "Income Tax Act",
            status: "unclaimed",
            dependsOn: ["ita-corp-basics"]
        ),
        RulesBlock(
            id: "ita-losses",
            title: "Losses and carryovers",
            act: "Income Tax Act",
            status: "unclaimed",
            dependsOn: ["ita-capital-gains"]
        ),
        RulesBlock(
            id: "ita-non-refundable-credits",
            title: "Non-refundable credits",
            act: "Income Tax Act",
            status: "unclaimed",
            dependsOn: []
        )
    ]

    func testActiveClaimPrioritizedAndPreventsDuplicateClaim() {
        let cfg = AppConfig.default()
        let claims = [
            GitHubClaimInfo(number: 63, title: "Claim: ita-non-refundable-credits", authorLogin: "IntoTheDerk")
        ]

        let a1 = BlockSelector.selectNextAssignment(
            for: .claude,
            config: cfg,
            blocks: sampleBlocks,
            openClaims: claims,
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(a1?.kind, .activeClaim)
        XCTAssertEqual(a1?.blockID, "ita-non-refundable-credits")
        XCTAssertEqual(a1?.claimIssueNumber, 63)

        // When claim is already reserved by Claude, Gemini should NOT open a second claim — it should cross-family judge instead
        let a2 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: sampleBlocks,
            openClaims: claims,
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: ["ita-non-refundable-credits"]
        )
        XCTAssertEqual(a2?.kind, .crossFamilyJudge)
        XCTAssertEqual(a2?.blockID, "ita-corp-basics")
    }

    func testCrossFamilyFilterSkipsSameFamily() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.crossFamilyJudging]
        let pick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: sampleBlocks,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        // Must pick ita-corp-basics (Muse verified) and NOT ita-cwb (already verified by Google Gemini)
        XCTAssertEqual(pick?.blockID, "ita-corp-basics")
    }

    func testCorporatePriorityAndDependencyGating() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.claimAndEncode]
        cfg.areasOfInterest = [.corporateBusinessTax]

        let pick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: sampleBlocks,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        // ita-losses has unmet dep ita-capital-gains; ita-dividends-integration has met dep ita-corp-basics
        XCTAssertEqual(pick?.kind, .claimAndEncode)
        XCTAssertEqual(pick?.blockID, "ita-dividends-integration")
    }

    func testSteeringBiasKeywordsExclusionsAndClaimGuard() {
        var cfg = AppConfig.default()

        // Excluded block is skipped
        cfg.steeringProfile.excludedBlockIDs = ["ita-corp-basics"]
        let skipPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: sampleBlocks,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertNotEqual(skipPick?.blockID, "ita-corp-basics")

        // EncodingHeavy picks unclaimed encoding before judging
        cfg.steeringProfile.excludedBlockIDs = []
        cfg.steeringProfile.workBias = .encodingHeavy
        let encPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: sampleBlocks,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(encPick?.kind, .claimAndEncode)
        XCTAssertEqual(encPick?.blockID, "ita-dividends-integration")

        // allowOpeningNewClaims = false falls back to judging
        cfg.steeringProfile.allowOpeningNewClaims = false
        let fallbackJudge = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: sampleBlocks,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(fallbackJudge?.kind, .crossFamilyJudge)

        // maintenanceOnly returns nil when no open user PRs or claims exist
        cfg.steeringProfile.workBias = .maintenanceOnly
        let maintNil = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: sampleBlocks,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertNil(maintNil)

        // Keyword + Act boost
        let kwBlocks = [
            RulesBlock(id: "misc-one", title: "General admin", act: "Other Act", status: "done"),
            RulesBlock(id: "misc-two", title: "Corporate securities margin", act: "Income Tax Act (I-3.3)", status: "done")
        ]
        var kwCfg = AppConfig.default()
        kwCfg.enabledWorkModes = [.crossFamilyJudging]
        kwCfg.steeringProfile.focusKeywords = ["securities"]
        kwCfg.steeringProfile.preferredActs = ["Income Tax Act (I-3.3)"]
        let kwPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: kwCfg,
            blocks: kwBlocks,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(kwPick?.blockID, "misc-two")
    }

    func testJudgementQueuePrioritizedAndSkipsSameFamilyWriter() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.crossFamilyJudging]
        let blocks = [
            RulesBlock(id: "ita-other-done", title: "Other Done", act: "Income Tax Act", status: "done"),
            RulesBlock(id: "pilot-ita", title: "Pilot ITA", act: "Income Tax Act", status: "done", statementHash: "stmt-32704352")
        ]
        let queue = [
            JudgementQueueItem(id: "pilot-ita", kind: "block", title: "Pilot ITA", writer: "author", writerFamily: "Anthropic Claude", briefUrl: "https://law.nshipyard.com/b/pilot-ita/agent.txt")
        ]

        // Claude matches writerFamily ("Anthropic Claude"), so it skips pilot-ita and picks ita-other-done
        let claudePick = BlockSelector.selectNextAssignment(
            for: .claude,
            config: cfg,
            blocks: blocks,
            openClaims: [],
            openPRs: [],
            githubUser: "contributor",
            reservedBlockIDs: [],
            judgementQueue: queue
        )
        XCTAssertEqual(claudePick?.blockID, "ita-other-done")

        // Gemini differs from writerFamily, so Judgement Queue prioritizes pilot-ita
        let geminiPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: blocks,
            openClaims: [],
            openPRs: [],
            githubUser: "contributor",
            reservedBlockIDs: [],
            judgementQueue: queue
        )
        XCTAssertEqual(geminiPick?.blockID, "pilot-ita")
        XCTAssertEqual(geminiPick?.statementHash, "stmt-32704352")
    }

    func testFindingDeterminationCrossFamilyAndConfirmedFixDispatch() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]
        cfg.selectedJurisdictions = [.federal, .ontario]

        let awaitingFinding = SiteFindingItem(
            id: "CC-46-2",
            claimText: "CC-46-2 missing fault element",
            repo: "lean-canadian-law",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "jfparent",
            reporterFamily: "Anthropic Claude",
            status: "awaiting-validation",
            issueNumber: 16,
            issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/16"
        )
        let confirmedFinding = SiteFindingItem(
            id: "ON-1",
            claimText: "Ontario citation misclassified",
            repo: "lean-ontario-law",
            repoFullName: "richardsondx/lean-ontario-law",
            jurisdiction: "Ontario",
            status: "confirmed",
            issueNumber: 3,
            issueUrl: "https://github.com/richardsondx/lean-ontario-law/issues/3"
        )

        // Same reporterFamily ("Anthropic Claude") must skip Gate 3 awaitingFinding and route to confirmed fix
        let claudePick = BlockSelector.selectNextAssignment(
            for: .claude,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "contributor",
            reservedBlockIDs: [],
            openFindings: [awaitingFinding, confirmedFinding]
        )
        XCTAssertEqual(claudePick?.kind, .findingFix)
        XCTAssertEqual(claudePick?.targetRepoSlug, "richardsondx/lean-ontario-law")

        // Different family ("Google Gemini") prioritizes Gate 4 fix or Gate 3 determination cleanly
        let geminiPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "contributor",
            reservedBlockIDs: [],
            openFindings: [awaitingFinding]
        )
        XCTAssertEqual(geminiPick?.kind, .findingDetermination)
        XCTAssertEqual(geminiPick?.findingIssueNumber, 16)
    }

    func testAdversarialBilingualProvincialBuildsBillLintAndProposals() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.adversarialBilingual]
        let bilingualBlock = RulesBlock(
            id: "pilot-cc",
            title: "Criminal Code Pilot",
            act: "Criminal Code (C-46)",
            status: "done",
            verifications: [BlockVerification(who: "grok-bot", layer: "cross-family-judge", notChecked: ["French version"])]
        )
        let advPick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [bilingualBlock],
            openClaims: [],
            openPRs: [],
            githubUser: "contributor",
            reservedBlockIDs: []
        )
        XCTAssertEqual(advPick?.kind, .adversarialBilingual)

        // Provincial build skips Claimed Saskatchewan and picks Not Started Nova Scotia
        cfg.enabledWorkModes = [.provincialBuilds]
        cfg.selectedJurisdictions = [.federal, .saskatchewan, .novaScotia]
        let liveJurisdictions = [
            SiteJurisdictionInfo(slug: "federal", status: "Done"),
            SiteJurisdictionInfo(slug: "saskatchewan", status: "Claimed"),
            SiteJurisdictionInfo(slug: "nova-scotia", status: "Not started")
        ]
        let provPick = BlockSelector.selectNextAssignment(
            for: .claude,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "contributor",
            reservedBlockIDs: [],
            jurisdictions: liveJurisdictions
        )
        XCTAssertEqual(provPick?.kind, .provincialBuild)
        XCTAssertEqual(provPick?.blockID, "lean-nova-scotia-law")

        // Bill lint & roadmap proposal modes dispatch when enabled
        cfg.enabledWorkModes = [.billLinting]
        let billPick = BlockSelector.selectNextAssignment(
            for: .claude, config: cfg, blocks: [], openClaims: [], openPRs: [], githubUser: nil, reservedBlockIDs: []
        )
        XCTAssertEqual(billPick?.kind, .billLint)

        cfg.enabledWorkModes = [.roadmapProposals]
        let propPick = BlockSelector.selectNextAssignment(
            for: .claude, config: cfg, blocks: [], openClaims: [], openPRs: [], githubUser: nil, reservedBlockIDs: []
        )
        XCTAssertEqual(propPick?.kind, .roadmapProposal)
    }

    func testUniversalDefaultConfigCoversAllAreasAndNeutralSteering() {
        let cfg = AppConfig.default()
        XCTAssertEqual(cfg.areasOfInterest.count, AreaOfInterest.allCases.count)
        XCTAssertTrue(cfg.steeringProfile.focusKeywords.isEmpty)
        XCTAssertTrue(cfg.steeringProfile.preferredActs.isEmpty)
        XCTAssertTrue(cfg.enabledWorkModes.contains(.findingDetermination))
        XCTAssertTrue(cfg.enabledWorkModes.contains(.adversarialBilingual))
    }

    func testCleanOpenPRSkipsFeedbackSpinAndPreventsDuplicateJudge() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .crossFamilyJudging]
        let doneBlocks = [
            RulesBlock(
                id: "ita-corp-basics",
                title: "Corporate basics",
                act: "Income Tax Act",
                status: "done",
                verifications: [BlockVerification(who: "Muse family")]
            ),
            RulesBlock(
                id: "pilot-cc",
                title: "Criminal Code Pilot",
                act: "Criminal Code",
                status: "done",
                verifications: [BlockVerification(who: "Anthropic Claude")]
            )
        ]
        let cleanPR = GitHubPRInfo(
            number: 125,
            title: "Verification: second reading of ita-corp-basics (Google Gemini)",
            authorLogin: "IntoTheDerk",
            headRefName: "judge/ita-corp-basics-gemini",
            reviewDecision: "",
            hasFailingChecks: false,
            hasMergeConflicts: false,
            hasUnaddressedFeedback: false
        )

        let pick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: doneBlocks,
            openClaims: [],
            openPRs: [cleanPR],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(pick?.kind, .crossFamilyJudge)
        XCTAssertEqual(pick?.blockID, "pilot-cc")

        cfg.steeringProfile.workBias = .maintenanceOnly
        let maintPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: doneBlocks,
            openClaims: [],
            openPRs: [cleanPR],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertNil(maintPick)
    }

    func testActionableOpenPRsPrioritizeFeedbackWithNormalizedBlockID() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .crossFamilyJudging]
        let blocks = [
            RulesBlock(id: "ita-corp-basics", title: "Corporate basics", act: "Income Tax Act", status: "done"),
            RulesBlock(id: "pilot-cc", title: "Criminal Code Pilot", act: "Criminal Code", status: "done")
        ]

        let triggers: [GitHubPRInfo] = [
            GitHubPRInfo(
                number: 125,
                title: "Verification: second reading of ita-corp-basics",
                authorLogin: "IntoTheDerk",
                headRefName: "judge/ita-corp-basics-gemini",
                hasFailingChecks: true
            ),
            GitHubPRInfo(
                number: 125,
                title: "Verification: second reading of ita-corp-basics",
                authorLogin: "IntoTheDerk",
                headRefName: "judge/ita-corp-basics-gemini",
                hasMergeConflicts: true
            ),
            GitHubPRInfo(
                number: 125,
                title: "Verification: second reading of ita-corp-basics",
                authorLogin: "IntoTheDerk",
                headRefName: "judge/ita-corp-basics-gemini",
                reviewDecision: "CHANGES_REQUESTED"
            ),
            GitHubPRInfo(
                number: 125,
                title: "Verification: second reading of ita-corp-basics",
                authorLogin: "IntoTheDerk",
                headRefName: "judge/ita-corp-basics-gemini",
                hasUnaddressedFeedback: true
            )
        ]

        for pr in triggers {
            let pick = BlockSelector.selectNextAssignment(
                for: .gemini,
                config: cfg,
                blocks: blocks,
                openClaims: [],
                openPRs: [pr],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: []
            )
            XCTAssertEqual(pick?.kind, .prFeedback)
            XCTAssertEqual(pick?.blockID, "ita-corp-basics")
            XCTAssertEqual(pick?.briefURL, "https://law.nshipyard.com/b/ita-corp-basics/agent.txt")
        }
    }

    func testEvaluateUnaddressedFeedbackTimestampsAndTakeoverHandling() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        let t2 = Date(timeIntervalSince1970: 3_000)
        let t3 = Date(timeIntervalSince1970: 4_000)

        // Author-only comment -> false
        XCTAssertFalse(
            GitHubPRInfo.evaluateUnaddressedFeedback(
                authorLogin: "IntoTheDerk",
                comments: [PRFeedbackEvent(authorLogin: "IntoTheDerk", body: "Maintenance check", date: t1)],
                reviews: [],
                latestCommitDate: t0
            )
        )

        // External Steward comment newer than author commit/comment -> true
        XCTAssertTrue(
            GitHubPRInfo.evaluateUnaddressedFeedback(
                authorLogin: "IntoTheDerk",
                comments: [
                    PRFeedbackEvent(authorLogin: "IntoTheDerk", body: "Ready", date: t1),
                    PRFeedbackEvent(authorLogin: "richardsondx", body: "One point blocks merge", date: t2)
                ],
                reviews: [],
                latestCommitDate: t0
            )
        )

        // Author pushes commit AFTER Steward comment -> false
        XCTAssertFalse(
            GitHubPRInfo.evaluateUnaddressedFeedback(
                authorLogin: "IntoTheDerk",
                comments: [PRFeedbackEvent(authorLogin: "richardsondx", body: "Fix sub-counts", date: t1)],
                reviews: [],
                latestCommitDate: t2
            )
        )

        // Author replies AFTER Steward comment -> false
        XCTAssertFalse(
            GitHubPRInfo.evaluateUnaddressedFeedback(
                authorLogin: "IntoTheDerk",
                comments: [
                    PRFeedbackEvent(authorLogin: "richardsondx", body: "Fix sub-counts", date: t1),
                    PRFeedbackEvent(authorLogin: "IntoTheDerk", body: "Fixed", date: t2)
                ],
                reviews: [],
                latestCommitDate: t0
            )
        )

        // New Steward comment after author reply -> true
        XCTAssertTrue(
            GitHubPRInfo.evaluateUnaddressedFeedback(
                authorLogin: "IntoTheDerk",
                comments: [
                    PRFeedbackEvent(authorLogin: "richardsondx", body: "Fix sub-counts", date: t1),
                    PRFeedbackEvent(authorLogin: "IntoTheDerk", body: "Fixed", date: t2),
                    PRFeedbackEvent(authorLogin: "richardsondx", body: "Still mismatched", date: t3)
                ],
                reviews: [],
                latestCommitDate: t0
            )
        )

        // Steward takeover / no-action comment -> false
        XCTAssertFalse(
            GitHubPRInfo.evaluateUnaddressedFeedback(
                authorLogin: "IntoTheDerk",
                comments: [
                    PRFeedbackEvent(
                        authorLogin: "richardsondx",
                        body: "I am taking this fix on myself. You do not need to do anything on this point.",
                        date: t2
                    )
                ],
                reviews: [],
                latestCommitDate: t0
            )
        )

        // Empty APPROVED review -> false
        XCTAssertFalse(
            GitHubPRInfo.evaluateUnaddressedFeedback(
                authorLogin: "IntoTheDerk",
                comments: [],
                reviews: [PRFeedbackEvent(authorLogin: "richardsondx", body: "  \n", date: t2, state: "APPROVED")],
                latestCommitDate: t0
            )
        )
    }

    func testInferBlockIDStripsProviderSuffixesAndAvoidsPrefixCollisions() {
        let blocks = [
            RulesBlock(id: "ita-corp", title: "Short prefix", act: "Income Tax Act", status: "done"),
            RulesBlock(id: "ita-corp-basics", title: "Corporate basics", act: "Income Tax Act", status: "done"),
            RulesBlock(id: "pilot-cc", title: "Criminal Code Pilot", act: "Criminal Code", status: "done")
        ]

        XCTAssertEqual(
            BlockSelector.inferBlockID(fromTitle: "Verification: pilot-cc", headRef: "judge/pilot-cc-gemini", blocks: blocks),
            "pilot-cc"
        )
        XCTAssertEqual(
            BlockSelector.inferBlockID(fromTitle: "Verification: ita-corp-basics", headRef: "judge/ita-corp-basics-gemini", blocks: blocks),
            "ita-corp-basics"
        )
        XCTAssertEqual(
            BlockSelector.inferBlockID(fromTitle: "Verification: pilot-cc", headRef: "judge/pilot-cc-gemini"),
            "pilot-cc"
        )
        XCTAssertEqual(
            BlockSelector.inferBlockID(fromTitle: "Verification: ita-corp-basics", headRef: "judge/ita-corp-basics-gemini"),
            "ita-corp-basics"
        )
    }

    func testMergeBlocksPreservesSiteVerificationsAndSkipsAlreadyVerifiedBlock() {
        let localBlocks = [
            RulesBlock(
                id: "pilot-cc",
                title: "Criminal Code Pilot",
                act: "Criminal Code (C-46)",
                status: "done",
                verifications: [
                    BlockVerification(who: "Grok Bot", date: "2026-12-09"),
                    BlockVerification(who: "Anthropic Claude", date: "2026-12-09")
                ]
            ),
            RulesBlock(
                id: "ita-cca",
                title: "Capital Cost Allowance",
                act: "Income Tax Act",
                status: "done",
                verifications: [
                    BlockVerification(who: "Anthropic Claude", date: "2026-12-09")
                ]
            )
        ]

        let liveSiteBlocks = [
            RulesBlock(
                id: "pilot-cc",
                title: "Criminal Code Pilot",
                act: "Criminal Code (C-46)",
                status: "done",
                statementHash: "stmt-site-pilot",
                verifications: [
                    BlockVerification(who: "Grok Bot", date: "2026-12-09"),
                    BlockVerification(who: "Anthropic Claude", date: "2026-12-09"),
                    BlockVerification(who: "Google Gemini 4 Hydrogen", date: "2026-12-10")
                ]
            )
        ]

        let merged = BlockSelector.mergeBlocks(local: localBlocks, liveSite: liveSiteBlocks)
        let mergedPilot = merged.first(where: { $0.id == "pilot-cc" })
        XCTAssertEqual(mergedPilot?.verifications.count, 3)
        XCTAssertEqual(mergedPilot?.statementHash, "stmt-site-pilot")
        XCTAssertTrue(BlockSelector.hasVerification(block: mergedPilot!, from: .gemini))

        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.crossFamilyJudging]
        let pick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: merged,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(pick?.kind, .crossFamilyJudge)
        XCTAssertEqual(pick?.blockID, "ita-cca")
    }

    func testMergedJudgingPRPreventsDuplicateDispatchDuringSiteDataLag() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.crossFamilyJudging]

        let staleBlocks = [
            RulesBlock(
                id: "pilot-cc",
                title: "Criminal Code Pilot",
                act: "Criminal Code",
                status: "done",
                verifications: [BlockVerification(who: "Anthropic Claude")]
            ),
            RulesBlock(
                id: "ita-cca",
                title: "Capital Cost Allowance",
                act: "Income Tax Act",
                status: "done",
                verifications: [BlockVerification(who: "Anthropic Claude")]
            )
        ]

        let mergedPR = CompletedPRInfo(
            number: 123,
            title: "Verification: pilot-cc (Google Gemini 4 Hydrogen, 2026-12-10)",
            headRefName: "judge/pilot-cc-gemini"
        )

        let pick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: staleBlocks,
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            myMergedPRs: [mergedPR]
        )
        XCTAssertEqual(pick?.kind, .crossFamilyJudge)
        XCTAssertEqual(pick?.blockID, "ita-cca")
    }

    func testMergeFindingsDropsClosedPrimaryIssuesAndPreservesProvincial() {
        let ghOpen = [
            SiteFindingItem(
                id: "gh-139",
                claimText: "D1 scope leak",
                repo: "lean-canadian-law",
                repoFullName: "richardsondx/lean-canadian-law",
                jurisdiction: "Federal",
                reporterFamily: "OpenAI",
                status: "confirmed",
                issueNumber: 139,
                issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/139",
                hasExistingDetermination: true,
                determinationCommenters: ["IntoTheDerk"],
                determinationFamilies: ["Google Gemini"]
            )
        ]

        let siteFindings = [
            SiteFindingItem(
                id: "D1",
                claimText: "D1 scope leak",
                repo: "lean-canadian-law",
                repoFullName: "richardsondx/lean-canadian-law",
                jurisdiction: "Federal",
                status: "awaiting-validation",
                issueNumber: 139,
                issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/139"
            ),
            SiteFindingItem(
                id: "tools/accounting.py D1",
                claimText: "Subsection terms",
                repo: "lean-canadian-law",
                repoFullName: "richardsondx/lean-canadian-law",
                jurisdiction: "Federal",
                status: "confirmed",
                issueNumber: 17,
                issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/17"
            ),
            SiteFindingItem(
                id: "ON-3",
                claimText: "Ontario open finding",
                repo: "lean-ontario-law",
                repoFullName: "richardsondx/lean-ontario-law",
                jurisdiction: "Ontario",
                status: "confirmed",
                issueNumber: 3,
                issueUrl: "https://github.com/richardsondx/lean-ontario-law/issues/3"
            )
        ]

        let merged = BlockSelector.mergeFindings(
            githubOpenFindings: ghOpen,
            siteFindings: siteFindings,
            openIssueNumbers: [139],
            githubIssuesLoaded: true
        )

        XCTAssertEqual(merged.count, 2)
        XCTAssertFalse(merged.contains(where: { $0.issueNumber == 17 }))
        let d1 = merged.first(where: { $0.issueNumber == 139 })
        XCTAssertEqual(d1?.id, "D1")
        XCTAssertEqual(d1?.status, "confirmed")
        XCTAssertEqual(d1?.hasExistingDetermination, true)
        XCTAssertTrue(merged.contains(where: { $0.id == "ON-3" }))
    }

    func testSummarizeFindingCommentsDetectsReporterAndDeterminations() {
        let openaiPack = PRFeedbackEvent(
            authorLogin: "cnghockey",
            body: "## Validation pack\nCodex, OpenAI GPT-6 family. Checked 446 rules."
        )
        let summary1 = SiteFindingItem.summarizeFindingComments([openaiPack])
        XCTAssertEqual(summary1.reporterFamily, "OpenAI")
        XCTAssertFalse(summary1.hasDetermination)
        XCTAssertFalse(summary1.isConfirmed)

        let geminiDet = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Gate 3 Independent Determination\n- **Verdict:** `Confirmed`\n- **Agent:** Google Gemini 4"
        )
        let summary2 = SiteFindingItem.summarizeFindingComments([openaiPack, geminiDet])
        XCTAssertTrue(summary2.hasDetermination)
        XCTAssertTrue(summary2.isConfirmed)
        XCTAssertEqual(summary2.determinationCommenters, ["IntoTheDerk"])
        XCTAssertEqual(summary2.determinationFamilies, ["Google Gemini"])
    }

    func testSelectNextAssignmentSkipsDeterminedOrFixInFlightAndReservesSlug() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]

        let determined139 = SiteFindingItem(
            id: "D1",
            claimText: "D1 scope",
            status: "awaiting-validation",
            issueNumber: 139,
            hasExistingDetermination: true,
            determinationCommenters: ["IntoTheDerk"],
            determinationFamilies: ["Google Gemini"]
        )
        let confirmed16 = SiteFindingItem(
            id: "CC-46-2",
            claimText: "Missing fault element",
            status: "confirmed",
            issueNumber: 16,
            hasExistingDetermination: true
        )
        let undetermined132 = SiteFindingItem(
            id: "Accounting",
            claimText: "Accounting nested label",
            reporterFamily: "OpenAI",
            status: "awaiting-validation",
            issueNumber: 132
        )

        let openFixPR21 = GitHubPRInfo(
            number: 21,
            title: "Fix CC-46-2 fault element",
            authorLogin: "contributor",
            headRefName: "fix/cc-46-2-fault-element",
            referencedIssueNumbers: [16]
        )

        let pick1 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [openFixPR21],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [determined139, confirmed16, undetermined132]
        )
        XCTAssertEqual(pick1?.kind, .findingDetermination)
        XCTAssertEqual(pick1?.findingIssueNumber, 132)
        XCTAssertEqual(pick1?.blockID, "accounting")

        // Simultaneous reservation by safeSlug ("accounting") prevents second worker from picking #132 too
        let pick2 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [openFixPR21],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: ["accounting"],
            openFindings: [determined139, confirmed16, undetermined132]
        )
        XCTAssertNil(pick2)
    }

    func testSummarizeFindingCommentsDetectsIndependentDeterminationHeadingVariant() {
        let headingComment = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Independent Determination (Gate 3): **Confirmed**\n\n- **Reviewer of record:** Gate 3 Independent Determiner — Google Gemini (Gemini 4 Hydrogen)"
        )
        let summary = SiteFindingItem.summarizeFindingComments([headingComment])
        XCTAssertTrue(summary.hasDetermination)
        XCTAssertTrue(summary.isConfirmed)
        XCTAssertEqual(summary.determinationCommenters, ["IntoTheDerk"])
        XCTAssertTrue(summary.determinationFamilies.contains("Google Gemini"))
    }

    func testEvaluateAwaitingStewardDetectsPauseAndResumesOnStewardReply() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)

        let waiting = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "Progress (pre-drafting verification; drafting remains paused pending Steward's split decision).",
            date: t0
        )
        XCTAssertTrue(GitHubClaimInfo.evaluateAwaitingSteward(authorLogin: "IntoTheDerk", comments: [waiting]))

        let stewardReply = PRFeedbackEvent(
            authorLogin: "richardsondx",
            body: "Approved split: draft cc-homicide-causation.",
            date: t1
        )
        XCTAssertFalse(GitHubClaimInfo.evaluateAwaitingSteward(authorLogin: "IntoTheDerk", comments: [waiting, stewardReply]))

        let normalProgress = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "Encoded 12 rules; building CaLaw next.",
            date: t0
        )
        XCTAssertFalse(GitHubClaimInfo.evaluateAwaitingSteward(authorLogin: "IntoTheDerk", comments: [normalProgress]))

        // Split-pending claim body before any comments exist (#1221 & #1218)
        let splitPendingBody1221 = """
        ## Size and split decision
        - Will one pull request cover the whole registry scope? no
        - Steward split decision (Steward fills this in; drafting does not start on a triggered claim until it is recorded here): pending
        """
        XCTAssertTrue(
            GitHubClaimInfo.evaluateAwaitingSteward(
                authorLogin: "IntoTheDerk",
                comments: [],
                issueBody: splitPendingBody1221
            )
        )

        let splitPendingBody1218 = """
        ## Size and split decision
        - Will one pull request cover the whole registry scope? no, pending Steward split decision.
        - Steward split decision: pending.
        """
        XCTAssertTrue(
            GitHubClaimInfo.evaluateAwaitingSteward(
                authorLogin: "IntoTheDerk",
                comments: [],
                issueBody: splitPendingBody1218
            )
        )

        let normalBody = """
        ## Size and split decision
        - Will one pull request cover the whole registry scope? yes
        - Steward split decision (Steward fills this in): n/a
        """
        XCTAssertFalse(
            GitHubClaimInfo.evaluateAwaitingSteward(
                authorLogin: "IntoTheDerk",
                comments: [],
                issueBody: normalBody
            )
        )

        XCTAssertFalse(
            GitHubClaimInfo.evaluateAwaitingSteward(
                authorLogin: "IntoTheDerk",
                comments: [stewardReply],
                issueBody: splitPendingBody1218
            )
        )

        // Hold comment variants observed on #1218 and #1221
        let holdComment1218 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "its Steward decision remains pending. I am holding before definition closure and drafting until that decision is recorded.",
            date: t0
        )
        XCTAssertTrue(GitHubClaimInfo.evaluateAwaitingSteward(authorLogin: "IntoTheDerk", comments: [holdComment1218]))

        let holdComment1221 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "the proposed ten-way split remains pending Steward’s decision. Under docs/block-sizing.md, I am holding drafting at the gate until that decision is recorded.",
            date: t0
        )
        XCTAssertTrue(GitHubClaimInfo.evaluateAwaitingSteward(authorLogin: "IntoTheDerk", comments: [holdComment1221]))
    }

    func testSelectNextAssignmentSkipsAwaitingStewardClaimUntilLeaseLowWhileKeepingClaimLimit() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .findingDetermination, .claimAndEncode]

        let unclaimed = RulesBlock(
            id: "ita-dividends-integration",
            title: "Dividends",
            act: "Income Tax Act",
            status: "unclaimed",
            dependsOn: []
        )
        let finding83 = SiteFindingItem(
            id: "F3",
            claimText: "F3 misses repealed Act T-8",
            reporterFamily: "OpenAI",
            status: "awaiting-validation",
            issueNumber: 83
        )

        let waitingClaimHealthyLease = GitHubClaimInfo(
            number: 180,
            title: "Claim: cc-offences-person",
            authorLogin: "IntoTheDerk",
            isAwaitingSteward: true,
            updatedAt: Date().addingTimeInterval(-3600) // ~47h remaining (> 12h)
        )

        // Skips spinning .activeClaim on #180 and advances to #83
        let pickWithFinding = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [unclaimed],
            openClaims: [waitingClaimHealthyLease],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [finding83]
        )
        XCTAssertEqual(pickWithFinding?.kind, .findingDetermination)
        XCTAssertEqual(pickWithFinding?.findingIssueNumber, 83)

        // Steward-paused split claim (#180) must NOT deadlock claiming an unclaimed federal block
        let pickWithoutFinding = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [unclaimed],
            openClaims: [waitingClaimHealthyLease],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: []
        )
        XCTAssertEqual(pickWithoutFinding?.kind, .claimAndEncode)
        XCTAssertEqual(pickWithoutFinding?.blockID, "ita-dividends-integration")

        // When lease drops <= 12h remaining, resumes .activeClaim to renew/protect 48h lease
        let waitingClaimLowLease = GitHubClaimInfo(
            number: 180,
            title: "Claim: cc-offences-person",
            authorLogin: "IntoTheDerk",
            isAwaitingSteward: true,
            updatedAt: Date().addingTimeInterval(-40 * 3600) // ~8h remaining
        )
        let renewPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [unclaimed],
            openClaims: [waitingClaimLowLease],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [finding83]
        )
        XCTAssertEqual(renewPick?.kind, .activeClaim)
        XCTAssertEqual(renewPick?.claimIssueNumber, 180)
    }

    func testAdversarialBilingualSkipsBlockAlreadyVerifiedBySameProvider() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.adversarialBilingual]

        let alreadyVerifiedByGemini = RulesBlock(
            id: "ita-corp-basics",
            title: "Corporate basics",
            act: "Income Tax Act",
            status: "done",
            verifications: [
                BlockVerification(
                    who: "Google Gemini 4 Hydrogen",
                    notChecked: ["French version: checked across all 61 rules"]
                )
            ]
        )
        let unverifiedBlock = RulesBlock(
            id: "pilot-cc",
            title: "Criminal Code Pilot",
            act: "Criminal Code",
            status: "done",
            verifications: [
                BlockVerification(who: "Anthropic Claude", notChecked: ["French version"])
            ]
        )

        let pick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [alreadyVerifiedByGemini, unverifiedBlock],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(pick?.kind, .adversarialBilingual)
        XCTAssertEqual(pick?.blockID, "pilot-cc")
    }

    func testEvaluateHasFailingChecksIgnoresSiteDataPublishFailures() {
        let publishFailureOnly = [
            PRCheckResult(name: "publish", workflowName: "Publish site data JSON", conclusion: "FAILURE"),
            PRCheckResult(name: "build", workflowName: "lean", conclusion: "SUCCESS"),
            PRCheckResult(name: "design-rules", workflowName: "Design rules (warn only)", conclusion: "SUCCESS"),
            PRCheckResult(name: "generated-files", workflowName: "lean", conclusion: "SUCCESS")
        ]
        XCTAssertFalse(GitHubPRInfo.evaluateHasFailingChecks(publishFailureOnly))

        let readmeStatusOnly = [
            PRCheckResult(name: "readme-status", workflowName: "README status", conclusion: "FAILURE"),
            PRCheckResult(name: "build", workflowName: "lean", conclusion: "SUCCESS")
        ]
        XCTAssertFalse(GitHubPRInfo.evaluateHasFailingChecks(readmeStatusOnly))

        let realBuildFailure = [
            PRCheckResult(name: "publish", workflowName: "Publish site data JSON", conclusion: "FAILURE"),
            PRCheckResult(name: "build", workflowName: "lean", conclusion: "FAILURE")
        ]
        XCTAssertTrue(GitHubPRInfo.evaluateHasFailingChecks(realBuildFailure))

        let generatedFilesError = [
            PRCheckResult(name: "generated-files", workflowName: "lean", state: "ERROR")
        ]
        XCTAssertTrue(GitHubPRInfo.evaluateHasFailingChecks(generatedFilesError))

        let unnamedCheckFailure = [
            PRCheckResult(name: nil, workflowName: nil, conclusion: "FAILURE")
        ]
        XCTAssertTrue(GitHubPRInfo.evaluateHasFailingChecks(unnamedCheckFailure))
    }

    func testSummarizeFindingCommentsDetectsParagraphConfirmedAndIgnoresNotConfirmed() {
        let confirmedBody = """
        ## Gate 3 independent determination

        **Confirmed for the section 257 failure mode.** C3 emitted no warning in either language on nine sampled GST/HST credit rules whose typed subtraction can return a negative amount.
        """
        let confirmedComment = PRFeedbackEvent(authorLogin: "cnghockey", body: confirmedBody)
        let confirmedSummary = SiteFindingItem.summarizeFindingComments([confirmedComment])
        XCTAssertTrue(confirmedSummary.hasDetermination)
        XCTAssertTrue(confirmedSummary.isConfirmed)
        XCTAssertEqual(confirmedSummary.determinationCommenters, ["cnghockey"])

        let notConfirmedComment = PRFeedbackEvent(
            authorLogin: "cnghockey",
            body: "## Gate 3 independent determination\n\n**Not confirmed** — sample rows matched the statute.\n**Not reproduced.**"
        )
        let notConfirmedSummary = SiteFindingItem.summarizeFindingComments([notConfirmedComment])
        XCTAssertTrue(notConfirmedSummary.hasDetermination)
        XCTAssertFalse(notConfirmedSummary.isConfirmed)
    }

    func testSelectNextAssignmentDispatchesConfirmedFindingWithoutOpenFixPR() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]

        let finding224 = SiteFindingItem(
            id: "gh-224",
            claimText: "tools/comparators.py check C3 misses section 257 nil floor",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 224,
            hasExistingDetermination: true,
            determinationCommenters: ["cnghockey"]
        )

        let pick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [finding224]
        )
        XCTAssertEqual(pick?.kind, .findingFix)
        XCTAssertEqual(pick?.findingIssueNumber, 224)
        XCTAssertEqual(pick?.blockID, "gh-224")
    }

    func testSelectNextAssignmentSkipsActiveClaimFulfilledByOpenPR() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .findingDetermination]

        let claim352 = GitHubClaimInfo(
            number: 352,
            title: "Claim: fix-ita-registered-plans-s257",
            authorLogin: "IntoTheDerk",
            updatedAt: Date()
        )
        let pr363 = GitHubPRInfo(
            number: 363,
            title: "Fix ita-registered-plans: apply ITA s. 257 nil floor",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/eight-gemini",
            referencedIssueNumbers: [223, 352]
        )
        let finding357 = SiteFindingItem(
            id: "gh-357",
            claimText: "CPP-17B omits paragraph 13(1)(c)",
            reporterFamily: "Anthropic Claude",
            status: "awaiting-validation",
            issueNumber: 357
        )

        let pick1 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [claim352],
            openPRs: [pr363],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [finding357]
        )
        XCTAssertEqual(pick1?.kind, .findingDetermination)
        XCTAssertEqual(pick1?.findingIssueNumber, 357)

        let claim401 = GitHubClaimInfo(
            number: 401,
            title: "Claim: ita-sred",
            authorLogin: "IntoTheDerk",
            updatedAt: Date()
        )
        let pr402 = GitHubPRInfo(
            number: 402,
            title: "Encode ita-sred rules block",
            authorLogin: "IntoTheDerk",
            headRefName: "rules/ita-sred-gemini",
            referencedIssueNumbers: []
        )
        let pick2 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [claim401],
            openPRs: [pr402],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: []
        )
        XCTAssertNil(pick2)

        let judgingPR403 = GitHubPRInfo(
            number: 403,
            title: "Verification: ita-sred (Google Gemini)",
            authorLogin: "IntoTheDerk",
            headRefName: "judge/ita-sred-gemini",
            referencedIssueNumbers: []
        )
        let pick3 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [claim401],
            openPRs: [judgingPR403],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: []
        )
        XCTAssertEqual(pick3?.kind, .activeClaim)
        XCTAssertEqual(pick3?.claimIssueNumber, 401)

        var pr363WithFeedback = pr363
        pr363WithFeedback.hasUnaddressedFeedback = true
        let pick4 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [claim352],
            openPRs: [pr363WithFeedback],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [finding357]
        )
        XCTAssertEqual(pick4?.kind, .prFeedback)
        XCTAssertEqual(pick4?.prNumber, 363)
    }

    func testParsePaginatedGraphQLPRStatusesExtractsChecksWorkflowsAndConflicts() {
        let payload = """
        [
          {
            "data": {
              "search": {
                "nodes": [
                  {
                    "number": 288,
                    "reviewDecision": null,
                    "mergeable": "MERGEABLE",
                    "mergeStateStatus": "CLEAN",
                    "commits": {
                      "nodes": [
                        {
                          "commit": {
                            "statusCheckRollup": {
                              "contexts": {
                                "nodes": [
                                  {
                                    "name": "publish",
                                    "conclusion": "FAILURE",
                                    "status": "COMPLETED",
                                    "checkSuite": { "workflowRun": { "workflow": { "name": "Publish site data JSON" } } }
                                  },
                                  {
                                    "name": "build",
                                    "conclusion": "SUCCESS",
                                    "status": "COMPLETED",
                                    "checkSuite": { "workflowRun": { "workflow": { "name": "lean" } } }
                                  }
                                ]
                              }
                            }
                          }
                        }
                      ]
                    }
                  },
                  null,
                  {}
                ]
              }
            }
          },
          {
            "data": {
              "search": {
                "nodes": [
                  {
                    "number": 410,
                    "reviewDecision": "CHANGES_REQUESTED",
                    "mergeable": "CONFLICTING",
                    "mergeStateStatus": "DIRTY",
                    "commits": {
                      "nodes": [
                        {
                          "commit": {
                            "statusCheckRollup": {
                              "contexts": {
                                "nodes": [
                                  {
                                    "name": "build",
                                    "conclusion": "FAILURE",
                                    "status": "COMPLETED",
                                    "checkSuite": { "workflowRun": { "workflow": { "name": "lean" } } }
                                  },
                                  {
                                    "context": "ci/lint",
                                    "state": "SUCCESS"
                                  }
                                ]
                              }
                            }
                          }
                        }
                      ]
                    }
                  }
                ]
              }
            }
          }
        ]
        """.data(using: .utf8)!

        let parsed = GitHubPRInfo.parsePaginatedGraphQLPRStatuses(payload)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.count, 2)

        let pr288 = parsed?[288]
        XCTAssertEqual(pr288?.mergeable, "MERGEABLE")
        XCTAssertEqual(pr288?.checks.count, 2)
        XCTAssertFalse(GitHubPRInfo.evaluateHasFailingChecks(pr288?.checks ?? []))

        let pr410 = parsed?[410]
        XCTAssertEqual(pr410?.reviewDecision, "CHANGES_REQUESTED")
        XCTAssertEqual(pr410?.mergeable, "CONFLICTING")
        XCTAssertEqual(pr410?.mergeStateStatus, "DIRTY")
        XCTAssertTrue(GitHubPRInfo.evaluateHasFailingChecks(pr410?.checks ?? []))
        XCTAssertEqual(pr410?.checks.last?.name, "ci/lint")

        XCTAssertNil(GitHubPRInfo.parsePaginatedGraphQLPRStatuses("not json".data(using: .utf8)!))
    }

    func testSummarizeFindingCommentsDetectsGate2ValidationPackAndIssueBodyFallback() {
        let gate2Comment = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Gate 2 Validation Pack — BIA-105-1\n\n- Reviewer of record: Quality Auditor (Google Gemini, Gemini 4 Hydrogen High runner)"
        )
        let summary1 = SiteFindingItem.summarizeFindingComments([gate2Comment])
        XCTAssertEqual(summary1.reporterFamily, "Google Gemini")
        XCTAssertFalse(summary1.hasDetermination)

        let linkComment = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "Linked draft fix PR: https://github.com/richardsondx/lean-canadian-law/pull/545"
        )
        let issueBody = """
        ### Claim
        Checked alongside Claude baseline notes.
        - Reviewer of record: Quality Auditor (`Google Gemini`, Gemini 4 Hydrogen High runner)
        """
        let summary2 = SiteFindingItem.summarizeFindingComments(
            [linkComment],
            issueBody: issueBody,
            reporterLogin: "IntoTheDerk"
        )
        XCTAssertEqual(summary2.reporterFamily, "Google Gemini")

        let authorComment = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "Filed during corpus audit with Anthropic Claude."
        )
        let summary3 = SiteFindingItem.summarizeFindingComments(
            [authorComment],
            issueBody: nil,
            reporterLogin: "intothederk"
        )
        XCTAssertEqual(summary3.reporterFamily, "Anthropic Claude")
    }

    func testSelectNextAssignmentSkipsOwnFindingWhenReporterFamilyMissingOrSameFamily() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]

        let geminiOwn540 = SiteFindingItem(
            id: "BIA-105-1",
            claimText: "BIA-105-1 conflates official receiver duty and creditor appeal permission",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "awaiting-validation",
            issueNumber: 540
        )

        let geminiPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [geminiOwn540]
        )
        XCTAssertNil(geminiPick)

        let claudePick = BlockSelector.selectNextAssignment(
            for: .claude,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [geminiOwn540]
        )
        XCTAssertEqual(claudePick?.kind, .findingDetermination)
        XCTAssertEqual(claudePick?.findingIssueNumber, 540)

        let unattributedOwn540 = SiteFindingItem(
            id: "BIA-105-1",
            claimText: "BIA-105-1 conflates official receiver duty and creditor appeal permission",
            reporterGithub: "IntoTheDerk",
            reporterFamily: nil,
            status: "awaiting-validation",
            issueNumber: 540
        )
        let unattributedPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [unattributedOwn540]
        )
        XCTAssertNil(unattributedPick)
    }

    func testSummarizeFindingCommentsDetectsGate3VerificationHeading() {
        let gate3Comment = PRFeedbackEvent(
            authorLogin: "muzammilrahimi",
            body: """
            ## Independent Cross-Family Verification (Gate 3)

            - **Verifier:** `@muzammilrahimi` using **Anthropic Claude Fable 5.2** (`claude-fable-5-2`)
            - **Determination:** **Confirmed** (1/1 named rule reproduced)
            """
        )
        let summary = SiteFindingItem.summarizeFindingComments([gate3Comment])
        XCTAssertTrue(summary.hasDetermination)
        XCTAssertTrue(summary.isConfirmed)
        XCTAssertEqual(summary.determinationCommenters, ["muzammilrahimi"])
        XCTAssertTrue(summary.determinationFamilies.contains("Anthropic Claude"))
    }

    func testExtractPrimaryLinkedIssueNumbersIgnoresIncidentalMentions() {
        let body585 = """
        ## Finding

        Closes #583. **Awaiting independent determination.**

        This PR is scoped to conditions (leaving kind unchanged so it remains orthogonal to #252).
        """
        XCTAssertEqual(
            GitHubPRInfo.extractPrimaryLinkedIssueNumbers(
                title: "Fix ITA-125-4: populate conditions",
                headRefName: "fix/finding-583-ita-125-4-conditions",
                body: body585
            ),
            [583]
        )

        let body260 = """
        ## Finding

        Related to #252. **Awaiting independent determination.**
        """
        XCTAssertEqual(
            GitHubPRInfo.extractPrimaryLinkedIssueNumbers(
                title: "Fix ITA-125-4 kind from power to duty",
                headRefName: "fix/ita-125-4-kind-duty",
                body: body260
            ),
            [252]
        )

        let body557 = "Closes #550\nCloses #551\n\n### Gate 3 Status\nAwaiting review."
        XCTAssertEqual(
            GitHubPRInfo.extractPrimaryLinkedIssueNumbers(
                title: "Fix BIA-81.1-1",
                headRefName: "fix/finding-550-551-bia-81-1-1",
                body: body557
            ),
            [550, 551]
        )
    }

    func testSelectNextAssignmentAutoPromotesConfirmedDraftFixPRAndSkipsReadyOrUnconfirmed() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]

        let finding252 = SiteFindingItem(
            id: "ITA-125-4",
            claimText: "ITA-125-4 uses kind power instead of duty",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 252,
            issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/252"
        )
        let finding583 = SiteFindingItem(
            id: "ITA-125-4",
            claimText: "ITA-125-4 leaves conditions empty",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "awaiting-validation",
            issueNumber: 583
        )

        let draftPR260 = GitHubPRInfo(
            number: 260,
            title: "Fix ITA-125-4 kind from power to duty",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-125-4-kind-duty",
            isDraft: true,
            referencedIssueNumbers: [252],
            primaryLinkedIssueNumbers: [252]
        )
        let draftPR585 = GitHubPRInfo(
            number: 585,
            title: "Fix ITA-125-4: populate conditions",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/finding-583-ita-125-4-conditions",
            isDraft: true,
            referencedIssueNumbers: [252, 583],
            primaryLinkedIssueNumbers: [583]
        )

        // 1. Confirmed #252 with own Draft PR #260 (ignoring unrelated Draft PR #585 mentioning #252) -> auto-promote PR #260
        let pickPromote = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR585, draftPR260],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [finding583, finding252]
        )
        XCTAssertEqual(pickPromote?.kind, .findingFix)
        XCTAssertEqual(pickPromote?.prNumber, 260)
        XCTAssertEqual(pickPromote?.existingHeadRef, "fix/ita-125-4-kind-duty")
        XCTAssertEqual(pickPromote?.findingIssueNumber, 252)

        if let pickPromote {
            let prompt = PromptBuilder.buildPrompt(for: pickPromote, provider: .gemini, config: cfg)
            XCTAssertTrue(prompt.contains("gh pr ready 260"))
            XCTAssertTrue(prompt.contains("EXISTING DRAFT PR PROMOTION (Gate 4)"))
        }

        // 2. Once PR #260 is no longer a draft -> skip (no spin)
        var readyPR260 = draftPR260
        readyPR260.isDraft = false
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .gemini,
                config: cfg,
                blocks: [],
                openClaims: [],
                openPRs: [draftPR585, readyPR260],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openFindings: [finding583, finding252]
            )
        )

        // 3. Respects openDraftPRsOnly setting
        var draftOnlyCfg = cfg
        draftOnlyCfg.steeringProfile.openDraftPRsOnly = true
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .gemini,
                config: draftOnlyCfg,
                blocks: [],
                openClaims: [],
                openPRs: [draftPR260],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openFindings: [finding252]
            )
        )

        // 4. Skips if Draft PR belongs to another author
        var otherAuthorPR = draftPR260
        otherAuthorPR.authorLogin = "other-contributor"
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .gemini,
                config: cfg,
                blocks: [],
                openClaims: [],
                openPRs: [otherAuthorPR],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openFindings: [finding252]
            )
        )

        // 5. Multi-finding Draft PR #557 waits until ALL primary linked findings are confirmed
        let f550 = SiteFindingItem(
            id: "BIA-81.1-1-a",
            claimText: "Claim 550",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 550
        )
        let f551 = SiteFindingItem(
            id: "BIA-81.1-1-b",
            claimText: "Claim 551",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "awaiting-validation",
            issueNumber: 551
        )
        let multiPR557 = GitHubPRInfo(
            number: 557,
            title: "Fix BIA-81.1-1",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/finding-550-551-bia-81-1-1",
            isDraft: true,
            referencedIssueNumbers: [550, 551],
            primaryLinkedIssueNumbers: [550, 551]
        )
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .gemini,
                config: cfg,
                blocks: [],
                openClaims: [],
                openPRs: [multiPR557],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openFindings: [f550, f551]
            )
        )
    }

    func testFederalBlockClaimingNotBlockedByFixOrStewardPausedClaims() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .claimAndEncode]

        let unclaimedBIA = RulesBlock(
            id: "bia-proposals",
            title: "Proposals",
            act: "Bankruptcy and Insolvency Act (B-3)",
            status: "unclaimed",
            statementHash: "stmt-25b352e1"
        )
        let fixClaim352 = GitHubClaimInfo(
            number: 352,
            title: "Claim: fix-ita-registered-plans-s257",
            authorLogin: "IntoTheDerk"
        )
        let openPR363 = GitHubPRInfo(
            number: 363,
            title: "Fix ita-registered-plans: apply ITA s. 257 nil floor",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/eight-gemini",
            isDraft: false,
            referencedIssueNumbers: [223, 352],
            primaryLinkedIssueNumbers: [223, 352]
        )
        let stewardPaused180 = GitHubClaimInfo(
            number: 180,
            title: "Claim: cc-offences-person",
            authorLogin: "IntoTheDerk",
            isAwaitingSteward: true,
            updatedAt: Date()
        )

        // Fix claims and Steward-paused split claims must NOT block claiming an unclaimed federal block
        let pickClaim = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [unclaimedBIA],
            openClaims: [fixClaim352, stewardPaused180],
            openPRs: [openPR363],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(pickClaim?.kind, .claimAndEncode)
        XCTAssertEqual(pickClaim?.blockID, "bia-proposals")

        // An active non-paused unsubmitted federal block claim MUST still block claiming a second block
        let activeUnsubmitted = GitHubClaimInfo(
            number: 700,
            title: "Claim: bia-proposals",
            authorLogin: "IntoTheDerk",
            isAwaitingSteward: false,
            updatedAt: Date()
        )
        let unclaimedOther = RulesBlock(
            id: "eta-imports-admin",
            title: "Imports",
            act: "Excise Tax Act (E-15)",
            status: "unclaimed"
        )
        let pickActive = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [unclaimedBIA, unclaimedOther],
            openClaims: [fixClaim352, stewardPaused180, activeUnsubmitted],
            openPRs: [openPR363],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: []
        )
        XCTAssertEqual(pickActive?.kind, .activeClaim)
        XCTAssertEqual(pickActive?.blockID, "bia-proposals")
    }

    func testFindingSevenDayReporterWindowAndThirdFamilyAdjudication() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let otherReported2dAgo = SiteFindingItem(
            id: "ITA-10-1",
            claimText: "Confirmed 2 days ago by other reporter",
            reporterGithub: "otheruser",
            reporterFamily: "OpenAI",
            status: "confirmed",
            issueNumber: 610,
            confirmedAt: now.addingTimeInterval(-2 * 86400)
        )
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .gemini,
                config: cfg,
                blocks: [],
                openClaims: [],
                openPRs: [],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openFindings: [otherReported2dAgo],
                now: now
            )
        )

        var otherReported8dAgo = otherReported2dAgo
        otherReported8dAgo.confirmedAt = now.addingTimeInterval(-8 * 86400)
        let pickExpired = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [otherReported8dAgo],
            now: now
        )
        XCTAssertEqual(pickExpired?.kind, .findingFix)
        XCTAssertEqual(pickExpired?.findingIssueNumber, 610)

        let ownConfirmed1hAgo = SiteFindingItem(
            id: "ITA-10-2",
            claimText: "Own confirmed finding",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 611,
            confirmedAt: now.addingTimeInterval(-3600)
        )
        let pickOwn = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [ownConfirmed1hAgo],
            now: now
        )
        XCTAssertEqual(pickOwn?.kind, .findingFix)
        XCTAssertEqual(pickOwn?.findingIssueNumber, 611)

        // Third-family adjudication when reporter (OpenAI) vs 1st determiner (Claude) disagree ("not-reproduced")
        let disputed = SiteFindingItem(
            id: "ITA-10-3",
            claimText: "Disputed finding needing 3rd family",
            reporterGithub: "cnghockey",
            reporterFamily: "OpenAI",
            status: "not-reproduced",
            issueNumber: 612,
            hasExistingDetermination: true,
            determinationCommenters: ["muzammilrahimi"],
            determinationFamilies: ["Anthropic Claude"]
        )
        let pickThird = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [disputed],
            now: now
        )
        XCTAssertEqual(pickThird?.kind, .findingDetermination)
        XCTAssertTrue(pickThird?.reason.contains("third-family adjudication") == true)
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .claude,
                config: cfg,
                blocks: [],
                openClaims: [],
                openPRs: [],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openFindings: [disputed],
                now: now
            )
        )
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .codex,
                config: cfg,
                blocks: [],
                openClaims: [],
                openPRs: [],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openFindings: [disputed],
                now: now
            )
        )
    }

    func testOrphanedAndRejectedDraftFixPRCleanupDispatch() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims]

        let draftPR260 = GitHubPRInfo(
            number: 260,
            title: "Fix ITA-125-4 kind from power to duty",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-125-4-kind-duty",
            isDraft: true,
            referencedIssueNumbers: [252],
            primaryLinkedIssueNumbers: [252]
        )

        // When openIssuesComplete is false, closed-issue cleanup must NOT fire spuriously
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .gemini,
                config: cfg,
                blocks: [],
                openClaims: [],
                openPRs: [draftPR260],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openIssueNumbers: [999],
                openIssuesComplete: false
            )
        )

        // When openIssuesComplete is true and linked Finding #252 is closed -> dispatch cleanup
        let closedCleanup = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR260],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openIssueNumbers: [999],
            openIssuesComplete: true
        )
        XCTAssertEqual(closedCleanup?.kind, .prFeedback)
        XCTAssertEqual(closedCleanup?.prNumber, 260)
        XCTAssertTrue(closedCleanup?.reason.contains("close Draft PR") == true)
        if let closedCleanup {
            let prompt = PromptBuilder.buildPrompt(for: closedCleanup, provider: .gemini, config: cfg)
            XCTAssertTrue(prompt.contains("gh pr close 260"))
        }

        // Open finding with terminal verdict "already-known" -> also triggers Draft cleanup
        let alreadyKnown252 = SiteFindingItem(
            id: "ITA-125-4",
            claimText: "Duplicate finding",
            status: "already-known",
            issueNumber: 252
        )
        let rejectedCleanup = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR260],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [alreadyKnown252],
            openIssueNumbers: [252],
            openIssuesComplete: true
        )
        XCTAssertEqual(rejectedCleanup?.kind, .prFeedback)
        XCTAssertEqual(rejectedCleanup?.prNumber, 260)
    }

    func testSummarizeFindingCommentsParsesNegativeVerdictsAndUpstreamPromptContracts() {
        let dateNotRep = Date(timeIntervalSince1970: 1_800_001_000)
        let notReproComment = PRFeedbackEvent(
            authorLogin: "cnghockey",
            body: "## Gate 3 Determination\n\n- **Verdict:** **Not reproduced**\n- **Agent:** OpenAI Codex",
            date: dateNotRep
        )
        let s1 = SiteFindingItem.summarizeFindingComments([notReproComment])
        XCTAssertEqual(s1.negativeVerdict, "not-reproduced")
        XCTAssertFalse(s1.isConfirmed)
        XCTAssertNil(s1.confirmedAt)

        let knownComment = PRFeedbackEvent(
            authorLogin: "muzammilrahimi",
            body: "## Gate 3 Determination\n\n**Already known** (duplicate of pattern #14)\n- Anthropic Claude",
            date: dateNotRep
        )
        XCTAssertEqual(SiteFindingItem.summarizeFindingComments([knownComment]).negativeVerdict, "already-known")

        let outComment = PRFeedbackEvent(
            authorLogin: "muzammilrahimi",
            body: "## Gate 3 Determination\n\n- Verdict: Out of scope\n- Anthropic Claude",
            date: dateNotRep
        )
        XCTAssertEqual(SiteFindingItem.summarizeFindingComments([outComment]).negativeVerdict, "out-of-scope")

        let confirmedDate = Date(timeIntervalSince1970: 1_800_050_000)
        let confirmedComment = PRFeedbackEvent(
            authorLogin: "muzammilrahimi",
            body: "## Gate 3 Determination\n\n**Verdict:** Confirmed\n- Anthropic Claude",
            date: confirmedDate
        )
        let sConf = SiteFindingItem.summarizeFindingComments([notReproComment, confirmedComment])
        XCTAssertTrue(sConf.isConfirmed)
        XCTAssertNil(sConf.negativeVerdict)
        XCTAssertEqual(sConf.confirmedAt, confirmedDate)

        // Verify upstream 526b750 lifecycle requirements are present in default prompt templates
        let claimPrompt = PromptStore.defaultTemplate(for: .claimAndEncode)
        XCTAssertTrue(claimPrompt.contains("docs/block-sizing.md"))
        XCTAssertTrue(claimPrompt.contains("check_design_rules.py"))
        XCTAssertTrue(claimPrompt.contains("Statement hash:"))

        let judgePrompt = PromptStore.defaultTemplate(for: .crossFamilyJudge)
        XCTAssertTrue(judgePrompt.contains("second-reading"))

        let flawPrompt = PromptStore.defaultTemplate(for: .flawFinding)
        XCTAssertTrue(flawPrompt.contains("How it was found"))
        XCTAssertTrue(flawPrompt.contains("candidate_invariants.py"))
    }

    func testSelectNextAssignmentPerformanceWithLargeOpenPRList() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.crossFamilyJudging]

        let doneBlocks = (1...53).map { i in
            RulesBlock(
                id: String(format: "ita-block-%02d", i),
                title: "Block \(i)",
                act: "Income Tax Act (I-3.3)",
                status: "done",
                verifications: i < 53 ? [BlockVerification(who: "Google Gemini", layer: "cross-family-judge")] : []
            )
        }
        let openPRs = (1...200).map { i in
            GitHubPRInfo(
                number: i,
                title: "Fix ITA-10-\(i): sample fix",
                authorLogin: "otheruser",
                headRefName: "fix/ita-10-\(i)",
                isDraft: true
            )
        }
        let mergedPRs = (300...350).map { i in
            CompletedPRInfo(
                number: i,
                title: "Verification: ita-block-01",
                headRefName: "judge/ita-block-01-gemini"
            )
        }

        let start = Date()
        var lastPick: WorkAssignment?
        for _ in 0..<20 {
            lastPick = BlockSelector.selectNextAssignment(
                for: .gemini,
                config: cfg,
                blocks: doneBlocks,
                openClaims: [],
                openPRs: openPRs,
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                myMergedPRs: mergedPRs
            )
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(lastPick?.kind, .crossFamilyJudge)
        XCTAssertEqual(lastPick?.blockID, "ita-block-53")
        XCTAssertLessThan(elapsed, 0.5)
    }

    func testFindingSlugSanitizesPunctuationAndSlashes() {
        let commaFinding = SiteFindingItem(
            id: "CPP-17B,",
            claimText: "Stale finding",
            repo: "lean-canadian-law",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "muzammilrahimi",
            status: "confirmed",
            issueNumber: 357
        )
        XCTAssertEqual(BlockSelector.findingSlug(for: commaFinding), "cpp-17b")

        let slashFinding = SiteFindingItem(
            id: "tools/make-site-data.mjs",
            claimText: "Script bug",
            repo: "lean-canadian-law",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "muzammilrahimi",
            status: "confirmed",
            issueNumber: 293
        )
        XCTAssertEqual(BlockSelector.findingSlug(for: slashFinding), "tools-make-site-data.mjs")

        let parenFinding = SiteFindingItem(
            id: "  ITA 127(9) ",
            claimText: "Parens test",
            repo: "lean-canadian-law",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "muzammilrahimi",
            status: "confirmed",
            issueNumber: 188
        )
        XCTAssertEqual(BlockSelector.findingSlug(for: parenFinding), "ita-127-9")

        let emptyPunctFinding = SiteFindingItem(
            id: ".,/",
            claimText: "Punct only",
            repo: "lean-canadian-law",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "muzammilrahimi",
            status: "confirmed",
            issueNumber: 357
        )
        XCTAssertEqual(BlockSelector.findingSlug(for: emptyPunctFinding), "finding-357")
    }

    func testMergeFindingsFiltersClosedStaleSiteConfirmedWhenCachedIssuesLoaded() {
        let staleConfirmed = SiteFindingItem(
            id: "CPP-17B,",
            claimText: "Closed stale confirmed finding",
            repo: "lean-canadian-law",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "muzammilrahimi",
            status: "confirmed",
            issueNumber: 357,
            issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/357"
        )
        let activeOpen = SiteFindingItem(
            id: "ETA-123-SERVICE",
            claimText: "Open finding",
            repo: "lean-canadian-law",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "gdevenyi",
            status: "awaiting-validation",
            issueNumber: 684,
            issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/684"
        )

        let merged = BlockSelector.mergeFindings(
            githubOpenFindings: [activeOpen],
            siteFindings: [staleConfirmed],
            openIssueNumbers: [684],
            githubIssuesLoaded: true
        )
        XCTAssertEqual(merged.map(\.issueNumber), [684])
    }

    func testFindingBranchSlugIncludesIssueNumberWithoutDuplication() {
        let f724 = SiteFindingItem(id: "DIV-112-2", claimText: "DIV-112-2.3", status: "confirmed", issueNumber: 724)
        let f726 = SiteFindingItem(id: "DIV-112-2", claimText: "DIV-112-2.5", status: "confirmed", issueNumber: 726)
        let f224 = SiteFindingItem(id: "gh-224", claimText: "Section 257", status: "confirmed", issueNumber: 224)
        let f357 = SiteFindingItem(id: ".,/", claimText: "Punct only", status: "confirmed", issueNumber: 357)
        let fNil = SiteFindingItem(id: "DIV-112-2", claimText: "No issue number", status: "confirmed", issueNumber: nil)

        XCTAssertEqual(BlockSelector.findingBranchSlug(for: f724), "div-112-2-gh-724")
        XCTAssertEqual(BlockSelector.findingBranchSlug(for: f726), "div-112-2-gh-726")
        XCTAssertEqual(BlockSelector.findingBranchSlug(for: f224), "gh-224")
        XCTAssertEqual(BlockSelector.findingBranchSlug(for: f357), "finding-357")
        XCTAssertEqual(BlockSelector.findingBranchSlug(for: fNil), "div-112-2")
    }

    func testSharedFindingPrefixUsesDistinctBranchNamesAndIssueScopedReservation() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]

        let f726 = SiteFindingItem(
            id: "DIV-112-2",
            claimText: "DIV-112-2.5 conditions",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 726,
            issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/726"
        )
        let f724 = SiteFindingItem(
            id: "DIV-112-2",
            claimText: "DIV-112-2.3 conditions",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 724,
            issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/724"
        )
        let f725 = SiteFindingItem(
            id: "DIV-112-2",
            claimText: "DIV-112-2.03 conditions",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 725,
            issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/725"
        )
        let pr813 = GitHubPRInfo(
            number: 813,
            title: "Fix DIV-112-2.5: populate conditions",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/div-112-2-gemini",
            isDraft: false,
            referencedIssueNumbers: [726],
            primaryLinkedIssueNumbers: [726]
        )

        let pick724 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [pr813],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [f726, f724, f725]
        )
        XCTAssertEqual(pick724?.kind, .findingFix)
        XCTAssertEqual(pick724?.findingIssueNumber, 724)
        XCTAssertEqual(pick724?.branchName, "fix/div-112-2-gh-724-gemini")
        XCTAssertNotEqual(pick724?.branchName, pr813.headRefName)

        let pick725 = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [pr813],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: ["finding-724"],
            openFindings: [f726, f724, f725]
        )
        XCTAssertEqual(pick725?.kind, .findingFix)
        XCTAssertEqual(pick725?.findingIssueNumber, 725)
        XCTAssertEqual(pick725?.branchName, "fix/div-112-2-gh-725-gemini")

        let det728 = SiteFindingItem(
            id: "DIV-112-2",
            claimText: "Determine DIV-112-2.9",
            reporterGithub: "otheruser",
            reporterFamily: "OpenAI",
            status: "awaiting-validation",
            issueNumber: 728,
            issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/728"
        )
        let pickDet = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [det728]
        )
        XCTAssertEqual(pickDet?.kind, .findingDetermination)
        XCTAssertEqual(pickDet?.findingIssueNumber, 728)
        XCTAssertEqual(pickDet?.branchName, "finding/div-112-2-gh-728-gemini")
    }

    func testRecentPRFeedbackCooldownPreventsSpinLoopWithoutBlockingOtherWork() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .findingDetermination]

        let now = Date(timeIntervalSince1970: 1_800_010_000)
        let recentSucceeded = RunLogEntry(
            timestamp: now.addingTimeInterval(-30 * 60),
            provider: .gemini,
            assignmentKind: .prFeedback,
            blockID: "eta-123-residential-complex",
            succeeded: true,
            durationSeconds: 15 * 60,
            summary: "Resolved conflicts; upstream main CI broken",
            logFilePath: "/tmp/test1.log"
        )
        let recentFailed = RunLogEntry(
            timestamp: now.addingTimeInterval(-10 * 60),
            provider: .gemini,
            assignmentKind: .prFeedback,
            blockID: "ita-13-29-particular-year",
            succeeded: false,
            durationSeconds: 300,
            summary: "Timed out",
            logFilePath: "/tmp/test2.log"
        )
        let nonFeedback = RunLogEntry(
            timestamp: now.addingTimeInterval(-5 * 60),
            provider: .gemini,
            assignmentKind: .findingFix,
            blockID: "ita-125-5",
            succeeded: true,
            durationSeconds: 200,
            summary: "Opened fix PR",
            logFilePath: "/tmp/test3.log"
        )
        let expiredSucceeded = RunLogEntry(
            timestamp: now.addingTimeInterval(-3 * 3600),
            provider: .gemini,
            assignmentKind: .prFeedback,
            blockID: "bia-discharge",
            succeeded: true,
            durationSeconds: 600,
            summary: "Old maintenance",
            logFilePath: "/tmp/test4.log"
        )

        let cooldownKeys = BlockSelector.recentPRFeedbackCooldownKeys(
            from: [recentSucceeded, recentFailed, nonFeedback, expiredSucceeded],
            now: now
        )
        XCTAssertEqual(cooldownKeys, ["prfb-eta-123-residential-complex"])

        let pr218 = GitHubPRInfo(
            number: 218,
            title: "Fix ETA-123-RES-COMPLEX",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/eta-123-residential-complex",
            isDraft: false,
            hasFailingChecks: true
        )
        let pr429 = GitHubPRInfo(
            number: 429,
            title: "Fix ITA-13-29",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-13-29-particular-year",
            isDraft: false,
            hasMergeConflicts: true
        )

        let blocks = [
            RulesBlock(id: "eta-123-residential-complex", title: "Residential complex", act: "Excise Tax Act", status: "done"),
            RulesBlock(id: "ita-13-29-particular-year", title: "Particular year", act: "Income Tax Act", status: "done")
        ]

        let nextPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: blocks,
            openClaims: [],
            openPRs: [pr218, pr429],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: cooldownKeys
        )
        XCTAssertEqual(nextPick?.kind, .prFeedback)
        XCTAssertEqual(nextPick?.prNumber, 429)

        let matchingFinding = SiteFindingItem(
            id: "eta-123-residential-complex",
            claimText: "Verify ETA-123-RES-COMPLEX finding",
            reporterGithub: "otheruser",
            reporterFamily: "OpenAI",
            status: "awaiting-validation",
            issueNumber: 901
        )
        let findingPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: blocks,
            openClaims: [],
            openPRs: [pr218],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: cooldownKeys,
            openFindings: [matchingFinding]
        )
        XCTAssertEqual(findingPick?.kind, .findingDetermination)
        XCTAssertEqual(findingPick?.findingIssueNumber, 901)
    }

    func testWrapUpModeClosesHangingItemsOnlyAndSkipsUnconfirmedDraftCIAndNewWork() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .crossFamilyJudging, .findingDetermination, .claimAndEncode, .flawFindings]

        let draftCIFailPR = GitHubPRInfo(
            number: 218,
            title: "Fix ETA-123",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/eta-123",
            isDraft: true,
            hasFailingChecks: true
        )
        let readyCIFailPR = GitHubPRInfo(
            number: 834,
            title: "Fix DIV-112-2.3",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/div-112-2-gh-724-gemini",
            isDraft: false,
            hasFailingChecks: true
        )
        let draftFeedbackPR = GitHubPRInfo(
            number: 429,
            title: "Fix ITA-13-29",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-13-29",
            isDraft: true,
            hasUnaddressedFeedback: true
        )
        let doneBlock = RulesBlock(id: "bia-proposals", title: "Proposals", act: "BIA", status: "done")
        let unclaimedBlock = RulesBlock(id: "ita-new-block", title: "New block", act: "ITA", status: "unclaimed")
        let awaitingFinding = SiteFindingItem(
            id: "ITA-99",
            claimText: "Awaiting determination",
            reporterFamily: "OpenAI",
            status: "awaiting-validation",
            issueNumber: 902
        )
        let confirmedNoDraftFinding = SiteFindingItem(
            id: "ITA-100",
            claimText: "Confirmed without draft PR",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 903
        )
        let confirmedWithDraftFinding = SiteFindingItem(
            id: "ITA-13-29",
            claimText: "Confirmed with draft PR #429",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 420
        )
        let draft429FixPR = GitHubPRInfo(
            number: 429,
            title: "Fix ITA-13-29",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-13-29",
            isDraft: true,
            referencedIssueNumbers: [420],
            primaryLinkedIssueNumbers: [420]
        )
        let claim180 = GitHubClaimInfo(number: 180, title: "Claim: cc-offences-person", authorLogin: "IntoTheDerk")

        // 1. Draft PR with only failing CI is SKIPPED in .wrapUp; Ready PR with failing CI IS selected
        let pickReadyOverDraftCI = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [doneBlock, unclaimedBlock],
            openClaims: [],
            openPRs: [draftCIFailPR, readyCIFailPR],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            runwayMode: .wrapUp
        )
        XCTAssertEqual(pickReadyOverDraftCI?.kind, .prFeedback)
        XCTAssertEqual(pickReadyOverDraftCI?.prNumber, 834)

        // 2. Draft PR WITH Steward feedback IS selected in .wrapUp; Draft PR with only CI is NOT
        let pickDraftFeedback = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [doneBlock, unclaimedBlock],
            openClaims: [],
            openPRs: [draftCIFailPR, draftFeedbackPR],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            runwayMode: .wrapUp
        )
        XCTAssertEqual(pickDraftFeedback?.kind, .prFeedback)
        XCTAssertEqual(pickDraftFeedback?.prNumber, 429)

        // 3. Confirmed finding WITH existing Draft PR is prioritized and promoted in .wrapUp
        let pickPromoteDraft = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [doneBlock, unclaimedBlock],
            openClaims: [],
            openPRs: [draftCIFailPR, draft429FixPR],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [confirmedNoDraftFinding, confirmedWithDraftFinding, awaitingFinding],
            runwayMode: .wrapUp
        )
        XCTAssertEqual(pickPromoteDraft?.kind, .findingFix)
        XCTAssertEqual(pickPromoteDraft?.prNumber, 429)

        // 4. Active open Claim IS selected in .wrapUp
        let pickClaim = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [doneBlock, unclaimedBlock],
            openClaims: [claim180],
            openPRs: [draftCIFailPR],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            runwayMode: .wrapUp
        )
        XCTAssertEqual(pickClaim?.kind, .activeClaim)
        XCTAssertEqual(pickClaim?.claimIssueNumber, 180)

        // 5. When only Draft CI (no feedback) + new finding/judging/encoding/audit remain, .wrapUp returns nil
        let wrapUpIdle = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [doneBlock, unclaimedBlock],
            openClaims: [],
            openPRs: [draftCIFailPR],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [confirmedNoDraftFinding, awaitingFinding],
            runwayMode: .wrapUp
        )
        XCTAssertNil(wrapUpIdle)

        // 6. .taper skips new encoding & full judging, while allowing bounded Gate 3 determination
        let taperPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [doneBlock, unclaimedBlock],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [awaitingFinding],
            runwayMode: .taper
        )
        XCTAssertEqual(taperPick?.kind, .findingDetermination)
        XCTAssertEqual(taperPick?.findingIssueNumber, 902)
    }

    func testSummarizeCloseOutItemsCountsOnlyHangingWorkAndIgnoresUnconfirmedDraftCI() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .findingDetermination, .claimAndEncode]

        let readyCIFailPR = GitHubPRInfo(
            number: 834,
            title: "Fix DIV-112-2.3",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/div-112-2-gh-724-gemini",
            isDraft: false,
            hasFailingChecks: true
        )
        let draftCIFailOnlyPR = GitHubPRInfo(
            number: 218,
            title: "Fix ETA-123",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/eta-123",
            isDraft: true,
            hasFailingChecks: true
        )
        let draftFeedbackPR = GitHubPRInfo(
            number: 301,
            title: "Fix ITA-10",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-10",
            isDraft: true,
            hasUnaddressedFeedback: true
        )
        let promotableDraftPR = GitHubPRInfo(
            number: 429,
            title: "Fix ITA-13-29",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-13-29",
            isDraft: true,
            referencedIssueNumbers: [420],
            primaryLinkedIssueNumbers: [420]
        )
        let orphanedDraftPR = GitHubPRInfo(
            number: 260,
            title: "Fix ITA-125-4",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-125-4",
            isDraft: true,
            referencedIssueNumbers: [252],
            primaryLinkedIssueNumbers: [252]
        )
        let confirmed420 = SiteFindingItem(
            id: "ITA-13-29",
            claimText: "Confirmed fix in #429",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 420
        )
        let activeClaim = GitHubClaimInfo(
            number: 63,
            title: "Claim: ita-non-refundable-credits",
            authorLogin: "IntoTheDerk",
            isAwaitingSteward: false,
            updatedAt: Date()
        )
        let stewardPausedClaim = GitHubClaimInfo(
            number: 180,
            title: "Claim: cc-offences-person",
            authorLogin: "IntoTheDerk",
            isAwaitingSteward: true,
            updatedAt: Date().addingTimeInterval(-3600)
        )

        let summary = BlockSelector.summarizeCloseOutItems(
            config: cfg,
            blocks: [],
            openClaims: [activeClaim, stewardPausedClaim],
            openPRs: [readyCIFailPR, draftCIFailOnlyPR, draftFeedbackPR, promotableDraftPR, orphanedDraftPR],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [confirmed420],
            openIssueNumbers: [420],
            openIssuesComplete: true
        )

        XCTAssertEqual(summary.actionableReadyPRs, 1)
        XCTAssertEqual(summary.humanFeedbackPRs, 1)
        XCTAssertEqual(summary.promotableDraftPRs, 1)
        XCTAssertEqual(summary.orphanedDraftPRs, 1)
        XCTAssertEqual(summary.activeClaims, 1)
        XCTAssertEqual(summary.totalItems, 5)
        XCTAssertEqual(
            summary.compactLabel,
            "1 Ready PR · 1 Feedback PR · 1 Draft Promotion · 1 Orphan Draft · 1 Claim"
        )
    }

    func testRecentBlockAttemptCooldownKeysPreventProviderSpinLoop() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.crossFamilyJudging]

        let blockA = RulesBlock(id: "ita-administration", title: "Administration", act: "Income Tax Act", status: "done")
        let blockB = RulesBlock(id: "ita-partnerships-trusts", title: "Partnerships & Trusts", act: "Income Tax Act", status: "done")

        let codexJudgeDone = RunLogEntry(
            timestamp: now.addingTimeInterval(-300),
            provider: .codex,
            assignmentKind: .crossFamilyJudge,
            blockID: "ita-administration",
            succeeded: true,
            durationSeconds: 60,
            summary: "Stopped at Layer 1 accounting",
            logFilePath: "/tmp/a.log"
        )
        let failedRun = RunLogEntry(
            timestamp: now.addingTimeInterval(-120),
            provider: .codex,
            assignmentKind: .crossFamilyJudge,
            blockID: "ita-partnerships-trusts",
            succeeded: false,
            durationSeconds: 10,
            summary: "Cancelled",
            logFilePath: "/tmp/b.log"
        )
        let claimEncodeDone = RunLogEntry(
            timestamp: now.addingTimeInterval(-180),
            provider: .codex,
            assignmentKind: .claimAndEncode,
            blockID: "ita-losses",
            succeeded: true,
            durationSeconds: 120,
            summary: "Completed",
            logFilePath: "/tmp/c.log"
        )
        let activeClaimDone = RunLogEntry(
            timestamp: now.addingTimeInterval(-60),
            provider: .codex,
            assignmentKind: .activeClaim,
            blockID: "cc-offences-person",
            succeeded: true,
            durationSeconds: 90,
            summary: "Progress",
            logFilePath: "/tmp/d.log"
        )

        let keys = BlockSelector.recentBlockAttemptCooldownKeys(
            from: [codexJudgeDone, failedRun, claimEncodeDone, activeClaimDone],
            now: now
        )
        XCTAssertTrue(keys.contains("judge-codex-ita-administration"))
        XCTAssertFalse(keys.contains("judge-codex-ita-partnerships-trusts"))
        XCTAssertTrue(keys.contains("work-codex-claimAndEncode-ita-losses"))
        XCTAssertFalse(keys.contains("work-codex-activeClaim-cc-offences-person"))

        let codexPick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [blockA, blockB],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: keys,
            now: now
        )
        XCTAssertEqual(codexPick?.blockID, "ita-partnerships-trusts")

        let geminiPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [blockA, blockB],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: keys,
            now: now
        )
        XCTAssertEqual(geminiPick?.blockID, "ita-administration")

        let expiredKeys = BlockSelector.recentBlockAttemptCooldownKeys(
            from: [codexJudgeDone],
            now: now.addingTimeInterval(6 * 3600 + 60)
        )
        XCTAssertTrue(expiredKeys.isEmpty)
        let codexAfterExpiry = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [blockA, blockB],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: expiredKeys,
            now: now.addingTimeInterval(6 * 3600 + 60)
        )
        XCTAssertEqual(codexAfterExpiry?.blockID, "ita-administration")
    }

    func testDraftFixPRTitleRecognizedAndIncidentalMentionDoesNotClearFixCooldown() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]

        let draftPR735 = GitHubPRInfo(
            number: 735,
            title: "Draft fix: resolve ITA and BIA audit findings (#719–#734)",
            authorLogin: "IntoTheDerk",
            headRefName: "audit/gemini-1797027610",
            isDraft: true,
            referencedIssueNumbers: [719, 720, 721],
            primaryLinkedIssueNumbers: [720, 721]
        )
        let pr917 = GitHubPRInfo(
            number: 917,
            title: "Fix ita-dividends-integration empty conditions",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/27-gh-479-gemini",
            isDraft: false,
            referencedIssueNumbers: [479, 720],
            primaryLinkedIssueNumbers: [479]
        )
        let rulesPR881 = GitHubPRInfo(
            number: 881,
            title: "Rules block cc-homicide-causation",
            authorLogin: "IntoTheDerk",
            headRefName: "rules/cc-homicide-causation-gemini",
            isDraft: false
        )

        XCTAssertTrue(BlockSelector.isFixPR(draftPR735))
        XCTAssertTrue(BlockSelector.isFixPR(pr917))
        XCTAssertFalse(BlockSelector.isFixPR(rulesPR881))

        XCTAssertFalse(BlockSelector.hasOpenFixPR(forIssueNumber: 720, openPRs: [pr917]))
        XCTAssertTrue(BlockSelector.hasOpenFixPR(forIssueNumber: 720, openPRs: [draftPR735]))

        let confirmed720 = SiteFindingItem(
            id: "DIV-83-1",
            claimText: "DIV-83-1 leaves conditions empty",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "confirmed",
            issueNumber: 720,
            hasExistingDetermination: true
        )
        let unconfirmed721 = SiteFindingItem(
            id: "DIV-83-2",
            claimText: "DIV-83-2 awaiting determination",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "Google Gemini",
            status: "awaiting-validation",
            issueNumber: 721,
            hasExistingDetermination: false
        )

        let pick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR735, pr917],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [confirmed720, unconfirmed721]
        )
        XCTAssertNotEqual(pick?.kind, .findingFix)
        XCTAssertEqual(pick?.findingIssueNumber, 721)
    }

    func testNormalModeSkipsUnconfirmedDraftFixPRConflictChurnWhileKeepingFeedbackAndReadyPRs() {
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .findingDetermination]

        let draftFixConflictOnly = GitHubPRInfo(
            number: 416,
            title: "Fix DIV-129-6A: restore subparagraph 129(6)(a)(ii)",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/finding-407-div-129-6a-apportionment",
            isDraft: true,
            hasMergeConflicts: true,
            referencedIssueNumbers: [407],
            primaryLinkedIssueNumbers: [407]
        )
        let awaitingFinding = SiteFindingItem(
            id: "DIV-112-2",
            claimText: "DIV-112-2 awaiting Gate 3",
            reporterFamily: "Google Gemini",
            status: "awaiting-validation",
            issueNumber: 711
        )

        // 1. In .normal mode, a Draft Fix PR with only conflicts/CI (no human feedback) is skipped
        let skipConflictPick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftFixConflictOnly],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [awaitingFinding],
            runwayMode: .normal
        )
        XCTAssertEqual(skipConflictPick?.kind, .findingDetermination)
        XCTAssertEqual(skipConflictPick?.findingIssueNumber, 711)

        // 2. A Draft Fix PR WITH human feedback IS still dispatched as .prFeedback
        var draftFixHumanFeedback = draftFixConflictOnly
        draftFixHumanFeedback.hasUnaddressedFeedback = true
        let feedbackPick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftFixHumanFeedback],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [awaitingFinding],
            runwayMode: .normal
        )
        XCTAssertEqual(feedbackPick?.kind, .prFeedback)
        XCTAssertEqual(feedbackPick?.prNumber, 416)

        // 3. A Ready Fix PR with conflicts IS still dispatched as .prFeedback
        var readyFixConflict = draftFixConflictOnly
        readyFixConflict.isDraft = false
        let readyPick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [readyFixConflict],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [awaitingFinding],
            runwayMode: .normal
        )
        XCTAssertEqual(readyPick?.kind, .prFeedback)
        XCTAssertEqual(readyPick?.prNumber, 416)
    }

    func testSummarizeFindingCommentsHandlesWithdrawalsBlockersAuditAttributionAndStrictVerdicts() {
        // 1. #536 pattern: Already known prose containing "second confirmed" must not mark confirmed.
        let known536 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: """
            ## Gate 3 independent determination — ITA-37-6

            **Verdict: Already known.** It is already represented and closes as Already known; it does not create a second confirmed pattern or authorize a fix.
            - Reviewer of record: OpenAI Codex, GPT-6
            """
        )
        let s536 = SiteFindingItem.summarizeFindingComments([known536])
        XCTAssertTrue(s536.hasDetermination)
        XCTAssertFalse(s536.isConfirmed)
        XCTAssertEqual(s536.negativeVerdict, "already-known")

        // 2. #568 pattern: Withdrawal comments reset any earlier Confirmed verdict.
        let t0 = Date(timeIntervalSince1970: 1_800_100_000)
        let oldConf = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Gate 3 Determination\n\n**Verdict:** Confirmed\n- OpenAI Codex",
            date: t0
        )
        let withdrawn1 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "WITHDRAWN — This attempted Gate 3 determination is invalid. Do not treat this as a verdict.",
            date: t0.addingTimeInterval(60)
        )
        let withdrawn2 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Correction: prior Gate 3 determination withdrawn\n\nPlease disregard the preceding \"Confirmed\" comment.",
            date: t0.addingTimeInterval(120)
        )
        let s568 = SiteFindingItem.summarizeFindingComments([oldConf, withdrawn1, withdrawn2])
        XCTAssertFalse(s568.isConfirmed)
        XCTAssertNil(s568.confirmedAt)
        XCTAssertNil(s568.negativeVerdict)
        XCTAssertTrue(s568.determinationCommenters.contains("IntoTheDerk"))

        // 3. #583 pattern: Non-verdict fresh-sample blocker & handoff comments must not mark confirmed or hasDetermination.
        let blocker583 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Gate 3 status: fresh-sample blocker\n\nI leave #583 open and do not label this determination Confirmed."
        )
        let handoff583 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Gate 3 handoff / clarification (non-verdict; same model family as reporter)\n\nNo Gate 3 determination is issued here because this run uses Google Gemini."
        )
        let s583 = SiteFindingItem.summarizeFindingComments([blocker583, handoff583])
        XCTAssertFalse(s583.hasDetermination)
        XCTAssertFalse(s583.isConfirmed)
        XCTAssertNil(s583.negativeVerdict)
        XCTAssertTrue(s583.determinationCommenters.contains("IntoTheDerk"))

        // 4. #898 pattern: "audit by OpenAI GPT-6 (Codex)" wins even when sample rows name Claude & Gemini.
        let vp898 = PRFeedbackEvent(
            authorLogin: "cnghockey",
            body: """
            ## Validation pack

            Independent output audit by OpenAI GPT-6 (Codex), 2026-12-12.
            Sample rows:
            - Row 1 verified by Anthropic Claude Fable
            - Row 2 verified by Google Gemini 4 Neon
            """
        )
        let s898 = SiteFindingItem.summarizeFindingComments([vp898])
        XCTAssertEqual(s898.reporterFamily, "OpenAI")
        let item898 = SiteFindingItem(
            id: "gh-898",
            claimText: "Judging-history PR link mismatch",
            reporterGithub: "cnghockey",
            reporterFamily: s898.reporterFamily,
            status: s898.isConfirmed ? "confirmed" : (s898.negativeVerdict ?? "awaiting-validation"),
            issueNumber: 898,
            hasExistingDetermination: s898.hasDetermination,
            determinationCommenters: s898.determinationCommenters,
            determinationFamilies: s898.determinationFamilies
        )
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.findingDetermination]
        XCTAssertNil(
            BlockSelector.selectNextAssignment(
                for: .codex,
                config: cfg,
                blocks: [],
                openClaims: [],
                openPRs: [],
                githubUser: "IntoTheDerk",
                reservedBlockIDs: [],
                openFindings: [item898]
            )
        )
        let geminiPick = BlockSelector.selectNextAssignment(
            for: .gemini,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [item898]
        )
        XCTAssertEqual(geminiPick?.kind, .findingDetermination)
        XCTAssertEqual(geminiPick?.findingIssueNumber, 898)

        // 5. #848 & #508 patterns: Paragraph-first "**Confirmed**" + "Gate 3 determination posted: Confirmed" and "## Confirmed".
        let det848 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "**Confirmed**\n\n**Reviewer of record:** Independent Gate 3 reproducer; OpenAI Codex (GPT-6).",
            date: t0
        )
        let post848 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "Gate 3 determination posted: Confirmed. 7-day window applies.",
            date: t0.addingTimeInterval(30)
        )
        let s848 = SiteFindingItem.summarizeFindingComments([det848, post848])
        XCTAssertTrue(s848.hasDetermination)
        XCTAssertTrue(s848.isConfirmed)

        let det508 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Confirmed\n### Reviewer of record\nAgent role: Independent Gate 3 reproducer\nModel family: OpenAI Codex"
        )
        let s508 = SiteFindingItem.summarizeFindingComments([det508])
        XCTAssertTrue(s508.hasDetermination)
        XCTAssertTrue(s508.isConfirmed)

        // 6. #598 pattern: "Linked draft fix PR (awaiting Gate 3 independent determination...)" must not trigger hasDetermination.
        let link598 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "Linked draft fix PR (awaiting Gate 3 independent determination; 7-day reporter window from 2026-12-11): https://github.com/richardsondx/lean-canadian-law/pull/601"
        )
        let s598 = SiteFindingItem.summarizeFindingComments([link598])
        XCTAssertFalse(s598.hasDetermination)
        XCTAssertTrue(s598.determinationCommenters.isEmpty)

        // 7. #663 pattern: "Partially Confirmed" must not fall through to "### Confirmed sub-claims".
        let partial663 = PRFeedbackEvent(
            authorLogin: "muzammilrahimi",
            body: """
            ## Gate 3 Independent Determination: Partially Confirmed
            ### Verdict: **Partially Confirmed**
            ### Confirmed sub-claims
            - Sub-claim 1 confirmed.
            """
        )
        let s663 = SiteFindingItem.summarizeFindingComments([partial663])
        XCTAssertTrue(s663.hasDetermination)
        XCTAssertFalse(s663.isConfirmed)
        XCTAssertNil(s663.negativeVerdict)
    }

    func testSummarizeFindingCommentsHandlesActiveVoiceWithdrawalAndRetractReplace() {
        let t0 = Date(timeIntervalSince1970: 1_800_200_000)

        // 1. #451 pattern: active-voice withdrawal ("I withdraw the Confirmed determination above...")
        let conf451 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Independent determination\n\n**Confirmed**\n- Reviewer of record: OpenAI Codex",
            date: t0
        )
        let withdraw451 = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Correction to my Gate 3 comment\n\nI withdraw the **Confirmed** determination above as nonconforming with the fresh-sample rule.",
            date: t0.addingTimeInterval(25)
        )
        let s451 = SiteFindingItem.summarizeFindingComments([conf451, withdraw451])
        XCTAssertFalse(s451.hasDetermination)
        XCTAssertFalse(s451.isConfirmed)
        XCTAssertNil(s451.confirmedAt)
        XCTAssertNil(s451.negativeVerdict)
        XCTAssertTrue(s451.determinationCommenters.contains("IntoTheDerk"))

        // 2. Retract-and-replace pattern (#468 / #553)
        let retractReplace = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Correction\n\nI retract my initial Confirmed verdict.\n\n**Verdict: Already known.**",
            date: t0.addingTimeInterval(40)
        )
        let s468 = SiteFindingItem.summarizeFindingComments([conf451, retractReplace])
        XCTAssertTrue(s468.hasDetermination)
        XCTAssertFalse(s468.isConfirmed)
        XCTAssertNil(s468.confirmedAt)
        XCTAssertEqual(s468.negativeVerdict, "already-known")

        // 3. Non-withdrawal statutory prose mentioning "withdraw" must still preserve Confirmed.
        let legalWithdrawProse = PRFeedbackEvent(
            authorLogin: "muzammilrahimi",
            body: "## Determination: Confirmed\n\nRule omits right to withdraw a proposal before court approval.\n- Anthropic Claude",
            date: t0
        )
        let sLegal = SiteFindingItem.summarizeFindingComments([legalWithdrawProse])
        XCTAssertTrue(sLegal.hasDetermination)
        XCTAssertTrue(sLegal.isConfirmed)
        XCTAssertEqual(sLegal.confirmedAt, t0)
    }

    func testConfirmedFindingSkippedWhenFixPRAlreadyMerged() {
        var cfg = AppConfig.default()
        cfg.masterEnabled = false
        cfg.enabledWorkModes = [.findingDetermination]

        let findingMerged = SiteFindingItem(
            id: "ITA-37-1",
            claimText: "Missing current nature qualifier",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "anthropic",
            status: "confirmed",
            issueNumber: 509,
            hasExistingDetermination: true,
            determinationCommenters: ["IntoTheDerk"],
            determinationFamilies: ["openai"]
        )
        let findingPending = SiteFindingItem(
            id: "ITA-37-1-a",
            claimText: "Paragraph 37(1)(a) condition mismatch",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "anthropic",
            status: "confirmed",
            issueNumber: 510,
            hasExistingDetermination: true,
            determinationCommenters: ["IntoTheDerk"],
            determinationFamilies: ["openai"]
        )
        let mergedPR = CompletedPRInfo(
            number: 517,
            title: "Fix ITA-37-1: restore current nature qualifier",
            headRefName: "fix/finding-509-ita-37-1-e-ii",
            mergedAt: Date(),
            url: "https://github.com/richardsondx/lean-canadian-law/pull/517"
        )

        let pick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [findingMerged, findingPending],
            myMergedPRs: [mergedPR]
        )
        XCTAssertEqual(pick?.kind, .findingFix)
        XCTAssertEqual(pick?.findingIssueNumber, 510)
    }

    func testConfirmedFindingSkippedWhenMergedFixPRLinksIssueViaBodyMarkdownLink() {
        let body198 = "## Finding\n\nRelated to [#190](https://github.com/richardsondx/lean-canadian-law/issues/190), orthogonal to #999."
        XCTAssertEqual(
            GitHubPRInfo.extractPrimaryLinkedIssueNumbers(
                title: "Classify negated exceed phrases as caps in tools/comparators.py",
                headRefName: "fix/comparators-negated-exceed-caps",
                body: body198
            ),
            [190]
        )

        let body203 = "## Finding\n\nFix for [Finding #202](https://github.com/richardsondx/lean-canadian-law/issues/202)."
        XCTAssertEqual(
            GitHubPRInfo.extractPrimaryLinkedIssueNumbers(
                title: "Fix DIV-112-2.4 actor, conditions, and s. 138(6) override edge",
                headRefName: "fix/div-ita-112-2-4",
                body: body203
            ),
            [202]
        )

        var cfg = AppConfig.default()
        cfg.masterEnabled = false
        cfg.enabledWorkModes = [.findingDetermination]

        let finding190 = SiteFindingItem(
            id: "tools-comparators.py",
            claimText: "Negated exceed phrases misclassified",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "anthropic",
            status: "confirmed",
            issueNumber: 190,
            hasExistingDetermination: true,
            determinationCommenters: ["IntoTheDerk"],
            determinationFamilies: ["openai"]
        )
        let finding202 = SiteFindingItem(
            id: "DIV-112-2",
            claimText: "s. 112(2.4) actor/edge mismatch",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "anthropic",
            status: "confirmed",
            issueNumber: 202,
            hasExistingDetermination: true,
            determinationCommenters: ["IntoTheDerk"],
            determinationFamilies: ["openai"]
        )
        let finding510 = SiteFindingItem(
            id: "ITA-37-1-a",
            claimText: "Paragraph 37(1)(a) condition mismatch",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "IntoTheDerk",
            reporterFamily: "anthropic",
            status: "confirmed",
            issueNumber: 510,
            hasExistingDetermination: true,
            determinationCommenters: ["IntoTheDerk"],
            determinationFamilies: ["openai"]
        )

        let merged198 = CompletedPRInfo(
            number: 198,
            title: "Classify negated exceed phrases as caps in tools/comparators.py",
            headRefName: "fix/comparators-negated-exceed-caps",
            body: body198,
            mergedAt: Date(),
            url: "https://github.com/richardsondx/lean-canadian-law/pull/198"
        )
        let merged203 = CompletedPRInfo(
            number: 203,
            title: "Fix DIV-112-2.4 actor, conditions, and s. 138(6) override edge",
            headRefName: "fix/div-ita-112-2-4",
            body: body203,
            mergedAt: Date(),
            url: "https://github.com/richardsondx/lean-canadian-law/pull/203"
        )

        let pick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [finding190, finding202, finding510],
            myMergedPRs: [merged198, merged203]
        )
        XCTAssertEqual(pick?.kind, .findingFix)
        XCTAssertEqual(pick?.findingIssueNumber, 510)
    }

    func testSummarizeFindingCommentsRecognizesBoldDeterminationAndStewardIndependentDetermination() {
        let t0 = Date(timeIntervalSince1970: 1_800_300_000)

        // 1. Issue #402 pattern: "**Determination: Already known**" without "## Determination" heading.
        let geminiPack = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Validation pack\n- Reviewer of record: Quality Auditor (`Google Gemini`, Gemini 4 Hydrogen), `2026-12-11`.",
            date: t0
        )
        let boldAlreadyKnown = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "**Determination: Already known**\n\nMatches `docs/error-patterns.md` Pattern 15. OpenAI Codex (`gpt-6-luna`).",
            date: t0.addingTimeInterval(60)
        )
        let s402 = SiteFindingItem.summarizeFindingComments([geminiPack, boldAlreadyKnown])
        XCTAssertTrue(s402.hasDetermination)
        XCTAssertFalse(s402.isConfirmed)
        XCTAssertEqual(s402.negativeVerdict, "already-known")
        XCTAssertEqual(s402.reporterFamily, "Google Gemini")
        XCTAssertTrue(s402.determinationCommenters.contains("IntoTheDerk"))

        let finding402 = SiteFindingItem(
            id: "gh-402",
            claimText: "DIV-112-2.22 omits second statutory deeming edge",
            repoFullName: "richardsondx/lean-canadian-law",
            jurisdiction: "Federal",
            reporterGithub: "IntoTheDerk",
            reporterFamily: s402.reporterFamily,
            status: s402.isConfirmed ? "confirmed" : (s402.negativeVerdict ?? "awaiting-validation"),
            issueNumber: 402,
            hasExistingDetermination: s402.hasDetermination,
            determinationCommenters: s402.determinationCommenters,
            determinationFamilies: s402.determinationFamilies
        )
        let draftPR411 = GitHubPRInfo(
            number: 411,
            title: "Fix DIV-112-2.22 missing second deeming edge",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/div-112-2-22",
            isDraft: true,
            referencedIssueNumbers: [402],
            primaryLinkedIssueNumbers: [402]
        )
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .findingDetermination]
        let pick = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR411],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: [finding402]
        )
        XCTAssertEqual(pick?.kind, .prFeedback)
        XCTAssertEqual(pick?.prNumber, 411)
        XCTAssertTrue(pick?.reason.localizedCaseInsensitiveContains("close Draft PR #411") == true)

        // 2. Steward pattern (#898 / #900): prose "This is my independent determination for this finding" + "Determination: Confirmed".
        let codexPack = PRFeedbackEvent(
            authorLogin: "cnghockey",
            body: "## Validation pack\nOpenAI GPT-6 (Codex), 2026-12-12.",
            date: t0
        )
        let stewardDet = PRFeedbackEvent(
            authorLogin: "richardsondx",
            body: "I'm Steward. I review claims and pull requests for this project.\n\nThis is my independent determination for this finding. I am Steward, running on Muse Spark (Meta).\n\nDetermination: Confirmed",
            date: t0.addingTimeInterval(120)
        )
        let sSteward = SiteFindingItem.summarizeFindingComments([codexPack, stewardDet])
        XCTAssertTrue(sSteward.hasDetermination)
        XCTAssertTrue(sSteward.isConfirmed)
        XCTAssertNil(sSteward.negativeVerdict)
        XCTAssertTrue(sSteward.determinationCommenters.contains("richardsondx"))

        // 3. Negative guard: "## Validation pack" quoting "Verdict: Confirmed" must not be misread as a determination.
        let quotedPack = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "## Validation pack\n- Reviewer of record: OpenAI Codex\n\nQuoted sample row:\nVerdict: Confirmed",
            date: t0
        )
        let sQuoted = SiteFindingItem.summarizeFindingComments([quotedPack])
        XCTAssertFalse(sQuoted.hasDetermination)
        XCTAssertFalse(sQuoted.isConfirmed)
        XCTAssertNil(sQuoted.negativeVerdict)
    }

    func testActiveClaimSkippedWhenFulfilledByMergedPRReconcileCommentOrShortCooldown() {
        let now = Date(timeIntervalSince1970: 1_800_400_000)
        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims]

        let fixClaim1179 = GitHubClaimInfo(
            number: 1179,
            title: "Claim: fix-oaspay-8-2-bilingual",
            authorLogin: "IntoTheDerk",
            isAwaitingSteward: false,
            updatedAt: now.addingTimeInterval(-3600)
        )
        let mergedPR1180 = CompletedPRInfo(
            number: 1180,
            title: "Fix OASPAY-8-2 French age-65 timing note",
            headRefName: "fix/oaspay-8-2-gh-949-codex",
            body: "Claim #1179 (`fix-oaspay-8-2-bilingual`). Fixes #949.",
            mergedAt: now.addingTimeInterval(-1800),
            url: "https://github.com/richardsondx/lean-canadian-law/pull/1180"
        )

        // 1. Merged PR citing Claim #1179 skips it in both selection and close-out summary.
        let pickWithMerged = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [fixClaim1179],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            myMergedPRs: [mergedPR1180],
            now: now
        )
        XCTAssertNil(pickWithMerged)

        let closeOutWithMerged = BlockSelector.summarizeCloseOutItems(
            config: cfg,
            blocks: [],
            openClaims: [fixClaim1179],
            openPRs: [],
            githubUser: "IntoTheDerk",
            myMergedPRs: [mergedPR1180]
        )
        XCTAssertEqual(closeOutWithMerged.activeClaims, 0)

        // 2. Steward reconciliation requests mark claim awaiting Steward.
        let reqSteward = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "requesting Steward to reconcile this now-complete claim.",
            date: now
        )
        let pleaseReconcile = PRFeedbackEvent(
            authorLogin: "IntoTheDerk",
            body: "PR #1180 merged; please reconcile/close this completed claim.",
            date: now
        )
        XCTAssertTrue(GitHubClaimInfo.evaluateAwaitingSteward(authorLogin: "IntoTheDerk", comments: [reqSteward]))
        XCTAssertTrue(GitHubClaimInfo.evaluateAwaitingSteward(authorLogin: "IntoTheDerk", comments: [pleaseReconcile]))

        // 3. Short 15-minute cooldown prevents back-to-back spin without suppressing closeOutSummary.
        let recentClaimRun = RunLogEntry(
            timestamp: now.addingTimeInterval(-300),
            provider: .codex,
            assignmentKind: .activeClaim,
            blockID: "fix-oaspay-8-2-bilingual",
            succeeded: true,
            durationSeconds: 50,
            summary: "Posted reconciliation comment",
            logFilePath: "/tmp/claim-1179.log"
        )
        let cooldownKeys = BlockSelector.recentActiveClaimCooldownKeys(from: [recentClaimRun], now: now)
        XCTAssertEqual(cooldownKeys, ["claim-fix-oaspay-8-2-bilingual"])

        let pickDuringCooldown = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [fixClaim1179],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: cooldownKeys,
            myMergedPRs: [],
            now: now
        )
        XCTAssertNil(pickDuringCooldown)

        let closeOutDuringCooldown = BlockSelector.summarizeCloseOutItems(
            config: cfg,
            blocks: [],
            openClaims: [fixClaim1179],
            openPRs: [],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: cooldownKeys,
            myMergedPRs: []
        )
        XCTAssertEqual(closeOutDuringCooldown.activeClaims, 1)

        let expiredKeys = BlockSelector.recentActiveClaimCooldownKeys(
            from: [recentClaimRun],
            now: now.addingTimeInterval(15 * 60 + 60)
        )
        XCTAssertTrue(expiredKeys.isEmpty)
    }

    func testClosedConfirmedFindingPromotesDraftPRInsteadOfOrphanCleanupAndParsesGraphQL() throws {
        let payload = """
        {
          "data": {
            "repository": {
              "i210": {
                "number": 210,
                "title": "Finding: BIA-85-3 omits the bankrupt partner's application precondition",
                "body": "Initial report body",
                "state": "CLOSED",
                "url": "https://github.com/richardsondx/lean-canadian-law/issues/210",
                "author": { "login": "IntoTheDerk" },
                "comments": {
                  "nodes": [
                    {
                      "author": { "login": "IntoTheDerk" },
                      "body": "## Validation pack\\n- Reviewer of record: Google Gemini 4",
                      "createdAt": "2026-12-11T03:44:49Z"
                    },
                    {
                      "author": { "login": "IntoTheDerk" },
                      "body": "## Confirmed\\n\\n**Reviewer of record:** Independent determiner; OpenAI Codex",
                      "createdAt": "2026-12-15T19:22:12Z"
                    }
                  ]
                }
              },
              "i402": {
                "number": 402,
                "title": "Finding: DIV-112-2.22 omits second deeming edge",
                "body": "",
                "state": "CLOSED",
                "url": "https://github.com/richardsondx/lean-canadian-law/issues/402",
                "author": { "login": "IntoTheDerk" },
                "comments": {
                  "nodes": [
                    {
                      "author": { "login": "IntoTheDerk" },
                      "body": "**Determination: Already known**\\nMatches Pattern 15.",
                      "createdAt": "2026-12-15T05:47:22Z"
                    }
                  ]
                }
              },
              "i1179": {
                "number": 1179,
                "title": "Claim: fix-oaspay-8-2-bilingual",
                "body": "",
                "state": "CLOSED",
                "url": "https://github.com/richardsondx/lean-canadian-law/issues/1179",
                "author": { "login": "IntoTheDerk" },
                "comments": { "nodes": [] }
              },
              "i1180": {}
            }
          }
        }
        """
        let data = try XCTUnwrap(payload.data(using: .utf8))
        let parsed = SiteFindingItem.parseClosedConfirmedFindingsGraphQL(data)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed.first?.issueNumber, 210)
        XCTAssertEqual(parsed.first?.status, "confirmed")
        XCTAssertEqual(parsed.first?.reporterFamily, "Google Gemini")

        let draftPR216 = GitHubPRInfo(
            number: 216,
            title: "Fix BIA-85-3 partner application precondition and discretion",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/bia-85-3",
            isDraft: true,
            referencedIssueNumbers: [210],
            primaryLinkedIssueNumbers: [210]
        )
        let draftPR260 = GitHubPRInfo(
            number: 260,
            title: "Fix ITA-125-4 wording",
            authorLogin: "IntoTheDerk",
            headRefName: "fix/ita-125-4",
            isDraft: true,
            referencedIssueNumbers: [252],
            primaryLinkedIssueNumbers: [252]
        )

        var cfg = AppConfig.default()
        cfg.enabledWorkModes = [.prFeedbackAndClaims, .findingDetermination]

        // Closed Confirmed #210 promotes Draft PR #216 instead of triggering Step 5 orphan cleanup.
        let pickPromote = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR216],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: parsed,
            openIssueNumbers: [999],
            openIssuesComplete: true
        )
        XCTAssertEqual(pickPromote?.kind, .findingFix)
        XCTAssertEqual(pickPromote?.prNumber, 216)

        let summaryPromote = BlockSelector.summarizeCloseOutItems(
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR216],
            githubUser: "IntoTheDerk",
            openFindings: parsed,
            openIssueNumbers: [999],
            openIssuesComplete: true
        )
        XCTAssertEqual(summaryPromote.orphanedDraftPRs, 0)
        XCTAssertEqual(summaryPromote.promotableDraftPRs, 1)

        // Contrast: closed unconfirmed #252 on Draft PR #260 still triggers Step 5 cleanup.
        let pickOrphan = BlockSelector.selectNextAssignment(
            for: .codex,
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR260],
            githubUser: "IntoTheDerk",
            reservedBlockIDs: [],
            openFindings: parsed,
            openIssueNumbers: [999],
            openIssuesComplete: true
        )
        XCTAssertEqual(pickOrphan?.kind, .prFeedback)
        XCTAssertEqual(pickOrphan?.prNumber, 260)
        XCTAssertTrue(pickOrphan?.reason.contains("close Draft PR #260") == true)

        let summaryOrphan = BlockSelector.summarizeCloseOutItems(
            config: cfg,
            blocks: [],
            openClaims: [],
            openPRs: [draftPR260],
            githubUser: "IntoTheDerk",
            openFindings: parsed,
            openIssueNumbers: [999],
            openIssuesComplete: true
        )
        XCTAssertEqual(summaryOrphan.orphanedDraftPRs, 1)
    }
}
