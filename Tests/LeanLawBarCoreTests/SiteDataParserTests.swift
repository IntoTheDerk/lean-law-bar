import Foundation
import LeanLawBarCore
import XCTest

final class SiteDataParserTests: XCTestCase {
    func testParseSiteDataExtractsQueueFindingsJurisdictionsAndBlocks() throws {
        let json = """
        {
          "generatedAt": "2026-12-10T17:23:08Z",
          "judgementQueue": [
            {
              "id": "pilot-cc",
              "kind": "block",
              "title": "Rules pilot slice, Criminal Code",
              "writer": "project maintainers (F6 pilot)",
              "writerFamily": null,
              "sinceDate": "2026-12-08",
              "briefUrl": "https://law.nshipyard.com/b/pilot-cc/agent.txt"
            }
          ],
          "findings": [
            {
              "id": "CC-46-2",
              "claim": {"en": "CC-46-2 carries no fault element", "fr": "FR"},
              "repo": "lean-canadian-law",
              "repoUrl": "https://github.com/richardsondx/lean-canadian-law",
              "jurisdiction": "Federal",
              "reporterGithub": "jfparent",
              "status": "awaiting-validation",
              "issueUrl": "https://github.com/richardsondx/lean-canadian-law/issues/16"
            }
          ],
          "jurisdictions": [
            {"slug": "federal", "status": "Done", "repoUrl": "https://github.com/richardsondx/lean-canadian-law", "counts": {"sections": 269084}},
            {"slug": "manitoba", "status": "Done", "repoUrl": "https://github.com/richardsondx/lean-manitoba-law"},
            {"slug": "saskatchewan", "status": "Claimed"},
            {"slug": "quebec", "status": "Skipped"},
            {"slug": "nova-scotia", "status": "Not started"}
          ],
          "blocks": [
            {
              "id": "pilot-cc",
              "title": "Rules pilot slice, Criminal Code",
              "act": "Criminal Code (C-46)",
              "status": "done",
              "statementHash": "stmt-6334193b",
              "verifications": [
                {"who": "grok-bot", "layer": "cross-family-judge", "not_checked": ["French version", "case law"]}
              ]
            }
          ]
        }
        """

        let snapshot = try XCTUnwrap(SiteDataParser.parseSiteData(Data(json.utf8)))
        XCTAssertEqual(snapshot.generatedAt, "2026-12-10T17:23:08Z")
        XCTAssertEqual(snapshot.judgementQueue.count, 1)
        XCTAssertEqual(snapshot.judgementQueue[0].id, "pilot-cc")
        XCTAssertEqual(snapshot.findings.count, 1)
        XCTAssertEqual(snapshot.findings[0].issueNumber, 16)
        XCTAssertEqual(snapshot.findings[0].repoFullName, "richardsondx/lean-canadian-law")
        XCTAssertEqual(SiteDataParser.jurisdictionStatus(fromSiteStatus: "Done", slug: "federal"), .rulesActive)
        XCTAssertEqual(SiteDataParser.jurisdictionStatus(fromSiteStatus: "Done", slug: "manitoba"), .structuralDone)
        XCTAssertEqual(SiteDataParser.jurisdictionStatus(fromSiteStatus: "Claimed", slug: "saskatchewan"), .claimed)
        XCTAssertEqual(SiteDataParser.jurisdictionStatus(fromSiteStatus: "Skipped", slug: "quebec"), .skipped)
        XCTAssertEqual(snapshot.blocks.first?.statementHash, "stmt-6334193b")
        XCTAssertEqual(snapshot.blocks.first?.verifications.first?.notChecked, ["French version", "case law"])
    }

