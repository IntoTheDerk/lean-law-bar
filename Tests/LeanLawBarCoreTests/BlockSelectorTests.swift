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
}
