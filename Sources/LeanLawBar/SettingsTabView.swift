import AppKit
import LeanLawBarCore
import SwiftUI

struct SettingsTabView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                BrandCard("Auto-Drag Rules", padding: 11) {
                    let policy = controller.config.autoDragPolicy
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Only auto-drag during active hours", isOn: Binding(
                            get: { policy.onlyRunDuringActiveHours },
                            set: { val in
                                controller.updateConfig {
                                    $0.autoDragPolicy.preset = .custom
                                    $0.autoDragPolicy.onlyRunDuringActiveHours = val
                                }
                            }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        Text("Restricts background runs to your chosen hours; automatically enters Wrap-up 90m before the window ends.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        if policy.onlyRunDuringActiveHours {
                            HStack(spacing: 8) {
                                Text("Window:")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                Picker("", selection: Binding(
                                    get: { policy.activeStartHour },
                                    set: { val in
                                        controller.updateConfig {
                                            $0.autoDragPolicy.preset = .custom
                                            $0.autoDragPolicy.activeStartHour = val
                                        }
                                    }
                                )) {
                                    ForEach(0..<24, id: \.self) { hr in
                                        Text(String(format: "%02d:00", hr)).tag(hr)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 72)

                                Text("to")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(BrandTheme.inkSoft)

                                Picker("", selection: Binding(
                                    get: { policy.activeEndHour },
                                    set: { val in
                                        controller.updateConfig {
                                            $0.autoDragPolicy.preset = .custom
                                            $0.autoDragPolicy.activeEndHour = val
                                        }
                                    }
                                )) {
                                    ForEach(0..<24, id: \.self) { hr in
                                        Text(String(format: "%02d:00", hr)).tag(hr)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 72)
                            }

                            Toggle("Allow anytime on weekends", isOn: Binding(
                                get: { policy.allowWeekendsAnytime },
                                set: { val in
                                    controller.updateConfig {
                                        $0.autoDragPolicy.preset = .custom
                                        $0.autoDragPolicy.allowWeekendsAnytime = val
                                    }
                                }
                            ))
                            .font(.system(size: 10.5))
                            .foregroundStyle(BrandTheme.ink)
                        }

                        Toggle("End-of-week sweep (soak expiring quota)", isOn: Binding(
                            get: { policy.endOfWeekSweepEnabled },
                            set: { val in
                                controller.updateConfig {
                                    $0.autoDragPolicy.preset = .custom
                                    $0.autoDragPolicy.endOfWeekSweepEnabled = val
                                }
                            }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        Text("Temporarily raises the burn cap during the final hours before weekly reset so expiring quota isn't wasted. Turn off to strictly hold Reserve %.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        if policy.endOfWeekSweepEnabled {
                            HStack(spacing: 8) {
                                Text("Final")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                Picker("", selection: Binding(
                                    get: { policy.endOfWeekSweepHours },
                                    set: { val in
                                        controller.updateConfig {
                                            $0.autoDragPolicy.preset = .custom
                                            $0.autoDragPolicy.endOfWeekSweepHours = val
                                        }
                                    }
                                )) {
                                    Text("12h").tag(12)
                                    Text("24h").tag(24)
                                    Text("36h").tag(36)
                                    Text("48h").tag(48)
                                }
                                .labelsHidden()
                                .frame(width: 68)

                                Text("up to")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(BrandTheme.inkSoft)

                                Picker("", selection: Binding(
                                    get: { Int(policy.endOfWeekMaxBurnPct) },
                                    set: { val in
                                        controller.updateConfig {
                                            $0.autoDragPolicy.preset = .custom
                                            $0.autoDragPolicy.endOfWeekMaxBurnPct = Double(val)
                                        }
                                    }
                                )) {
                                    Text("90%").tag(90)
                                    Text("92%").tag(92)
                                    Text("95%").tag(95)
                                }
                                .labelsHidden()
                                .frame(width: 68)
                            }
                        }

                        HStack {
                            Text("5h window guard")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Stepper(
                                "\(Int(policy.maxFiveHourBurnPct))%",
                                value: Binding(
                                    get: { policy.maxFiveHourBurnPct },
                                    set: { val in
                                        controller.updateConfig {
                                            $0.autoDragPolicy.preset = .custom
                                            $0.autoDragPolicy.maxFiveHourBurnPct = val
                                        }
                                    }
                                ),
                                in: 60...95,
                                step: 5
                            )
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                        }

                        Text("Pauses new launches once short-term 5-hour quota reaches this % to avoid burst rate limits.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        HStack {
                            Text("Chain cooldown")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { policy.chainDelayMinutes },
                                set: { val in
                                    controller.updateConfig {
                                        $0.autoDragPolicy.preset = .custom
                                        $0.autoDragPolicy.chainDelayMinutes = val
                                    }
                                }
                            )) {
                                Text("5 min").tag(5)
                                Text("10 min").tag(10)
                                Text("15 min").tag(15)
                                Text("30 min").tag(30)
                            }
                            .labelsHidden()
                            .frame(width: 90)
                        }

                        Text("Minimum cooldown between sequential automated launches.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        HStack {
                            Text("Max run timeout")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { policy.maxRunMinutes },
                                set: { val in controller.updateConfig { $0.autoDragPolicy.maxRunMinutes = val } }
                            )) {
                                Text("30 min").tag(30)
                                Text("45 min").tag(45)
                                Text("60 min").tag(60)
                                Text("90 min").tag(90)
                            }
                            .labelsHidden()
                            .frame(width: 90)
                        }

