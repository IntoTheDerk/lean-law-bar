import Foundation

public enum SiteDataParser {
    private struct RawSiteData: Decodable {
        let generatedAt: String?
        let blocks: [RawSiteBlock]?
        let judgementQueue: [RawJudgementQueueItem]?
        let findings: [RawSiteFinding]?
        let jurisdictions: [RawSiteJurisdiction]?
    }

    private struct RawJudgementQueueEnvelope: Decodable {
        let items: [RawJudgementQueueItem]?
    }

    private struct RawJudgementQueueItem: Decodable {
        let id: String
        let kind: String?
        let title: String?
        let writer: String?
        let writerFamily: String?
        let sinceDate: String?
        let since: String?
        let briefUrl: String?
    }

    private struct RawSiteFinding: Decodable {
        let id: String
        let claim: RawLocalizedOrString?
        let repo: String?
        let repoUrl: String?
        let jurisdiction: String?
        let reporterGithub: String?
        let reporterFamily: String?
        let status: String?
        let issueUrl: String?
        let briefUrl: String?
    }

    private struct RawLocalizedOrString: Decodable {
        let en: String?
        let plain: String?

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let s = try? single.decode(String.self) {
                self.en = s
                self.plain = s
                return
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.en = try c.decodeIfPresent(String.self, forKey: .en)
            self.plain = nil
        }

        enum CodingKeys: String, CodingKey {
            case en
        }

        var text: String {
            en ?? plain ?? ""
        }
    }

    private struct RawSiteJurisdiction: Decodable {
        let slug: String
        let status: String?
        let repoUrl: String?
        let claimedBy: String?
        let counts: RawJurisdictionCounts?
    }

    private struct RawJurisdictionCounts: Decodable {
        let sections: Int?
    }

    private struct RawSiteBlock: Decodable {
        let id: String
        let title: String?
        let act: String?
        let status: String?
        let scope: String?
        let statementHash: String?
        let statement_hash: String?
        let holder: String?
        let dependsOn: [String]?
        let depends_on: [String]?
        let verifications: [BlockVerification]?
    }

    public static func parseSiteData(_ data: Data) -> SiteDataSnapshot? {
        let decoder = JSONDecoder()
        guard let raw = try? decoder.decode(RawSiteData.self, from: data) else {
            return nil
        }

        let queue = (raw.judgementQueue ?? []).map { item in
            JudgementQueueItem(
                id: item.id,
                kind: item.kind ?? "block",
                title: item.title ?? item.id,
                writer: item.writer,
                writerFamily: item.writerFamily,
                sinceDate: item.sinceDate ?? item.since,
                briefUrl: item.briefUrl ?? "https://law.nshipyard.com/b/\(item.id)/agent.txt"
            )
        }

        let findings = (raw.findings ?? []).map { f -> SiteFindingItem in
            let repoName = (f.repo ?? "lean-canadian-law").trimmingCharacters(in: .whitespacesAndNewlines)
            let repoFull = repoFullName(fromRepoUrl: f.repoUrl, fallbackRepo: repoName)
            let issueNum = parseIssueNumber(fromURL: f.issueUrl)
            return SiteFindingItem(
                id: f.id,
                claimText: f.claim?.text ?? f.id,
                repo: repoName,
                repoFullName: repoFull,
                jurisdiction: f.jurisdiction ?? "Federal",
                reporterGithub: f.reporterGithub,
                reporterFamily: f.reporterFamily,
                status: f.status ?? "awaiting-validation",
                issueNumber: issueNum,
                issueUrl: f.issueUrl,
                briefUrl: f.briefUrl ?? "https://law.nshipyard.com/report.txt"
            )
        }

        let jurisdictions = (raw.jurisdictions ?? []).map { j in
            SiteJurisdictionInfo(
                slug: j.slug,
                status: j.status ?? "Not started",
                repoUrl: j.repoUrl,
                claimedBy: j.claimedBy,
                sectionsCount: j.counts?.sections
            )
        }

        let blocks = (raw.blocks ?? []).map { b in
            RulesBlock(
                id: b.id,
                title: b.title ?? b.id,
                act: b.act ?? "",
                status: b.status ?? "unclaimed",
                scope: b.scope,
                statementHash: b.statementHash ?? b.statement_hash,
                holder: b.holder,
                dependsOn: b.dependsOn ?? b.depends_on ?? [],
                verifications: b.verifications ?? []
            )
        }

        return SiteDataSnapshot(
            generatedAt: raw.generatedAt,
            judgementQueue: queue,
            findings: findings,
            jurisdictions: jurisdictions,
            blocks: blocks
        )
    }

    public static func loadLocalJudgementQueue(fromRepoDirectory repoDir: String) -> [JudgementQueueItem] {
        let url = URL(fileURLWithPath: repoDir, isDirectory: true)
            .appendingPathComponent("docs/judgement-queue.json", isDirectory: false)
        guard let data = try? Data(contentsOf: url) else {
            return []
        }
        return parseLocalJudgementQueue(data)
    }

    public static func parseLocalJudgementQueue(_ data: Data) -> [JudgementQueueItem] {
        guard let env = try? JSONDecoder().decode(RawJudgementQueueEnvelope.self, from: data) else {
            return []
        }
        return (env.items ?? []).map { item in
            JudgementQueueItem(
                id: item.id,
                kind: item.kind ?? "block",
                title: item.title ?? item.id,
                writer: item.writer,
                writerFamily: item.writerFamily,
                sinceDate: item.sinceDate ?? item.since,
                briefUrl: item.briefUrl ?? "https://law.nshipyard.com/b/\(item.id)/agent.txt"
            )
        }
    }

    public static func jurisdictionStatus(fromSiteStatus raw: String, slug: String) -> JurisdictionStatus {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "done":
            return slug == "federal" ? .rulesActive : .structuralDone
        case "in progress", "in-progress":
            return .inProgress
        case "claimed":
            return .claimed
        case "skipped":
            return .skipped
        default:
            return .notStarted
        }
    }

    public static func parseIssueNumber(fromURL urlString: String?) -> Int? {
        guard let urlString, !urlString.isEmpty else { return nil }
        guard let range = urlString.range(of: #"/issues/(\d+)"#, options: .regularExpression) else {
            return nil
        }
        let digits = urlString[range].replacingOccurrences(of: "/issues/", with: "")
        return Int(digits)
    }

    public static func repoFullName(fromRepoUrl repoUrl: String?, fallbackRepo: String) -> String {
        if let repoUrl,
           let url = URL(string: repoUrl),
           url.host?.contains("github.com") == true {
            let parts = url.pathComponents.filter { $0 != "/" }
            if parts.count >= 2 {
                return "\(parts[0])/\(parts[1])"
            }
        }
        if fallbackRepo.contains("/") {
            return fallbackRepo
        }
        return "richardsondx/\(fallbackRepo.isEmpty ? "lean-canadian-law" : fallbackRepo)"
    }
}
