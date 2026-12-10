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

                GroupBox("Single-Hub Integration (Claude, Gemini & Codex)") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: controller.hubAudit.isUnifiedHub ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(controller.hubAudit.isUnifiedHub ? .green : .orange)
                                .font(.system(size: 12))
                            Text(controller.hubAudit.summaryLine)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(2)
                            Spacer()
                            if !controller.hubAudit.isUnifiedHub {
                                Button("Take Over as Hub") {
                                    controller.takeOverAsHub()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                                .controlSize(.mini)
                            }
                            if controller.hubAudit.burnHasWorkToAdopt {
                                Button("Import Burn Work") {
                                    controller.adoptClaudeBurnWork()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }

                        HStack(spacing: 6) {
                            Image(systemName: controller.hubAudit.claudeBridgeFresh ? "waveform.path.ecg" : "clock.arrow.circlepath")
                                .foregroundStyle(controller.hubAudit.claudeBridgeFresh ? .teal : .secondary)
                                .font(.system(size: 10.5))
                            Text(controller.hubAudit.claudeBridgeFresh
                                ? "Claude live usage bridge: active"
                                : "Claude live usage bridge: awaiting sync (using local tokens / calibrate)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }

                        ForEach(controller.hubAudit.items) { runner in
                            HStack(spacing: 6) {
                                Image(systemName: runnerIcon(for: runner.severity))
                                    .foregroundStyle(runnerColor(for: runner.severity))
                                    .font(.system(size: 10.5))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(runner.title)
                                        .font(.system(size: 10.5, weight: .medium))
                                    Text(runner.detail)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                            }
                        }

                        if let burn = controller.claudeBurnStatus {
                            Divider()
                            HStack {
                                Text("~/.claude/burn mode: \(burn.mode)")
                                    .font(.system(size: 10.5, weight: .semibold))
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
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 2)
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
        case "hub":
            if !item.ready {
                Button("Take Over") {
                    controller.takeOverAsHub()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.mini)
            }
        case "startup":
            if !item.ready {
                Button("Enable") {
                    controller.toggleLaunchAtLogin()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
        default:
            EmptyView()
        }
    }

    private func runnerIcon(for severity: ExternalRunnerSeverity) -> String {
        switch severity {
        case .conflict: return "exclamationmark.triangle.fill"
        case .hubManaged: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func runnerColor(for severity: ExternalRunnerSeverity) -> Color {
        switch severity {
        case .conflict: return .orange
        case .hubManaged: return .green
        case .info: return .blue
        }
    }
}
