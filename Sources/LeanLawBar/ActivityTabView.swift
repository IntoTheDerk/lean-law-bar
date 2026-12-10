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

                Picker("", selection: $filter) {
                    ForEach(ActivityFilter.allCases, id: \.self) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)

                if filter == .all || filter == .inProgress {
                    inProgressSection(summary: summary)
                }

                if filter == .all || filter == .completed {
                    completedSection(summary: summary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }

    private func scorecardSection(summary: ActivitySummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                scoreTile(
                    title: "In Progress",
                    value: "\(summary.inProgressCount)",
                    color: summary.inProgressCount > 0 ? .blue : .secondary
                )
                scoreTile(
                    title: "Merged PRs",
                    value: "\(summary.mergedPRCount)",
                    color: summary.mergedPRCount > 0 ? .green : .secondary
                )
                scoreTile(
                    title: "Local Runs",
                    value: "\(summary.successfulLocalRuns)",
                    color: summary.successfulLocalRuns > 0 ? .teal : .secondary
                )
                scoreTile(
                    title: "Registry Done",
                    value: summary.projectTotalBlocks > 0
                        ? "\(summary.projectDoneBlocks)/\(summary.projectTotalBlocks)"
                        : "—",
                    color: .indigo
                )
            }

            if summary.projectTotalBlocks > 0 {
                let ratio = Double(summary.projectDoneBlocks) / Double(summary.projectTotalBlocks)
                ProgressView(value: ratio)
                    .tint(.green)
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
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }

    @ViewBuilder
    private func inProgressSection(summary: ActivitySummary) -> some View {
        GroupBox("In Progress") {
            VStack(alignment: .leading, spacing: 8) {
                if controller.activeRuns.isEmpty
                    && controller.myOpenPRs.isEmpty
                    && controller.myOpenClaims.isEmpty
                    && controller.localWorktrees.isEmpty
                    && controller.claudeBurnStatus == nil {
                    Text("Nothing active right now. Flip Start or click Run Now on Overview.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                }

                // 1. Live running agent sessions
                ForEach(ProviderID.allCases) { provider in
                    if let run = controller.activeRuns[provider] {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("\(provider.displayName) · \(run.assignment.kind.label): \(run.assignment.blockID)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                    Text(ActivityAggregator.formatDuration(ctx.date.timeIntervalSince(run.startedAt)))
                                        .font(.system(size: 10, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                Button("Log") {
                                    controller.openLogFile(path: run.logFilePath)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Button("Stop") {
                                    controller.stopRun(for: provider)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.red)
                                .controlSize(.mini)
                            }
                            Text(run.lastOutputLine)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(6)
                        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                }

                // 2. User open PRs
                ForEach(controller.myOpenPRs) { pr in
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.pull")
                            .foregroundStyle(pr.hasFailingChecks || pr.reviewDecision == "CHANGES_REQUESTED" ? .red : .purple)
                            .font(.system(size: 11.5))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text("PR #\(pr.number)")
                                    .font(.system(size: 11, weight: .semibold))
                                if pr.hasFailingChecks {
                                    badge("CI Failing", color: .red)
                                } else if pr.reviewDecision == "CHANGES_REQUESTED" {
                                    badge("Changes Requested", color: .orange)
                                } else {
                                    badge("Open", color: .purple)
                                }
                            }
                            Text(pr.title)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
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
                            .foregroundStyle(urgent ? .orange : .blue)
                            .font(.system(size: 11.5))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text("Claim #\(claim.number): \(claim.blockID ?? claim.title)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                if let hrs {
                                    badge(String(format: "%.0fh left", hrs), color: urgent ? .orange : .blue)
                                }
                            }
                            if let updated = claim.updatedAt {
                                Text("Last update \(relativeTime(updated))")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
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
                            .foregroundStyle(.teal)
                            .font(.system(size: 11.5))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text("\(wt.sourceLabel): \(wt.blockID ?? wt.branch)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                if wt.commitsAhead > 0 {
                                    badge("+\(wt.commitsAhead) commits", color: .teal)
                                }
                                if wt.dirtyFileCount > 0 {
                                    badge("\(wt.dirtyFileCount) dirty", color: .orange)
                                }
                            }
                            Text("Branch: \(wt.branch)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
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
                            .foregroundStyle(isParked ? .green : .orange)
                            .font(.system(size: 11))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(isParked ? "Claude Burn (Parked by Hub)" : "Claude Burn (\(burn.mode))")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(burn.currentSummary)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func completedSection(summary: ActivitySummary) -> some View {
        GroupBox("Completed") {
            VStack(alignment: .leading, spacing: 8) {
                if controller.myMergedPRs.isEmpty
                    && controller.myClosedClaims.isEmpty
                    && summary.userCreditedBlocks.isEmpty
                    && controller.runHistory.isEmpty {
                    Text("No completed PRs, closed claims, or local runs recorded yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                }

                // 1. Merged PRs
                if !controller.myMergedPRs.isEmpty {
                    Text("Shipped Pull Requests (\(controller.myMergedPRs.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(controller.myMergedPRs.prefix(10)) { pr in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 11.5))
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text("PR #\(pr.number)")
                                        .font(.system(size: 11, weight: .semibold))
                                    badge(pr.kindLabel, color: .green)
                                    if let mergedAt = pr.mergedAt {
                                        Text(shortDate(mergedAt))
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(pr.title)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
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
                    Divider()
                    Text("Completed Claims (\(controller.myClosedClaims.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(controller.myClosedClaims.prefix(10)) { claim in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.teal)
                                .font(.system(size: 11))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Claim #\(claim.number): \(claim.blockID ?? claim.title)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1)
                                if let closedAt = claim.closedAt {
                                    Text("Closed \(shortDate(closedAt))")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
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
                    Divider()
                    Text("Registry Done Blocks (\(summary.userCreditedBlocks.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(summary.userCreditedBlocks) { block in
                        HStack(spacing: 6) {
                            Image(systemName: "doc.badge.checkmark")
                                .foregroundStyle(.indigo)
                                .font(.system(size: 11))
                            Text("\(block.id) · \(block.title)")
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                            Spacer()
                            badge("\(block.verifications.count) verif", color: .indigo)
                        }
                    }
                }

                // 4. Local Completed Runs
                if !controller.runHistory.isEmpty {
                    Divider()
                    Text("Local Agent Runs (\(controller.runHistory.count))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(controller.runHistory.prefix(30)) { entry in
                        HStack(spacing: 6) {
                            Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(entry.succeeded ? .green : .red)
                                .font(.system(size: 11))
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text("\(entry.provider.displayName) · \(entry.blockID)")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .lineLimit(1)
                                    Text(entry.assignmentKind.label)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                    Text("· \(ActivityAggregator.formatDuration(entry.durationSeconds))")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                Text("\(relativeTime(entry.timestamp)) — \(entry.summary)")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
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
            .padding(.vertical, 2)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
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
