import AppKit
import LeanLawBarCore
import SwiftUI

private struct CompactPopoverKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var isCompactPopover: Bool {
        get { self[CompactPopoverKey.self] }
        set { self[CompactPopoverKey.self] = newValue }
    }
}

struct PopoverView: View {
    @ObservedObject var controller: AppController
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedTab: PopoverTab
    private let initialExpandedProvider: ProviderID?

    init(
        controller: AppController,
        initialTab: PopoverTab = .overview,
        initialExpandedProvider: ProviderID? = nil
    ) {
        self.controller = controller
        self._selectedTab = State(initialValue: initialTab)
        self.initialExpandedProvider = initialExpandedProvider
    }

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
        GeometryReader { geo in
            let compact = geo.size.width < 410 || dynamicTypeSize.isAccessibilitySize
            VStack(spacing: 0) {
                headerBar
                Rectangle()
                    .fill(BrandTheme.line)
                    .frame(height: 1)

                statusBannerSection

                primaryTabBar

                Group {
                    switch selectedTab {
                    case .overview:
                        OverviewTabView(
                            controller: controller,
                            initialExpandedProvider: initialExpandedProvider,
                            onOpenActivity: { selectedTab = .activity }
                        )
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
            .frame(width: geo.size.width, height: geo.size.height)
            .environment(\.isCompactPopover, compact)
        }
        .frame(
            minWidth: 320,
            idealWidth: 470,
            maxWidth: .infinity,
            minHeight: 540,
            idealHeight: 660,
            maxHeight: .infinity
        )
        .background(BrandTheme.paper)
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
        ViewThatFits(in: .horizontal) {
            // Standard 440px+ single-row header
            HStack(spacing: 10) {
                headerBrandCluster
                Spacer(minLength: 6)
                headerControlsCluster
            }

            // Narrow (<410px / large-text) two-row wrap header
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    headerBrandCluster
                    Spacer(minLength: 4)
                    masterToggleCTA
                }
                HStack(spacing: 8) {
                    Spacer()
                    utilityIconRow
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var typeScale: CGFloat {
        BrandTheme.typeScale(dynamicTypeSize)
    }

    private var headerBrandCluster: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                    .fill(BrandTheme.crimsonFaint)
                    .frame(width: 28, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                            .stroke(BrandTheme.crimson.opacity(0.24), lineWidth: 1)
                    )

                Image(nsImage: MenuBarIcon.headerImage(state: headerIconState))
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
                    .foregroundStyle(
                        headerIconState == .conflict
                            ? BrandTheme.amberFill
                            : BrandTheme.crimson
                    )
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("LeanLawBar")
                    .font(BrandTheme.wordmarkFont(size: 16.5 * typeScale))
                    .foregroundStyle(BrandTheme.ink)
                    .lineLimit(1)
                Text(headerSubtitle)
                    .font(.system(size: 11 * typeScale, weight: .regular))
                    .foregroundStyle(BrandTheme.inkSoft)
                    .lineLimit(1)
            }
        }
    }

    private var headerControlsCluster: some View {
        HStack(spacing: 6) {
            masterToggleCTA
            utilityIconRow
        }
    }

    private var masterToggleCTA: some View {
        let isRunning = controller.config.masterEnabled
        return Button {
            controller.toggleMaster()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isRunning ? "pause.fill" : "play.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(isRunning ? "Pause" : "Start")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .foregroundStyle(isRunning ? Color(red: 0.031, green: 0.051, blue: 0.098) : Color.white)
            .background(
                isRunning ? BrandTheme.amberFill : BrandTheme.crimsonFill,
                in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
            )
            .contentShape(RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRunning ? "Pause automated hub" : "Start automated hub")
        .help(isRunning ? "Pause automated runs immediately" : "Start automated spare-compute hub")
    }

    private var utilityIconRow: some View {
        HStack(spacing: 4) {
            HeaderUtilityButton(
                systemImage: "arrow.clockwise",
                isActive: false,
                badgeDot: false,
                disabled: controller.isRefreshing,
                helpText: "Refresh quotas, claims, and repo state",
                accessibilityLabel: "Refresh telemetry"
            ) {
                Task { await controller.refreshAll() }
            }

            HeaderUtilityButton(
                systemImage: "wrench.and.screwdriver",
                isActive: selectedTab == .setup,
                badgeDot: controller.hasIncompleteSetupChecks,
                disabled: false,
                helpText: "Setup & Tool Connections",
                accessibilityLabel: "Open Setup and Tool Connections"
            ) {
                selectedTab = (selectedTab == .setup) ? .overview : .setup
            }

            HeaderUtilityButton(
                systemImage: selectedTab == .settings ? "gearshape.fill" : "gearshape",
                isActive: selectedTab == .settings,
                badgeDot: controller.hasPendingUpdate,
                disabled: false,
                helpText: "Auto-Drag Rules & Settings",
                accessibilityLabel: "Open Auto-Drag Rules and Settings"
            ) {
                selectedTab = (selectedTab == .settings) ? .overview : .settings
            }

            HeaderUtilityButton(
                systemImage: "power",
                isActive: false,
                badgeDot: false,
                disabled: false,
                helpText: "Quit LeanLawBar",
                accessibilityLabel: "Quit LeanLawBar"
            ) {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private var headerSubtitle: String {
        let cpu = Int(round(controller.hostMetrics.cpuUsagePct))
        let cpuBudget = Int(round(controller.config.maxHostCPUPct))
        if !controller.activeRuns.isEmpty {
            let summary = controller.activeRunSummaryText
            if controller.concurrencyPlan.isDraining {
                return "Running \(controller.activeRuns.count) (→ \(controller.concurrencyPlan.effectiveGlobalTarget)) · CPU \(cpu)% · \(summary)"
            }
            return "Running \(controller.activeRuns.count)/\(controller.concurrencyPlan.effectiveGlobalTarget) · CPU \(cpu)% · \(summary)"
        }
        if controller.config.masterEnabled {
            if controller.concurrencyPlan.hostThrottled {
                return "Armed · paused (CPU \(cpu)% / \(cpuBudget)% max)"
            }
            return "Armed · CPU \(cpu)% · every \(controller.config.runIntervalMinutes)m"
        }
        return "Hub paused · CPU \(cpu)% · 0 token burn"
    }

    private var primaryTabBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(PopoverTab.primaryTabs, id: \.self) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        selectedTab = tab
                    } label: {
                        VStack(spacing: 6) {
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? BrandTheme.ink : BrandTheme.inkSoft)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 8)

                            Rectangle()
                                .fill(isSelected ? BrandTheme.crimson : Color.clear)
                                .frame(height: 2)
                                .padding(.horizontal, 6)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)

            Rectangle()
                .fill(BrandTheme.line)
                .frame(height: 1)

            if selectedTab == .setup || selectedTab == .settings {
                HStack(spacing: 6) {
                    Button {
                        selectedTab = .overview
                    } label: {
                        Label("Overview", systemImage: "chevron.left")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(BrandTheme.crimsonBadgeText)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text(selectedTab.rawValue)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(BrandTheme.inkSoft)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(BrandTheme.surface)
                Rectangle()
                    .fill(BrandTheme.line)
                    .frame(height: 1)
            }
        }
        .background(BrandTheme.paper)
    }

    @ViewBuilder
    private var statusBannerSection: some View {
        let conflicts = controller.hubAudit.activeConflicts
        let hasBanners = controller.shouldShowUpdateBanner
            || controller.isCloseOutModeActive
            || !conflicts.isEmpty
            || controller.hubTakeoverNotice != nil
            || controller.lastErrorMessage != nil

        if hasBanners {
            VStack(spacing: 7) {
                if controller.shouldShowUpdateBanner {
                    updateBannerView
                }

                if controller.isCloseOutModeActive {
                    let closeSummary = controller.closeOutSummary
                    AccentBannerCard(accentColor: BrandTheme.amberFill) {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(BrandTheme.amberText)
                                .font(.system(size: 12))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Close-Out Mode Active (1 worker · 25m cap)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(BrandTheme.ink)
                                Text(closeSummary.compactLabel)
                                    .font(.system(size: 10))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            Button("Cancel") {
                                controller.cancelCloseOut()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }

                if !conflicts.isEmpty {
                    AccentBannerCard(accentColor: BrandTheme.amberFill) {
                        HStack(spacing: 8) {
                            Image(systemName: "bolt.shield.fill")
                                .foregroundStyle(BrandTheme.amberFill)
                                .font(.system(size: 12))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("External runner conflict (\(conflicts.count))")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(BrandTheme.ink)
                                Text(conflicts.map(\.title).joined(separator: " · "))
                                    .font(.system(size: 10))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            Button("Take Over as Hub") {
                                controller.takeOverAsHub()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BrandTheme.amberFill)
                            .controlSize(.mini)
                        }
                    }
                }

                if let notice = controller.hubTakeoverNotice {
                    AccentBannerCard(accentColor: BrandTheme.emeraldText) {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(BrandTheme.emeraldText)
                                .font(.system(size: 12))
                            Text(notice)
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button("Dismiss") {
                                controller.hubTakeoverNotice = nil
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(BrandTheme.inkSoft)
                        }
                    }
                }

                if let err = controller.lastErrorMessage {
                    AccentBannerCard(accentColor: BrandTheme.amberFill) {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(BrandTheme.amberFill)
                                .font(.system(size: 12))
                            Text(err)
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button("Dismiss") {
                                controller.lastErrorMessage = nil
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(BrandTheme.inkSoft)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 9)
            .padding(.bottom, 2)
        }
    }

    @ViewBuilder
    private var updateBannerView: some View {
        switch controller.updateState {
        case .available(let target):
            AccentBannerCard(accentColor: BrandTheme.emeraldFill) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(BrandTheme.emeraldText)
                            .font(.system(size: 12))
                        Text("Update \(target.displayLabel) available")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BrandTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("Update & Restart") {
                            controller.buildAndInstallUpdate(autoApply: true)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(BrandTheme.emeraldFill)
                        .controlSize(.mini)
                        Button("Later") {
                            controller.dismissUpdateBanner()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5))
                        .foregroundStyle(BrandTheme.inkSoft)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(BrandTheme.emeraldText)
                                .font(.system(size: 12))
                            Text("Update \(target.displayLabel) available")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BrandTheme.ink)
                        }
                        HStack(spacing: 8) {
                            Button("Update & Restart") {
                                controller.buildAndInstallUpdate(autoApply: true)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BrandTheme.emeraldFill)
                            .controlSize(.mini)
                            Button("Later") {
                                controller.dismissUpdateBanner()
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 10.5))
                            .foregroundStyle(BrandTheme.inkSoft)
                        }
                    }
                }
            }

        case .building(let target, let step):
            AccentBannerCard(accentColor: BrandTheme.overrideBlue) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Updating \(target.shortSHA): \(step)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(BrandTheme.ink)
                        .lineLimit(1)
                    Spacer()
                }
            }

        case .readyToInstall(let target, _):
            AccentBannerCard(accentColor: BrandTheme.emeraldFill) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(BrandTheme.emeraldText)
                        .font(.system(size: 12))
                    Text("Update \(target.displayLabel) built & verified")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BrandTheme.ink)
                    Spacer(minLength: 4)
                    Button("Restart to Apply") {
                        controller.applyPreparedUpdate()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BrandTheme.emeraldFill)
                    .controlSize(.mini)
                }
            }

        case .waitingForIdle(let target, _):
            AccentBannerCard(accentColor: BrandTheme.amberFill) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.badge.checkmark")
                        .foregroundStyle(BrandTheme.amberFill)
                        .font(.system(size: 12))
                    Text("Update \(target.displayLabel) staged — restarts after active run finishes")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(BrandTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

        case .installing(let target):
            AccentBannerCard(accentColor: BrandTheme.emeraldFill) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Swapping to \(target.displayLabel) & restarting...")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(BrandTheme.ink)
                    Spacer()
                }
            }

        case .idle, .checking, .upToDate, .failed:
            EmptyView()
        }
    }
}

