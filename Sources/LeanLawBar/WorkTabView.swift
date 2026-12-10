import LeanLawBarCore
import SwiftUI

struct WorkTabView: View {
    @ObservedObject var controller: AppController
    @State private var keywordsDraft: String = ""
    @State private var directiveDraft: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox("Steering & Directives") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Work bias")
                                .font(.system(size: 11.5, weight: .medium))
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
                            .frame(width: 210)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Steering directive (injected into every run)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            TextEditor(text: $directiveDraft)
                                .font(.system(size: 10.5))
                                .frame(height: 54)
                                .padding(3)
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.1)))
                                .onChange(of: directiveDraft) { newVal in
                                    if newVal != controller.config.steeringProfile.steeringDirective {
                                        controller.updateConfig { $0.steeringProfile.steeringDirective = newVal }
                                    }
                                }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Focus keywords (comma-separated priority boost)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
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

                        Toggle("Open Pull Requests as Drafts (--draft)", isOn: Binding(
                            get: { controller.config.steeringProfile.openDraftPRsOnly },
                            set: { val in controller.updateConfig { $0.steeringProfile.openDraftPRsOnly = val } }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))

                        Toggle("Mention LeanLawBar link in opened issues & PRs", isOn: Binding(
                            get: { controller.config.steeringProfile.includeManagerLinkInIssuesAndPRs },
                            set: { val in controller.updateConfig { $0.steeringProfile.includeManagerLinkInIssuesAndPRs = val } }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Preferred Acts")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            ForEach(SteeringProfile.availableActs, id: \.self) { act in
                                Toggle(act, isOn: Binding(
                                    get: { controller.config.steeringProfile.preferredActs.contains(act) },
                                    set: { _ in controller.togglePreferredAct(act) }
                                ))
                                .toggleStyle(.checkbox)
                                .font(.system(size: 10.5))
                            }
                        }

                        if !controller.config.steeringProfile.excludedBlockIDs.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Skipped blocks (click to restore)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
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
                    .padding(.vertical, 2)
                }

                GroupBox("Jurisdictions") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(JurisdictionID.allCases) { jurisdiction in
                            HStack(spacing: 8) {
                                Toggle(isOn: Binding(
                                    get: { controller.config.selectedJurisdictions.contains(jurisdiction) },
                                    set: { _ in controller.toggleJurisdiction(jurisdiction) }
                                )) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(jurisdiction.displayName)
                                            .font(.system(size: 11.5, weight: .medium))
                                        Text(jurisdiction.lawFocusNote)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .toggleStyle(.checkbox)

                                Spacer()

                                Text(jurisdiction.status.badgeText)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(statusColor(jurisdiction.status).opacity(0.14), in: Capsule())
                                    .foregroundStyle(statusColor(jurisdiction.status))
                            }
                        }

                        Divider()
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Text("Quebec is skipped by the upstream project due to LegisQuebec licensing restrictions.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                GroupBox("Areas of Interest") {
                    VStack(alignment: .leading, spacing: 6) {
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
                                        Text(area.subtitle)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .toggleStyle(.checkbox)

                                Spacer()

                                if matchCount > 0 {
                                    Text("\(matchCount)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                GroupBox("Work Modes") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(WorkMode.allCases) { mode in
                            Toggle(isOn: Binding(
                                get: { controller.config.enabledWorkModes.contains(mode) },
                                set: { _ in controller.toggleWorkMode(mode) }
                            )) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(mode.displayName)
                                        .font(.system(size: 11.5, weight: .medium))
                                    Text(mode.subtitle)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    .padding(.vertical, 2)
                }

                GroupBox("Pinned Next Block") {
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
                    .padding(.vertical, 2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .onAppear {
            directiveDraft = controller.config.steeringProfile.steeringDirective
            keywordsDraft = controller.config.steeringProfile.focusKeywords.joined(separator: ", ")
        }
    }

    private func statusColor(_ status: JurisdictionStatus) -> Color {
        switch status {
        case .rulesActive: return .green
        case .structuralDone: return .blue
        case .notStarted: return .secondary
        }
    }
}
