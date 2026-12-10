import Foundation
import LeanLawBarCore

struct GitHubSnapshot: Sendable {
    let login: String?
    let hasFork: Bool
    let openClaims: [GitHubClaimInfo]
    let openPRs: [GitHubPRInfo]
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
        let updatedAt: String?
        let url: String?
    }

    private struct GHPRItem: Decodable {
        let number: Int
        let title: String
        let author: GHAuthor?
        let headRefName: String?
        let updatedAt: String?
        let url: String?
    }

    static func fetchSnapshot(repoSlug: String = "richardsondx/lean-canadian-law") async -> GitHubSnapshot {
        guard ShellHelper.resolveExecutable(named: "gh") != nil else {
            return GitHubSnapshot(login: nil, hasFork: false, openClaims: [], openPRs: [], error: "gh CLI not found")
        }

        let userRes = await ShellHelper.run(
            executable: "gh",
            arguments: ["api", "user", "--jq", ".login"],
            timeoutSeconds: 10
        )
        let login = userRes.succeeded
            ? userRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        var hasFork = false
        if let login, !login.isEmpty {
            let repoName = repoSlug.split(separator: "/").last.map(String.init) ?? "lean-canadian-law"
            let forkRes = await ShellHelper.run(
                executable: "gh",
                arguments: ["repo", "view", "\(login)/\(repoName)", "--json", "name"],
                timeoutSeconds: 10
            )
            hasFork = forkRes.succeeded
        }

        let issuesRes = await ShellHelper.run(
            executable: "gh",
            arguments: [
                "issue", "list", "-R", repoSlug, "--state", "open", "--limit", "100",
                "--json", "number,title,author,updatedAt,url"
            ],
            timeoutSeconds: 15
        )
        var claims: [GitHubClaimInfo] = []
        if issuesRes.succeeded, let data = issuesRes.stdout.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([GHIssueItem].self, from: data) {
            claims = decoded
                .filter { $0.title.hasPrefix("Claim:") }
                .map {
                    GitHubClaimInfo(
                        number: $0.number,
                        title: $0.title,
                        authorLogin: $0.author?.login ?? "",
                        updatedAt: UsageTelemetry.parseISO8601($0.updatedAt),
                        url: $0.url ?? ""
                    )
                }
        }

        let prsRes = await ShellHelper.run(
            executable: "gh",
            arguments: [
                "pr", "list", "-R", repoSlug, "--state", "open", "--limit", "100",
                "--json", "number,title,author,headRefName,updatedAt,url"
            ],
            timeoutSeconds: 15
        )
        var prs: [GitHubPRInfo] = []
        if prsRes.succeeded, let data = prsRes.stdout.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([GHPRItem].self, from: data) {
            prs = decoded.map {
                GitHubPRInfo(
                    number: $0.number,
                    title: $0.title,
                    authorLogin: $0.author?.login ?? "",
                    headRefName: $0.headRefName ?? "",
                    updatedAt: UsageTelemetry.parseISO8601($0.updatedAt),
                    url: $0.url ?? ""
                )
            }
        }

        let err: String? = (login == nil) ? "Run `gh auth login` to authenticate GitHub CLI" : nil
        return GitHubSnapshot(login: login, hasFork: hasFork, openClaims: claims, openPRs: prs, error: err)
    }
}
