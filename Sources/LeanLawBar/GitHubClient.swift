import Foundation
import LeanLawBarCore

struct GitHubSnapshot: Sendable {
    let login: String?
    let hasFork: Bool
    let openClaims: [GitHubClaimInfo]
    let openPRs: [GitHubPRInfo]
    let openIssueNumbers: Set<Int>
    let openIssuesComplete: Bool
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
        let body: String?
        let author: GHAuthor?
        let comments: [GHCommentItem]?
        let updatedAt: String?
        let closedAt: String?
        let url: String?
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

    private struct GHPRItem: Decodable {
        let number: Int
        let title: String
        let headRefName: String?
        let body: String?
        let mergedAt: String?
        let url: String?
    }

    private struct GHRESTPRHead: Decodable {
        let ref: String?
    }

    private struct GHRESTPRItem: Decodable {
        let number: Int
        let title: String
        let user: GHAuthor?
        let head: GHRESTPRHead?
        let draft: Bool?
        let body: String?
        let updated_at: String?
        let html_url: String?
    }

    private struct GHPRFeedbackItem: Decodable {
        let number: Int
        let comments: [GHCommentItem]?
        let reviews: [GHReviewItem]?
    }

    static func fetchSnapshot(repoSlug: String = "richardsondx/lean-canadian-law") async -> GitHubSnapshot {
        guard ShellHelper.resolveExecutable(named: "gh") != nil else {
            return GitHubSnapshot(
                login: nil,
                hasFork: false,
                openClaims: [],
                openPRs: [],
                openIssueNumbers: [],
                openIssuesComplete: false,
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
                "issue", "list", "-R", repoSlug, "--state", "open", "--limit", "500",
                "--json", "number,title,body,author,comments,updatedAt,url"
            ],
            timeoutSeconds: 35
        )

        async let openPRsTask = ShellHelper.run(
            executable: "gh",
            arguments: [
                "api", "--paginate", "--slurp",
                "repos/\(repoSlug)/pulls?state=open&per_page=100"
            ],
            timeoutSeconds: 20
        )

        async let myPRStatusTask: [Int: PRStatusDetail] = {
            guard let login, !login.isEmpty else { return [:] }
            let query = """
            query($q: String!, $endCursor: String) {
              search(query: $q, type: ISSUE, first: 25, after: $endCursor) {
                pageInfo { hasNextPage endCursor }
                nodes {
                  ... on PullRequest {
                    number
                    reviewDecision
                    mergeable
                    mergeStateStatus
                    commits(last: 1) {
                      nodes {
                        commit {
                          statusCheckRollup {
                            contexts(first: 25) {
                              nodes {
                                ... on CheckRun {
                                  name
                                  conclusion
                                  status
                                  checkSuite { workflowRun { workflow { name } } }
                                }
                                ... on StatusContext {
                                  context
                                  state
                                }
                              }
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
            """
            let res = await ShellHelper.run(
                executable: "gh",
                arguments: [
                    "api", "graphql", "--paginate", "--slurp",
                    "-f", "query=\(query)",
                    "-f", "q=repo:\(repoSlug) is:pr is:open author:\(login)"
                ],
                timeoutSeconds: 60
            )
            guard res.succeeded,
                  let data = res.stdout.data(using: .utf8),
                  let parsed = GitHubPRInfo.parsePaginatedGraphQLPRStatuses(data) else {
                return [:]
            }
            return parsed
        }()

        async let myPRFeedbackTask: [Int: GHPRFeedbackItem] = {
            guard let login, !login.isEmpty else { return [:] }
            let res = await ShellHelper.run(
                executable: "gh",
                arguments: [
                    "pr", "list", "-R", repoSlug, "--state", "open", "--author", login, "--limit", "300",
                    "--json", "number,comments,reviews"
                ],
                timeoutSeconds: 30
            )
            guard res.succeeded,
                  let data = res.stdout.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([GHPRFeedbackItem].self, from: data) else {
                return [:]
            }
            return Dictionary(uniqueKeysWithValues: decoded.map { ($0.number, $0) })
        }()

        async let mergedPRsTask: [CompletedPRInfo] = {
            guard let login, !login.isEmpty else { return [] }
            let res = await ShellHelper.run(
                executable: "gh",
                arguments: [
                    "pr", "list", "-R", repoSlug, "--author", login, "--state", "merged", "--limit", "500",
                    "--json", "number,title,headRefName,body,mergedAt,url"
                ],
                timeoutSeconds: 25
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
                    body: item.body ?? "",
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
        let myPRStatus = await myPRStatusTask
        let myPRFeedback = await myPRFeedbackTask
        let mergedPRs = await mergedPRsTask
        let closedClaims = await closedClaimsTask

        var claims: [GitHubClaimInfo] = []
        var findings: [SiteFindingItem] = []
        var openIssueNumbers = Set<Int>()
        var openClaimsLoaded = false
        var openIssuesComplete = false
        if issuesRes.succeeded, let data = issuesRes.stdout.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([GHIssueItem].self, from: data) {
            openClaimsLoaded = true
            openIssuesComplete = decoded.count < 500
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
                        comments: commentEvents,
                        issueBody: issue.body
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
                    let summary = SiteFindingItem.summarizeFindingComments(
                        commentEvents,
                        issueBody: issue.body,
                        reporterLogin: issue.author?.login
                    )
                    return SiteFindingItem(
                        id: "gh-\(issue.number)",
                        claimText: claimBody,
                        repo: "lean-canadian-law",
                        repoFullName: repoSlug,
                        jurisdiction: "Federal",
                        reporterGithub: issue.author?.login,
                        reporterFamily: summary.reporterFamily,
                        status: summary.isConfirmed ? "confirmed" : (summary.negativeVerdict ?? "awaiting-validation"),
                        issueNumber: issue.number,
                        issueUrl: issue.url,
                        briefUrl: "https://law.nshipyard.com/report.txt",
                        hasExistingDetermination: summary.hasDetermination,
                        determinationCommenters: summary.determinationCommenters,
                        determinationFamilies: summary.determinationFamilies,
                        confirmedAt: summary.confirmedAt
                    )
                }
        }

        var prs: [GitHubPRInfo] = []
        var openPRsLoaded = false
        if prsRes.succeeded, let data = prsRes.stdout.data(using: .utf8) {
            let decodedREST: [GHRESTPRItem]?
            if let pages = try? JSONDecoder().decode([[GHRESTPRItem]].self, from: data) {
                decodedREST = pages.flatMap { $0 }
            } else {
                decodedREST = try? JSONDecoder().decode([GHRESTPRItem].self, from: data)
            }
            if let decoded = decodedREST {
                openPRsLoaded = true
                prs = decoded.map { item in
                    let statusItem = myPRStatus[item.number]
                    let failing = GitHubPRInfo.evaluateHasFailingChecks(statusItem?.checks ?? [])
                    let hasConflicts = (statusItem?.mergeable?.uppercased() == "CONFLICTING")
                        || (statusItem?.mergeStateStatus?.uppercased() == "DIRTY")
                    let authorLogin = item.user?.login ?? ""
                    let hasFeedback: Bool
                    if let fbItem = myPRFeedback[item.number] {
                        let commentEvents = (fbItem.comments ?? []).map { comment in
                            PRFeedbackEvent(
                                authorLogin: comment.author?.login ?? "",
                                body: comment.body ?? "",
                                date: UsageTelemetry.parseISO8601(comment.createdAt)
                            )
                        }
                        let reviewEvents = (fbItem.reviews ?? []).map { review in
                            PRFeedbackEvent(
                                authorLogin: review.author?.login ?? "",
                                body: review.body ?? "",
                                date: UsageTelemetry.parseISO8601(review.submittedAt ?? review.createdAt),
                                state: review.state
                            )
                        }
                        hasFeedback = GitHubPRInfo.evaluateUnaddressedFeedback(
                            authorLogin: authorLogin,
                            comments: commentEvents,
                            reviews: reviewEvents,
                            latestCommitDate: nil
                        )
                    } else {
                        hasFeedback = false
                    }
                    let headRef = item.head?.ref ?? ""
                    let bodyText = item.body ?? ""
                    let refIssues = GitHubPRInfo.extractReferencedIssueNumbers(from: "\(item.title)\n\(bodyText)")
                    let primaryIssues = GitHubPRInfo.extractPrimaryLinkedIssueNumbers(
                        title: item.title,
                        headRefName: headRef,
                        body: bodyText
                    )
                    return GitHubPRInfo(
                        number: item.number,
                        title: item.title,
                        authorLogin: authorLogin,
                        headRefName: headRef,
                        isDraft: item.draft ?? false,
                        reviewDecision: statusItem?.reviewDecision,
                        hasFailingChecks: failing,
                        hasMergeConflicts: hasConflicts,
                        hasUnaddressedFeedback: hasFeedback,
                        referencedIssueNumbers: refIssues,
                        primaryLinkedIssueNumbers: primaryIssues,
                        updatedAt: UsageTelemetry.parseISO8601(item.updated_at),
                        url: item.html_url ?? ""
                    )
                }
            }
        }

        if openClaimsLoaded, openPRsLoaded, let login, !login.isEmpty {
            let missingClosedNums = Array(Set(
                prs.filter { $0.isDraft && BlockSelector.isFixPR($0) && $0.authorLogin.caseInsensitiveCompare(login) == .orderedSame }
                    .flatMap(\.primaryLinkedIssueNumbers)
                    .filter { $0 > 0 && !openIssueNumbers.contains($0) }
            )).sorted()
            if !missingClosedNums.isEmpty {
                let closedConfirmed = await fetchClosedConfirmedFindings(numbers: missingClosedNums, repoSlug: repoSlug)
                var seenFindingNums = Set(findings.compactMap(\.issueNumber))
                for item in closedConfirmed {
                    if let num = item.issueNumber, !seenFindingNums.insert(num).inserted {
                        continue
                    }
                    findings.append(item)
                }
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
            openIssuesComplete: openIssuesComplete,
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

    private static func fetchClosedConfirmedFindings(numbers: [Int], repoSlug: String) async -> [SiteFindingItem] {
        let parts = repoSlug.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return [] }
        let owner = parts[0]
        let name = parts[1]

        let unique = Array(Set(numbers.filter { $0 > 0 })).sorted()
        guard !unique.isEmpty else { return [] }

        var results: [SiteFindingItem] = []
        for start in stride(from: 0, to: unique.count, by: 25) {
            let end = min(start + 25, unique.count)
            let batch = unique[start..<end]
            let fields = batch.enumerated().map { idx, num in
                "i\(idx): issueOrPullRequest(number: \(num)) { ... on Issue { number title body state url author { login } comments(first: 100) { nodes { author { login } body createdAt } } } }"
            }.joined(separator: "\n")
            let query = """
            query($owner: String!, $name: String!) {
              repository(owner: $owner, name: $name) {
                \(fields)
              }
            }
            """
            let res = await ShellHelper.run(
                executable: "gh",
                arguments: [
                    "api", "graphql",
                    "-f", "query=\(query)",
                    "-f", "owner=\(owner)",
                    "-f", "name=\(name)"
                ],
                timeoutSeconds: 15
            )
            if res.succeeded, let data = res.stdout.data(using: .utf8) {
                results.append(contentsOf: SiteFindingItem.parseClosedConfirmedFindingsGraphQL(data, repoSlug: repoSlug))
            }
        }
        return results
    }
}
