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

    public static func mergeBlocks(local: [RulesBlock], liveSite: [RulesBlock]?) -> [RulesBlock] {
        guard let liveSite, !liveSite.isEmpty else {
            return local
        }
        guard !local.isEmpty else {
            return liveSite
        }

        let siteByID = Dictionary(uniqueKeysWithValues: liveSite.map { ($0.id, $0) })
        var seenIDs = Set<String>()
        var result: [RulesBlock] = []
        result.reserveCapacity(max(local.count, liveSite.count))

        for localBlock in local {
            seenIDs.insert(localBlock.id)
            guard let siteBlock = siteByID[localBlock.id] else {
                result.append(localBlock)
                continue
            }

            var merged = localBlock
            if !siteBlock.status.isEmpty {
                merged.status = siteBlock.status
            }
            merged.statementHash = siteBlock.statementHash ?? localBlock.statementHash
            if let holder = siteBlock.holder, !holder.isEmpty {
                merged.holder = holder
            }

            var combinedVerifications: [BlockVerification] = []
            var seenVerifKeys = Set<String>()
            for v in siteBlock.verifications + localBlock.verifications {
                let whoKey = v.who.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let key = "\(whoKey)|\(v.date ?? "")|\(v.artifact ?? "")"
                if seenVerifKeys.insert(key).inserted {
                    combinedVerifications.append(v)
                }
            }
            merged.verifications = combinedVerifications
            result.append(merged)
        }

        for siteBlock in liveSite where !seenIDs.contains(siteBlock.id) {
            result.append(siteBlock)
        }
        return result
    }

    public static func mergeFindings(
        githubOpenFindings: [SiteFindingItem],
        siteFindings: [SiteFindingItem],
        openIssueNumbers: Set<Int>,
        githubIssuesLoaded: Bool,
        primaryRepoSlug: String = "richardsondx/lean-canadian-law"
    ) -> [SiteFindingItem] {
        var siteByIssueNumber: [Int: SiteFindingItem] = [:]
        var siteByURL: [String: SiteFindingItem] = [:]
        for s in siteFindings {
            if s.repoFullName.lowercased() == primaryRepoSlug.lowercased(), let num = s.issueNumber {
                siteByIssueNumber[num] = s
            }
            if let url = s.issueUrl, !url.isEmpty {
                siteByURL[url.lowercased()] = s
            }
        }

        var merged: [SiteFindingItem] = []
        var seenNumbers = Set<Int>()
        var seenKeys = Set<String>()

        for gh in githubOpenFindings {
            let matchedSite: SiteFindingItem? =
                (gh.issueNumber.flatMap { siteByIssueNumber[$0] })
                ?? gh.issueUrl.flatMap { siteByURL[$0.lowercased()] }

            var item = gh
            if let site = matchedSite {
                if !site.id.isEmpty { item.id = site.id }
                if !site.jurisdiction.isEmpty { item.jurisdiction = site.jurisdiction }
                if let brief = site.briefUrl, !brief.isEmpty { item.briefUrl = brief }
                if item.reporterFamily == nil { item.reporterFamily = site.reporterFamily }
                if item.reporterGithub == nil { item.reporterGithub = site.reporterGithub }
                if item.confirmedAt == nil { item.confirmedAt = site.confirmedAt }
                let siteSt = site.status.lowercased()
                if siteSt == "confirmed" || ["not-reproduced", "already-known", "out-of-scope", "rejected"].contains(siteSt) {
                    if item.status.lowercased() == "awaiting-validation" || siteSt == "confirmed" {
                        item.status = site.status
                    }
                }
            }

            if let num = item.issueNumber {
                seenNumbers.insert(num)
            }
            let key = item.issueUrl?.isEmpty == false ? item.issueUrl!.lowercased() : item.uniqueKey.lowercased()
            if seenKeys.insert(key).inserted {
                merged.append(item)
            }
        }

        let inactiveStatuses: Set<String> = ["fixed", "closed", "rejected", "withdrawn"]
        for site in siteFindings {
            let st = site.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if inactiveStatuses.contains(st) { continue }

            if site.repoFullName.lowercased() == primaryRepoSlug.lowercased(),
               let num = site.issueNumber {
                if seenNumbers.contains(num) { continue }
                if githubIssuesLoaded && !openIssueNumbers.contains(num) { continue }
            }

            let key = site.issueUrl?.isEmpty == false ? site.issueUrl!.lowercased() : site.uniqueKey.lowercased()
            if seenKeys.insert(key).inserted {
                merged.append(site)
            }
        }

        return merged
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

    public static func priorityScore(
        block: RulesBlock,
        areas: [AreaOfInterest],
        steering: SteeringProfile = SteeringProfile()
    ) -> Int {
        let inAreaBonus = matchesAreas(block.id, areas: areas) ? 0 : 1000
        let narrowedAreas = !areas.isEmpty && areas.count < AreaOfInterest.allCases.count
        let wantsCorporateOrder = narrowedAreas
            || steering.preferredActs.contains(where: {
                $0.contains("Income Tax Act") || $0.contains("Excise Tax Act") || $0.contains("Bankruptcy")
            })
            || steering.focusKeywords.contains(where: {
                ["corporate", "dividend", "business", "securities", "insolvency"].contains($0.lowercased())
            })
        let baseOrder = wantsCorporateOrder ? (corporatePriorityOrder.firstIndex(of: block.id) ?? 500) : 500

        let actLower = block.act.lowercased()
        let actBonus = steering.preferredActs.contains(where: { actLower.contains($0.lowercased()) || $0.lowercased().contains(actLower) })
            && !actLower.isEmpty
            ? -150 : 0

        let haystack = "\(block.id) \(block.title) \(block.scope ?? "")".lowercased()
        let keywordHits = steering.focusKeywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && haystack.contains($0) }
            .count
        let keywordBonus = -min(3, keywordHits) * 80

        return inAreaBonus + baseOrder + actBonus + keywordBonus
    }

    public static func hasVerification(block: RulesBlock, from provider: ProviderID) -> Bool {
        block.verifications.contains { verif in
            let who = verif.who.lowercased()
            return provider.verificationKeywords.contains { who.contains($0) }
        }
    }

    private static func matchesFamily(_ text: String?, provider: ProviderID) -> Bool {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !text.isEmpty else {
            return false
        }
        return provider.verificationKeywords.contains { text.contains($0) }
    }

    public static func selectNextAssignment(
        for provider: ProviderID,
        config: AppConfig,
        blocks: [RulesBlock],
        openClaims: [GitHubClaimInfo],
        openPRs: [GitHubPRInfo],
        githubUser: String?,
        reservedBlockIDs: Set<String>,
        judgementQueue: [JudgementQueueItem] = [],
        openFindings: [SiteFindingItem] = [],
        jurisdictions: [SiteJurisdictionInfo] = [],
        myMergedPRs: [CompletedPRInfo] = [],
        openIssueNumbers: Set<Int> = [],
        openIssuesComplete: Bool = false,
        runwayMode: RunwayMode = .normal,
        now: Date = Date()
    ) -> WorkAssignment? {
        let modes = Set(config.enabledWorkModes)
        let steering = config.steeringProfile
        let excluded = Set(steering.excludedBlockIDs)
        let userLower = githubUser?.lowercased()
        let doneIDs = Set(blocks.filter { $0.status == "done" }.map(\.id))

        let sortedBlockIDs = blocks.map(\.id).sorted { $0.count > $1.count }
        let openPRInferredBlockIDs = Dictionary(
            openPRs.compactMap { pr -> (Int, String)? in
                guard let id = inferBlockID(fromTitle: pr.title, headRef: pr.headRefName, sortedBlockIDs: sortedBlockIDs) else {
                    return nil
                }
                return (pr.number, id)
            },
            uniquingKeysWith: { first, _ in first }
        )
        let mergedPRInferredBlockIDs = Dictionary(
            myMergedPRs.compactMap { pr -> (Int, String)? in
                guard let id = inferBlockID(fromTitle: pr.title, headRef: pr.headRefName, sortedBlockIDs: sortedBlockIDs) else {
                    return nil
                }
                return (pr.number, id)
            },
            uniquingKeysWith: { first, _ in first }
        )

        let myOpenPRs = openPRs
            .filter { pr in
                guard let userLower else { return false }
                return pr.authorLogin.lowercased() == userLower
            }
            .sorted { lhs, rhs in
                if lhs.needsAttention != rhs.needsAttention { return lhs.needsAttention && !rhs.needsAttention }
                if lhs.isDraft != rhs.isDraft { return !lhs.isDraft && rhs.isDraft }
                let lReq = lhs.reviewDecision?.uppercased() == "CHANGES_REQUESTED"
                let rReq = rhs.reviewDecision?.uppercased() == "CHANGES_REQUESTED"
                if lReq != rReq { return lReq && !rReq }
                if lhs.hasUnaddressedFeedback != rhs.hasUnaddressedFeedback {
                    return lhs.hasUnaddressedFeedback && !rhs.hasUnaddressedFeedback
                }
                if lhs.hasFailingChecks != rhs.hasFailingChecks { return lhs.hasFailingChecks && !rhs.hasFailingChecks }
                if lhs.hasMergeConflicts != rhs.hasMergeConflicts { return lhs.hasMergeConflicts && !rhs.hasMergeConflicts }
                return (lhs.updatedAt ?? .distantFuture) < (rhs.updatedAt ?? .distantFuture)
            }

        let myOpenClaims = openClaims
            .filter { claim in
                guard let userLower else { return false }
                return claim.authorLogin.lowercased() == userLower
            }
            .sorted { lhs, rhs in
                (lhs.hoursRemainingInLease() ?? 48.0) < (rhs.hoursRemainingInLease() ?? 48.0)
            }
        let myActiveFederalBlockClaims = myOpenClaims.filter { claim in
            let bid = (claim.blockID ?? "").lowercased()
            if bid.hasPrefix("lean-") || bid.hasPrefix("fix-") { return false }
            if claim.isAwaitingSteward { return false }
            if hasOpenPR(forClaim: claim, openPRs: myOpenPRs, inferredBlockIDs: openPRInferredBlockIDs) { return false }
            if hasMergedPR(forClaim: claim, myMergedPRs: myMergedPRs, inferredBlockIDs: mergedPRInferredBlockIDs) { return false }
            return true
        }

        // 1. Protect active PRs needing action, clean up orphaned Draft fix PRs, and advance active claims first
        if modes.contains(.prFeedbackAndClaims) {
            for pr in myOpenPRs where pr.needsAttention {
                let isHumanFeedback = pr.hasUnaddressedFeedback || pr.reviewDecision?.uppercased() == "CHANGES_REQUESTED"
                if pr.isDraft && !isHumanFeedback && (runwayMode == .wrapUp || isFixPR(pr)) {
                    continue
                }
                let blockID = openPRInferredBlockIDs[pr.number] ?? "pr-\(pr.number)"
                if reservedBlockIDs.contains(blockID)
                    || reservedBlockIDs.contains("pr-\(pr.number)")
                    || reservedBlockIDs.contains("prfb-\(blockID)") {
                    continue
                }
                return WorkAssignment(
                    kind: .prFeedback,
                    blockID: blockID,
                    blockTitle: pr.title,
                    reason: "PR #\(pr.number) needs attention (\(pr.statusBadgeText)) — address inside 48h window",
                    branchName: pr.headRefName.isEmpty ? "pr-\(pr.number)" : pr.headRefName,
                    prNumber: pr.number,
                    existingHeadRef: pr.headRefName,
                    briefURL: "https://law.nshipyard.com/b/\(blockID)/agent.txt"
                )
            }

            for pr in myOpenPRs where pr.isDraft {
                if let cleanupReason = orphanedDraftCleanupReason(
                    for: pr,
                    openFindings: openFindings,
                    openIssueNumbers: openIssueNumbers,
                    openIssuesComplete: openIssuesComplete
                ) {
                    let blockID = openPRInferredBlockIDs[pr.number] ?? "pr-\(pr.number)"
                    if reservedBlockIDs.contains(blockID) || reservedBlockIDs.contains("pr-\(pr.number)") { continue }
                    return WorkAssignment(
                        kind: .prFeedback,
                        blockID: blockID,
                        blockTitle: pr.title,
                        reason: "Linked finding closed/rejected (\(cleanupReason)) — verify & close Draft PR #\(pr.number) cleanly per Finding Protocol Step 5",
                        branchName: pr.headRefName.isEmpty ? "pr-\(pr.number)" : pr.headRefName,
                        prNumber: pr.number,
                        existingHeadRef: pr.headRefName,
                        briefURL: "https://law.nshipyard.com/report.txt"
                    )
                }
            }

            for claim in myOpenClaims {
                guard let blockID = claim.blockID else { continue }
                if reservedBlockIDs.contains(blockID) || reservedBlockIDs.contains("claim-\(blockID)") { continue }
                if hasOpenPR(forClaim: claim, openPRs: myOpenPRs, inferredBlockIDs: openPRInferredBlockIDs) { continue }
                if hasMergedPR(forClaim: claim, myMergedPRs: myMergedPRs, inferredBlockIDs: mergedPRInferredBlockIDs) { continue }
                if claim.isAwaitingSteward && (claim.hoursRemainingInLease() ?? 48.0) > 12.0 { continue }
                if blockID.hasPrefix("lean-"), let j = JurisdictionID.allCases.first(where: { "lean-\($0.siteSlug)-law" == blockID }) {
                    return WorkAssignment(
                        kind: .provincialBuild,
                        blockID: blockID,
                        blockTitle: "\(j.displayName) structural build",
                        reason: "Active provincial Claim #\(claim.number) — advance build & post progress",
                        branchName: "jurisdiction/\(j.siteSlug)-\(provider.rawValue)",
                        claimIssueNumber: claim.number,
                        targetRepoSlug: j.repoSlug,
                        briefURL: j.siteURL
                    )
                }
                let block = blocks.first(where: { $0.id == blockID })
                let blockTitle = block?.title ?? blockID
                let leaseStr = claim.hoursRemainingInLease().map { String(format: " (%.0fh left)", $0) } ?? ""
                return WorkAssignment(
                    kind: .activeClaim,
                    blockID: blockID,
                    blockTitle: blockTitle,
                    reason: "Active Claim #\(claim.number)\(leaseStr) — advance encoding & keep 48h lease green",
                    branchName: "rules/\(blockID)-\(provider.rawValue)",
                    claimIssueNumber: claim.number,
                    briefURL: "https://law.nshipyard.com/b/\(blockID)/agent.txt",
                    statementHash: block?.statementHash
                )
            }
        }

        if steering.workBias == .maintenanceOnly {
            return nil
        }

        if runwayMode == .wrapUp {
            return pickFindingWork(
                for: provider,
                config: config,
                openFindings: openFindings,
                openPRs: openPRs,
                myMergedPRs: myMergedPRs,
                githubUser: githubUser,
                reservedBlockIDs: reservedBlockIDs,
                modes: modes,
                fixesOnly: true,
                promoteExistingDraftsOnly: true,
                now: now
            )
        }

        if runwayMode == .taper {
            if let promotePick = pickFindingWork(
                for: provider,
                config: config,
                openFindings: openFindings,
                openPRs: openPRs,
                myMergedPRs: myMergedPRs,
                githubUser: githubUser,
                reservedBlockIDs: reservedBlockIDs,
                modes: modes,
                fixesOnly: true,
                promoteExistingDraftsOnly: true,
                now: now
            ) {
                return promotePick
            }
            return pickFindingWork(
                for: provider,
                config: config,
                openFindings: openFindings,
                openPRs: openPRs,
                myMergedPRs: myMergedPRs,
                githubUser: githubUser,
                reservedBlockIDs: reservedBlockIDs,
                modes: modes,
                fixesOnly: false,
                promoteExistingDraftsOnly: false,
                now: now
            )
        }

        // 2. Pinned block if set
        if let pinned = config.pinnedBlockID, !pinned.isEmpty,
           !reservedBlockIDs.contains(pinned),
           let block = blocks.first(where: { $0.id == pinned }) {
            if block.status == "done",
               modes.contains(.crossFamilyJudging),
               !reservedBlockIDs.contains("judge-\(provider.rawValue)-\(block.id)"),
               !hasVerification(block: block, from: provider),
               !hasPendingOpenPR(forBlockID: block.id, provider: provider, openPRs: openPRs, githubUser: githubUser, inferredBlockIDs: openPRInferredBlockIDs),
               !hasMergedJudgingPR(forBlockID: block.id, provider: provider, myMergedPRs: myMergedPRs, inferredBlockIDs: mergedPRInferredBlockIDs) {
                return WorkAssignment(
                    kind: .crossFamilyJudge,
                    blockID: block.id,
                    blockTitle: block.title,
                    reason: "Pinned block (cross-family judge for \(provider.modelFamily))",
                    branchName: "judge/\(block.id)-\(provider.rawValue)",
                    briefURL: "https://law.nshipyard.com/b/\(block.id)/agent.txt",
                    statementHash: block.statementHash
                )
            }
            if block.status == "unclaimed",
               modes.contains(.claimAndEncode),
               steering.allowOpeningNewClaims,
               !reservedBlockIDs.contains("work-\(provider.rawValue)-\(AssignmentKind.claimAndEncode.rawValue)-\(block.id)"),
               myActiveFederalBlockClaims.isEmpty,
               !isClaimedOrInReview(blockID: block.id, openClaims: openClaims, openPRs: openPRs),
               block.dependsOn.allSatisfy({ doneIDs.contains($0) }) {
                return WorkAssignment(
                    kind: .claimAndEncode,
                    blockID: block.id,
                    blockTitle: block.title,
                    reason: "Pinned block (unclaimed, deps satisfied)",
                    branchName: "rules/\(block.id)-\(provider.rawValue)",
                    briefURL: "https://law.nshipyard.com/b/\(block.id)/agent.txt",
                    statementHash: block.statementHash
                )
            }
        }

        // 3. Dispatch rules blocks & findings according to WorkBias
        if steering.workBias == .encodingHeavy {
            if let encodePick = pickEncodingCandidate(
                for: provider, config: config, blocks: blocks, doneIDs: doneIDs,
                myFederalRuleClaims: myActiveFederalBlockClaims, openClaims: openClaims, openPRs: openPRs,
                reservedBlockIDs: reservedBlockIDs, excluded: excluded, modes: modes, steering: steering
            ) {
                return encodePick
            }
            if let fixPick = pickFindingWork(
                for: provider, config: config, openFindings: openFindings,
                openPRs: openPRs, myMergedPRs: myMergedPRs, githubUser: githubUser,
                reservedBlockIDs: reservedBlockIDs, modes: modes, fixesOnly: true, now: now
            ) {
                return fixPick
            }
            if let judgePick = pickJudgingCandidate(
                for: provider, config: config, blocks: blocks, judgementQueue: judgementQueue,
                openPRs: openPRs, myMergedPRs: myMergedPRs, githubUser: githubUser,
                reservedBlockIDs: reservedBlockIDs, excluded: excluded, modes: modes, steering: steering,
                openPRInferredBlockIDs: openPRInferredBlockIDs,
                mergedPRInferredBlockIDs: mergedPRInferredBlockIDs
            ) {
                return judgePick
            }
            if let findingPick = pickFindingWork(
                for: provider, config: config, openFindings: openFindings,
                openPRs: openPRs, myMergedPRs: myMergedPRs, githubUser: githubUser,
                reservedBlockIDs: reservedBlockIDs, modes: modes, fixesOnly: false, now: now
            ) {
                return findingPick
            }
        } else {
            if let judgePick = pickJudgingCandidate(
                for: provider, config: config, blocks: blocks, judgementQueue: judgementQueue,
                openPRs: openPRs, myMergedPRs: myMergedPRs, githubUser: githubUser,
                reservedBlockIDs: reservedBlockIDs, excluded: excluded, modes: modes, steering: steering,
                openPRInferredBlockIDs: openPRInferredBlockIDs,
                mergedPRInferredBlockIDs: mergedPRInferredBlockIDs
            ) {
                return judgePick
            }
            if let findingPick = pickFindingWork(
                for: provider, config: config, openFindings: openFindings,
                openPRs: openPRs, myMergedPRs: myMergedPRs, githubUser: githubUser,
                reservedBlockIDs: reservedBlockIDs, modes: modes, fixesOnly: false, now: now
            ) {
                return findingPick
            }
            if let encodePick = pickEncodingCandidate(
                for: provider, config: config, blocks: blocks, doneIDs: doneIDs,
                myFederalRuleClaims: myActiveFederalBlockClaims, openClaims: openClaims, openPRs: openPRs,
                reservedBlockIDs: reservedBlockIDs, excluded: excluded, modes: modes, steering: steering
            ) {
                return encodePick
            }
        }

        // 4. Layer 5 Adversarial / EN-FR bilingual check on done blocks that still need French or adversarial coverage
        if let advPick = pickAdversarialBilingual(
            for: provider, config: config, blocks: blocks, openPRs: openPRs, myMergedPRs: myMergedPRs, githubUser: githubUser,
            reservedBlockIDs: reservedBlockIDs, excluded: excluded, modes: modes, steering: steering,
            openPRInferredBlockIDs: openPRInferredBlockIDs,
            mergedPRInferredBlockIDs: mergedPRInferredBlockIDs
        ) {
            return advPick
        }

        // 5. Provincial & territorial structural builds
        if let provPick = pickProvincialBuild(
            for: provider, config: config, openClaims: openClaims,
            reservedBlockIDs: reservedBlockIDs, modes: modes, jurisdictions: jurisdictions
        ) {
            return provPick
        }

        // 6. Pending bill linting (F5 / tools/lint_bill.py)
        if modes.contains(.billLinting),
           !reservedBlockIDs.contains("federal-bill-lint"),
           !reservedBlockIDs.contains("work-\(provider.rawValue)-\(AssignmentKind.billLint.rawValue)-federal-bill-lint") {
            return WorkAssignment(
                kind: .billLint,
                blockID: "federal-bill-lint",
                blockTitle: "Parliament Bill L1–L3 Structure Check",
                reason: "Lint pending Parliament bills under tools/lint_bill.py",
                branchName: "bills/lint-\(provider.rawValue)"
            )
        }

        // 7. Flaw audits against official sources (report.txt) across selected repos
        if modes.contains(.flawFindings),
           !reservedBlockIDs.contains("corpus-audit"),
           !reservedBlockIDs.contains("work-\(provider.rawValue)-\(AssignmentKind.flawFinding.rawValue)-corpus-audit") {
            let repoSlug = pickAuditRepo(config: config, jurisdictions: jurisdictions)
            return WorkAssignment(
                kind: .flawFinding,
                blockID: "corpus-audit",
                blockTitle: "Published rules & structural audit (\(repoSlug))",
                reason: "Audit published outputs against official statutory sources (report.txt)",
                branchName: "audit/\(provider.rawValue)-\(Int(Date().timeIntervalSince1970))",
                targetRepoSlug: repoSlug,
                briefURL: "https://law.nshipyard.com/report.txt"
            )
        }

        // 8. Scope / layout / machinery proposals
        if modes.contains(.roadmapProposals),
           !reservedBlockIDs.contains("machinery-proposal"),
           !reservedBlockIDs.contains("work-\(provider.rawValue)-\(AssignmentKind.roadmapProposal.rawValue)-machinery-proposal") {
            return WorkAssignment(
                kind: .roadmapProposal,
                blockID: "machinery-proposal",
                blockTitle: "One-Page Scope or Machinery Proposal",
                reason: "Draft a CONTRIBUTING.md layout/machinery proposal aligned with steering",
                branchName: "proposal/\(provider.rawValue)"
            )
        }

        return nil
    }

    private static func pickJudgingCandidate(
        for provider: ProviderID,
        config: AppConfig,
        blocks: [RulesBlock],
        judgementQueue: [JudgementQueueItem],
        openPRs: [GitHubPRInfo],
        myMergedPRs: [CompletedPRInfo],
        githubUser: String?,
        reservedBlockIDs: Set<String>,
        excluded: Set<String>,
        modes: Set<WorkMode>,
        steering: SteeringProfile,
        openPRInferredBlockIDs: [Int: String],
        mergedPRInferredBlockIDs: [Int: String]
    ) -> WorkAssignment? {
        guard modes.contains(.crossFamilyJudging) else { return nil }

        // First prioritize official Judgement Queue items whose writerFamily differs from provider
        let queueByID = Dictionary(uniqueKeysWithValues: judgementQueue.map { ($0.id, $0) })
        let queuedCandidates = blocks
            .filter { $0.status == "done" }
            .filter { queueByID[$0.id] != nil }
            .filter { !excluded.contains($0.id) }
            .filter { !reservedBlockIDs.contains($0.id) && !reservedBlockIDs.contains("judge-\(provider.rawValue)-\($0.id)") }
            .filter { !hasVerification(block: $0, from: provider) }
            .filter { !hasPendingOpenPR(forBlockID: $0.id, provider: provider, openPRs: openPRs, githubUser: githubUser, inferredBlockIDs: openPRInferredBlockIDs) }
            .filter { !hasMergedJudgingPR(forBlockID: $0.id, provider: provider, myMergedPRs: myMergedPRs, inferredBlockIDs: mergedPRInferredBlockIDs) }
            .filter { block in
                guard let q = queueByID[block.id] else { return false }
                return !matchesFamily(q.writerFamily, provider: provider)
            }
            .sorted { lhs, rhs in
                let ls = priorityScore(block: lhs, areas: config.areasOfInterest, steering: steering)
                let rs = priorityScore(block: rhs, areas: config.areasOfInterest, steering: steering)
                if ls != rs { return ls < rs }
                return lhs.id < rhs.id
            }

        if let qPick = queuedCandidates.first, let qItem = queueByID[qPick.id] {
            return WorkAssignment(
                kind: .crossFamilyJudge,
                blockID: qPick.id,
                blockTitle: qPick.title,
                reason: "Judgement Queue priority (awaiting cross-family check from \(provider.modelFamily))",
                branchName: "judge/\(qPick.id)-\(provider.rawValue)",
                briefURL: qItem.briefUrl ?? "https://law.nshipyard.com/b/\(qPick.id)/agent.txt",
                statementHash: qPick.statementHash
            )
        }

        // Then pick remaining done blocks needing independent verification from this family
        let candidates = blocks
            .filter { $0.status == "done" }
            .filter { !excluded.contains($0.id) }
            .filter { !reservedBlockIDs.contains($0.id) && !reservedBlockIDs.contains("judge-\(provider.rawValue)-\($0.id)") }
            .filter { !hasVerification(block: $0, from: provider) }
            .filter { !hasPendingOpenPR(forBlockID: $0.id, provider: provider, openPRs: openPRs, githubUser: githubUser, inferredBlockIDs: openPRInferredBlockIDs) }
            .filter { !hasMergedJudgingPR(forBlockID: $0.id, provider: provider, myMergedPRs: myMergedPRs, inferredBlockIDs: mergedPRInferredBlockIDs) }
            .filter { block in
                guard let q = queueByID[block.id] else { return true }
                return !matchesFamily(q.writerFamily, provider: provider)
            }
            .sorted { lhs, rhs in
                let ls = priorityScore(block: lhs, areas: config.areasOfInterest, steering: steering)
                let rs = priorityScore(block: rhs, areas: config.areasOfInterest, steering: steering)
                if ls != rs { return ls < rs }
                if lhs.verifications.count != rhs.verifications.count {
                    return lhs.verifications.count < rhs.verifications.count
                }
                return lhs.id < rhs.id
            }

        guard let pick = candidates.first else { return nil }
        return WorkAssignment(
            kind: .crossFamilyJudge,
            blockID: pick.id,
            blockTitle: pick.title,
            reason: "Done block missing \(provider.modelFamily) verification (0 claim lease risk)",
            branchName: "judge/\(pick.id)-\(provider.rawValue)",
            briefURL: "https://law.nshipyard.com/b/\(pick.id)/agent.txt",
            statementHash: pick.statementHash
        )
    }

    public static func isFixPR(_ pr: GitHubPRInfo) -> Bool {
        let refLower = pr.headRefName.lowercased()
        let titleLower = pr.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return refLower.hasPrefix("fix/")
            || titleLower.hasPrefix("fix")
            || titleLower.hasPrefix("draft fix")
    }

    public static func hasOpenFixPR(forIssueNumber issueNumber: Int, openPRs: [GitHubPRInfo]) -> Bool {
        openPRs.contains { pr in
            guard isFixPR(pr) else { return false }
            if !pr.primaryLinkedIssueNumbers.isEmpty {
                return pr.primaryLinkedIssueNumbers.contains(issueNumber)
            }
            return pr.referencedIssueNumbers.contains(issueNumber)
        }
    }

    private static func openFixPR(forFinding finding: SiteFindingItem, openPRs: [GitHubPRInfo]) -> GitHubPRInfo? {
        let matches = openPRs.filter { pr in
            guard isFixPR(pr) else { return false }

            if !pr.primaryLinkedIssueNumbers.isEmpty {
                return finding.issueNumber != nil && pr.primaryLinkedIssueNumbers.contains(finding.issueNumber!)
            }
            if let issueNumber = finding.issueNumber, pr.referencedIssueNumbers.contains(issueNumber) {
                return true
            }
            return matchesBlockIDToken(finding.id, in: pr.headRefName)
                || matchesBlockIDToken(finding.id, in: pr.title)
        }
        return matches.first(where: { !$0.isDraft }) ?? matches.first
    }

    private static func allPrimaryFindingsConfirmed(for pr: GitHubPRInfo, openFindings: [SiteFindingItem]) -> Bool {
        for num in pr.primaryLinkedIssueNumbers {
            if let linked = openFindings.first(where: { $0.issueNumber == num }),
               linked.status.lowercased() != "confirmed" {
                return false
            }
        }
        return true
    }

    private static func orphanedDraftCleanupReason(
        for pr: GitHubPRInfo,
        openFindings: [SiteFindingItem],
        openIssueNumbers: Set<Int>,
        openIssuesComplete: Bool
    ) -> String? {
        guard pr.isDraft, isFixPR(pr), !pr.primaryLinkedIssueNumbers.isEmpty else { return nil }

        let linkedKnown = pr.primaryLinkedIssueNumbers.compactMap { num in
            openFindings.first(where: { $0.issueNumber == num })
        }
        if linkedKnown.contains(where: { $0.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "confirmed" }) {
            return nil
        }

        if openIssuesComplete && pr.primaryLinkedIssueNumbers.allSatisfy({ !openIssueNumbers.contains($0) }) {
            return "linked finding issue closed"
        }

        let linkedOpen = linkedKnown
        guard !linkedOpen.isEmpty else { return nil }
        let allTerminal = linkedOpen.allSatisfy { item in
            let st = item.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["already-known", "out-of-scope", "rejected", "withdrawn", "fixed", "closed"].contains(st) {
                return true
            }
            return st == "not-reproduced" && item.determinationFamilies.count >= 2
        }
        guard allTerminal else { return nil }
        let labels = Array(Set(linkedOpen.map { $0.status.lowercased() })).sorted().joined(separator: ", ")
        return "linked finding \(labels)"
    }

    public static func findingSlug(for finding: SiteFindingItem) -> String {
        let normalized = finding.id
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9._-]+"#, with: "-", options: .regularExpression)
            .replacingOccurrences(of: #"-{2,}"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return normalized.isEmpty ? "finding-\(finding.issueNumber ?? 0)" : normalized
    }

    public static func findingBranchSlug(for finding: SiteFindingItem) -> String {
        let base = findingSlug(for: finding)
        guard let issueNumber = finding.issueNumber, issueNumber > 0 else {
            return base
        }
        let numStr = "\(issueNumber)"
        if base == "gh-\(numStr)" || base == "finding-\(numStr)" || base.hasSuffix("-gh-\(numStr)") {
            return base
        }
        return "\(base)-gh-\(numStr)"
    }

    public static func recentPRFeedbackCooldownKeys(
        from history: [RunLogEntry],
        now: Date = Date(),
        cooldownSeconds: TimeInterval = 2 * 3600
    ) -> Set<String> {
        var keys = Set<String>()
        for entry in history {
            guard entry.assignmentKind == .prFeedback, entry.succeeded else { continue }
            let completedAt = entry.timestamp.addingTimeInterval(max(0, entry.durationSeconds))
            if now.timeIntervalSince(completedAt) < cooldownSeconds {
                keys.insert("prfb-\(entry.blockID)")
            }
        }
        return keys
    }

    public static func recentActiveClaimCooldownKeys(
        from history: [RunLogEntry],
        now: Date = Date(),
        cooldownSeconds: TimeInterval = 15 * 60
    ) -> Set<String> {
        var keys = Set<String>()
        for entry in history {
            guard entry.assignmentKind == .activeClaim, entry.succeeded else { continue }
            let completedAt = entry.timestamp.addingTimeInterval(max(0, entry.durationSeconds))
            if now.timeIntervalSince(completedAt) < cooldownSeconds {
                keys.insert("claim-\(entry.blockID)")
            }
        }
        return keys
    }

    public static func recentBlockAttemptCooldownKeys(
        from history: [RunLogEntry],
        now: Date = Date(),
        judgeCooldownSeconds: TimeInterval = 6 * 3600,
        workCooldownSeconds: TimeInterval = 2 * 3600
    ) -> Set<String> {
        var keys = Set<String>()
        for entry in history where entry.succeeded {
            let completedAt = entry.timestamp.addingTimeInterval(max(0, entry.durationSeconds))
            let elapsed = now.timeIntervalSince(completedAt)
            switch entry.assignmentKind {
            case .crossFamilyJudge:
                if elapsed < judgeCooldownSeconds {
                    keys.insert("judge-\(entry.provider.rawValue)-\(entry.blockID)")
                }
            case .adversarialBilingual:
                if elapsed < judgeCooldownSeconds {
                    keys.insert("adv-\(entry.provider.rawValue)-\(entry.blockID)")
                }
            case .claimAndEncode, .provincialBuild, .billLint, .flawFinding, .roadmapProposal:
                if elapsed < workCooldownSeconds {
                    keys.insert("work-\(entry.provider.rawValue)-\(entry.assignmentKind.rawValue)-\(entry.blockID)")
                }
            case .activeClaim, .prFeedback, .findingDetermination, .findingFix:
                break
            }
        }
        return keys
    }

    public struct CloseOutSummary: Equatable, Sendable {
        public var actionableReadyPRs: Int
        public var humanFeedbackPRs: Int
        public var promotableDraftPRs: Int
        public var orphanedDraftPRs: Int
        public var activeClaims: Int

        public init(
            actionableReadyPRs: Int = 0,
            humanFeedbackPRs: Int = 0,
            promotableDraftPRs: Int = 0,
            orphanedDraftPRs: Int = 0,
            activeClaims: Int = 0
        ) {
            self.actionableReadyPRs = actionableReadyPRs
            self.humanFeedbackPRs = humanFeedbackPRs
            self.promotableDraftPRs = promotableDraftPRs
            self.orphanedDraftPRs = orphanedDraftPRs
            self.activeClaims = activeClaims
        }

        public var totalItems: Int {
            actionableReadyPRs + humanFeedbackPRs + promotableDraftPRs + orphanedDraftPRs + activeClaims
        }

        public var compactLabel: String {
            var parts: [String] = []
            if actionableReadyPRs > 0 {
                parts.append(actionableReadyPRs == 1 ? "1 Ready PR" : "\(actionableReadyPRs) Ready PRs")
            }
            if humanFeedbackPRs > 0 {
                parts.append(humanFeedbackPRs == 1 ? "1 Feedback PR" : "\(humanFeedbackPRs) Feedback PRs")
            }
            if promotableDraftPRs > 0 {
                parts.append(promotableDraftPRs == 1 ? "1 Draft Promotion" : "\(promotableDraftPRs) Draft Promotions")
            }
            if orphanedDraftPRs > 0 {
                parts.append(orphanedDraftPRs == 1 ? "1 Orphan Draft" : "\(orphanedDraftPRs) Orphan Drafts")
            }
            if activeClaims > 0 {
                parts.append(activeClaims == 1 ? "1 Claim" : "\(activeClaims) Claims")
            }
            return parts.isEmpty ? "Nothing hanging" : parts.joined(separator: " · ")
        }
    }

    public static func summarizeCloseOutItems(
        config: AppConfig,
        blocks: [RulesBlock],
        openClaims: [GitHubClaimInfo],
        openPRs: [GitHubPRInfo],
        githubUser: String?,
        reservedBlockIDs: Set<String> = [],
        openFindings: [SiteFindingItem] = [],
        openIssueNumbers: Set<Int> = [],
        openIssuesComplete: Bool = false,
        myMergedPRs: [CompletedPRInfo] = []
    ) -> CloseOutSummary {
        guard let userLower = githubUser?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !userLower.isEmpty else {
            return CloseOutSummary()
        }

        let modes = Set(config.enabledWorkModes)
        let sortedBlockIDs = blocks.map(\.id).sorted { $0.count > $1.count }
        let openPRInferredBlockIDs = Dictionary(
            openPRs.compactMap { pr -> (Int, String)? in
                guard let id = inferBlockID(fromTitle: pr.title, headRef: pr.headRefName, sortedBlockIDs: sortedBlockIDs) else {
                    return nil
                }
                return (pr.number, id)
            },
            uniquingKeysWith: { first, _ in first }
        )
        let mergedPRInferredBlockIDs = Dictionary(
            myMergedPRs.compactMap { pr -> (Int, String)? in
                guard let id = inferBlockID(fromTitle: pr.title, headRef: pr.headRefName, sortedBlockIDs: sortedBlockIDs) else {
                    return nil
                }
                return (pr.number, id)
            },
            uniquingKeysWith: { first, _ in first }
        )

        let myOpenPRs = openPRs.filter { $0.authorLogin.lowercased() == userLower }
        var seenPRNumbers = Set<Int>()
        var readyCount = 0
        var feedbackCount = 0
        var orphanCount = 0
        var promoteCount = 0
        var claimCount = 0

        if modes.contains(.prFeedbackAndClaims) {
            for pr in myOpenPRs where pr.needsAttention {
                let blockID = openPRInferredBlockIDs[pr.number] ?? "pr-\(pr.number)"
                if reservedBlockIDs.contains(blockID)
                    || reservedBlockIDs.contains("pr-\(pr.number)")
                    || reservedBlockIDs.contains("prfb-\(blockID)") {
                    continue
                }
                let isHumanFeedback = pr.hasUnaddressedFeedback || pr.reviewDecision?.uppercased() == "CHANGES_REQUESTED"
                if !pr.isDraft {
                    readyCount += 1
                    seenPRNumbers.insert(pr.number)
                } else if isHumanFeedback {
                    feedbackCount += 1
                    seenPRNumbers.insert(pr.number)
                }
            }

            for pr in myOpenPRs where pr.isDraft && !seenPRNumbers.contains(pr.number) {
                if orphanedDraftCleanupReason(
                    for: pr,
                    openFindings: openFindings,
                    openIssueNumbers: openIssueNumbers,
                    openIssuesComplete: openIssuesComplete
                ) != nil {
                    let blockID = openPRInferredBlockIDs[pr.number] ?? "pr-\(pr.number)"
                    if reservedBlockIDs.contains(blockID) || reservedBlockIDs.contains("pr-\(pr.number)") { continue }
                    orphanCount += 1
                    seenPRNumbers.insert(pr.number)
                }
            }

            for claim in openClaims where claim.authorLogin.lowercased() == userLower {
                guard let blockID = claim.blockID else { continue }
                if reservedBlockIDs.contains(blockID) { continue }
                if hasOpenPR(forClaim: claim, openPRs: myOpenPRs, inferredBlockIDs: openPRInferredBlockIDs) { continue }
                if hasMergedPR(forClaim: claim, myMergedPRs: myMergedPRs, inferredBlockIDs: mergedPRInferredBlockIDs) { continue }
                if claim.isAwaitingSteward && (claim.hoursRemainingInLease() ?? 48.0) > 12.0 { continue }
                claimCount += 1
            }
        }

        if modes.contains(.findingDetermination), !config.steeringProfile.openDraftPRsOnly {
            let selectedSlugs = Set(config.selectedJurisdictions.map(\.siteSlug))
            let selectedRepos = Set(config.selectedJurisdictions.map(\.repoSlug))
            for finding in openFindings where finding.status.lowercased() == "confirmed" {
                let safeSlug = findingSlug(for: finding)
                let branchSlug = findingBranchSlug(for: finding)
                if reservedBlockIDs.contains(finding.id)
                    || reservedBlockIDs.contains(safeSlug)
                    || reservedBlockIDs.contains(branchSlug) {
                    continue
                }
                if let issueNum = finding.issueNumber,
                   reservedBlockIDs.contains("finding-\(issueNum)") || reservedBlockIDs.contains("gh-\(issueNum)") {
                    continue
                }
                let jurSlug = finding.jurisdiction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard selectedRepos.contains(finding.repoFullName) || selectedSlugs.contains(jurSlug) else { continue }
                guard let draftPR = openFixPR(forFinding: finding, openPRs: openPRs),
                      draftPR.isDraft,
                      draftPR.authorLogin.lowercased() == userLower,
                      !reservedBlockIDs.contains("pr-\(draftPR.number)"),
                      !seenPRNumbers.contains(draftPR.number),
                      allPrimaryFindingsConfirmed(for: draftPR, openFindings: openFindings) else {
                    continue
                }
                promoteCount += 1
                seenPRNumbers.insert(draftPR.number)
            }
        }

        return CloseOutSummary(
            actionableReadyPRs: readyCount,
            humanFeedbackPRs: feedbackCount,
            promotableDraftPRs: promoteCount,
            orphanedDraftPRs: orphanCount,
            activeClaims: claimCount
        )
    }

    private static func hasMergedFixPR(forFinding finding: SiteFindingItem, myMergedPRs: [CompletedPRInfo]) -> Bool {
        guard let issueNum = finding.issueNumber else { return false }
        let refPattern = "(?i)(?:^|[-/_])(?:finding|gh)-\(issueNum)(?:$|[-/_])"
        return myMergedPRs.contains { pr in
            let headLower = pr.headRefName.lowercased()
            let titleLower = pr.title.lowercased()
            let isFix = headLower.hasPrefix("fix/")
                || headLower.contains("/fix-")
                || titleLower.hasPrefix("fix ")
                || titleLower.hasPrefix("fix:")
            guard isFix else { return false }
            if GitHubPRInfo.extractPrimaryLinkedIssueNumbers(title: pr.title, headRefName: pr.headRefName, body: pr.body).contains(issueNum) {
                return true
            }
            return headLower.range(of: refPattern, options: .regularExpression) != nil
        }
    }

    private static func pickFindingWork(
        for provider: ProviderID,
        config: AppConfig,
        openFindings: [SiteFindingItem],
        openPRs: [GitHubPRInfo],
        myMergedPRs: [CompletedPRInfo] = [],
        githubUser: String?,
        reservedBlockIDs: Set<String>,
        modes: Set<WorkMode>,
        fixesOnly: Bool,
        promoteExistingDraftsOnly: Bool = false,
        now: Date = Date()
    ) -> WorkAssignment? {
        guard modes.contains(.findingDetermination) else { return nil }
        let selectedSlugs = Set(config.selectedJurisdictions.map(\.siteSlug))
        let selectedRepos = Set(config.selectedJurisdictions.map(\.repoSlug))
        let userLower = githubUser?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let eligible = openFindings.filter { finding in
            let safeSlug = findingSlug(for: finding)
            let branchSlug = findingBranchSlug(for: finding)
            if reservedBlockIDs.contains(finding.id)
                || reservedBlockIDs.contains(safeSlug)
                || reservedBlockIDs.contains(branchSlug) {
                return false
            }
            if let issueNum = finding.issueNumber,
               reservedBlockIDs.contains("finding-\(issueNum)") || reservedBlockIDs.contains("gh-\(issueNum)") {
                return false
            }
            let jurSlug = finding.jurisdiction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let repoMatches = selectedRepos.contains(finding.repoFullName) || selectedSlugs.contains(jurSlug)
            guard repoMatches else { return false }

            let st = finding.status.lowercased()
            if st == "confirmed" {
                if let existingPR = openFixPR(forFinding: finding, openPRs: openPRs) {
                    guard existingPR.isDraft,
                          !config.steeringProfile.openDraftPRsOnly,
                          let userLower, !userLower.isEmpty,
                          existingPR.authorLogin.lowercased() == userLower,
                          !reservedBlockIDs.contains("pr-\(existingPR.number)"),
                          allPrimaryFindingsConfirmed(for: existingPR, openFindings: openFindings) else {
                        return false
                    }
                    return true
                }
                if hasMergedFixPR(forFinding: finding, myMergedPRs: myMergedPRs) {
                    return false
                }
                if let reporter = finding.reporterGithub?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !reporter.isEmpty,
                   reporter != userLower,
                   let confirmedAt = finding.confirmedAt,
                   now.timeIntervalSince(confirmedAt) < 7 * 86400 {
                    return false
                }
                return true
            }
            if fixesOnly {
                return false
            }
            if st == "awaiting-validation" || st == "in-review" || st == "open" || st == "not-reproduced" {
                if st == "not-reproduced" {
                    guard finding.determinationFamilies.count == 1 else { return false }
                } else if finding.hasExistingDetermination {
                    return false
                }
                if let userLower, !userLower.isEmpty,
                   finding.determinationCommenters.contains(where: { $0.lowercased() == userLower }) {
                    return false
                }
                if finding.determinationFamilies.contains(where: { matchesFamily($0, provider: provider) }) {
                    return false
                }
                if finding.reporterFamily == nil,
                   let userLower, !userLower.isEmpty,
                   finding.reporterGithub?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == userLower {
                    return false
                }
                return !matchesFamily(finding.reporterFamily, provider: provider)
            }
            return false
        }

        let draftConfirmedPick = eligible.first { item in
            item.status.lowercased() == "confirmed"
                && openFixPR(forFinding: item, openPRs: openPRs)?.isDraft == true
        }
        let chosenFixItem = draftConfirmedPick
            ?? (promoteExistingDraftsOnly ? nil : eligible.first(where: { $0.status.lowercased() == "confirmed" }))

        if let fixItem = chosenFixItem {
            let safeSlug = findingSlug(for: fixItem)
            let branchSlug = findingBranchSlug(for: fixItem)
            if let draftPR = openFixPR(forFinding: fixItem, openPRs: openPRs), draftPR.isDraft {
                let branch = draftPR.headRefName.isEmpty ? "fix/\(branchSlug)-\(provider.rawValue)" : draftPR.headRefName
                return WorkAssignment(
                    kind: .findingFix,
                    blockID: safeSlug,
                    blockTitle: "Promote Draft PR #\(draftPR.number) (\(fixItem.id)): \(fixItem.claimText)",
                    reason: "Gate 4 confirmed finding — verify & promote Draft PR #\(draftPR.number) to ready",
                    branchName: branch,
                    prNumber: draftPR.number,
                    existingHeadRef: draftPR.headRefName,
                    targetRepoSlug: fixItem.repoFullName,
                    briefURL: fixItem.briefUrl ?? "https://law.nshipyard.com/report.txt",
                    findingIssueNumber: fixItem.issueNumber,
                    findingIssueURL: fixItem.issueUrl
                )
            }
            return WorkAssignment(
                kind: .findingFix,
                blockID: safeSlug,
                blockTitle: "Fix \(fixItem.id): \(fixItem.claimText)",
                reason: "Gate 4 confirmed finding — claim & prepare fix PR",
                branchName: "fix/\(branchSlug)-\(provider.rawValue)",
                targetRepoSlug: fixItem.repoFullName,
                briefURL: fixItem.briefUrl ?? "https://law.nshipyard.com/report.txt",
                findingIssueNumber: fixItem.issueNumber,
                findingIssueURL: fixItem.issueUrl
            )
        }

        if !fixesOnly && !promoteExistingDraftsOnly, let reviewItem = eligible.first {
            let safeSlug = findingSlug(for: reviewItem)
            let branchSlug = findingBranchSlug(for: reviewItem)
            let isDisputed = reviewItem.status.lowercased() == "not-reproduced"
            let reason = isDisputed
                ? "Gate 3 third-family adjudication (\(provider.modelFamily)) — reporter pack vs Gate 3 disagreement"
                : "Gate 3 independent cross-family determination (\(provider.modelFamily))"
            return WorkAssignment(
                kind: .findingDetermination,
                blockID: safeSlug,
                blockTitle: "Determine \(reviewItem.id): \(reviewItem.claimText)",
                reason: reason,
                branchName: "finding/\(branchSlug)-\(provider.rawValue)",
                targetRepoSlug: reviewItem.repoFullName,
                briefURL: reviewItem.briefUrl ?? "https://law.nshipyard.com/report.txt",
                findingIssueNumber: reviewItem.issueNumber,
                findingIssueURL: reviewItem.issueUrl
            )
        }

        return nil
    }

    private static func pickEncodingCandidate(
        for provider: ProviderID,
        config: AppConfig,
        blocks: [RulesBlock],
        doneIDs: Set<String>,
        myFederalRuleClaims: [GitHubClaimInfo],
        openClaims: [GitHubClaimInfo],
        openPRs: [GitHubPRInfo],
        reservedBlockIDs: Set<String>,
        excluded: Set<String>,
        modes: Set<WorkMode>,
        steering: SteeringProfile
    ) -> WorkAssignment? {
        guard modes.contains(.claimAndEncode),
              steering.allowOpeningNewClaims,
              myFederalRuleClaims.isEmpty else {
            return nil
        }

        let candidates = blocks
            .filter { $0.status == "unclaimed" }
            .filter { !excluded.contains($0.id) }
            .filter {
                !reservedBlockIDs.contains($0.id)
                    && !reservedBlockIDs.contains("work-\(provider.rawValue)-\(AssignmentKind.claimAndEncode.rawValue)-\($0.id)")
            }
            .filter { !isClaimedOrInReview(blockID: $0.id, openClaims: openClaims, openPRs: openPRs) }
            .filter { $0.dependsOn.allSatisfy { doneIDs.contains($0) } }
            .sorted { lhs, rhs in
                let ls = priorityScore(block: lhs, areas: config.areasOfInterest, steering: steering)
                let rs = priorityScore(block: rhs, areas: config.areasOfInterest, steering: steering)
                if ls != rs { return ls < rs }
                return lhs.id < rhs.id
            }

        guard let pick = candidates.first else { return nil }
        return WorkAssignment(
            kind: .claimAndEncode,
            blockID: pick.id,
            blockTitle: pick.title,
            reason: "Unclaimed block matching your steering & areas (deps met)",
            branchName: "rules/\(pick.id)-\(provider.rawValue)",
            briefURL: "https://law.nshipyard.com/b/\(pick.id)/agent.txt",
            statementHash: pick.statementHash
        )
    }

    private static func pickAdversarialBilingual(
        for provider: ProviderID,
        config: AppConfig,
        blocks: [RulesBlock],
        openPRs: [GitHubPRInfo],
        myMergedPRs: [CompletedPRInfo],
        githubUser: String?,
        reservedBlockIDs: Set<String>,
        excluded: Set<String>,
        modes: Set<WorkMode>,
        steering: SteeringProfile,
        openPRInferredBlockIDs: [Int: String],
        mergedPRInferredBlockIDs: [Int: String]
    ) -> WorkAssignment? {
        guard modes.contains(.adversarialBilingual) else { return nil }
        let candidates = blocks
            .filter { $0.status == "done" }
            .filter { !excluded.contains($0.id) }
            .filter { !reservedBlockIDs.contains($0.id) && !reservedBlockIDs.contains("adv-\(provider.rawValue)-\($0.id)") }
            .filter { !hasVerification(block: $0, from: provider) }
            .filter { !hasPendingOpenPR(forBlockID: $0.id, provider: provider, openPRs: openPRs, githubUser: githubUser, inferredBlockIDs: openPRInferredBlockIDs) }
            .filter { !hasMergedJudgingPR(forBlockID: $0.id, provider: provider, myMergedPRs: myMergedPRs, inferredBlockIDs: mergedPRInferredBlockIDs) }
            .filter { block in
                let needsFrench = block.verifications.contains {
                    $0.notChecked.contains(where: { $0.localizedCaseInsensitiveContains("french") })
                }
                let hasAdversarial = block.verifications.contains {
                    ($0.layer ?? "").lowercased().contains("adversarial")
                }
                return needsFrench || (!block.verifications.isEmpty && !hasAdversarial)
            }
            .sorted { lhs, rhs in
                let ls = priorityScore(block: lhs, areas: config.areasOfInterest, steering: steering)
                let rs = priorityScore(block: rhs, areas: config.areasOfInterest, steering: steering)
                if ls != rs { return ls < rs }
                return lhs.id < rhs.id
            }

        guard let pick = candidates.first else { return nil }
        return WorkAssignment(
            kind: .adversarialBilingual,
            blockID: pick.id,
            blockTitle: pick.title,
            reason: "Layer 5 adversarial error-pattern & EN/FR bilingual parity check",
            branchName: "adversarial/\(pick.id)-\(provider.rawValue)",
            briefURL: "https://law.nshipyard.com/b/\(pick.id)/agent.txt",
            statementHash: pick.statementHash
        )
    }

    private static func pickProvincialBuild(
        for provider: ProviderID,
        config: AppConfig,
        openClaims: [GitHubClaimInfo],
        reservedBlockIDs: Set<String>,
        modes: Set<WorkMode>,
        jurisdictions: [SiteJurisdictionInfo]
    ) -> WorkAssignment? {
        guard modes.contains(.provincialBuilds),
              config.steeringProfile.allowOpeningNewClaims else {
            return nil
        }
        let liveBySlug = Dictionary(uniqueKeysWithValues: jurisdictions.map { ($0.slug, $0) })

        for j in config.selectedJurisdictions where j != .federal {
            let blockID = "lean-\(j.siteSlug)-law"
            if reservedBlockIDs.contains(blockID)
                || reservedBlockIDs.contains("work-\(provider.rawValue)-\(AssignmentKind.provincialBuild.rawValue)-\(blockID)") {
                continue
            }
            let liveStatus: JurisdictionStatus
            if let live = liveBySlug[j.siteSlug] {
                liveStatus = SiteDataParser.jurisdictionStatus(fromSiteStatus: live.status, slug: j.siteSlug)
            } else {
                liveStatus = j.status
            }
            guard liveStatus == .notStarted else { continue }
            if openClaims.contains(where: { $0.blockID == blockID || $0.title.contains(blockID) }) {
                continue
            }
            return WorkAssignment(
                kind: .provincialBuild,
                blockID: blockID,
                blockTitle: "\(j.displayName) structural & cross-reference build",
                reason: "Unstarted jurisdiction selected by user — licence gate first, then Claim: \(blockID)",
                branchName: "jurisdiction/\(j.siteSlug)-\(provider.rawValue)",
                targetRepoSlug: j.repoSlug,
                briefURL: j.siteURL
            )
        }
        return nil
    }

    private static func pickBillLint(
        for provider: ProviderID,
        reservedBlockIDs: Set<String>,
        modes: Set<WorkMode>
    ) -> WorkAssignment? {
        guard modes.contains(.billLinting), !reservedBlockIDs.contains("federal-bill-lint") else {
            return nil
        }
        return WorkAssignment(
            kind: .billLint,
            blockID: "federal-bill-lint",
            blockTitle: "Parliament Bill L1–L3 Structure Check",
            reason: "Lint pending Parliament bills under tools/lint_bill.py",
            branchName: "bills/lint-\(provider.rawValue)"
        )
    }

    private static func pickAuditRepo(config: AppConfig, jurisdictions: [SiteJurisdictionInfo]) -> String {
        let liveBySlug = Dictionary(uniqueKeysWithValues: jurisdictions.map { ($0.slug, $0) })
        for j in config.selectedJurisdictions where j != .federal {
            let liveStatus: JurisdictionStatus = liveBySlug[j.siteSlug].map {
                SiteDataParser.jurisdictionStatus(fromSiteStatus: $0.status, slug: j.siteSlug)
            } ?? j.status
            if liveStatus == .structuralDone || liveStatus == .rulesActive {
                if let repoURL = liveBySlug[j.siteSlug]?.repoUrl {
                    return SiteDataParser.repoFullName(fromRepoUrl: repoURL, fallbackRepo: j.repoSlug)
                }
                return j.repoSlug
            }
        }
        return "richardsondx/lean-canadian-law"
    }

    public static func suggestedBlocks(
        config: AppConfig,
        blocks: [RulesBlock],
        openClaims: [GitHubClaimInfo],
        openPRs: [GitHubPRInfo],
        limit: Int = 6
    ) -> [RulesBlock] {
        let doneIDs = Set(blocks.filter { $0.status == "done" }.map(\.id))
        let excluded = Set(config.steeringProfile.excludedBlockIDs)
        let sorted = blocks
            .filter { block in
                if excluded.contains(block.id) { return false }
                if block.status == "done" { return true }
                if block.status == "unclaimed" {
                    return !isClaimedOrInReview(blockID: block.id, openClaims: openClaims, openPRs: openPRs)
                        && block.dependsOn.allSatisfy { doneIDs.contains($0) }
                }
                return false
            }
            .sorted { lhs, rhs in
                let ls = priorityScore(block: lhs, areas: config.areasOfInterest, steering: config.steeringProfile)
                let rs = priorityScore(block: rhs, areas: config.areasOfInterest, steering: config.steeringProfile)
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
        if openPRs.contains(where: { matchesBlockIDToken(blockID, in: $0.title) || matchesBlockIDToken(blockID, in: $0.headRefName) }) {
            return true
        }
        return false
    }

    private static func hasOpenPR(
        forClaim claim: GitHubClaimInfo,
        openPRs: [GitHubPRInfo],
        inferredBlockIDs: [Int: String]
    ) -> Bool {
        openPRs.contains { pr in
            if pr.referencedIssueNumbers.contains(claim.number) {
                return true
            }
            guard let blockID = claim.blockID, !blockID.isEmpty else {
                return false
            }
            let refLower = pr.headRefName.lowercased()
            if refLower.hasPrefix("judge/") || refLower.hasPrefix("adversarial/") {
                return false
            }
            return inferredBlockIDs[pr.number] == blockID
                || matchesBlockIDToken(blockID, in: pr.headRefName)
                || matchesBlockIDToken(blockID, in: pr.title)
        }
    }

    private static func hasMergedPR(
        forClaim claim: GitHubClaimInfo,
        myMergedPRs: [CompletedPRInfo],
        inferredBlockIDs: [Int: String]
    ) -> Bool {
        myMergedPRs.contains { pr in
            let refs = GitHubPRInfo.extractReferencedIssueNumbers(from: "\(pr.title)\n\(pr.body)")
            if refs.contains(claim.number) {
                return true
            }
            if let mergedAt = pr.mergedAt, let updatedAt = claim.updatedAt,
               mergedAt < updatedAt.addingTimeInterval(-30 * 86400) {
                return false
            }
            guard let blockID = claim.blockID, !blockID.isEmpty else {
                return false
            }
            let refLower = pr.headRefName.lowercased()
            if refLower.hasPrefix("judge/") || refLower.hasPrefix("adversarial/") {
                return false
            }
            return inferredBlockIDs[pr.number] == blockID
                || matchesBlockIDToken(blockID, in: pr.headRefName)
                || matchesBlockIDToken(blockID, in: pr.title)
                || matchesBlockIDToken(blockID, in: pr.body)
        }
    }

    private static func hasPendingOpenPR(
        forBlockID blockID: String,
        provider: ProviderID,
        openPRs: [GitHubPRInfo],
        githubUser: String?,
        inferredBlockIDs: [Int: String]
    ) -> Bool {
        let userLower = githubUser?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerBlockID = blockID.lowercased()
        return openPRs.contains { pr in
            let isRelevant = (userLower != nil && !userLower!.isEmpty && pr.authorLogin.lowercased() == userLower!)
                || matchesFamily(pr.headRefName, provider: provider)
                || matchesFamily(pr.title, provider: provider)
            guard isRelevant else { return false }

            return inferredBlockIDs[pr.number] == blockID
                || matchesLoweredBlockIDToken(lowerBlockID, in: pr.headRefName.lowercased())
                || matchesLoweredBlockIDToken(lowerBlockID, in: pr.title.lowercased())
        }
    }

    private static func hasMergedJudgingPR(
        forBlockID blockID: String,
        provider: ProviderID,
        myMergedPRs: [CompletedPRInfo],
        inferredBlockIDs: [Int: String]
    ) -> Bool {
        let lowerBlockID = blockID.lowercased()
        return myMergedPRs.contains { pr in
            let isJudgingPR = pr.headRefName.lowercased().hasPrefix("judge/") || pr.kindLabel == "Verification"
            guard isJudgingPR else { return false }

            let isFamilyMatch = pr.headRefName.lowercased().contains("-\(provider.rawValue)")
                || matchesFamily(pr.headRefName, provider: provider)
                || matchesFamily(pr.title, provider: provider)
            guard isFamilyMatch else { return false }

            return inferredBlockIDs[pr.number] == blockID
                || matchesLoweredBlockIDToken(lowerBlockID, in: pr.headRefName.lowercased())
                || matchesLoweredBlockIDToken(lowerBlockID, in: pr.title.lowercased())
        }
    }

    private static let providerSuffixes = [
        "claude", "gemini", "codex", "openai", "anthropic", "google"
    ]

    private static func matchesBlockIDToken(_ blockID: String, in text: String) -> Bool {
        guard !blockID.isEmpty, !text.isEmpty else { return false }
        return matchesLoweredBlockIDToken(blockID.lowercased(), in: text.lowercased())
    }

    private static func matchesLoweredBlockIDToken(_ lowerBlockID: String, in lowerText: String) -> Bool {
        guard !lowerBlockID.isEmpty, !lowerText.isEmpty else { return false }
        var searchStart = lowerText.startIndex
        while let range = lowerText.range(of: lowerBlockID, range: searchStart..<lowerText.endIndex) {
            let validLeading: Bool
            if range.lowerBound == lowerText.startIndex {
                validLeading = true
            } else {
                let prev = lowerText[lowerText.index(before: range.lowerBound)]
                validLeading = !(prev.isASCII && (prev.isLetter || prev.isNumber))
            }

            let validTrailing: Bool
            if range.upperBound == lowerText.endIndex {
                validTrailing = true
            } else {
                let next = lowerText[range.upperBound]
                if !(next.isASCII && (next.isLetter || next.isNumber || next == "-")) {
                    validTrailing = true
                } else if next == "-" {
                    let afterHyphen = lowerText.index(after: range.upperBound)
                    let tail = lowerText[afterHyphen...]
                    validTrailing = providerSuffixes.contains { suffix in
                        guard tail.hasPrefix(suffix) else { return false }
                        let endIndex = tail.index(tail.startIndex, offsetBy: suffix.count)
                        if endIndex == tail.endIndex { return true }
                        let afterSuffix = tail[endIndex]
                        return !(afterSuffix.isASCII && (afterSuffix.isLetter || afterSuffix.isNumber))
                    }
                } else {
                    validTrailing = false
                }
            }

            if validLeading && validTrailing {
                return true
            }
            searchStart = range.upperBound
        }
        return false
    }

    private static func inferBlockID(fromTitle title: String, headRef: String, sortedBlockIDs: [String]) -> String? {
        if !sortedBlockIDs.isEmpty {
            for source in [headRef, title] where !source.isEmpty {
                if let matched = sortedBlockIDs.first(where: { matchesBlockIDToken($0, in: source) }) {
                    return matched
                }
            }
        }
        for source in [headRef, title] where !source.isEmpty {
            if let range = source.range(of: #"(pilot|ita|cc|ei|cpp|oas|eta|csfa|bia)-[a-z0-9-]+"#, options: .regularExpression) {
                var candidate = String(source[range]).lowercased()
                for suffix in providerSuffixes {
                    let dashSuffix = "-\(suffix)"
                    if candidate.hasSuffix(dashSuffix), candidate.count > dashSuffix.count {
                        candidate.removeLast(dashSuffix.count)
                        break
                    }
                }
                return candidate
            }
        }
        return nil
    }

    public static func inferBlockID(fromTitle title: String, headRef: String, blocks: [RulesBlock] = []) -> String? {
        let sortedIDs = blocks.isEmpty ? [] : blocks.map(\.id).sorted { $0.count > $1.count }
        return inferBlockID(fromTitle: title, headRef: headRef, sortedBlockIDs: sortedIDs)
    }
}
