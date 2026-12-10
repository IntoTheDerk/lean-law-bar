import LeanLawBarCore
import SwiftUI

struct WorkTabView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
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
    }

    private func statusColor(_ status: JurisdictionStatus) -> Color {
        switch status {
        case .rulesActive: return .green
        case .structuralDone: return .blue
        case .notStarted: return .secondary
        }
    }
}
