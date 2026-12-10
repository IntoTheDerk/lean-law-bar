import LeanLawBarCore
import SwiftUI

struct WorkTabView: View {
    @ObservedObject var controller: AppController
    @State private var keywordsDraft: String = ""
    @State private var directiveDraft: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                BrandCard("Steering & Directives", padding: 11) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Focus preset")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(BrandTheme.ink)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { controller.config.steeringProfile.steeringPreset },
                                set: { preset in controller.applySteeringPreset(preset) }
                            )) {
                                ForEach(SteeringPreset.allCases) { preset in
                                    Text(preset.displayName).tag(preset)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 210)
                        }

                        HStack {
                            Text("Work bias")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(BrandTheme.ink)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { controller.config.steeringProfile.workBias },
                                set: { bias in controller.updateConfig { $0.steeringProfile.workBias = bias } }
                            )) {
                                ForEach(WorkBias.allCases) { bias in
                                    Text(bias.displayName).tag(bias)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 210)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Steering directive (injected into every run)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                            TextEditor(text: $directiveDraft)
                                .font(.system(size: 10.5))
                                .scrollContentBackground(.hidden)
                                .frame(height: 54)
                                .padding(5)
                                .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: BrandTheme.controlRadius))
                                .overlay(RoundedRectangle(cornerRadius: BrandTheme.controlRadius).stroke(BrandTheme.line))
                                .onChange(of: directiveDraft) { newVal in
                                    if newVal != controller.config.steeringProfile.steeringDirective {
                                        controller.updateConfig { $0.steeringProfile.steeringDirective = newVal }
                                    }
                                }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Focus keywords (comma-separated priority boost)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                            TextField("corporate, dividend, business, securities", text: $keywordsDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 10.5))
                                .onSubmit {
                                    controller.updateFocusKeywords(keywordsDraft)
                                }
                                .onChange(of: keywordsDraft) { newVal in
                                    controller.updateFocusKeywords(newVal)
                                }
                        }

                        Toggle("Allow opening new Claim issues automatically", isOn: Binding(
                            get: { controller.config.steeringProfile.allowOpeningNewClaims },
                            set: { val in controller.updateConfig { $0.steeringProfile.allowOpeningNewClaims = val } }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        Toggle("Open Pull Requests as Drafts (--draft)", isOn: Binding(
                            get: { controller.config.steeringProfile.openDraftPRsOnly },
                            set: { val in controller.updateConfig { $0.steeringProfile.openDraftPRsOnly = val } }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        Toggle("Mention LeanLawBar link in opened issues & PRs", isOn: Binding(
                            get: { controller.config.steeringProfile.includeManagerLinkInIssuesAndPRs },
                            set: { val in controller.updateConfig { $0.steeringProfile.includeManagerLinkInIssuesAndPRs = val } }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Preferred Acts")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(BrandTheme.inkSoft)
                            ForEach(SteeringProfile.availableActs, id: \.self) { act in
                                Toggle(act, isOn: Binding(
                                    get: { controller.config.steeringProfile.preferredActs.contains(act) },
                                    set: { _ in controller.togglePreferredAct(act) }
                                ))
                                .toggleStyle(.checkbox)
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.ink)
                            }
                        }

                        if !controller.config.steeringProfile.excludedBlockIDs.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Skipped blocks (click to restore)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(controller.config.steeringProfile.excludedBlockIDs, id: \.self) { bid in
                                            Button("\(bid) ×") {
                                                controller.toggleExcludedBlock(bid)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                BrandCard("Jurisdictions", padding: 11) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(JurisdictionID.allCases) { jurisdiction in
                            HStack(spacing: 8) {
                                Toggle(isOn: Binding(
                                    get: { controller.config.selectedJurisdictions.contains(jurisdiction) },
                                    set: { _ in controller.toggleJurisdiction(jurisdiction) }
                                )) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(jurisdiction.displayName)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(BrandTheme.ink)
                                        Text(jurisdiction.lawFocusNote)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(BrandTheme.inkSoft)
                                            .lineLimit(2)
                                    }
                                }
                                .toggleStyle(.checkbox)

                                Spacer()

                                let liveStatus = controller.liveJurisdictionStatus(for: jurisdiction)
                                let badgeStyle = statusBadge(liveStatus)
                                BrandPill(
                                    text: liveStatus.badgeText,
                                    foreground: badgeStyle.fg,
                                    background: badgeStyle.bg,
                                    border: badgeStyle.border
                                )
                            }
                        }

                        Rectangle().fill(BrandTheme.line).frame(height: 1)
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Text("Quebec is skipped by the upstream project due to LegisQuebec licensing restrictions.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                        }
                    }
                }

                BrandCard("Areas of Interest", padding: 11) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(AreaOfInterest.allCases) { area in
                            let matchCount = controller.blocks.filter { area.matches(blockID: $0.id) }.count
                            HStack(spacing: 8) {
                                Toggle(isOn: Binding(
                                    get: { controller.config.areasOfInterest.contains(area) },
                                    set: { _ in controller.toggleArea(area) }
                                )) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(area.displayName)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(BrandTheme.ink)
                                        Text(area.subtitle)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(BrandTheme.inkSoft)
                                            .lineLimit(2)
                                    }
                                }
                                .toggleStyle(.checkbox)

                                Spacer()

                                if matchCount > 0 {
                                    Text("\(matchCount)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(BrandTheme.inkSoft)
                                }
                            }
                        }
                    }
                }

                BrandCard("Work Modes", padding: 11) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(WorkMode.allCases) { mode in
                            Toggle(isOn: Binding(
                                get: { controller.config.enabledWorkModes.contains(mode) },
                                set: { _ in controller.toggleWorkMode(mode) }
                            )) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(mode.displayName)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(BrandTheme.ink)
                                    Text(mode.subtitle)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(BrandTheme.inkSoft)
                                        .lineLimit(2)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }

                BrandCard("Pinned Next Block", padding: 11) {
                    HStack {
                        Picker("Next Block", selection: Binding(
                            get: { controller.config.pinnedBlockID ?? "" },
                            set: { controller.pinBlock($0.isEmpty ? nil : $0) }
                        )) {
                            Text("Automatic (priority queue)").tag("")
                            ForEach(controller.blocks) { block in
                                Text("\(block.id) (\(block.status))").tag(block.id)
                            }
                        }
                        .labelsHidden()

                        if controller.config.pinnedBlockID != nil {
                            Button("Clear") {
                                controller.pinBlock(nil)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 14)
        }
        .onAppear {
            directiveDraft = controller.config.steeringProfile.steeringDirective
            keywordsDraft = controller.config.steeringProfile.focusKeywords.joined(separator: ", ")
        }
    }

    private func statusBadge(_ status: JurisdictionStatus) -> (fg: Color, bg: Color, border: Color) {
        switch status {
        case .rulesActive:
            return (BrandTheme.emeraldText, BrandTheme.emeraldFill.opacity(0.14), BrandTheme.emeraldFill.opacity(0.28))
        case .structuralDone:
            return (BrandTheme.overrideBlue, BrandTheme.overrideBlue.opacity(0.14), BrandTheme.overrideBlue.opacity(0.28))
        case .inProgress, .claimed:
            return (BrandTheme.amberText, BrandTheme.amberBg, BrandTheme.amberFill.opacity(0.32))
        case .skipped:
            return (BrandTheme.crimsonBadgeText, BrandTheme.crimsonFaint, BrandTheme.crimson.opacity(0.26))
        case .notStarted:
            return (BrandTheme.inkSoft, BrandTheme.surface, BrandTheme.line)
        }
    }
}