    func testParseLocalJudgementQueue() {
        let json = """
        {
          "items": [
            {"id": "pilot-ita", "kind": "block", "title": "Income Tax pilot", "writerFamily": "Anthropic Claude", "since": "2026-12-08"}
          ]
        }
        """
        let items = SiteDataParser.parseLocalJudgementQueue(Data(json.utf8))
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].id, "pilot-ita")
        XCTAssertEqual(items[0].writerFamily, "Anthropic Claude")
        XCTAssertEqual(items[0].briefUrl, "https://law.nshipyard.com/b/pilot-ita/agent.txt")
    }

    func testParseSiteDataHandlesObjectClaimedByAndMissingVerificationWho() throws {
        let json = """
        {
          "generatedAt": "2026-12-11T00:55:00Z",
          "judgementQueue": [
            {"id": "ita-cca", "kind": "block", "title": "Capital Cost Allowance", "writerFamily": "Anthropic Claude"}
          ],
          "jurisdictions": [
            {"slug": "manitoba", "status": "Done", "claimedBy": {"login": "richardsondx", "avatar": "https://avatars.githubusercontent.com/u/812"}}
          ],
          "blocks": [
            {
              "id": "pilot-cc",
              "title": "Criminal Code Pilot",
              "act": "Criminal Code (C-46)",
              "status": "done",
              "verifications": [
                {"layer": "second-reading", "date": "2026-12-09"},
                {"who": "Google Gemini (Gemini 4 Hydrogen)", "layer": "second-reading", "date": "2026-12-10"}
              ]
            }
          ]
        }
        """

        let snapshot = try XCTUnwrap(SiteDataParser.parseSiteData(Data(json.utf8)))
        XCTAssertEqual(snapshot.jurisdictions.count, 1)
        XCTAssertEqual(snapshot.jurisdictions[0].claimedBy, "richardsondx")
        XCTAssertEqual(snapshot.judgementQueue.count, 1)
        XCTAssertEqual(snapshot.blocks.count, 1)
        XCTAssertEqual(snapshot.blocks[0].verifications.count, 2)
        XCTAssertEqual(snapshot.blocks[0].verifications[0].who, "")
        XCTAssertTrue(BlockSelector.hasVerification(block: snapshot.blocks[0], from: .gemini))
    }

    func testParseSiteDataSanitizesBacktickWrappedRepoSlugsAndFiltersClosedPrimaryFindings() throws {
        let json = """
        {
          "generatedAt": "2026-12-11T19:00:00Z",
          "findings": [
            {
              "id": "Eight",
              "claim": {"en": "Eight formula rules omit s. 257 floor"},
              "repo": "lean-canadian-law`",
              "repoUrl": "https://github.com/`richardsondx/lean-canadian-law`",
              "jurisdiction": "Federal",
              "reporterGithub": "IntoTheDerk",
              "status": "confirmed",
              "issueUrl": "`https://github.com/richardsondx/lean-canadian-law/issues/223`",
              "briefUrl": "`https://law.nshipyard.com/report.txt`"
            },
            {
              "id": "ETA-123-SERVICE",
              "claim": {"en": "ETA-123-SERVICE omits exclusion limb"},
              "repo": "lean-canadian-law`",
              "repoUrl": "https://github.com/`richardsondx/lean-canadian-law`",
              "jurisdiction": "Federal",
              "reporterGithub": "gdevenyi",
              "status": "awaiting-validation",
              "issueUrl": "https://github.com/richardsondx/lean-canadian-law/issues/684"
            }
          ]
        }
        """

        let snapshot = try XCTUnwrap(SiteDataParser.parseSiteData(Data(json.utf8)))
        XCTAssertEqual(snapshot.findings.count, 2)
        XCTAssertEqual(snapshot.findings[0].repo, "lean-canadian-law")
        XCTAssertEqual(snapshot.findings[0].repoFullName, "richardsondx/lean-canadian-law")
        XCTAssertEqual(snapshot.findings[0].issueNumber, 223)
        XCTAssertEqual(snapshot.findings[0].issueUrl, "https://github.com/richardsondx/lean-canadian-law/issues/223")
        XCTAssertEqual(snapshot.findings[0].briefUrl, "https://law.nshipyard.com/report.txt")

        let merged = BlockSelector.mergeFindings(
            githubOpenFindings: [],
            siteFindings: snapshot.findings,
            openIssueNumbers: [684],
            githubIssuesLoaded: true
        )
        XCTAssertEqual(merged.map(\.issueNumber), [684])
    }

    func testRepoFullNameStripsNoiseCharactersAndGitSuffix() {
        XCTAssertEqual(
            SiteDataParser.repoFullName(
                fromRepoUrl: " <`https://github.com/richardsondx/lean-canadian-law.git`> ",
                fallbackRepo: "lean-canadian-law`"
            ),
            "richardsondx/lean-canadian-law"
        )
        XCTAssertEqual(
            SiteDataParser.repoFullName(
                fromRepoUrl: nil,
                fallbackRepo: "\"'richardsondx/lean-ontario-law.git'`"
            ),
            "richardsondx/lean-ontario-law"
        )
        XCTAssertEqual(
            SiteDataParser.repoFullName(
                fromRepoUrl: "not a url",
                fallbackRepo: "`lean-canadian-law`"
            ),
            "richardsondx/lean-canadian-law"
        )
        XCTAssertEqual(
            SiteDataParser.repoFullName(fromRepoUrl: nil, fallbackRepo: "`"),
            "richardsondx/lean-canadian-law"
        )
    }
}