                        Text("Hard per-worker time limit (automatically capped at 25 min during Wrap-up / Close-Out).")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        Toggle("Require AC power (pause on battery)", isOn: Binding(
                            get: { policy.requireACPower },
                            set: { val in controller.updateConfig { $0.autoDragPolicy.requireACPower = val } }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        Toggle("Auto-sync upstream/main & prune old worktrees", isOn: Binding(
                            get: { policy.autoMaintainRepo },
                            set: { val in controller.updateConfig { $0.autoDragPolicy.autoMaintainRepo = val } }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)
                    }
                }

                BrandCard("Scheduler & Startup", padding: 11) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Check interval")
                                .font(.system(size: 11.5))
                                .foregroundStyle(BrandTheme.ink)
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
                            Text("Max total parallel runs")
                                .font(.system(size: 11.5))
                                .foregroundStyle(BrandTheme.ink)
                            Spacer()
                            Stepper(
                                "\(controller.config.maxConcurrentProviders)",
                                value: Binding(
                                    get: { controller.config.maxConcurrentProviders },
                                    set: { val in controller.setGlobalMaxConcurrency(val) }
                                ),
                                in: 1...12,
                                step: 1
                            )
                            .font(.system(size: 11))
                            .monospacedDigit()
                        }

                        Toggle("Auto-scale workers to maximize spare quota", isOn: Binding(
                            get: { controller.config.autoScaleConcurrency },
                            set: { _ in controller.toggleAutoScaleConcurrency() }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        Text("Scales workers up when well behind weekly pace, and tapers to 1 worker in Conserve / Wrap-up runway.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        Toggle("Host resource guard (auto-throttle workers above budget)", isOn: Binding(
                            get: { controller.config.hostLoadGuardEnabled },
                            set: { val in controller.updateConfig { $0.hostLoadGuardEnabled = val } }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        Text("Throttles excess workers gracefully if Mac CPU or RAM exceeds the limits below.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        HStack {
                            Text("Max CPU budget")
                                .font(.system(size: 11))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Stepper(
                                "\(Int(controller.config.maxHostCPUPct))%",
                                value: Binding(
                                    get: { controller.config.maxHostCPUPct },
                                    set: { val in controller.setMaxHostCPUPct(val) }
                                ),
                                in: 40...95,
                                step: 5
                            )
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                        }

                        HStack {
                            Text("Max RAM budget")
                                .font(.system(size: 11))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Stepper(
                                "\(Int(controller.config.maxHostMemoryPct))%",
                                value: Binding(
                                    get: { controller.config.maxHostMemoryPct },
                                    set: { val in controller.setMaxHostMemoryPct(val) }
                                ),
                                in: 60...95,
                                step: 5
                            )
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                        }

                        Text(String(
                            format: "Host: CPU %.0f%% / %.0f%% · RAM %.0f%% / %.0f%% (%@) · %d cores",
                            controller.hostMetrics.cpuUsagePct,
                            controller.config.maxHostCPUPct,
                            controller.hostMetrics.memoryUsedPct,
                            controller.config.maxHostMemoryPct,
                            controller.hostMetrics.memoryPressureLabel,
                            controller.hostMetrics.logicalCores
                        ))
                        .font(.system(size: 9.5))
                        .monospacedDigit()
                        .foregroundStyle(controller.concurrencyPlan.hostThrottled ? BrandTheme.amberText : BrandTheme.inkSoft)

                        HStack {
                            Text("Max parallel Lean builds")
                                .font(.system(size: 11))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Stepper(
                                "\(controller.config.maxConcurrentLakeBuilds)",
                                value: Binding(
                                    get: { controller.config.maxConcurrentLakeBuilds },
                                    set: { val in controller.updateConfig { $0.maxConcurrentLakeBuilds = val } }
                                ),
                                in: 1...4,
                                step: 1
                            )
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                        }

                        HStack {
                            Text("Max Lean instances")
                                .font(.system(size: 11))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Stepper(
                                "\(controller.config.maxConcurrentLeanProcs)",
                                value: Binding(
                                    get: { controller.config.maxConcurrentLeanProcs },
                                    set: { val in controller.updateConfig { $0.maxConcurrentLeanProcs = val } }
                                ),
                                in: 1...4,
                                step: 1
                            )
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                        }

                        HStack {
                            Text("Lean threads per instance (-j)")
                                .font(.system(size: 11))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Stepper(
                                "\(controller.config.leanThreadsPerProcess)",
                                value: Binding(
                                    get: { controller.config.leanThreadsPerProcess },
                                    set: { val in controller.updateConfig { $0.leanThreadsPerProcess = val } }
                                ),
                                in: 1...4,
                                step: 1
                            )
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                        }

                        Text("Lean & Lake run strictly in macOS Background QoS (PRIO_DARWIN_BG, nice 20, throttled I/O).")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)

                        Toggle("Enforce single-hub control (auto-park external runners on Start)", isOn: Binding(
                            get: { controller.config.enforceSingleHub },
                            set: { val in controller.updateConfig { $0.enforceSingleHub = val } }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        Toggle("Launch at login (LaunchAgent)", isOn: Binding(
                            get: { controller.launchAtLogin },
                            set: { _ in controller.toggleLaunchAtLogin() }
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(BrandTheme.ink)

                        Text(controller.launchAtLogin
                            ? "Starts automatically when macOS boots (~/Library/LaunchAgents/com.intothederk.leanlawbar.plist)"
                            : "Auto-start is disabled — toggle on to launch LeanLawBar on login.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(BrandTheme.inkSoft)
                    }
                }

                BrandCard("App Updates (Git)", padding: 11) {
                    let ucfg = controller.config.updateConfig
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Installed build")
                                    .font(.system(size: 10))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                Text(controller.installedBuild.displayLabel)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(BrandTheme.ink)
                            }
                            Spacer()
                            BrandPill(
                                text: updatePillText,
                                foreground: updatePillForeground,
                                background: updatePillBackground,
                                border: updatePillBorder
                            )
                        }

                        Text(controller.updateState.statusSummary)
                            .font(.system(size: 10))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack {
                            Text("Channel")
                                .font(.system(size: 11))
                                .foregroundStyle(BrandTheme.inkSoft)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { ucfg.channel },
                                set: { ch in
                                    controller.updateConfig { $0.updateConfig.channel = ch }
                                    Task { await controller.checkForUpdates(manual: true) }
                                }
                            )) {
                                ForEach(UpdateChannel.allCases) { ch in
                                    Text(ch.displayName).tag(ch)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        Toggle("Check GitHub automatically", isOn: Binding(
                            get: { ucfg.autoCheckEnabled },
                            set: { val in controller.updateConfig { $0.updateConfig.autoCheckEnabled = val } }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        if ucfg.autoCheckEnabled {
                            HStack {
                                Text("Check every")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(BrandTheme.inkSoft)
                                Spacer()
                                Picker("", selection: Binding(
                                    get: { ucfg.checkIntervalHours },
                                    set: { hrs in controller.updateConfig { $0.updateConfig.checkIntervalHours = hrs } }
                                )) {
                                    Text("1 hour").tag(1)
                                    Text("4 hours").tag(4)
                                    Text("12 hours").tag(12)
                                    Text("24 hours").tag(24)
                                }
                                .labelsHidden()
                                .frame(width: 100)
                            }
                        }

                        Toggle("Auto-build & install updates when idle", isOn: Binding(
                            get: { ucfg.autoInstallWhenIdle },
                            set: { val in controller.updateConfig { $0.updateConfig.autoInstallWhenIdle = val } }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(BrandTheme.ink)

                        HStack(spacing: 6) {
                            Button("Check Now") {
                                Task { await controller.checkForUpdates(manual: true) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(controller.updateState.isBusy)

                            if case .available = controller.updateState {
                                Button("Update & Restart") {
                                    controller.buildAndInstallUpdate(autoApply: true)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(BrandTheme.emeraldFill)
                                .controlSize(.small)
                            } else if case .readyToInstall = controller.updateState {
                                Button("Restart to Apply") {
                                    controller.applyPreparedUpdate()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(BrandTheme.emeraldFill)
                                .controlSize(.small)
                            }

                            Spacer()

                            Button("Updater Log") {
                                controller.openUpdaterLog()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                BrandCard("Provider Pace & Reset Windows", padding: 11) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(ProviderID.allCases) { provider in
                            let pcfg = controller.config.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    ProviderBrandIcon(provider: provider, size: 13, isEnabled: pcfg.enabled)
                                    Text(provider.displayName)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(BrandTheme.ink)
                                }

                                HStack(spacing: 8) {
                                    Text("Reserve %:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(BrandTheme.inkSoft)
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
                                    .monospacedDigit()

                                    Spacer()

                                    Text("Reset:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(BrandTheme.inkSoft)
                                    Text(resetScheduleDisplay(for: provider, snap: controller.usageSnapshots[provider]))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(BrandTheme.ink)
                                        .lineLimit(1)
                                }

                                HStack(spacing: 8) {
                                    Text("Max workers:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(BrandTheme.inkSoft)
                                    Stepper(
                                        "\(pcfg.maxConcurrentRuns)",
                                        value: Binding(
                                            get: { pcfg.maxConcurrentRuns },
                                            set: { val in controller.setProviderMaxConcurrency(provider, val) }
                                        ),
                                        in: 1...8,
                                        step: 1
                                    )
                                    .font(.system(size: 10.5))
                                    .monospacedDigit()
                                    Spacer()
                                }
                                Text("Reserve % stays unburned during normal pacing (e.g. 20% caps normal runs at 80% unless End-of-week sweep is enabled). Reset schedules sync automatically from live telemetry.")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(BrandTheme.inkSoft)

                                if provider == .codex {
                                    codexProfileAndCreditsBox(pcfg: pcfg)
                                }
                            }
                            if provider != ProviderID.allCases.last {
                                Rectangle().fill(BrandTheme.line).frame(height: 1)
                            }
                        }
                    }
                }

                BrandCard("Modes & Terms Guide", padding: 11) {
                    DisclosureGroup("What Modes & Settings Mean") {
                        ModesGlossaryView()
                            .padding(.top, 6)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BrandTheme.ink)
                }

                BrandCard("Recent Runs", padding: 11) {
                    if controller.runHistory.isEmpty {
                        Text("No runs recorded yet.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(BrandTheme.inkSoft)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(controller.runHistory.prefix(6)) { entry in
                                HStack(spacing: 6) {
                                    Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(entry.succeeded ? BrandTheme.emeraldText : BrandTheme.crimson)
                                        .font(.system(size: 11))
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 4) {
                                            ProviderBrandIcon(provider: entry.provider, size: 11, isEnabled: true)
                                            Text("\(entry.provider.displayName) · \(entry.blockID) (\(entry.assignmentKind.label))")
                                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(BrandTheme.ink)
                                                .lineLimit(1)
                                        }
                                        Text(entry.summary)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(BrandTheme.inkSoft)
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
            .padding(.top, 10)
            .padding(.bottom, 14)
        }
    }

    @ViewBuilder
    private func codexProfileAndCreditsBox(pcfg: ProviderConfig) -> some View {
        let profileStatus = controller.codexProfileSignedInStatus()
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Separate Codex Account & Credits")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(BrandTheme.ink)
                Spacer()
                Button(profileStatus.isCustom ? "Sign In Profile" : "Sign In") {
                    controller.openCodexProfileLogin()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            HStack(spacing: 6) {
                Text("CODEX_HOME:")
                    .font(.system(size: 10))
                    .foregroundStyle(BrandTheme.inkSoft)
                TextField(
                    "~/.codex (shared default)",
                    text: Binding(
                        get: { pcfg.profileHomeOverride },
                        set: { newVal in
                            controller.updateConfig { cfg in
                                var p = cfg.providers[.codex] ?? ProviderConfig.defaultConfig(for: .codex)
                                p.profileHomeOverride = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                                cfg.providers[.codex] = p
                            }
                            Task { await controller.refreshTelemetryAndSetup(includeDisabledProviders: true) }
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10, design: .monospaced))

                if pcfg.profileHomeOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Use ~/.codex-leanlaw") {
                        controller.updateConfig { cfg in
                            var p = cfg.providers[.codex] ?? ProviderConfig.defaultConfig(for: .codex)
                            p.profileHomeOverride = "~/.codex-leanlaw"
                            cfg.providers[.codex] = p
                        }
                        Task { await controller.refreshTelemetryAndSetup(includeDisabledProviders: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else {
                    Button("Default") {
                        controller.updateConfig { cfg in
                            var p = cfg.providers[.codex] ?? ProviderConfig.defaultConfig(for: .codex)
                            p.profileHomeOverride = ""
                            cfg.providers[.codex] = p
                        }
                        Task { await controller.refreshTelemetryAndSetup(includeDisabledProviders: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            let statusColor: Color = profileStatus.signedIn
                ? BrandTheme.emeraldText
                : (profileStatus.isCustom ? BrandTheme.amberText : BrandTheme.inkSoft)
            Text(
                "\(profileStatus.displayPath) · "
                + (profileStatus.signedIn ? "Signed in" : "Sign in needed")
                + (profileStatus.planLabel.map { " (\($0))" } ?? "")
            )
            .font(.system(size: 9.5))
            .foregroundStyle(statusColor)

            Toggle(
                "Allow Free Plan",
                isOn: Binding(
                    get: { pcfg.allowFreePlan },
                    set: { newVal in
                        controller.updateConfig { cfg in
                            var p = cfg.providers[.codex] ?? ProviderConfig.defaultConfig(for: .codex)
                            p.allowFreePlan = newVal
                            cfg.providers[.codex] = p
                        }
                    }
                )
            )
            .toggleStyle(.checkbox)
            .font(.system(size: 10))
            .foregroundStyle(BrandTheme.ink)

            Toggle(
                "Auto-use detected credits (over plan limits)",
                isOn: Binding(
                    get: { pcfg.useCreditsOverPlanLimits },
                    set: { newVal in
                        controller.updateConfig { cfg in
                            var p = cfg.providers[.codex] ?? ProviderConfig.defaultConfig(for: .codex)
                            p.useCreditsOverPlanLimits = newVal
                            cfg.providers[.codex] = p
                        }
                        Task { await controller.refreshTelemetryAndSetup(includeDisabledProviders: true) }
                    }
                )
            )
            .toggleStyle(.checkbox)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(BrandTheme.ink)

            Text("Automatically detects Codex credit balance and runs on credits over plan limits (including Free plans with credits) until credits reach 0. No budget or expiry needed.")
                .font(.system(size: 9.5))
                .foregroundStyle(BrandTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(BrandTheme.surface, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(BrandTheme.line, lineWidth: 1))
        .padding(.top, 2)
    }

    private func resetScheduleDisplay(for provider: ProviderID, snap: UsageSnapshot?) -> String {
        if snap?.isCreditBurnTracking == true {
            return "Auto · Credits"
        }
        if let snap, snap.source == .liveServerQuota, let resetsAt = snap.resetsAt {
            let fmt = DateFormatter()
            fmt.timeZone = TimeZone(identifier: controller.config.timezoneIdentifier) ?? .current
            fmt.dateFormat = "EEE h:mm a"
            return "Auto · \(fmt.string(from: resetsAt))"
        }
        return "Auto (syncing)"
    }

    private var updatePillText: String {
        switch controller.updateState {
        case .idle: return "Git Ready"
        case .checking: return "Checking"
        case .upToDate: return "Current"
        case .available: return "Update Available"
        case .building: return "Building"
        case .readyToInstall: return "Ready"
        case .waitingForIdle: return "Queued"
        case .installing: return "Restarting"
        case .failed: return "Error"
        }
    }

    private var updatePillForeground: Color {
        switch controller.updateState {
        case .available, .readyToInstall, .installing, .upToDate:
            return BrandTheme.emeraldText
        case .building, .checking:
            return BrandTheme.overrideBlue
        case .waitingForIdle:
            return BrandTheme.amberText
        case .failed:
            return BrandTheme.crimsonBadgeText
        case .idle:
            return BrandTheme.inkSoft
        }
    }

    private var updatePillBackground: Color {
        switch controller.updateState {
        case .available, .readyToInstall, .installing, .upToDate:
            return BrandTheme.emeraldFill.opacity(0.14)
        case .building, .checking:
            return BrandTheme.overrideBlue.opacity(0.14)
        case .waitingForIdle:
            return BrandTheme.amberBg
        case .failed:
            return BrandTheme.crimsonFaint
        case .idle:
            return BrandTheme.surfaceStrong
        }
    }

    private var updatePillBorder: Color {
        switch controller.updateState {
        case .available, .readyToInstall, .installing, .upToDate:
            return BrandTheme.emeraldFill.opacity(0.32)
        case .building, .checking:
            return BrandTheme.overrideBlue.opacity(0.35)
        case .waitingForIdle:
            return BrandTheme.amberFill.opacity(0.35)
        case .failed:
            return BrandTheme.crimson.opacity(0.35)
        case .idle:
            return BrandTheme.line
        }
    }
}
