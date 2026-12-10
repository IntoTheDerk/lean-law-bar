import Foundation

public enum BlockSelector {
    private struct BlocksEnvelope: Decodable {
        let blocks: [RulesBlock]
    }

    public static func loadBlocks(fromRepoDirectory repoDir: String) -> [RulesBlock] {
        let url = URL(fileURLWithPath: repoDir, isDirectory: true)
            .appendingPathComponent("docs/rules-blocks.json", isDirectory: false)
        guard let data = try? Data(contentsOf: url) else {
            return []
        }
        return parseBlocksJSON(data)
    }

    public static func parseBlocksJSON(_ data: Data) -> [RulesBlock] {
        let decoder = JSONDecoder()
        if let env = try? decoder.decode(BlocksEnvelope.self, from: data) {
            return env.blocks
        }
        if let arr = try? decoder.decode([RulesBlock].self, from: data) {
            return arr
        }
        return []
    }

    public static let corporatePriorityOrder: [String] = [
        "ita-corp-basics",
        "ita-sred",
        "ita-dividends-integration",
        "ita-cca",
        "ita-partnerships-trusts",
        "ita-anti-avoidance",
        "ita-international",
        "ita-administration",
        "ita-losses",
        "eta-charging-place-of-supply",
        "eta-input-tax-credits",
        "eta-registration-filing",
        "eta-imports-admin",
        "eta-rebates",
        "bia-proposals",
        "bia-claims-priorities",
        "bia-property-exemptions",
        "bia-surplus-income",
        "bia-discharge"
    ]

    public static func matchesAreas(_ blockID: String, areas: [AreaOfInterest]) -> Bool {
        if areas.isEmpty { return true }
        return areas.contains { $0.matches(blockID: blockID) }
    }

    public static func priorityScore(blockID: String, areas: [AreaOfInterest]) -> Int {
        let inAreaBonus = matchesAreas(blockID, areas: areas) ? 0 : 1000
        if let idx = corporatePriorityOrder.firstIndex(of: blockID) {
            return inAreaBonus + idx
        }
        return inAreaBonus + 500
    }

    public static func hasVerification(block: RulesBlock, from provider: ProviderID) -> Bool {
        block.verifications.contains { verif in
            let who = verif.who.lowercased()
            return provider.verificationKeywords.contains { who.contains($0) }
        }
    }

