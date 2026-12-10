import AppKit
import LeanLawBarCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var controller: AppController
    @State private var selectedTab: PopoverTab = .overview

    enum PopoverTab: String, CaseIterable {
        case overview = "Overview"
        case activity = "Activity"
        case work = "Work"
        case models = "Models"
        case prompts = "Prompts"
        case setup = "Setup"
        case settings = "Settings"

        static let primaryTabs: [PopoverTab] = [.overview, .activity, .work, .models, .prompts]
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            statusBannerSection

            Picker("", selection: $selectedTab) {
                ForEach(PopoverTab.primaryTabs, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Group {
                switch selectedTab {
                case .overview:
                    OverviewTabView(controller: controller, onOpenActivity: { selectedTab = .activity })
                case .activity:
                    ActivityTabView(controller: controller)
                case .work:
                    WorkTabView(controller: controller)
                case .models:
                    ModelsTabView(controller: controller)
                case .prompts:
                    PromptsTabView(controller: controller)
                case .setup:
                    SetupTabView(controller: controller)
                case .settings:
                    SettingsTabView(controller: controller)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 470, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerIconState: GavelIconState {
        if !controller.activeRuns.isEmpty {
            return .running
        }
        if !controller.hubAudit.isUnifiedHub {
            return .conflict
        }
        return controller.config.masterEnabled ? .armed : .paused
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(nsImage: MenuBarIcon.headerImage(state: headerIconState))
                .renderingMode(.template)
                .resizable()
                .frame(width: 20, height: 20)
                .foregroundStyle(
                    !controller.hubAudit.isUnifiedHub
                        ? Color.orange
                        : (controller.config.masterEnabled ? Color.accentColor : Color.secondary)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("LeanLawBar")
                    .font(.system(size: 14, weight: .semibold))
                Text(headerSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                Task { await controller.refreshAll() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(controller.isRefreshing)
            .help("Refresh quotas, claims, and repo state")

            Button {
                controller.toggleMaster()
            } label: {
                Label(
                    controller.config.masterEnabled ? "Pause" : "Start",
                    systemImage: controller.config.masterEnabled ? "pause.fill" : "play.fill"
                )
                .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .tint(controller.config.masterEnabled ? .orange : .green)
            .controlSize(.small)

            Button {
                selectedTab = (selectedTab == .setup) ? .overview : .setup
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 11.5, weight: .medium))
                    if controller.hasIncompleteSetupChecks {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .offset(x: 3, y: -2)
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Setup & Tool Connections")

            Button {
                selectedTab = (selectedTab == .settings) ? .overview : .settings
            } label: {
                Image(systemName: selectedTab == .settings ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Auto-Drag Rules & Settings")

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Quit LeanLawBar")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var headerSubtitle: String {
        if !controller.activeRuns.isEmpty {
            let names = controller.activeRuns.keys.map(\.displayName).sorted().joined(separator: ", ")
            return "Running: \(names)"
        }
        if controller.config.masterEnabled {
            return "Hub active · every \(controller.config.runIntervalMinutes)m"
        }
        return "Hub paused (0 token burn)"
    }

    @ViewBuilder
    private var statusBannerSection: some View {
        let conflicts = controller.hubAudit.activeConflicts
        VStack(spacing: 6) {
            if !conflicts.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.shield.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 13))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("External runner conflict (\(conflicts.count))")
                            .font(.system(size: 11, weight: .semibold))
                        Text(conflicts.map(\.title).joined(separator: " · "))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button("Take Over as Hub") {
                        controller.takeOverAsHub()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            if let err = controller.lastErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 12))
                    Text(err)
                        .font(.system(size: 11))
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") {
                        controller.lastErrorMessage = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10.5))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            ForEach(controller.myOpenClaims) { claim in
                let hrs = claim.hoursRemainingInLease()
                let urgent = (hrs ?? 48.0) < 18.0
                HStack(spacing: 8) {
                    Image(systemName: "clock.badge.exclamationmark")
                        .foregroundStyle(urgent ? .orange : .blue)
                        .font(.system(size: 12))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text("Claim #\(claim.number): \(claim.blockID ?? claim.title)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                            if let hrs {
                                Text(String(format: "%.0fh left", hrs))
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background((urgent ? Color.orange : Color.blue).opacity(0.16), in: Capsule())
                                    .foregroundStyle(urgent ? .orange : .blue)
                            }
                        }
                        Text("48h inactivity lease — prioritized automatically before new claims")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !claim.url.isEmpty {
                        Button("Open") { controller.openURL(claim.url) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background((urgent ? Color.orange : Color.blue).opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            if !controller.myOpenPRs.isEmpty {
                let urgentPR = controller.myOpenPRs.first(where: { $0.hasFailingChecks || $0.reviewDecision == "CHANGES_REQUESTED" })
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.pull")
                        .foregroundStyle(urgentPR != nil ? .red : .purple)
                        .font(.system(size: 12))
                    Text("\(controller.myOpenPRs.count) open PR(s) in richardsondx/lean-canadian-law")
                        .font(.system(size: 11, weight: .medium))
                    if let urgentPR {
                        Text(urgentPR.hasFailingChecks ? "CI Failing" : "Changes Requested")
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.red.opacity(0.16), in: Capsule())
                            .foregroundStyle(.red)
                    }
                    Spacer()
                    if let url = (urgentPR ?? controller.myOpenPRs.first)?.url, !url.isEmpty {
                        Button("View") { controller.openURL(url) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background((urgentPR != nil ? Color.red : Color.purple).opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, (!conflicts.isEmpty || controller.lastErrorMessage != nil || !controller.myOpenClaims.isEmpty || !controller.myOpenPRs.isEmpty) ? 8 : 0)
    }
}

private struct OverviewTabView: View {
    @ObservedObject var controller: AppController
    let onOpenActivity: () -> Void

    var body: some View {
        let summary = controller.activitySummary
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                AutoDragPresetBar(controller: controller)

                Button(action: onOpenActivity) {
                    HStack(spacing: 8) {
                        Image(systemName: "chart.bar.doc.horizontal")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(
                            "In Progress: \(summary.inProgressCount) · Merged PRs: \(summary.mergedPRCount) · Runs: \(summary.successfulLocalRuns)"
                            + (summary.projectTotalBlocks > 0 ? " · Project: \(summary.projectDoneBlocks)/\(summary.projectTotalBlocks)" : "")
                        )
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        Spacer()
                        Text("Activity →")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 1))
                }
                .buttonStyle(.plain)

                ForEach(ProviderID.allCases) { provider in
                    ProviderCardView(controller: controller, provider: provider)
                }

                GroupBox("Next Up Queue (Priority Areas)") {
                    let suggestions = controller.suggestedQueue()
                    if suggestions.isEmpty {
                        Text("No blocks loaded yet. Check Setup tab to sync lean-canadian-law.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    } else {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(suggestions.prefix(5)) { block in
                                HStack(spacing: 8) {
                                    Text(block.status == "done" ? "JUDGE" : "ENCODE")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(
                                            (block.status == "done" ? Color.blue : Color.green).opacity(0.15),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(block.status == "done" ? .blue : .green)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(block.id)
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Text(block.title)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button(controller.config.pinnedBlockID == block.id ? "Pinned" : "Pin") {
                                        controller.pinBlock(controller.config.pinnedBlockID == block.id ? nil : block.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)

                                    Button("Skip") {
                                        controller.toggleExcludedBlock(block.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }
}

private struct ProviderCardView: View {
    @ObservedObject var controller: AppController
    let provider: ProviderID

    @State private var showCalibratePopover = false
    @State private var calibratePctText = ""

    var body: some View {
        let pcfg = controller.config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
        let snap = controller.usageSnapshots[provider] ?? UsageSnapshot(
            provider: provider,
            burnPct: 0,
            elapsedPct: 0,
            source: .unavailable,
            detailLine: "No data"
        )
        let decision = controller.paceDecisions[provider]
        let activeRun = controller.activeRuns[provider]
        let reserveCap = max(0.0, 100.0 - pcfg.reserveHeadroomPct)
        let assignment = controller.previewNextAssignment(for: provider)
        let plan = controller.resolvedPlan(for: provider, assignment: assignment)

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: provider.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(pcfg.enabled ? Color.accentColor : .secondary)

                Text(provider.displayName)
                    .font(.system(size: 13, weight: .semibold))

                Text(snap.source.badgeText)
                    .font(.system(size: 9.5, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.secondary.opacity(0.14), in: Capsule())

                Text(plan.shortBadgeLabel)
                    .font(.system(size: 9.5, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.indigo.opacity(0.12), in: Capsule())
                    .foregroundStyle(.indigo)
                    .lineLimit(1)

                if let fh = snap.fiveHourBurnPct {
                    Text(String(format: "5h %.0f%%", fh))
                        .font(.system(size: 9.5, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background((fh >= 92 ? Color.red : Color.teal).opacity(0.15), in: Capsule())
                        .foregroundStyle(fh >= 92 ? .red : .teal)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { pcfg.enabled },
                    set: { _ in controller.toggleProviderEnabled(provider) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
            }

            BurnBarView(
                burnPct: snap.burnPct,
                elapsedPct: snap.elapsedPct,
                reserveCapPct: reserveCap,
                overrideActive: pcfg.overrideState.isActive()
            )

            HStack {
                Text(String(format: "Burn %.1f%% vs Week %.1f%%", snap.burnPct, snap.elapsedPct))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                Spacer()
                Text(decisionText(decision))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(decisionColor(decision))
            }

            Text(snap.detailLine)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let activeRun {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("\(activeRun.assignment.kind.label): \(activeRun.assignment.blockID)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Button("Log") {
                        controller.openLogFile(path: activeRun.logFilePath)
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
                Text(activeRun.lastOutputLine)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                HStack(spacing: 6) {
                    Toggle("Under pace only", isOn: Binding(
                        get: { pcfg.runOnlyWhenUnderPace },
                        set: { _ in controller.toggleRunOnlyUnderPace(provider) }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 10.5))

                    Spacer()

                    Menu {
                        Button("Off") { controller.setOverride(provider: provider, state: .none) }
                        Button("2 Hours") { controller.setOverride(provider: provider, state: .until(Date().addingTimeInterval(2 * 3600))) }
                        Button("6 Hours") { controller.setOverride(provider: provider, state: .until(Date().addingTimeInterval(6 * 3600))) }
                        Button("24 Hours") { controller.setOverride(provider: provider, state: .until(Date().addingTimeInterval(24 * 3600))) }
                        Button("Always") { controller.setOverride(provider: provider, state: .permanent) }
                    } label: {
                        Text(pcfg.overrideState.isActive() ? "Override: \(pcfg.overrideState.label)" : "Override")
                            .font(.system(size: 10.5))
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.mini)

                    if snap.source == .localTokenLog || snap.source == .calibratedLocal || snap.source == .localTranscriptProxy {
                        Button("Calibrate") {
                            calibratePctText = String(format: "%.0f", snap.burnPct)
                            showCalibratePopover = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .popover(isPresented: $showCalibratePopover) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Set current \(provider.displayName) weekly %")
                                    .font(.system(size: 12, weight: .semibold))
                                HStack {
                                    TextField("0-100", text: $calibratePctText)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 72)
                                    Button("Save") {
                                        if let val = Double(calibratePctText) {
                                            controller.calibrateUsage(provider: provider, percent: val)
                                        }
                                        showCalibratePopover = false
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                            .padding(12)
                            .frame(width: 220)
                        }
                    }

                    Button("Run Now") {
                        controller.triggerRunNow(for: provider)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(!pcfg.enabled)
                }

                if let assignment {
                    Text("Next: \(assignment.kind.label) → \(assignment.blockID)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func decisionText(_ decision: PaceDecision?) -> String {
        guard let decision else { return "..." }
        return decision.reason.displayLabel
    }

    private func decisionColor(_ decision: PaceDecision?) -> Color {
        guard let decision else { return .secondary }
        if decision.canRun {
            if decision.reason == .endOfWeekSweep { return .teal }
            return decision.overrideActive ? .blue : .green
        }
        switch decision.reason {
        case .reserveCapReached, .fiveHourWindowHot, .failureBackoff:
            return .red
        case .aheadOfWeeklyPace:
            return .orange
        default:
            return .secondary
        }
    }
}

private struct AutoDragPresetBar: View {
    @ObservedObject var controller: AppController

    var body: some View {
        let policy = controller.config.autoDragPolicy
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .foregroundStyle(controller.config.masterEnabled ? Color.accentColor : .secondary)
                    .font(.system(size: 13))

                Text("Auto-Drag")
                    .font(.system(size: 11.5, weight: .semibold))

                Picker("", selection: Binding(
                    get: { policy.preset },
                    set: { controller.applyAutoDragPreset($0) }
                )) {
                    ForEach(AutoDragPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 150)

                Spacer()

                Text(statusPillText(policy: policy))
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((controller.config.masterEnabled ? Color.green : Color.secondary).opacity(0.14), in: Capsule())
                    .foregroundStyle(controller.config.masterEnabled ? .green : .secondary)
            }

            Text("\(policy.preset.subtitle) · Bias: \(controller.config.steeringProfile.workBias.displayName)")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }

    private func statusPillText(policy: AutoDragPolicy) -> String {
        if !controller.config.masterEnabled {
            return "Paused"
        }
        if policy.onlyRunDuringActiveHours {
            return String(format: "Active %02d:00–%02d:00", policy.activeStartHour, policy.activeEndHour)
        }
        return "Every \(policy.chainDelayMinutes)m"
    }
}
