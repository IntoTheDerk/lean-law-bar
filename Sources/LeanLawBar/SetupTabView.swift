import LeanLawBarCore
import SwiftUI

struct SetupTabView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let progress = controller.setupProgressMessage {
                    HStack(spacing: 8) {
                        if controller.isSettingUpRepo {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(.blue)
                        }
                        Text(progress)
                            .font(.system(size: 11))
                        Spacer()
                    }
                    .padding(8)
                    .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                }

                GroupBox("Connected Tools & CLIs") {
                    VStack(spacing: 8) {
                        ForEach(controller.setupChecks) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                    .foregroundStyle(item.ready ? .green : .orange)
                                    .font(.system(size: 13))

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(item.detail)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }

                                Spacer()

                                setupActionButton(for: item)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                if let burn = controller.claudeBurnStatus {
                    GroupBox("Claude Burn Workspace (~/.claude/burn)") {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Mode: \(burn.mode)")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                if let url = burn.claimURL {
                                    Button("Open Claim") {
                                        controller.openURL(url)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                            Text(burn.currentSummary)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 2)
                    }
                }

                GroupBox("Project Links") {
                    HStack(spacing: 8) {
                        Button("Contribute Board") {
                            controller.openURL("https://law.nshipyard.com/contribute")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Upstream Repo") {
                            controller.openURL("https://github.com/richardsondx/lean-canadian-law")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Open Local Repo") {
                            controller.openRepoFolder()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }

    @ViewBuilder
    private func setupActionButton(for item: SetupCheckItem) -> some View {
        switch item.id {
        case "cli-gemini":
            if item.executablePath == nil {
                Button("Install agy") {
                    controller.installAgyCLI()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(controller.isSettingUpRepo)
            } else {
                Button("Login") {
                    controller.openAuthTerminal(for: item.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        case "cli-claude", "cli-codex", "gh", "lean":
            Button(item.ready ? "Re-auth" : "Setup") {
                controller.openAuthTerminal(for: item.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        case "repo":
            Button(item.ready ? "Sync & Build" : "Setup Repo") {
                controller.setupRepoAndXML()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
            .disabled(controller.isSettingUpRepo)
        default:
            EmptyView()
        }
    }
}
