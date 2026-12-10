import AppKit
import LeanLawBarCore
import SwiftUI

struct SettingsTabView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox("Scheduler & Startup") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Check interval")
                                .font(.system(size: 11.5))
                            Spacer()
                            Picker("", selection: Binding(
                                get: { controller.config.runIntervalMinutes },
                                set: { val in controller.updateConfig { $0.runIntervalMinutes = val } }
                            )) {
                                Text("15 min").tag(15)
                                Text("30 min").tag(30)
                                Text("60 min").tag(60)
                                Text("120 min").tag(120)
                            }
                            .labelsHidden()
                            .frame(width: 90)
                        }

                        HStack {
                            Text("Max parallel providers")
                                .font(.system(size: 11.5))
                            Spacer()
                            Picker("", selection: Binding(
                                get: { controller.config.maxConcurrentProviders },
                                set: { val in controller.updateConfig { $0.maxConcurrentProviders = val } }
                            )) {
                                Text("1").tag(1)
                                Text("2").tag(2)
                                Text("3").tag(3)
                            }
                            .labelsHidden()
                            .frame(width: 90)
                        }

                        Toggle("Launch at login (LaunchAgent)", isOn: Binding(
                            get: { controller.launchAtLogin },
                            set: { _ in controller.toggleLaunchAtLogin() }
                        ))
                        .font(.system(size: 11.5))
                    }
                    .padding(.vertical, 2)
                }

                GroupBox("Provider Pace & Model Overrides") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(ProviderID.allCases) { provider in
                            let pcfg = controller.config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(provider.displayName)
                                    .font(.system(size: 11.5, weight: .semibold))

                                HStack(spacing: 8) {
                                    Text("Reserve %:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    Stepper(
                                        "\(Int(pcfg.reserveHeadroomPct))%",
                                        value: Binding(
                                            get: { pcfg.reserveHeadroomPct },
                                            set: { val in
                                                controller.updateConfig { cfg in
                                                    var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
                                                    p.reserveHeadroomPct = val
                                                    cfg.providers[provider] = p
                                                }
                                            }
                                        ),
                                        in: 0...60,
                                        step: 5
                                    )
                                    .font(.system(size: 10.5))

                                    Spacer()

                                    Text("Reset:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    Picker("", selection: Binding(
                                        get: { pcfg.resetWeekday },
                                        set: { wd in
                                            controller.updateConfig { cfg in
                                                var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
                                                p.resetWeekday = wd
                                                cfg.providers[provider] = p
                                            }
                                        }
                                    )) {
                                        ForEach(Weekday.allCases) { wd in
                                            Text(String(wd.displayName.prefix(3))).tag(wd)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 72)
                                }

                                HStack(spacing: 8) {
                                    Text("Model:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    TextField("Default", text: Binding(
                                        get: { pcfg.modelOverride },
                                        set: { val in
                                            controller.updateConfig { cfg in
                                                var p = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
                                                p.modelOverride = val
                                                cfg.providers[provider] = p
                                            }
                                        }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 10.5))
                                }
                            }
                            if provider != ProviderID.allCases.last {
                                Divider()
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                GroupBox("Recent Runs") {
                    if controller.runHistory.isEmpty {
                        Text("No runs recorded yet.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(controller.runHistory.prefix(6)) { entry in
                                HStack(spacing: 6) {
                                    Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(entry.succeeded ? .green : .red)
                                        .font(.system(size: 11))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("\(entry.provider.displayName) · \(entry.blockID) (\(entry.assignmentKind.label))")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .lineLimit(1)
                                        Text(entry.summary)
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
                        .padding(.vertical, 2)
                    }
                }

                HStack {
                    Button("Config Folder") {
                        controller.openConfigFolder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("App Log") {
                        controller.openLogFile()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button("Quit") {
                        NSApplication.shared.terminate(nil)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }
}
