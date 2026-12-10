import LeanLawBarCore
import SwiftUI

struct ActivityTabView: View {
    @ObservedObject var controller: AppController
    @State private var filter: ActivityFilter = .all

    enum ActivityFilter: String, CaseIterable {
        case all = "All"
        case inProgress = "In Progress"
        case completed = "Completed"
    }

    var body: some View {
        let summary = controller.activitySummary

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                scorecardSection(summary: summary)

                HStack(spacing: 4) {
                    ForEach(ActivityFilter.allCases, id: \.self) { f in
                        let selected = filter == f
                        Button {
                            filter = f
                        } label: {
                            Text(f.rawValue)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? BrandTheme.ink : BrandTheme.inkSoft)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    selected ? BrandTheme.card : Color.clear,
                                    in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                                )
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                                            .stroke(BrandTheme.line, lineWidth: 1)
                                    }
                                }
                                .contentShape(RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(BrandTheme.line, lineWidth: 1)
                )

                if filter == .all || filter == .inProgress {
                    inProgressSection(summary: summary)
                }

                if filter == .all || filter == .completed {
                    completedSection(summary: summary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 14)
        }
    }

    private func scorecardSection(summary: ActivitySummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                scoreTile(
                    title: "In Progress",
                    value: "\(summary.inProgressCount)",
                    color: summary.inProgressCount > 0 ? BrandTheme.overrideBlue : BrandTheme.inkSoft
                )
                scoreTile(
                    title: "Merged PRs",
                    value: "\(summary.mergedPRCount)",
                    color: summary.mergedPRCount > 0 ? BrandTheme.emeraldText : BrandTheme.inkSoft
                )
                scoreTile(
                    title: "Local Runs",
                    value: "\(summary.successfulLocalRuns)",
                    color: summary.successfulLocalRuns > 0 ? BrandTheme.ink : BrandTheme.inkSoft
                )
                scoreTile(
                    title: "Registry Done",
                    value: summary.projectTotalBlocks > 0
                        ? "\(summary.projectDoneBlocks)/\(summary.projectTotalBlocks)"
                        : "—",
                    color: BrandTheme.crimsonBadgeText
                )
            }

            if summary.projectTotalBlocks > 0 {
                let ratio = Double(summary.projectDoneBlocks) / Double(summary.projectTotalBlocks)
                ProgressView(value: ratio)
                    .tint(BrandTheme.crimson)
            }
        }
    }

    private func scoreTile(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(color)
                .monospacedDigit()
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(BrandTheme.inkSoft)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(BrandTheme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(BrandTheme.line, lineWidth: 1))
    }

    @ViewBuilder
    private func inProgressSection(summary: ActivitySummary) -> some View {
        BrandCard("In Progress", padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                if let idleMsg = controller.idleStatusExplanation {
                    Text(idleMsg)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(controller.concurrencyPlan.hostThrottled ? BrandTheme.amberText : BrandTheme.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                } else if controller.activeRuns.isEmpty
                    && controller.myOpenPRs.isEmpty
                    && controller.myOpenClaims.isEmpty
                    && controller.localWorktrees.isEmpty
                    && controller.claudeBurnStatus == nil {
                    Text("Nothing active right now. Flip Start or click Run Now on Overview.")
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                }

                if controller.concurrencyPlan.isDraining {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.right.circle.fill")
                            .foregroundStyle(BrandTheme.amberFill)
                            .font(.system(size: 11.5))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Draining \(controller.concurrencyPlan.excessCount) excess worker(s) → target \(controller.concurrencyPlan.effectiveGlobalTarget)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(BrandTheme.ink)
                            Text("Active turns finish gracefully without wasted tokens, or save a checkpoint now.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                        }
                        Spacer()
                        Button("Trim Now") {
                            controller.checkpointAndTrimDrainingRuns()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(7)
                    .background(BrandTheme.amberBg, in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                            .stroke(BrandTheme.amberFill.opacity(0.32), lineWidth: 1)
                    )
                }

                // 1. Live running agent sessions
                ForEach(controller.activeRunsList) { run in
                    let isDraining = controller.isRunDraining(run.id)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("\(run.provider.displayName) · \(run.assignment.kind.label): \(run.assignment.blockID)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(BrandTheme.ink)
                                .lineLimit(1)
                            BrandPill(
                                text: run.waitingOnLakeLock ? "Lake Wait" : run.currentPhase,
                                foreground: run.waitingOnLakeLock ? BrandTheme.amberText : BrandTheme.overrideBlue,
                                background: run.waitingOnLakeLock ? BrandTheme.amberBg : BrandTheme.overrideBlue.opacity(0.12),
                                border: (run.waitingOnLakeLock ? BrandTheme.amberFill : BrandTheme.overrideBlue).opacity(0.28)
                            )
                            if isDraining {
                                BrandPill(
                                    text: "Draining",
                                    foreground: BrandTheme.amberText,
                                    background: BrandTheme.amberBg,
                                    border: BrandTheme.amberFill.opacity(0.32)
                                )
                            }
                            Spacer()
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text(ActivityAggregator.formatDuration(ctx.date.timeIntervalSince(run.startedAt)))
                                    .font(.system(size: 10, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(BrandTheme.inkSoft)
                            }
                            Button("Save") {
                                controller.checkpointAndStopRun(id: run.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Write .leanlawbar-handoff.md checkpoint & stop gracefully")
                            Button("Log") {
                                controller.openLogFile(path: run.logFilePath)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Button("Stop") {
                                controller.stopRun(id: run.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BrandTheme.crimsonFill)
                            .controlSize(.mini)
                        }
                        HStack(spacing: 6) {
                            Text(run.lastOutputLine)
                                .font(.system(size: 10))
                                .foregroundStyle(BrandTheme.inkSoft)
                                .lineLimit(1)
                            Spacer()
                            if run.changedFilesCount > 0 || run.commitsAhead > 0 {
                                Text("\(run.changedFilesCount) files · +\(run.commitsAhead) commits")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(BrandTheme.emeraldText)
                            }
                        }
                    }
                    .padding(8)
                    .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                            .stroke(BrandTheme.line, lineWidth: 1)
                    )
                }

                // 2. User open PRs
                ForEach(controller.myOpenPRs) { pr in
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.pull")
                            .foregroundStyle(pr.hasFailingChecks || pr.reviewDecision == "CHANGES_REQUESTED" ? BrandTheme.crimson : BrandTheme.overrideBlue)
                            .font(.system(size: 11.5))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text("PR #\(pr.number)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(BrandTheme.ink)
                                if pr.hasFailingChecks {
                                    BrandPill(
                                        text: "CI Failing",
                                        foreground: BrandTheme.crimsonBadgeText,
                                        background: BrandTheme.crimsonFaint,
                                        border: BrandTheme.crimson.opacity(0.28)
                                    )
                                } else if pr.reviewDecision == "CHANGES_REQUESTED" {
                                    BrandPill(
                                        text: "Changes Requested",
                                        foreground: BrandTheme.amberText,
                                        background: BrandTheme.amberBg,
                                        border: BrandTheme.amberFill.opacity(0.32)
                                    )
                                } else {
                                    BrandPill(
                                        text: "Open",
                                        foreground: BrandTheme.overrideBlue,
                                        background: BrandTheme.overrideBlue.opacity(0.14),
                                        border: BrandTheme.overrideBlue.opacity(0.28)
                                    )
                                }
                            }
                            Text(pr.title)
                                .font(.system(size: 10))
                                .foregroundStyle(BrandTheme.inkSoft)
                                .lineLimit(1)
                        }
                        Spacer()
                        if !pr.url.isEmpty {
                            Button("View") { controller.openURL(pr.url) }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                }

                // 3. User open Claims
                ForEach(controller.myOpenClaims) { claim in
                    let hrs = claim.hoursRemainingInLease()
                    let urgent = (hrs ?? 48.0) < 18.0
                    HStack(spacing: 8) {
                        Image(systemName: "clock.badge.exclamationmark")
                            .foregroundStyle(urgent ? BrandTheme.amberFill : BrandTheme.crimson)
                            .font(.system(size: 11.5))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text("Claim #\(claim.number): \(claim.blockID ?? claim.title)")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(BrandTheme.ink)
                                    .lineLimit(1)
                                if let hrs {
                                    BrandPill(
                                        text: String(format: "%.0fh left", hrs),
                                        foreground: urgent ? BrandTheme.amberText : BrandTheme.crimsonBadgeText,
                                        background: urgent ? BrandTheme.amberBg : BrandTheme.crimsonFaint,
                                        border: (urgent ? BrandTheme.amberFill : BrandTheme.crimson).opacity(0.28)
                                    )
                                }
                            }
                            if let updated = claim.updatedAt {
                                Text("Last update \(relativeTime(updated))")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                            }
                        }
                        Spacer()
                        if !claim.url.isEmpty {
                            Button("Open") { controller.openURL(claim.url) }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                }

                // 4. Local worktrees & Claude Burn stage
                ForEach(controller.localWorktrees) { wt in
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.gearshape")
                            .foregroundStyle(BrandTheme.emeraldText)
                            .font(.system(size: 11.5))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text("\(wt.sourceLabel): \(wt.blockID ?? wt.branch)")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(BrandTheme.ink)
                                    .lineLimit(1)
                                if wt.commitsAhead > 0 {
                                    BrandPill(
                                        text: "+\(wt.commitsAhead) commits",
                                        foreground: BrandTheme.emeraldText,
                                        background: BrandTheme.emeraldFill.opacity(0.14),
                                        border: BrandTheme.emeraldFill.opacity(0.28)
                                    )
                                }
                                if wt.dirtyFileCount > 0 {
                                    BrandPill(
                                        text: "\(wt.dirtyFileCount) dirty",
                                        foreground: BrandTheme.amberText,
                                        background: BrandTheme.amberBg,
                                        border: BrandTheme.amberFill.opacity(0.32)
                                    )
                                }
                            }
                            Text("Branch: \(wt.branch)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Folder") {
                            controller.openPath(wt.path)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                if let burn = controller.claudeBurnStatus {
                    let isParked = burn.mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "off"
                    HStack(spacing: 8) {
                        Image(systemName: isParked ? "checkmark.shield.fill" : "flame.fill")
                            .foregroundStyle(isParked ? BrandTheme.emeraldText : BrandTheme.amberFill)
                            .font(.system(size: 11))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(isParked ? "Claude Burn (Parked by Hub)" : "Claude Burn (\(burn.mode))")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(BrandTheme.ink)
                            Text(burn.currentSummary)
                                .font(.system(size: 9.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                                .lineLimit(2)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func completedSection(summary: ActivitySummary) -> some View {
        BrandCard("Completed", padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                if controller.myMergedPRs.isEmpty
                    && controller.myClosedClaims.isEmpty
                    && summary.userCreditedBlocks.isEmpty
                    && controller.runHistory.isEmpty {
                    Text("No completed PRs, closed claims, or local runs recorded yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                }

                // 1. Merged PRs
                if !controller.myMergedPRs.isEmpty {
                    Text("Shipped Pull Requests (\(controller.myMergedPRs.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(BrandTheme.inkSoft)
                    ForEach(controller.myMergedPRs.prefix(10)) { pr in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(BrandTheme.emeraldText)
                                .font(.system(size: 11.5))
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text("PR #\(pr.number)")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(BrandTheme.ink)
                                    BrandPill(
                                        text: pr.kindLabel,
                                        foreground: BrandTheme.emeraldText,
                                        background: BrandTheme.emeraldFill.opacity(0.14),
                                        border: BrandTheme.emeraldFill.opacity(0.28)
                                    )
                                    if let mergedAt = pr.mergedAt {
                                        Text(shortDate(mergedAt))
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(BrandTheme.inkSoft)
                                    }
                                }
                                Text(pr.title)
                                    .font(.system(size: 10))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if !pr.url.isEmpty {
                                Button("View") { controller.openURL(pr.url) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }
                    }
                }

                // 2. Closed Claims
                if !controller.myClosedClaims.isEmpty {
                    Rectangle().fill(BrandTheme.line).frame(height: 1)
                    Text("Completed Claims (\(controller.myClosedClaims.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(BrandTheme.inkSoft)
                    ForEach(controller.myClosedClaims.prefix(10)) { claim in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(BrandTheme.emeraldText)
                                .font(.system(size: 11))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Claim #\(claim.number): \(claim.blockID ?? claim.title)")
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(BrandTheme.ink)
                                    .lineLimit(1)
                                if let closedAt = claim.closedAt {
                                    Text("Closed \(shortDate(closedAt))")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(BrandTheme.inkSoft)
                                }
                            }
                            Spacer()
                            if !claim.url.isEmpty {
                                Button("Open") { controller.openURL(claim.url) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }
                    }
                }

                // 3. Registry Done Blocks credited to user
                if !summary.userCreditedBlocks.isEmpty {
                    Rectangle().fill(BrandTheme.line).frame(height: 1)
                    Text("Registry Done Blocks (\(summary.userCreditedBlocks.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(BrandTheme.inkSoft)
                    ForEach(summary.userCreditedBlocks) { block in
                        HStack(spacing: 6) {
                            Image(systemName: "doc.badge.checkmark")
                                .foregroundStyle(BrandTheme.overrideBlue)
                                .font(.system(size: 11))
                            Text("\(block.id) · \(block.title)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.ink)
                                .lineLimit(1)
                            Spacer()
                            BrandPill(
                                text: "\(block.verifications.count) verif",
                                foreground: BrandTheme.overrideBlue,
                                background: BrandTheme.overrideBlue.opacity(0.14),
                                border: BrandTheme.overrideBlue.opacity(0.28)
                            )
                        }
                    }
                }

                // 4. Local Completed Runs
                if !controller.runHistory.isEmpty {
                    Rectangle().fill(BrandTheme.line).frame(height: 1)
                    Text("Local Agent Runs (\(controller.runHistory.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(BrandTheme.inkSoft)
                    ForEach(controller.runHistory.prefix(30)) { entry in
                        HStack(spacing: 6) {
                            Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(entry.succeeded ? BrandTheme.emeraldText : BrandTheme.crimson)
                                .font(.system(size: 11))
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text("\(entry.provider.displayName) · \(entry.blockID)")
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(BrandTheme.ink)
                                        .lineLimit(1)
                                    Text(entry.assignmentKind.label)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(BrandTheme.inkSoft)
                                    Text("· \(ActivityAggregator.formatDuration(entry.durationSeconds))")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(BrandTheme.inkSoft)
                                        .monospacedDigit()
                                }
                                Text("\(relativeTime(entry.timestamp)) — \(entry.summary)")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("Log") {
                                controller.openLogFile(path: entry.logFilePath)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }

    private func relativeTime(_ date: Date) -> String {
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .abbreviated
        return fmt.localizedString(for: date, relativeTo: Date())
    }

    private func shortDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        fmt.timeStyle = .none
        return fmt.string(from: date)
    }
}