private struct HeaderUtilityButton: View {
    let systemImage: String
    let isActive: Bool
    let badgeDot: Bool
    let disabled: Bool
    let helpText: String
    let accessibilityLabel: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isActive ? BrandTheme.crimson : BrandTheme.inkSoft)
                    .frame(width: 28, height: 28)
                    .background(
                        isActive
                            ? BrandTheme.crimsonFaint
                            : (isHovered ? BrandTheme.surface : Color.clear),
                        in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                    )
                    .overlay {
                        if isActive {
                            RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                                .stroke(BrandTheme.crimson.opacity(0.25), lineWidth: 1)
                        }
                    }

                if badgeDot {
                    Circle()
                        .fill(BrandTheme.amberFill)
                        .frame(width: 6, height: 6)
                        .offset(x: -3, y: 3)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering in isHovered = hovering }
        .accessibilityLabel(accessibilityLabel)
        .help(helpText)
    }
}

private struct AccentBannerCard<Content: View>: View {
    let accentColor: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(.leading, 13)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BrandTheme.card)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(accentColor)
                    .frame(width: 3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(BrandTheme.line, lineWidth: 1)
            )
    }
}

private struct OpenClaimsAndPRsSection: View {
    @ObservedObject var controller: AppController
    @State private var showAllClaims = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !controller.myOpenPRs.isEmpty {
                let openPRs = controller.myOpenPRs
                let readyCount = openPRs.filter { !$0.isDraft }.count
                let draftCount = openPRs.filter(\.isDraft).count
                let urgentPR = openPRs.first(where: { $0.needsAttention })
                let isCrimson = urgentPR.map { $0.hasFailingChecks || $0.hasMergeConflicts } ?? false
                let accent = urgentPR != nil ? (isCrimson ? BrandTheme.crimson : BrandTheme.amberFill) : BrandTheme.overrideBlue
                AccentBannerCard(accentColor: accent) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.pull")
                                .foregroundStyle(accent)
                                .font(.system(size: 12))
                            Text("\(openPRs.count) open PRs · \(readyCount) ready · \(draftCount) draft")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(BrandTheme.ink)
                                .lineLimit(1)
                            if let urgentPR {
                                BrandPill(
                                    text: urgentPR.statusBadgeText,
                                    foreground: isCrimson ? BrandTheme.crimsonBadgeText : BrandTheme.amberText,
                                    background: isCrimson ? BrandTheme.crimsonFaint : BrandTheme.amberBg,
                                    border: accent.opacity(0.32)
                                )
                            } else {
                                BrandPill(
                                    text: "Awaiting Review",
                                    foreground: BrandTheme.overrideBlue,
                                    background: BrandTheme.overrideBlue.opacity(0.14),
                                    border: BrandTheme.overrideBlue.opacity(0.28)
                                )
                            }
                            Spacer(minLength: 4)
                            if let url = (urgentPR ?? openPRs.first)?.url, !url.isEmpty {
                                Button("View") { controller.openURL(url) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.triangle.pull")
                                    .foregroundStyle(accent)
                                    .font(.system(size: 12))
                                Text("\(openPRs.count) open PRs · \(readyCount) ready · \(draftCount) draft")
                                    .font(.system(size: 11, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(BrandTheme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(spacing: 6) {
                                if let urgentPR {
                                    BrandPill(
                                        text: urgentPR.statusBadgeText,
                                        foreground: isCrimson ? BrandTheme.crimsonBadgeText : BrandTheme.amberText,
                                        background: isCrimson ? BrandTheme.crimsonFaint : BrandTheme.amberBg,
                                        border: accent.opacity(0.32)
                                    )
                                }
                                Spacer()
                                if let url = (urgentPR ?? openPRs.first)?.url, !url.isEmpty {
                                    Button("View") { controller.openURL(url) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                }
                            }
                        }
                    }
                }
            }

            if !controller.myOpenClaims.isEmpty {
                let sortedClaims = controller.myOpenClaims.sorted {
                    ($0.hoursRemainingInLease() ?? 48.0) < ($1.hoursRemainingInLease() ?? 48.0)
                }
                let visibleClaims = showAllClaims ? sortedClaims : Array(sortedClaims.prefix(2))
                BrandCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BrandTheme.crimson)
                            Text("Open Claims (\(sortedClaims.count))")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(BrandTheme.ink)
                            Spacer()
                            if sortedClaims.count > 2 {
                                Button(showAllClaims ? "Show fewer" : "Show all \(sortedClaims.count)") {
                                    showAllClaims.toggle()
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(BrandTheme.crimsonBadgeText)
                            }
                        }

                        Text("48h inactivity lease — prioritized automatically before new claims")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        ForEach(visibleClaims) { claim in
                            let hrs = claim.hoursRemainingInLease()
                            let urgent = (hrs ?? 48.0) < 18.0
                            let slug = claim.blockID ?? claim.title

                            HStack(spacing: 6) {
                                Circle()
                                    .fill(urgent ? BrandTheme.amberFill : BrandTheme.crimson)
                                    .frame(width: 6, height: 6)
                                Text("#\(claim.number)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(BrandTheme.inkSoft)
                                Text(slug)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(BrandTheme.ink)
                                    .lineLimit(1)
                                if claim.isAwaitingSteward {
                                    BrandPill(
                                        text: "Steward pause",
                                        foreground: BrandTheme.inkSoft,
                                        background: BrandTheme.surfaceStrong,
                                        border: BrandTheme.line
                                    )
                                }
                                Spacer(minLength: 4)
                                if let hrs {
                                    BrandPill(
                                        text: String(format: "%.0fh left", hrs),
                                        foreground: urgent ? BrandTheme.amberText : BrandTheme.crimsonBadgeText,
                                        background: urgent ? BrandTheme.amberBg : BrandTheme.crimsonFaint,
                                        border: (urgent ? BrandTheme.amberFill : BrandTheme.crimson).opacity(0.28)
                                    )
                                }
                                if !claim.url.isEmpty {
                                    Button("Open") { controller.openURL(claim.url) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(BrandTheme.line, lineWidth: 1))
                        }
                    }
                }
            }
        }
    }
}

struct ModesGlossaryView: View {
    private let items: [(term: String, detail: String)] = [
        ("Under / Ahead of pace", "Auto-runs when weekly burn % is at or below elapsed week %; pauses when ahead unless Overridden."),
        ("Reserve %", "Weekly quota buffer kept unburned during normal pacing (e.g. 20% reserve caps normal runs at 80%)."),
        ("End-of-week sweep", "In the final hours before weekly reset, raises the burn cap (e.g. 90%) so unused quota does not expire wasted. Turn off in Settings to hold Reserve % strictly."),
        ("5h window guard", "Pauses new launches if short-term 5-hour usage hits the guard %, preventing burst lockouts."),
        ("Runway (Normal → Conserve → Wrap-up)", "Automatically tapers to 1 worker and skips new claims/audits as quota, pace, schedule, or weekly reset approaches."),
        ("Close Out", "Runs 1 worker (25m cap) to finish hanging Ready PRs, Steward feedback, confirmed Draft promotions, orphaned Drafts, and active Claims, then pauses automatically."),
        ("Override", "Temporarily bypasses weekly pace & reserve caps for the chosen window (always stops on free/expired plans)."),
        ("Credit Burn (Codex)", "Auto-detects live Codex credits (using an isolated CODEX_HOME profile if set) and runs over plan limits (including Free plans with credits) until exhausted — no budget or expiry setup needed."),
        ("Open Claims (48h lease)", "Claimed unsubmitted blocks expire after 48h of inactivity and are prioritized before starting new claims."),
        ("Gate 3 / Gate 4 / Judge", "Cross-family checks: independent finding verification (Gate 3), confirmed fix/promotion (Gate 4), or blind second reading.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(items, id: \.term) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.term)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(BrandTheme.ink)
                    Text(item.detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(BrandTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct OverviewTabView: View {
    @ObservedObject var controller: AppController
    let initialExpandedProvider: ProviderID?
    let onOpenActivity: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                AutoDragAndActivityCard(controller: controller, onOpenActivity: onOpenActivity)

                if !controller.activeRuns.isEmpty {
                    BrandCard("Active Workers (\(controller.activeRuns.count))", padding: 10) {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(controller.activeRunsList) { run in
                                ActiveWorkerRowView(controller: controller, run: run)
                            }
                        }
                    }
                }

                if !controller.myOpenClaims.isEmpty || !controller.myOpenPRs.isEmpty {
                    OpenClaimsAndPRsSection(controller: controller)
                }

                ForEach(ProviderID.allCases) { provider in
                    ProviderCardView(
                        controller: controller,
                        provider: provider,
                        initiallyExpanded: initialExpandedProvider == provider
                    )
                }

                BrandCard("Next Up Queue (Priority Areas)", padding: 11) {
                    let suggestions = controller.suggestedQueue()
                    if suggestions.isEmpty {
                        Text("No blocks loaded yet. Check Setup tab to sync lean-canadian-law.")
                            .font(.system(size: 11))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    } else {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(suggestions.prefix(5)) { block in
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 8) {
                                        queueKindPill(status: block.status)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(block.id)
                                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(BrandTheme.ink)
                                                .lineLimit(1)
                                            Text(block.title)
                                                .font(.system(size: 10))
                                                .foregroundStyle(BrandTheme.inkSoft)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        queueActionButtons(block: block)
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            queueKindPill(status: block.status)
                                            Text(block.id)
                                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(BrandTheme.ink)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        HStack {
                                            Text(block.title)
                                                .font(.system(size: 10))
                                                .foregroundStyle(BrandTheme.inkSoft)
                                                .lineLimit(1)
                                            Spacer()
                                            queueActionButtons(block: block)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 14)
        }
    }

    private func queueKindPill(status: String) -> some View {
        let isJudge = status == "done"
        return BrandPill(
            text: isJudge ? "JUDGE" : "ENCODE",
            foreground: isJudge ? BrandTheme.overrideBlue : BrandTheme.emeraldText,
            background: (isJudge ? BrandTheme.overrideBlue : BrandTheme.emeraldFill).opacity(0.14),
            border: (isJudge ? BrandTheme.overrideBlue : BrandTheme.emeraldFill).opacity(0.26)
        )
    }

    private func queueActionButtons(block: RulesBlock) -> some View {
        HStack(spacing: 5) {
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

private struct AutoDragAndActivityCard: View {
    @ObservedObject var controller: AppController
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let onOpenActivity: () -> Void
    @State private var showModesGuide = false

    var body: some View {
        let policy = controller.config.autoDragPolicy
        let summary = controller.activitySummary
        let closeSummary = controller.closeOutSummary
        let reservePct = Int(round(controller.config.providers.values.first?.reserveHeadroomPct ?? 15))
        let metricsText =
            "In Progress: \(summary.inProgressCount) · Merged: \(summary.mergedPRCount) · Runs: \(summary.successfulLocalRuns)"
            + (summary.projectTotalBlocks > 0 ? " · Project: \(summary.projectDoneBlocks)/\(summary.projectTotalBlocks)" : "")

        BrandCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    // Wide row 1
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(controller.config.masterEnabled ? BrandTheme.crimson : BrandTheme.inkSoft)
                            Text("Auto-Drag:")
                                .font(.system(size: 11.5 * BrandTheme.typeScale(dynamicTypeSize), weight: .semibold))
                                .foregroundStyle(BrandTheme.ink)
                        }

                        Picker("", selection: Binding(
                            get: { policy.preset },
                            set: { controller.applyAutoDragPreset($0) }
                        )) {
                            ForEach(AutoDragPreset.allCases) { preset in
                                Text(preset.displayName).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 145)

                        Text("\(reservePct)% reserve · \(controller.config.steeringProfile.workBias.displayName)")
                            .font(.system(size: 10))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        statusPill(policy: policy)
                    }

                    // Narrow (<410px) wrapped row 1
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(controller.config.masterEnabled ? BrandTheme.crimson : BrandTheme.inkSoft)
                            Text("Auto-Drag")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(BrandTheme.ink)

                            Picker("", selection: Binding(
                                get: { policy.preset },
                                set: { controller.applyAutoDragPreset($0) }
                            )) {
                                ForEach(AutoDragPreset.allCases) { preset in
                                    Text(preset.displayName).tag(preset)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)

                            Spacer()
                            statusPill(policy: policy)
                        }

                        Text("\(reservePct)% reserve · \(controller.config.steeringProfile.workBias.displayName)")
                            .font(.system(size: 10))
                            .foregroundStyle(BrandTheme.inkSoft)
                    }
                }

                Rectangle()
                    .fill(BrandTheme.line)
                    .frame(height: 1)

                liveConcurrencyRow

                closeOutActionRow(closeSummary: closeSummary)

                if showModesGuide {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("What These Modes Mean")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(BrandTheme.ink)
                            Spacer()
                            Button("Hide") { showModesGuide = false }
                                .buttonStyle(.borderless)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(BrandTheme.inkSoft)
                        }
                        ModesGlossaryView()
                    }
                    .padding(8)
                    .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(BrandTheme.line, lineWidth: 1))
                }

                if let idleMsg = controller.idleStatusExplanation {
                    HStack(spacing: 5) {
                        Image(systemName: controller.concurrencyPlan.hostThrottled ? "gauge.with.dots.needle.67percent" : "clock")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(controller.concurrencyPlan.hostThrottled ? BrandTheme.amberText : BrandTheme.inkSoft)
                        Text(idleMsg)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(controller.concurrencyPlan.hostThrottled ? BrandTheme.amberText : BrandTheme.inkSoft)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        controller.concurrencyPlan.hostThrottled ? BrandTheme.amberBg : BrandTheme.surface,
                        in: RoundedRectangle(cornerRadius: 5)
                    )
                }

                Rectangle()
                    .fill(BrandTheme.line)
                    .frame(height: 1)

                Button(action: onOpenActivity) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text(metricsText)
                                .font(.system(size: 10.5 * BrandTheme.typeScale(dynamicTypeSize), weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(BrandTheme.inkSoft)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("Activity →")
                                .font(.system(size: 10.5 * BrandTheme.typeScale(dynamicTypeSize), weight: .semibold))
                                .foregroundStyle(BrandTheme.crimsonBadgeText)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(metricsText)
                                .font(.system(size: 10.5 * BrandTheme.typeScale(dynamicTypeSize), weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(BrandTheme.inkSoft)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Spacer()
                                Text("Activity →")
                                    .font(.system(size: 10.5 * BrandTheme.typeScale(dynamicTypeSize), weight: .semibold))
                                    .foregroundStyle(BrandTheme.crimsonBadgeText)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(metricsText). Open Activity tab.")
            }
        }
    }

    private func closeOutActionRow(closeSummary: BlockSelector.CloseOutSummary) -> some View {
        let isClosing = controller.isCloseOutModeActive
        let buttonTitle = isClosing
            ? "Cancel Close-Out"
            : (closeSummary.totalItems > 0 ? "Close Out (\(closeSummary.totalItems))" : "Close Out")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                closeOutButton(title: buttonTitle, isClosing: isClosing, disabled: !isClosing && closeSummary.totalItems == 0)
                Text(closeSummary.compactLabel)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(closeSummary.totalItems > 0 ? BrandTheme.ink : BrandTheme.inkSoft)
                    .lineLimit(1)
                Spacer(minLength: 4)
                modesGuideButton
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    closeOutButton(title: buttonTitle, isClosing: isClosing, disabled: !isClosing && closeSummary.totalItems == 0)
                    Spacer()
                    modesGuideButton
                }
                Text(closeSummary.compactLabel)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(closeSummary.totalItems > 0 ? BrandTheme.ink : BrandTheme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func closeOutButton(title: String, isClosing: Bool, disabled: Bool) -> some View {
        Button {
            if isClosing {
                controller.cancelCloseOut()
            } else {
                controller.startCloseOut()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isClosing ? "stop.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(isClosing ? BrandTheme.amberFill : BrandTheme.crimsonFill)
        .controlSize(.mini)
        .disabled(disabled)
        .help("Finish hanging Ready PRs, Steward feedback, confirmed Draft promotions, orphaned Drafts, and open Claims with 1 worker (25m cap), then pause cleanly.")
    }

    private var modesGuideButton: some View {
        Button {
            showModesGuide.toggle()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: showModesGuide ? "info.circle.fill" : "info.circle")
                    .font(.system(size: 10, weight: .medium))
                Text("Modes")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(showModesGuide ? BrandTheme.crimsonBadgeText : BrandTheme.inkSoft)
        }
        .buttonStyle(.borderless)
        .help("Explain Auto-Drag, End-of-Week Sweep, Runway modes, Close Out, and Claims")
    }

    private var liveConcurrencyRow: some View {
        let plan = controller.concurrencyPlan
        let active = controller.activeRuns.count
        let configured = controller.config.maxConcurrentProviders
        let autoScale = controller.config.autoScaleConcurrency

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                workersStepperCluster(active: active, configured: configured, plan: plan)
                autoScaleToggleButton(autoScale: autoScale)
                Spacer(minLength: 4)
                concurrencyStatusTail(plan: plan)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    workersStepperCluster(active: active, configured: configured, plan: plan)
                    autoScaleToggleButton(autoScale: autoScale)
                    Spacer()
                }
                concurrencyStatusTail(plan: plan)
            }
        }
    }

    private func workersStepperCluster(active: Int, configured: Int, plan: ConcurrencyPlan) -> some View {
        let ts = BrandTheme.typeScale(dynamicTypeSize)
        return HStack(spacing: 4) {
            Text("Workers")
                .font(.system(size: 10.5 * ts, weight: .semibold))
                .foregroundStyle(BrandTheme.ink)

            Button {
                controller.setGlobalMaxConcurrency(configured - 1)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .background(BrandTheme.surfaceStrong, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .disabled(configured <= 1)
            .help("Scale down max concurrent workers (excess active runs drain gracefully)")

            Text("\(active)/\(configured)")
                .font(.system(size: 10.5 * ts, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(plan.isDraining ? BrandTheme.amberText : BrandTheme.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(BrandTheme.line, lineWidth: 1))

            Button {
                controller.setGlobalMaxConcurrency(configured + 1)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .background(BrandTheme.surfaceStrong, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .disabled(configured >= 12)
            .help("Scale up max concurrent workers immediately")
        }
    }

    private func autoScaleToggleButton(autoScale: Bool) -> some View {
        Button {
            controller.toggleAutoScaleConcurrency()
        } label: {
            Text(autoScale ? "Auto ✓" : "Manual")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(autoScale ? BrandTheme.emeraldText : BrandTheme.inkSoft)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(
                    autoScale ? BrandTheme.emeraldFill.opacity(0.14) : BrandTheme.surfaceStrong,
                    in: RoundedRectangle(cornerRadius: 4)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(autoScale ? BrandTheme.emeraldFill.opacity(0.32) : BrandTheme.line, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help(autoScale
            ? "Auto-scaling ON: ramps workers up on spare quota and tapers before 5h/weekly limits"
            : "Manual concurrency: always runs up to configured worker caps when under pace")
    }

    @ViewBuilder
    private func concurrencyStatusTail(plan: ConcurrencyPlan) -> some View {
        HStack(spacing: 4) {
            hostCPUBudgetBadge(plan: plan)
            if plan.isDraining {
                BrandPill(
                    text: "Draining → \(plan.effectiveGlobalTarget)",
                    foreground: BrandTheme.amberText,
                    background: BrandTheme.amberBg,
                    border: BrandTheme.amberFill.opacity(0.32)
                )
                Button("Trim") {
                    controller.checkpointAndTrimDrainingRuns()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Checkpoint worktrees & stop excess draining runs now")
            } else if controller.config.autoScaleConcurrency && plan.effectiveGlobalTarget < controller.config.maxConcurrentProviders && controller.config.masterEnabled {
                Text("Target \(plan.effectiveGlobalTarget)")
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(BrandTheme.inkSoft)
            }
        }
    }

    private func hostCPUBudgetBadge(plan: ConcurrencyPlan) -> some View {
        let cpu = Int(round(controller.hostMetrics.cpuUsagePct))
        let budget = Int(round(controller.config.maxHostCPUPct))
        let ram = Int(round(controller.hostMetrics.memoryUsedPct))
        let fg: Color
        let bg: Color
        let border: Color
        switch plan.hostThrottleLevel {
        case .critical:
            fg = BrandTheme.crimsonBadgeText
            bg = BrandTheme.crimsonFaint
            border = BrandTheme.crimson.opacity(0.32)
        case .soft:
            fg = BrandTheme.amberText
            bg = BrandTheme.amberBg
            border = BrandTheme.amberFill.opacity(0.32)
        case .none:
            fg = BrandTheme.inkSoft
            bg = BrandTheme.surface
            border = BrandTheme.line
        }
        return BrandPill(
            text: "CPU \(cpu)/\(budget)%",
            foreground: fg,
            background: bg,
            border: border
        )
        .help(plan.hostLoadReason ?? "Host: CPU \(cpu)% (budget \(budget)%) · RAM \(ram)% (\(controller.hostMetrics.memoryPressureLabel))")
    }

    private func statusPill(policy: AutoDragPolicy) -> some View {
        let isActive = controller.config.masterEnabled
        let label: String
        if !isActive {
            label = "Paused"
        } else if policy.onlyRunDuringActiveHours {
            label = String(format: "Active %02d–%02d", policy.activeStartHour, policy.activeEndHour)
        } else {
            label = "Every \(policy.chainDelayMinutes)m"
        }

        return BrandPill(
            text: label,
            foreground: isActive ? BrandTheme.emeraldText : BrandTheme.inkSoft,
            background: isActive ? BrandTheme.emeraldFill.opacity(0.14) : BrandTheme.surface,
            border: isActive ? BrandTheme.emeraldFill.opacity(0.28) : BrandTheme.line
        )
    }
}

private struct ProviderCardView: View {
    @ObservedObject var controller: AppController
    let provider: ProviderID

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCompactPopover) private var isCompactPopover
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isExpanded: Bool
    @State private var showCalibrateInline = false
    @State private var calibratePctText = ""

    init(controller: AppController, provider: ProviderID, initiallyExpanded: Bool = false) {
        self.controller = controller
        self.provider = provider
        self._isExpanded = State(initialValue: initiallyExpanded)
    }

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
        let providerRuns = controller.activeRuns(for: provider)
        let reserveCap = max(0.0, 100.0 - pcfg.reserveHeadroomPct)
        let assignment = controller.previewNextAssignment(for: provider)
        let plan = controller.resolvedPlan(for: provider, assignment: assignment)
        let hasActiveOverride = !pcfg.runOnlyWhenUnderPace || pcfg.overrideState.isActive()

        BrandCard(padding: 11) {
            ViewThatFits(in: .horizontal) {
                if !isCompactPopover {
                    cardContent(
                        inlineMetadataPills: true,
                        pcfg: pcfg,
                        snap: snap,
                        decision: decision,
                        providerRuns: providerRuns,
                        reserveCap: reserveCap,
                        assignment: assignment,
                        modelBadge: plan.shortBadgeLabel,
                        hasActiveOverride: hasActiveOverride
                    )
                }
                cardContent(
                    inlineMetadataPills: false,
                    pcfg: pcfg,
                    snap: snap,
                    decision: decision,
                    providerRuns: providerRuns,
                    reserveCap: reserveCap,
                    assignment: assignment,
                    modelBadge: plan.shortBadgeLabel,
                    hasActiveOverride: hasActiveOverride
                )
            }
        }
    }

    @ViewBuilder
    private func cardContent(
        inlineMetadataPills: Bool,
        pcfg: ProviderConfig,
        snap: UsageSnapshot,
        decision: PaceDecision?,
        providerRuns: [ActiveRunState],
        reserveCap: Double,
        assignment: WorkAssignment?,
        modelBadge: String,
        hasActiveOverride: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: Identity + model badge (+ source/5h when width allows without truncation) + override + toggle + disclosure
            HStack(spacing: 5) {
                providerIdentityCluster(pcfg: pcfg, modelBadge: modelBadge)
                if !providerRuns.isEmpty {
                    BrandPill(
                        text: "\(providerRuns.count) active",
                        foreground: BrandTheme.emeraldText,
                        background: BrandTheme.emeraldFill.opacity(0.14),
                        border: BrandTheme.emeraldFill.opacity(0.28)
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
                let blockedByFree = PaceEngine.isBlockedByFreePlan(providerConfig: pcfg, usage: snap)
                if blockedByFree {
                    freePlanPill()
                        .fixedSize(horizontal: true, vertical: false)
                }
                if inlineMetadataPills {
                    if let customHome = codexCustomHomeBadge(pcfg: pcfg) {
                        codexProfilePill(name: customHome)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    if snap.isCreditBurnTracking && !snap.creditsExhausted {
                        creditsPill(snap: snap)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    sourceBadgePill(snap: snap)
                        .fixedSize(horizontal: true, vertical: false)
                    if let fh = snap.fiveHourBurnPct {
                        fiveHourPill(fh: fh)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                if hasActiveOverride {
                    overrideIndicatorPill(pcfg: pcfg)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Spacer(minLength: 4)
                providerToggleAndDisclosure(pcfg: pcfg)
                    .fixedSize(horizontal: true, vertical: false)
            }

            // Row 2: Crisp BurnBar with 15% reserve cap hairline + weekly pace needle
            BurnBarView(
                burnPct: snap.burnPct,
                elapsedPct: snap.elapsedPct,
                reserveCapPct: reserveCap,
                overrideActive: pcfg.overrideState.isActive()
            )

            // Row 3: Two-tier metric readout + semantic decision status pill
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    metricNumbersCluster(snap: snap)
                    Spacer(minLength: 4)
                    decisionBadge(decision: decision)
                }

                VStack(alignment: .leading, spacing: 4) {
                    metricNumbersCluster(snap: snap)
                    decisionBadge(decision: decision)
                }
            }

            // Row 4: Metadata detail line + wrapped source/5h pills whenever Row 1 moved them out
            let metaSize = 10.5 * BrandTheme.typeScale(dynamicTypeSize)
            if inlineMetadataPills {
                Text(snap.detailLine)
                    .font(.system(size: metaSize))
                    .foregroundStyle(BrandTheme.inkSoft)
                    .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(snap.detailLine)
                        .font(.system(size: metaSize))
                        .foregroundStyle(BrandTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) {
                        if let customHome = codexCustomHomeBadge(pcfg: pcfg) {
                            codexProfilePill(name: customHome)
                        }
                        if snap.isCreditBurnTracking && !snap.creditsExhausted {
                            creditsPill(snap: snap)
                        }
                        sourceBadgePill(snap: snap)
                        if let fh = snap.fiveHourBurnPct {
                            fiveHourPill(fh: fh)
                        }
                    }
                }
            }

            // Expandable Inline Drawer (stays accessible even while a worker is active so you can launch +1 or adjust)
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        // Wide 1-row drawer toolbar
                        HStack(spacing: 6) {
                            underPaceCheckbox(pcfg: pcfg)
                            Spacer(minLength: 4)
                            overrideMenu(pcfg: pcfg)
                            if showsCalibrate(snap: snap) {
                                calibrateButton(snap: snap)
                            }
                            runNowButton(
                                pcfg: pcfg,
                                runningCount: providerRuns.count,
                                isBlockedByFreePlan: PaceEngine.isBlockedByFreePlan(providerConfig: pcfg, usage: snap)
                            )
                        }

                        // Compact 2x2 wrap drawer toolbar (<410px)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                underPaceCheckbox(pcfg: pcfg)
                                Spacer()
                                overrideMenu(pcfg: pcfg)
                            }
                            HStack(spacing: 8) {
                                if showsCalibrate(snap: snap) {
                                    calibrateButton(snap: snap)
                                }
                                Spacer()
                                runNowButton(
                                    pcfg: pcfg,
                                    runningCount: providerRuns.count,
                                    isBlockedByFreePlan: PaceEngine.isBlockedByFreePlan(providerConfig: pcfg, usage: snap)
                                )
                            }
                        }
                    }

                    let pTarget = controller.concurrencyPlan.providerTargets[provider]
                    HStack(spacing: 6) {
                        Text("Workers: \(providerRuns.count)/\(pcfg.maxConcurrentRuns)")
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(BrandTheme.inkSoft)

                        Button {
                            controller.setProviderMaxConcurrency(provider, pcfg.maxConcurrentRuns - 1)
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 8.5, weight: .bold))
                                .frame(width: 16, height: 16)
                                .background(BrandTheme.card, in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .disabled(pcfg.maxConcurrentRuns <= 1)

                        Button {
                            controller.setProviderMaxConcurrency(provider, pcfg.maxConcurrentRuns + 1)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 8.5, weight: .bold))
                                .frame(width: 16, height: 16)
                                .background(BrandTheme.card, in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .disabled(pcfg.maxConcurrentRuns >= 8)

                        if let pTarget {
                            if controller.config.autoScaleConcurrency && controller.config.masterEnabled && pTarget.effectiveTarget != pcfg.maxConcurrentRuns {
                                Text("· \(pTarget.reason)")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .lineLimit(1)
                            }
                            if pTarget.drainingCount > 0 {
                                Button("Trim \(pTarget.drainingCount)") {
                                    controller.checkpointAndTrimDrainingRuns(provider: provider)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        Spacer()
                    }

                    if showCalibrateInline {
                        HStack(spacing: 6) {
                            Text("Set weekly %:")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(BrandTheme.ink)
                            TextField("0-100", text: $calibratePctText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 68)
                            Button("Save") {
                                if let val = Double(calibratePctText) {
                                    controller.calibrateUsage(provider: provider, percent: val)
                                }
                                showCalibrateInline = false
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BrandTheme.crimsonFill)
                            .controlSize(.mini)
                            Button("Cancel") {
                                showCalibrateInline = false
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Spacer()
                        }
                        .padding(.top, 2)
                    }

                    if let assignment {
                        Text("Next: \(assignment.kind.label) → \(assignment.blockID)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(9)
                .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                        .stroke(BrandTheme.line, lineWidth: 1)
                )
            }
        }
    }

    private func providerIdentityCluster(pcfg: ProviderConfig, modelBadge: String) -> some View {
        let ts = BrandTheme.typeScale(dynamicTypeSize)
        return HStack(spacing: 6) {
            ProviderBrandIcon(provider: provider, size: 14 * ts, isEnabled: pcfg.enabled)

            Text(provider.displayName)
                .font(.system(size: 13 * ts, weight: .semibold))
                .foregroundStyle(BrandTheme.ink)
                .fixedSize(horizontal: true, vertical: false)

            BrandPill(
                text: modelBadge,
                foreground: BrandTheme.ink,
                background: BrandTheme.surface,
                border: BrandTheme.line
            )
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func sourceBadgePill(snap: UsageSnapshot) -> some View {
        BrandPill(
            text: snap.source.badgeText,
            foreground: BrandTheme.inkSoft,
            background: BrandTheme.surface,
            border: BrandTheme.line
        )
        .lineLimit(1)
    }

    private func fiveHourPill(fh: Double) -> some View {
        let hot = fh >= 92
        return BrandPill(
            text: String(format: "5h %.0f%%", fh),
            foreground: hot ? BrandTheme.crimsonBadgeText : BrandTheme.emeraldText,
            background: hot ? BrandTheme.crimsonFaint : BrandTheme.emeraldFill.opacity(0.14),
            border: (hot ? BrandTheme.crimson : BrandTheme.emeraldFill).opacity(0.28)
        )
        .lineLimit(1)
    }

    private func freePlanPill() -> some View {
        BrandPill(
            text: "Free Plan",
            foreground: BrandTheme.crimsonBadgeText,
            background: BrandTheme.crimsonFaint,
            border: BrandTheme.crimson.opacity(0.28)
        )
        .lineLimit(1)
    }

    private func codexCustomHomeBadge(pcfg: ProviderConfig) -> String? {
        guard provider == .codex,
              let url = UsageTelemetry.resolvedCustomCodexHome(overridePath: pcfg.profileHomeOverride) else {
            return nil
        }
        return url.lastPathComponent
    }

    private func codexProfilePill(name: String) -> some View {
        BrandPill(
            text: name,
            foreground: BrandTheme.ink,
            background: BrandTheme.surface,
            border: BrandTheme.line
        )
        .lineLimit(1)
    }

    private func creditsPill(snap: UsageSnapshot) -> some View {
        let label: String
        if snap.creditsUnlimited {
            label = "Unlimited cr"
        } else if let bal = snap.creditsBalance {
            if bal >= 1000 {
                label = String(format: "%.1fk cr", bal / 1000.0)
            } else {
                label = "\(UsageTelemetry.formatCredits(bal)) cr"
            }
        } else {
            label = "Credits"
        }
        return BrandPill(
            text: label,
            foreground: BrandTheme.emeraldText,
            background: BrandTheme.emeraldFill.opacity(0.14),
            border: BrandTheme.emeraldFill.opacity(0.28)
        )
        .lineLimit(1)
    }

    private func overrideIndicatorPill(pcfg: ProviderConfig) -> some View {
        let text = pcfg.overrideState.isActive() ? "Override: \(pcfg.overrideState.label)" : "Override"
        return BrandPill(
            text: text,
            foreground: BrandTheme.amberText,
            background: BrandTheme.amberBg,
            border: BrandTheme.amberFill.opacity(0.32)
        )
        .lineLimit(1)
    }

    private func providerToggleAndDisclosure(pcfg: ProviderConfig) -> some View {
        HStack(spacing: 6) {
            Toggle("", isOn: Binding(
                get: { pcfg.enabled },
                set: { _ in controller.toggleProviderEnabled(provider) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.mini)
            .accessibilityLabel("Enable \(provider.displayName)")

            Button {
                let toggleBody = { isExpanded.toggle() }
                if reduceMotion {
                    toggleBody()
                } else {
                    withAnimation(.easeInOut(duration: 0.16), toggleBody)
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(BrandTheme.inkSoft)
                    .frame(width: 26, height: 26)
                    .background(
                        isExpanded ? BrandTheme.surface : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Toggle \(provider.displayName) controls")
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .help(isExpanded ? "Hide \(provider.displayName) controls" : "Show \(provider.displayName) controls")
        }
    }

    private func metricNumbersCluster(snap: UsageSnapshot) -> some View {
        let ts = BrandTheme.typeScale(dynamicTypeSize)
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            if snap.isCreditBurnTracking && !snap.creditsExhausted {
                if snap.creditsUnlimited {
                    Text("Unlimited cr")
                        .font(.system(size: 13.5 * ts, weight: .bold))
                        .foregroundStyle(BrandTheme.ink)
                    Text("· using credits")
                        .font(.system(size: 11 * ts, weight: .regular))
                        .foregroundStyle(BrandTheme.inkSoft)
                } else if let bal = snap.creditsBalance {
                    Text("\(UsageTelemetry.formatCredits(bal)) cr")
                        .font(.system(size: 13.5 * ts, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(BrandTheme.ink)
                    Text("· remaining")
                        .font(.system(size: 11 * ts, weight: .regular))
                        .foregroundStyle(BrandTheme.inkSoft)
                } else {
                    Text("Auto-detect")
                        .font(.system(size: 13.5 * ts, weight: .bold))
                        .foregroundStyle(BrandTheme.ink)
                    Text("· first run reads credits")
                        .font(.system(size: 11 * ts, weight: .regular))
                        .foregroundStyle(BrandTheme.inkSoft)
                }
            } else {
                Text(String(format: "%.1f%%", snap.burnPct))
                    .font(.system(size: 13.5 * ts, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(BrandTheme.ink)
                Text(String(format: "burned · vs %.1f%% week", snap.elapsedPct))
                    .font(.system(size: 11 * ts, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(BrandTheme.inkSoft)
            }
        }
    }

    private func decisionBadge(decision: PaceDecision?) -> some View {
        let info = decisionStyle(decision)
        return BrandPill(
            text: info.text,
            foreground: info.foreground,
            background: info.background,
            border: info.border
        )
    }

    private func decisionStyle(_ decision: PaceDecision?) -> (text: String, foreground: Color, background: Color, border: Color) {
        guard let decision else {
            return ("...", BrandTheme.inkSoft, BrandTheme.surface, BrandTheme.line)
        }
        if decision.canRun {
            if decision.overrideActive {
                return ("Override ✓", BrandTheme.overrideBlue, BrandTheme.overrideBlue.opacity(0.14), BrandTheme.overrideBlue.opacity(0.28))
            }
            if decision.runwayMode == .wrapUp {
                return ("Wrap-up ✓", BrandTheme.amberText, BrandTheme.amberBg, BrandTheme.amberFill.opacity(0.32))
            }
            if decision.reason == .endOfWeekSweep {
                let label = decision.runwayMode == .taper ? "Sweep · Conserve ✓" : "Sweep ✓"
                return (label, BrandTheme.emeraldText, BrandTheme.emeraldFill.opacity(0.14), BrandTheme.emeraldFill.opacity(0.28))
            }
            if decision.runwayMode == .taper {
                return ("Conserve ✓", BrandTheme.emeraldText, BrandTheme.emeraldFill.opacity(0.14), BrandTheme.emeraldFill.opacity(0.28))
            }
            return ("\(decision.reason.displayLabel) ✓", BrandTheme.emeraldText, BrandTheme.emeraldFill.opacity(0.14), BrandTheme.emeraldFill.opacity(0.28))
        }
        switch decision.reason {
        case .freePlanBlocked, .creditsExhausted, .reserveCapReached, .fiveHourWindowHot, .failureBackoff:
            return ("\(decision.reason.displayLabel) !", BrandTheme.crimsonBadgeText, BrandTheme.crimsonFaint, BrandTheme.crimson.opacity(0.28))
        case .aheadOfWeeklyPace:
            return ("Ahead of pace !", BrandTheme.amberText, BrandTheme.amberBg, BrandTheme.amberFill.opacity(0.32))
        default:
            return (decision.reason.displayLabel, BrandTheme.inkSoft, BrandTheme.surface, BrandTheme.line)
        }
    }

    private func underPaceCheckbox(pcfg: ProviderConfig) -> some View {
        Toggle("Under pace only", isOn: Binding(
            get: { pcfg.runOnlyWhenUnderPace },
            set: { _ in controller.toggleRunOnlyUnderPace(provider) }
        ))
        .toggleStyle(.checkbox)
        .font(.system(size: 10.5))
        .foregroundStyle(BrandTheme.ink)
    }

    private func overrideMenu(pcfg: ProviderConfig) -> some View {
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
    }

    private func showsCalibrate(snap: UsageSnapshot) -> Bool {
        snap.source == .localTokenLog
            || snap.source == .calibratedLocal
            || snap.source == .localTranscriptProxy
            || provider == .claude
    }

    private func calibrateButton(snap: UsageSnapshot) -> some View {
        Button(showCalibrateInline ? "Close" : "Calibrate") {
            if !showCalibrateInline {
                calibratePctText = String(format: "%.0f", snap.burnPct)
            }
            showCalibrateInline.toggle()
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }

    private func runNowButton(pcfg: ProviderConfig, runningCount: Int, isBlockedByFreePlan: Bool) -> some View {
        let label = runningCount > 0 ? "Run +1" : "Run Now"
        return Button(label) {
            controller.triggerRunNow(for: provider)
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .disabled(isBlockedByFreePlan || !pcfg.enabled || controller.runningCount(for: provider) >= pcfg.maxConcurrentRuns)
        .help(isBlockedByFreePlan
            ? "Skipped automatically: provider is on a free/expired plan"
            : "Run one assignment manually now (up to \(pcfg.maxConcurrentRuns) concurrent workers; enforces reserve cap)")
    }
}

struct ActiveWorkerRowView: View {
    @ObservedObject var controller: AppController
    let run: ActiveRunState
    @State private var showFeed = false

    var body: some View {
        let isDraining = controller.isRunDraining(run.id)
        VStack(alignment: .leading, spacing: 5) {
            // Row 1: Identity + elapsed timer + action controls
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.small)
                ProviderBrandIcon(provider: run.provider, size: 12.5, isEnabled: true)
                Text("\(run.provider.displayName) · \(run.assignment.kind.label): \(run.assignment.blockID)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BrandTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(ActivityAggregator.formatDuration(ctx.date.timeIntervalSince(run.startedAt)))
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(BrandTheme.inkSoft)
                }
                Button(isDraining ? "Save & Stop" : "Save") {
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

            // Row 2: Live phase + draining/lock pills + changed files + heartbeat age
            HStack(spacing: 5) {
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
                Spacer(minLength: 4)
                if run.changedFilesCount > 0 || run.commitsAhead > 0 {
                    Text("\(run.changedFilesCount)f · +\(run.commitsAhead)c")
                        .font(.system(size: 9.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(BrandTheme.emeraldText)
                }
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let age = max(0, Int(ctx.date.timeIntervalSince(run.lastActivityAt)))
                    let label = age < 5 ? "live" : (age < 60 ? "\(age)s ago" : "\(age / 60)m ago")
                    Text(label)
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(age >= 90 ? BrandTheme.amberText : BrandTheme.inkSoft)
                }
            }

            // Row 3: Live step output + optional expandable 6-step streaming feed
            Button {
                if run.recentLines.count > 1 {
                    showFeed.toggle()
                }
            } label: {
                HStack(alignment: .top, spacing: 5) {
                    Text(run.lastOutputLine)
                        .font(.system(size: 10))
                        .foregroundStyle(BrandTheme.inkSoft)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if run.recentLines.count > 1 {
                        Image(systemName: showFeed ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .padding(.top, 2)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showFeed && run.recentLines.count > 1 {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(run.recentLines.enumerated()), id: \.offset) { _, line in
                        Text("› \(line)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .lineLimit(2)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandTheme.card, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(BrandTheme.line, lineWidth: 1))
            }
        }
        .padding(8)
        .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: BrandTheme.controlRadius)
                .stroke(isDraining ? BrandTheme.amberFill.opacity(0.35) : BrandTheme.line, lineWidth: 1)
        )
    }
}
