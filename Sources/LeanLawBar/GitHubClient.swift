import Foundation
import LeanLawBarCore

struct GitHubSnapshot: Sendable {
    let login: String?
    let hasFork: Bool
    let openClaims: [GitHubClaimInfo]
    let openPRs: [GitHubPRInfo]
    let openIssueNumbers: Set<Int>
    let openClaimsLoaded: Bool
    let openPRsLoaded: Bool
    let openFindings: [SiteFindingItem]
    let myMergedPRs: [CompletedPRInfo]
    let myClosedClaims: [CompletedClaimInfo]
    let error: String?
}

enum GitHubClient {
    private struct GHAuthor: Decodable {
        let login: String?
    }

    private struct GHIssueItem: Decodable {
        let number: Int
        let title: String
        let author: GHAuthor?
        let comments: [GHCommentItem]?
        let updatedAt: String?
        let closedAt: String?
        let url: String?
    }

    private struct GHRollupItem: Decodable {
        let conclusion: String?
        let state: String?
        let status: String?
    }

    private struct GHCommentItem: Decodable {
        let author: GHAuthor?
        let body: String?
        let createdAt: String?
    }

    private struct GHReviewItem: Decodable {
        let author: GHAuthor?
        let body: String?
        let state: String?
        let submittedAt: String?
        let createdAt: String?
    }

    private struct GHCommitItem: Decodable {
        let committedDate: String?
        let authoredDate: String?
    }

    private struct GHPRItem: Decodable {
        let number: Int
        let title: String
        let author: GHAuthor?
        let headRefName: String?
        let body: String?
        let reviewDecision: String?
        let mergeable: String?
        let mergeStateStatus: String?
        let statusCheckRollup: [GHRollupItem]?
        let updatedAt: String?
        let mergedAt: String?
        let url: String?
    }

    private struct GHPRDetailItem: Decodable {
        let number: Int
        let comments: [GHCommentItem]?
        let reviews: [GHReviewItem]?
        let commits: [GHCommitItem]?
    }

