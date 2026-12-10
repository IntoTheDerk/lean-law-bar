import LeanLawBarCore
import SwiftUI

struct ModelsTabView: View {
    @ObservedObject var controller: AppController
    @State private var expandedRoles: Set<ProviderID> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                BrandCard("Efficiency Preset", padding: 11) {
                    VStack(alignment: .leading, spacing: 7) {
                        Picker("Preset", selection: Binding(
                            get: { controller.config.efficiencyPreset },
                            set: { preset in controller.applyEfficiencyPreset(preset) }
                        )) {
                            ForEach(EfficiencyPreset.allCases) { preset in
                                Text(preset.displayName).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)

                        Text(controller.config.efficiencyPreset.description)
                            .font(.system(size: 10))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                BrandCard("Orchestration & Advisors", padding: 11) {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle(isOn: Binding(
                            get: { controller.config.enableAdvisorSubagents },
                            set: { val in controller.updateConfig { $0.enableAdvisorSubagents = val } }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Advisor & Second-Reader Subagents")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(BrandTheme.ink)
                                Text("Passes --agents (legal-advisor + blind-second-reader) to Claude & advisor guidance to workers")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.checkbox)

                        Toggle(isOn: Binding(
                            get: { controller.config.crossFamilyAdvisorEnabled },
                            set: { val in controller.updateConfig { $0.crossFamilyAdvisorEnabled = val } }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Prefer Cross-Family Second Reader")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(BrandTheme.ink)
                                Text("Routes blind second reading to another under-pace model family when available")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.checkbox)

                        Toggle(isOn: Binding(
                            get: { controller.config.autoSecondReaderPass },
                            set: { val in controller.updateConfig { $0.autoSecondReaderPass = val } }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Auto Stage-2 Blind Second Reader")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(BrandTheme.ink)
                                Text("Automatically launches a separate blind second-reader pass after encoding completes")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.checkbox)

                        Toggle(isOn: Binding(
                            get: { controller.config.autoRelayOnFailure },
                            set: { val in controller.updateConfig { $0.autoRelayOnFailure = val } }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Auto Cross-Agent Relay Handoff")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(BrandTheme.ink)
                                Text("Hands the same worktree + checkpoint to another under-pace provider on rate limit, timeout, or partial progress")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.checkbox)

                        Rectangle().fill(BrandTheme.line).frame(height: 1)

                        HStack {
                            Text(controller.discoveredAgyModels.isEmpty ? "Using curated model catalog" : "Live agy catalog: \(controller.discoveredAgyModels.count) models")
                                .font(.system(size: 10))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Button("Refresh agy models") {
                                controller.refreshAgyModels()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }

                ForEach(ProviderID.allCases) { provider in
                    ProviderModelCard(
                        controller: controller,
                        provider: provider,
                        isExpanded: expandedRoles.contains(provider),
                        onToggleExpand: {
                            if expandedRoles.contains(provider) {
                                expandedRoles.remove(provider)
                            } else {
                                expandedRoles.insert(provider)
                            }
                        }
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 14)
        }
    }
}

private struct ProviderModelCard: View {
    @ObservedObject var controller: AppController
    let provider: ProviderID
    let isExpanded: Bool
    let onToggleExpand: () -> Void

    var body: some View {
        let pcfg = controller.config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
        let catalog = controller.availableModels(for: provider)

        BrandCard(padding: 11) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Image(systemName: provider.symbolName)
                        .foregroundStyle(BrandTheme.crimson)
                        .font(.system(size: 12))
                    Text(provider.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(BrandTheme.ink)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { pcfg.strategy },
                        set: { val in
                            updateProvider { $0.strategy = val }
                        }
                    )) {
                        ForEach(ExecutionStrategy.allCases) { s in
                            Text(s.displayName).tag(s)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 165)
                }

                HStack(spacing: 6) {
                    Text("Runner")
                        .font(.system(size: 10.5))
                        .foregroundStyle(BrandTheme.inkSoft)
                        .frame(width: 58, alignment: .leading)

                    Picker("", selection: Binding(
                        get: {
                            catalog.contains(where: { $0.id == pcfg.modelOverride }) ? pcfg.modelOverride : "__custom__"
                        },
                        set: { picked in
                            if picked != "__custom__" {
                                updateProvider { $0.modelOverride = picked }
                            }
                        }
                    )) {
                        ForEach(catalog) { entry in
                            Text(entry.displayName).tag(entry.id)
                        }
                        if !catalog.contains(where: { $0.id == pcfg.modelOverride }) {
                            Text("Custom (\(pcfg.modelOverride))").tag("__custom__")
                        }
                    }
                    .labelsHidden()

                    Picker("", selection: Binding(
                        get: { pcfg.effort },
                        set: { val in updateProvider { $0.effort = val } }
                    )) {
                        ForEach(ReasoningEffort.allCases) { e in
                            Text(e.displayName).tag(e)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 82)
                }

                HStack(spacing: 6) {
                    Text("Custom ID")
                        .font(.system(size: 10))
                        .foregroundStyle(BrandTheme.inkSoft)
                        .frame(width: 58, alignment: .leading)
                    TextField("Leave blank for CLI default", text: Binding(
                        get: { pcfg.modelOverride },
                        set: { val in updateProvider { $0.modelOverride = val } }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5))
                }

                if pcfg.strategy != .direct {
                    let advisorTitle = provider == .gemini ? "Orch / Adv" : "Advisor"
                    HStack(spacing: 6) {
                        Text(advisorTitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .frame(width: 58, alignment: .leading)

                        Picker("", selection: Binding(
                            get: {
                                catalog.contains(where: { $0.id == pcfg.advisorModel }) ? pcfg.advisorModel : "__custom__"
                            },
                            set: { picked in
                                if picked != "__custom__" {
                                    updateProvider { $0.advisorModel = picked }
                                }
                            }
                        )) {
                            ForEach(catalog) { entry in
                                Text(entry.displayName).tag(entry.id)
                            }
                            if !catalog.contains(where: { $0.id == pcfg.advisorModel }) {
                                Text("Custom (\(pcfg.advisorModel.isEmpty ? "none" : pcfg.advisorModel))").tag("__custom__")
                            }
                        }
                        .labelsHidden()

                        Picker("", selection: Binding(
                            get: { pcfg.advisorEffort },
                            set: { val in updateProvider { $0.advisorEffort = val } }
                        )) {
                            ForEach(ReasoningEffort.allCases) { e in
                                Text(e.displayName).tag(e)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 82)
                    }

                    HStack(spacing: 6) {
                        Text("Advisor ID")
                            .font(.system(size: 10))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .frame(width: 58, alignment: .leading)
                        TextField("Advisor / orchestrator model ID", text: Binding(
                            get: { pcfg.advisorModel },
                            set: { val in updateProvider { $0.advisorModel = val } }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10.5))
                    }
                }

                HStack(spacing: 6) {
                    Text("Max workers")
                        .font(.system(size: 10.5))
                        .foregroundStyle(BrandTheme.inkSoft)
                        .frame(width: 72, alignment: .leading)
                    Stepper(
                        "\(pcfg.maxConcurrentRuns)",
                        value: Binding(
                            get: { pcfg.maxConcurrentRuns },
                            set: { val in
                                controller.updateConfig { cfg in
                                    var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
                                    p.maxConcurrentRuns = val
                                    cfg.providers[provider] = p
                                }
                            }
                        ),
                        in: 1...6,
                        step: 1
                    )
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    Spacer()
                }

                if provider == .claude {
                    HStack(spacing: 6) {
                        Text("Fallback")
                            .font(.system(size: 10.5))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .frame(width: 58, alignment: .leading)
                        TextField("Optional --fallback-model", text: Binding(
                            get: { pcfg.fallbackModel },
                            set: { val in updateProvider { $0.fallbackModel = val } }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10.5))
                    }
                }

                Button {
                    onToggleExpand()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Per-Role Overrides (Drafting / Judging / PR)")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(BrandTheme.crimsonBadgeText)
                }
                .buttonStyle(.borderless)

                if isExpanded {
                    VStack(spacing: 5) {
                        ForEach([TaskRole.drafting, .judging, .prMaintenance], id: \.self) { role in
                            let existing = pcfg.roleOverrides[role] ?? RoleModelOverride()
                            HStack(spacing: 6) {
                                Text(role.displayName)
                                    .font(.system(size: 10))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                    .frame(width: 96, alignment: .leading)

                                TextField("Inherit primary", text: Binding(
                                    get: { existing.model },
                                    set: { val in
                                        updateProvider { p in
                                            var o = p.roleOverrides[role] ?? RoleModelOverride()
                                            o.model = val
                                            p.roleOverrides[role] = o
                                        }
                                    }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 10))

                                Picker("", selection: Binding(
                                    get: { existing.effort },
                                    set: { val in
                                        updateProvider { p in
                                            var o = p.roleOverrides[role] ?? RoleModelOverride()
                                            o.effort = val
                                            p.roleOverrides[role] = o
                                        }
                                    }
                                )) {
                                    ForEach(ReasoningEffort.allCases) { e in
                                        Text(e.displayName).tag(e)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 78)
                            }
                        }
                    }
                    .padding(8)
                    .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
                }
            }
        }
    }

    private func updateProvider(_ mutate: (inout ProviderConfig) -> Void) {
        controller.updateConfig { cfg in
            cfg.efficiencyPreset = .custom
            var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            mutate(&p)
            cfg.providers[provider] = p
        }
    }
}