    public static func selectNextAssignment(
        for provider: ProviderID,
        config: AppConfig,
        blocks: [RulesBlock],
        openClaims: [GitHubClaimInfo],
        openPRs: [GitHubPRInfo],
        githubUser: String?,
        reservedBlockIDs: Set<String>
    ) -> WorkAssignment? {
        let modes = Set(config.enabledWorkModes)
        let userLower = githubUser?.lowercased()
        let doneIDs = Set(blocks.filter { $0.status == "done" }.map(\.id))

        let myOpenPRs = openPRs.filter { pr in
            guard let userLower else { return false }
            return pr.authorLogin.lowercased() == userLower
        }
        let myOpenClaims = openClaims.filter { claim in
            guard let userLower else { return false }
            return claim.authorLogin.lowercased() == userLower
        }

        // 1. Protect active PRs and claims first (48h lease / feedback window)
        if modes.contains(.prFeedbackAndClaims) {
            for pr in myOpenPRs {
                let blockID = inferBlockID(fromTitle: pr.title, headRef: pr.headRefName) ?? "pr-\(pr.number)"
                if reservedBlockIDs.contains(blockID) { continue }
                return WorkAssignment(
                    kind: .prFeedback,
                    blockID: blockID,
                    blockTitle: pr.title,
                    reason: "Active PR #\(pr.number) — check Steward review feedback & CI first",
                    branchName: pr.headRefName.isEmpty ? "pr-\(pr.number)" : pr.headRefName,
                    prNumber: pr.number,
                    existingHeadRef: pr.headRefName
                )
            }

            for claim in myOpenClaims {
                guard let blockID = claim.blockID else { continue }
                if reservedBlockIDs.contains(blockID) { continue }
                let blockTitle = blocks.first(where: { $0.id == blockID })?.title ?? blockID
                return WorkAssignment(
                    kind: .activeClaim,
                    blockID: blockID,
                    blockTitle: blockTitle,
                    reason: "Active Claim #\(claim.number) — advance encoding & keep 48h lease green",
                    branchName: "rules/\(blockID)-\(provider.rawValue)",
                    claimIssueNumber: claim.number
                )
            }
        }

        // 2. Pinned block if set
        if let pinned = config.pinnedBlockID, !pinned.isEmpty,
           !reservedBlockIDs.contains(pinned),
           let block = blocks.first(where: { $0.id == pinned }) {
            if block.status == "done", modes.contains(.crossFamilyJudging), !hasVerification(block: block, from: provider) {
                return WorkAssignment(
                    kind: .crossFamilyJudge,
                    blockID: block.id,
                    blockTitle: block.title,
                    reason: "Pinned block (cross-family judge for \(provider.modelFamily))",
                    branchName: "judge/\(block.id)-\(provider.rawValue)"
                )
            }
            if block.status == "unclaimed",
               modes.contains(.claimAndEncode),
               myOpenClaims.isEmpty,
               !isClaimedOrInReview(blockID: block.id, openClaims: openClaims, openPRs: openPRs),
               block.dependsOn.allSatisfy({ doneIDs.contains($0) }) {
                return WorkAssignment(
                    kind: .claimAndEncode,
                    blockID: block.id,
                    blockTitle: block.title,
                    reason: "Pinned block (unclaimed, deps satisfied)",
                    branchName: "rules/\(block.id)-\(provider.rawValue)"
                )
            }
        }

        // 3. Cross-family judging on done blocks (no claim lease needed)
        if modes.contains(.crossFamilyJudging) {
            let candidates = blocks
                .filter { $0.status == "done" }
                .filter { !reservedBlockIDs.contains($0.id) }
                .filter { !hasVerification(block: $0, from: provider) }
                .sorted { lhs, rhs in
                    let ls = priorityScore(blockID: lhs.id, areas: config.areasOfInterest)
                    let rs = priorityScore(blockID: rhs.id, areas: config.areasOfInterest)
                    if ls != rs { return ls < rs }
                    if lhs.verifications.count != rhs.verifications.count {
                        return lhs.verifications.count < rhs.verifications.count
                    }
                    return lhs.id < rhs.id
                }

            if let pick = candidates.first {
                return WorkAssignment(
                    kind: .crossFamilyJudge,
                    blockID: pick.id,
                    blockTitle: pick.title,
                    reason: "Done block missing \(provider.modelFamily) verification (0 claim lease risk)",
                    branchName: "judge/\(pick.id)-\(provider.rawValue)"
                )
            }
        }

        // 4. Claim & encode an unclaimed block (1 active claim per contributor)
        if modes.contains(.claimAndEncode), myOpenClaims.isEmpty {
            let candidates = blocks
                .filter { $0.status == "unclaimed" }
                .filter { !reservedBlockIDs.contains($0.id) }
                .filter { !isClaimedOrInReview(blockID: $0.id, openClaims: openClaims, openPRs: openPRs) }
                .filter { $0.dependsOn.allSatisfy { doneIDs.contains($0) } }
                .sorted { lhs, rhs in
                    let ls = priorityScore(blockID: lhs.id, areas: config.areasOfInterest)
                    let rs = priorityScore(blockID: rhs.id, areas: config.areasOfInterest)
                    if ls != rs { return ls < rs }
                    return lhs.id < rhs.id
                }

            if let pick = candidates.first {
                return WorkAssignment(
                    kind: .claimAndEncode,
                    blockID: pick.id,
                    blockTitle: pick.title,
                    reason: "Unclaimed block matching your areas of interest (deps met)",
                    branchName: "rules/\(pick.id)-\(provider.rawValue)"
                )
            }
        }

        // 5. Audit published outputs for flaw findings
        if modes.contains(.flawFindings) {
            return WorkAssignment(
                kind: .flawFinding,
                blockID: "corpus-audit",
                blockTitle: "Published rules/structural audit",
                reason: "Audit published outputs against official Justice Canada XML",
                branchName: "audit/\(provider.rawValue)-\(Int(Date().timeIntervalSince1970))"
            )
        }

        return nil
    }

    public static func suggestedBlocks(
        config: AppConfig,
        blocks: [RulesBlock],
        openClaims: [GitHubClaimInfo],
        openPRs: [GitHubPRInfo],
        limit: Int = 6
    ) -> [RulesBlock] {
        let doneIDs = Set(blocks.filter { $0.status == "done" }.map(\.id))
        let sorted = blocks
            .filter { block in
                if block.status == "done" { return true }
                if block.status == "unclaimed" {
                    return !isClaimedOrInReview(blockID: block.id, openClaims: openClaims, openPRs: openPRs)
                        && block.dependsOn.allSatisfy { doneIDs.contains($0) }
                }
                return false
            }
            .sorted { lhs, rhs in
                let ls = priorityScore(blockID: lhs.id, areas: config.areasOfInterest)
                let rs = priorityScore(blockID: rhs.id, areas: config.areasOfInterest)
                if ls != rs { return ls < rs }
                return lhs.id < rhs.id
            }
        return Array(sorted.prefix(limit))
    }

    public static func isClaimedOrInReview(
        blockID: String,
        openClaims: [GitHubClaimInfo],
        openPRs: [GitHubPRInfo]
    ) -> Bool {
        if openClaims.contains(where: { $0.blockID == blockID || $0.title.contains(blockID) }) {
            return true
        }
        if openPRs.contains(where: { $0.title.contains(blockID) || $0.headRefName.contains(blockID) }) {
            return true
        }
        return false
    }

    private static func inferBlockID(fromTitle title: String, headRef: String) -> String? {
        for source in [headRef, title] where !source.isEmpty {
            if let range = source.range(of: #"(pilot|ita|cc|ei|cpp|oas|eta|csfa|bia)-[a-z0-9-]+"#, options: .regularExpression) {
                return String(source[range])
            }
        }
        return nil
    }
}