    static func fetchSnapshot(repoSlug: String = "richardsondx/lean-canadian-law") async -> GitHubSnapshot {
        guard ShellHelper.resolveExecutable(named: "gh") != nil else {
            return GitHubSnapshot(
                login: nil,
                hasFork: false,
                openClaims: [],
                openPRs: [],
                openIssueNumbers: [],
                openClaimsLoaded: false,
                openPRsLoaded: false,
                openFindings: [],
                myMergedPRs: [],
                myClosedClaims: [],
                error: "gh CLI not found"
            )
        }

        let userRes = await ShellHelper.run(
            executable: "gh",
            arguments: ["api", "user", "--jq", ".login"],
            timeoutSeconds: 10
        )
        let login = userRes.succeeded
            ? userRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        async let forkTask: Bool = {
            guard let login, !login.isEmpty else { return false }
            let repoName = repoSlug.split(separator: "/").last.map(String.init) ?? "lean-canadian-law"
            let forkRes = await ShellHelper.run(
                executable: "gh",
                arguments: ["repo", "view", "\(login)/\(repoName)", "--json", "name"],
                timeoutSeconds: 10
            )
            return forkRes.succeeded
        }()

        async let openIssuesTask = ShellHelper.run(
            executable: "gh",
            arguments: [
                "issue", "list", "-R", repoSlug, "--state", "open", "--limit", "100",
                "--json", "number,title,author,comments,updatedAt,url"
            ],
            timeoutSeconds: 15
        )

        async let openPRsTask = ShellHelper.run(
            executable: "gh",
            arguments: [
                "pr", "list", "-R", repoSlug, "--state", "open", "--limit", "100",
                "--json", "number,title,author,headRefName,body,reviewDecision,mergeable,mergeStateStatus,statusCheckRollup,updatedAt,url"
            ],
            timeoutSeconds: 15
        )

        async let myPRDetailsTask: [Int: GHPRDetailItem] = {
            guard let login, !login.isEmpty else { return [:] }
            let res = await ShellHelper.run(
                executable: "gh",
                arguments: [
                    "pr", "list", "-R", repoSlug, "--state", "open", "--author", login, "--limit", "20",
                    "--json", "number,comments,reviews,commits"
                ],
                timeoutSeconds: 15
            )
            guard res.succeeded,
                  let data = res.stdout.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([GHPRDetailItem].self, from: data) else {
                return [:]
            }
            return Dictionary(uniqueKeysWithValues: decoded.map { ($0.number, $0) })
        }()

        async let mergedPRsTask: [CompletedPRInfo] = {
            guard let login, !login.isEmpty else { return [] }
            let res = await ShellHelper.run(
                executable: "gh",
                arguments: [
                    "pr", "list", "-R", repoSlug, "--author", login, "--state", "merged", "--limit", "50",
                    "--json", "number,title,headRefName,mergedAt,url"
                ],
                timeoutSeconds: 15
            )
            guard res.succeeded,
                  let data = res.stdout.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([GHPRItem].self, from: data) else {
                return []
            }
            return decoded.map { item in
                CompletedPRInfo(
                    number: item.number,
                    title: item.title,
                    headRefName: item.headRefName ?? "",
                    mergedAt: UsageTelemetry.parseISO8601(item.mergedAt),
                    url: item.url ?? ""
                )
            }
        }()

        async let closedClaimsTask: [CompletedClaimInfo] = {
            guard let login, !login.isEmpty else { return [] }
            let res = await ShellHelper.run(
                executable: "gh",
                arguments: [
                    "issue", "list", "-R", repoSlug, "--author", login, "--state", "closed", "--limit", "50",
                    "--json", "number,title,closedAt,url"
                ],
                timeoutSeconds: 15
            )
            guard res.succeeded,
                  let data = res.stdout.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([GHIssueItem].self, from: data) else {
                return []
            }
            return decoded
                .filter { $0.title.hasPrefix("Claim:") }
                .map { item in
                    CompletedClaimInfo(
                        number: item.number,
                        title: item.title,
                        closedAt: UsageTelemetry.parseISO8601(item.closedAt),
                        url: item.url ?? ""
                    )
                }
        }()

        let hasFork = await forkTask
        let issuesRes = await openIssuesTask
        let prsRes = await openPRsTask
        let myPRDetails = await myPRDetailsTask
        let mergedPRs = await mergedPRsTask
        let closedClaims = await closedClaimsTask

        var claims: [GitHubClaimInfo] = []
        var findings: [SiteFindingItem] = []
        var openIssueNumbers = Set<Int>()
        var openClaimsLoaded = false
        if issuesRes.succeeded, let data = issuesRes.stdout.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([GHIssueItem].self, from: data) {
            openClaimsLoaded = true
            openIssueNumbers = Set(decoded.map(\.number))
            claims = decoded
                .filter { $0.title.hasPrefix("Claim:") }
                .map { issue in
                    let authorLogin = issue.author?.login ?? ""
                    let commentEvents = (issue.comments ?? []).map { comment in
                        PRFeedbackEvent(
                            authorLogin: comment.author?.login ?? "",
                            body: comment.body ?? "",
                            date: UsageTelemetry.parseISO8601(comment.createdAt)
                        )
                    }
                    let awaitingSteward = GitHubClaimInfo.evaluateAwaitingSteward(
                        authorLogin: authorLogin,
                        comments: commentEvents
                    )
                    return GitHubClaimInfo(
                        number: issue.number,
                        title: issue.title,
                        authorLogin: authorLogin,
                        isAwaitingSteward: awaitingSteward,
                        updatedAt: UsageTelemetry.parseISO8601(issue.updatedAt),
                        url: issue.url ?? ""
                    )
                }

            findings = decoded
                .filter { $0.title.hasPrefix("Finding:") }
                .map { issue in
                    let claimBody = String(issue.title.dropFirst("Finding:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    let commentEvents = (issue.comments ?? []).map { comment in
                        PRFeedbackEvent(
                            authorLogin: comment.author?.login ?? "",
                            body: comment.body ?? "",
                            date: UsageTelemetry.parseISO8601(comment.createdAt)
                        )
                    }
                    let summary = SiteFindingItem.summarizeFindingComments(commentEvents)
                    return SiteFindingItem(
                        id: "gh-\(issue.number)",
                        claimText: claimBody,
                        repo: "lean-canadian-law",
                        repoFullName: repoSlug,
                        jurisdiction: "Federal",
                        reporterGithub: issue.author?.login,
                        reporterFamily: summary.reporterFamily,
                        status: summary.isConfirmed ? "confirmed" : "awaiting-validation",
                        issueNumber: issue.number,
                        issueUrl: issue.url,
                        briefUrl: "https://law.nshipyard.com/report.txt",
                        hasExistingDetermination: summary.hasDetermination,
                        determinationCommenters: summary.determinationCommenters,
                        determinationFamilies: summary.determinationFamilies
                    )
                }
        }

        var prs: [GitHubPRInfo] = []
        var openPRsLoaded = false
        if prsRes.succeeded, let data = prsRes.stdout.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([GHPRItem].self, from: data) {
            openPRsLoaded = true
            prs = decoded.map { item in
                let failing = (item.statusCheckRollup ?? []).contains { check in
                    let c = (check.conclusion ?? check.state ?? "").uppercased()
                    return c == "FAILURE" || c == "ERROR" || c == "TIMED_OUT" || c == "ACTION_REQUIRED"
                }
                let hasConflicts = (item.mergeable?.uppercased() == "CONFLICTING")
                    || (item.mergeStateStatus?.uppercased() == "DIRTY")
                let authorLogin = item.author?.login ?? ""
                let hasFeedback: Bool
                if let detail = myPRDetails[item.number] {
                    let commentEvents = (detail.comments ?? []).map { comment in
                        PRFeedbackEvent(
                            authorLogin: comment.author?.login ?? "",
                            body: comment.body ?? "",
                            date: UsageTelemetry.parseISO8601(comment.createdAt)
                        )
                    }
                    let reviewEvents = (detail.reviews ?? []).map { review in
                        PRFeedbackEvent(
                            authorLogin: review.author?.login ?? "",
                            body: review.body ?? "",
                            date: UsageTelemetry.parseISO8601(review.submittedAt ?? review.createdAt),
                            state: review.state
                        )
                    }
                    let latestCommitDate = (detail.commits ?? []).compactMap { commit in
                        UsageTelemetry.parseISO8601(commit.committedDate ?? commit.authoredDate)
                    }.max()
                    hasFeedback = GitHubPRInfo.evaluateUnaddressedFeedback(
                        authorLogin: authorLogin,
                        comments: commentEvents,
                        reviews: reviewEvents,
                        latestCommitDate: latestCommitDate
                    )
                } else {
                    hasFeedback = false
                }
                let refIssues = GitHubPRInfo.extractReferencedIssueNumbers(from: "\(item.title)\n\(item.body ?? "")")
                return GitHubPRInfo(
                    number: item.number,
                    title: item.title,
                    authorLogin: authorLogin,
                    headRefName: item.headRefName ?? "",
                    reviewDecision: item.reviewDecision,
                    hasFailingChecks: failing,
                    hasMergeConflicts: hasConflicts,
                    hasUnaddressedFeedback: hasFeedback,
                    referencedIssueNumbers: refIssues,
                    updatedAt: UsageTelemetry.parseISO8601(item.updatedAt),
                    url: item.url ?? ""
                )
            }
        }

        let err: String?
        if login == nil {
            err = "Run `gh auth login` to authenticate GitHub CLI"
        } else if !openPRsLoaded {
            let firstErrLine = prsRes.stderr
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            err = firstErrLine ?? "Failed to load open PRs from GitHub"
        } else {
            err = nil
        }

        return GitHubSnapshot(
            login: login,
            hasFork: hasFork,
            openClaims: claims,
            openPRs: prs,
            openIssueNumbers: openIssueNumbers,
            openClaimsLoaded: openClaimsLoaded,
            openPRsLoaded: openPRsLoaded,
            openFindings: findings,
            myMergedPRs: mergedPRs,
            myClosedClaims: closedClaims,
            error: err
        )
    }

    static func fetchSiteData() async -> SiteDataSnapshot? {
        guard let url = URL(string: "https://raw.githubusercontent.com/richardsondx/lean-canadian-law/site-data/site-data.json") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return SiteDataParser.parseSiteData(data)
    }
}
