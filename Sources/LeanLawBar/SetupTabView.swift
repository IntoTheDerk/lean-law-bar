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
                                .foregroundStyle(BrandTheme.overrideBlue)
                        }
                        Text(progress)
                            .font(.system(size: 11))
                            .foregroundStyle(BrandTheme.ink)
                        Spacer()
                    }
                    .padding(9)
                    .background(BrandTheme.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(BrandTheme.overrideBlue.opacity(0.35), lineWidth: 1))
                }

                BrandCard("Connected Tools & CLIs", padding: 11) {
                    VStack(spacing: 8) {
                        ForEach(controller.setupChecks) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                    .foregroundStyle(item.ready ? BrandTheme.emeraldText : BrandTheme.amberFill)
                                    .font(.system(size: 13))

                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        if let provider = setupProvider(for: item.id) {
                                            ProviderBrandIcon(provider: provider, size: 12.5, isEnabled: item.ready)
                                        }
                                        Text(item.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(BrandTheme.ink)
                                    }
                                    Text(item.detail)
                                        .font(.system(size: 10))
                                        .foregroundStyle(BrandTheme.inkSoft)
                                        .lineLimit(2)
                                }

                                Spacer()

                                setupActionButton(for: item)
                            }
                        }
                    }
                }

                BrandCard("Single-Hub Integration (Claude, Gemini & Codex)", padding: 11) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            Image(systemName: controller.hubAudit.isUnifiedHub ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(controller.hubAudit.isUnifiedHub ? BrandTheme.emeraldText : BrandTheme.amberFill)
                                .font(.system(size: 12))
                            Text(controller.hubAudit.summaryLine)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BrandTheme.ink)
                                .lineLimit(2)
                            Spacer()
                            if !controller.hubAudit.isUnifiedHub {
                                Button("Take Over as Hub") {
                                    controller.takeOverAsHub()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(BrandTheme.amberFill)
                                .controlSize(.mini)
                            }
                            if controller.hubAudit.burnHasWorkToAdopt {
                                Button("Sync Burn Work") {
                                    controller.adoptClaudeBurnWork()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }

                        HStack(spacing: 6) {
                            Image(systemName: controller.hubAudit.claudeBridgeFresh ? "waveform.path.ecg" : "clock.arrow.circlepath")
                                .foregroundStyle(controller.hubAudit.claudeBridgeFresh ? BrandTheme.emeraldText : BrandTheme.inkSoft)
                                .font(.system(size: 10.5))
                            Text(controller.hubAudit.claudeBridgeFresh
                                ? "Claude live usage bridge: active"
                                : "Claude live usage bridge: awaiting sync (using local tokens / calibrate)")
                                .font(.system(size: 10))
                                .foregroundStyle(BrandTheme.inkSoft)
                        }

                        ForEach(controller.hubAudit.items) { runner in
                            HStack(spacing: 6) {
                                Image(systemName: runnerIcon(for: runner.severity))
                                    .foregroundStyle(runnerColor(for: runner.severity))
                                    .font(.system(size: 10.5))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(runner.title)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(BrandTheme.ink)
                                    Text(runner.detail)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(BrandTheme.inkSoft)
                                        .lineLimit(2)
                                }
                                Spacer()
                            }
                        }

                        if let burn = controller.claudeBurnStatus {
                            Rectangle().fill(BrandTheme.line).frame(height: 1)
                            HStack {
                                Text("~/.claude/burn mode: \(burn.mode)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(BrandTheme.ink)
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
                                .foregroundStyle(BrandTheme.inkSoft)
                                .lineLimit(2)
                        }
                    }
                }

                BrandCard("Project Links", padding: 11) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            Button("Contribute Board") {
                                controller.openURL("https://law.nshipyard.com/contribute")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Findings Board") {
                                controller.openURL("https://law.nshipyard.com/findings")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Provinces") {
                                controller.openURL("https://law.nshipyard.com/jurisdictions")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        HStack(spacing: 7) {
                            Button("Showcase") {
                                controller.openURL("https://law.nshipyard.com/showcase")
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
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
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
                .tint(BrandTheme.crimsonFill)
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
            .tint(BrandTheme.crimsonFill)
            .controlSize(.mini)
            .disabled(controller.isSettingUpRepo)
        case "hub":
            if !item.ready {
                Button("Take Over") {
                    controller.takeOverAsHub()
                }
                .buttonStyle(.borderedProminent)
                .tint(BrandTheme.amberFill)
                .controlSize(.mini)
            }
        case "startup":
            if !item.ready {
                Button("Enable") {
                    controller.toggleLaunchAtLogin()
                }
                .buttonStyle(.borderedProminent)
                .tint(BrandTheme.crimsonFill)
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
        case .conflict: return BrandTheme.amberFill
        case .hubManaged: return BrandTheme.emeraldText
        case .info: return BrandTheme.overrideBlue
        }
    }

    private func setupProvider(for id: String) -> ProviderID? {
        switch id {
        case "cli-claude": return .claude
        case "cli-gemini": return .gemini
        case "cli-codex": return .codex
        default: return nil
        }
    }
}
