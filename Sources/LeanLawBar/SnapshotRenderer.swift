import AppKit
import Foundation
import LeanLawBarCore
import SwiftUI

@MainActor
enum SnapshotRenderer {
    static func renderAll(to outputDir: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let controller = makeSyntheticPreviewController()

        let specs: [(
            filename: String,
            tab: PopoverView.PopoverTab,
            dark: Bool,
            size: NSSize,
            expanded: ProviderID?,
            largeText: Bool
        )] = [
            ("overview-dark.png", .overview, true, NSSize(width: 470, height: 660), nil, false),
            ("overview-light.png", .overview, false, NSSize(width: 470, height: 660), nil, false),
            ("activity-dark.png", .activity, true, NSSize(width: 470, height: 660), nil, false),
            ("work-dark.png", .work, true, NSSize(width: 470, height: 660), nil, false),
            ("models-dark.png", .models, true, NSSize(width: 470, height: 660), nil, false),
            ("setup-dark.png", .setup, true, NSSize(width: 470, height: 660), nil, false),
            ("settings-dark.png", .settings, true, NSSize(width: 470, height: 660), nil, false),
            ("overview-compact-360.png", .overview, true, NSSize(width: 360, height: 640), nil, false),
            ("overview-expanded-560.png", .overview, false, NSSize(width: 560, height: 680), nil, false),
            ("overview-drawer-light.png", .overview, false, NSSize(width: 470, height: 660), .claude, false),
            ("overview-drawer-dark.png", .overview, true, NSSize(width: 470, height: 660), .claude, false),
            ("overview-large-text.png", .overview, false, NSSize(width: 470, height: 660), nil, true),
            ("prompts-dark.png", .prompts, true, NSSize(width: 470, height: 660), nil, false),
        ]

        for spec in specs {
            let view = PopoverView(
                controller: controller,
                initialTab: spec.tab,
                initialExpandedProvider: spec.expanded
            )
            .dynamicTypeSize(spec.largeText ? .accessibility1 : .medium)
            .frame(width: spec.size.width, height: spec.size.height)
            render(
                view: view,
                size: spec.size,
                dark: spec.dark,
                to: outputDir.appendingPathComponent(spec.filename, isDirectory: false)
            )
        }
    }

    private static func makeSyntheticPreviewController() -> AppController {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("leanlawbar-snapshot-\(UUID().uuidString)", isDirectory: true)
        let store = ConfigStore(baseDirectory: tmp)
        let controller = AppController(configStore: store, skipBackgroundRefresh: true)

        let now = Date()
        var cfg = AppConfig.default()
        cfg.masterEnabled = false
        controller.config = cfg
        controller.launchAtLogin = true
        controller.githubLogin = "contributor"
        controller.hasFork = true
        controller.onACPower = true

        let futureReset = now.addingTimeInterval(16 * 3600)
        controller.usageSnapshots = [
            .claude: UsageSnapshot(
                provider: .claude,
                burnPct: 30.0,
                elapsedPct: 90.2,
                resetsAt: futureReset,
                fiveHourBurnPct: 12.0,
                source: .liveServerQuota,
                rawUnitsThisWeek: 120_000_000,
                detailLine: "Claude Ultra: 30.0% weekly · resets in 16h · 5h 12%",
                measuredAt: now
            ),
            .gemini: UsageSnapshot(
                provider: .gemini,
                burnPct: 24.0,
                elapsedPct: 64.6,
                resetsAt: now.addingTimeInterval(60 * 3600),
                fiveHourBurnPct: 6.0,
                source: .liveServerQuota,
                rawUnitsThisWeek: 24.0,
                detailLine: "Gemini Models: 24.0% weekly used · 5h 6%",
                measuredAt: now
            ),
            .codex: UsageSnapshot(
                provider: .codex,
                burnPct: 67.0,
                elapsedPct: 53.5,
                resetsAt: now.addingTimeInterval(78 * 3600),
                source: .liveServerQuota,
                rawUnitsThisWeek: 67.0,
                detailLine: "Codex server limit: 67.0% used (7d window)",
                measuredAt: now
            )
        ]

        controller.blocks = [
            RulesBlock(id: "ita-non-refundable-credits", title: "Non-refundable credits", act: "I-3.3", status: "claimed"),
            RulesBlock(id: "ita-corp-basics", title: "Corporate basics and rates", act: "I-3.3", status: "done", verifications: [
                BlockVerification(who: "Anthropic Claude", layer: "rules"),
                BlockVerification(who: "Google Gemini", layer: "rules")
            ]),
            RulesBlock(id: "bia-commercial-proposals", title: "Commercial proposals & stay", act: "B-3", status: "open"),
            RulesBlock(id: "eta-gst-input-tax-credits", title: "GST input tax credits", act: "E-15", status: "open"),
        ]
        controller.judgementQueue = [
            JudgementQueueItem(id: "pilot-cc", kind: "block", title: "Rules pilot slice, Criminal Code", writer: "project maintainers (F6 pilot)", writerFamily: nil, sinceDate: "2026-12-08")
        ]
        controller.openFindings = [
            SiteFindingItem(id: "CC-46-2", claimText: "CC-46-2 carries no fault element for treason by communicating information", repo: "lean-canadian-law", repoFullName: "richardsondx/lean-canadian-law", jurisdiction: "Federal", reporterGithub: "jfparent", reporterFamily: "Anthropic Claude", status: "awaiting-validation", issueNumber: 16, issueUrl: "https://github.com/richardsondx/lean-canadian-law/issues/16")
        ]
        controller.siteData = SiteDataSnapshot(
            generatedAt: "2026-12-10T17:00:00Z",
            judgementQueue: controller.judgementQueue,
            findings: controller.openFindings,
            jurisdictions: [
                SiteJurisdictionInfo(slug: "federal", status: "Done"),
                SiteJurisdictionInfo(slug: "ontario", status: "Done"),
                SiteJurisdictionInfo(slug: "alberta", status: "Done"),
                SiteJurisdictionInfo(slug: "british-columbia", status: "Done"),
                SiteJurisdictionInfo(slug: "manitoba", status: "Done"),
                SiteJurisdictionInfo(slug: "saskatchewan", status: "Claimed")
            ],
            blocks: controller.blocks
        )
        controller.openClaims = [
            GitHubClaimInfo(
                number: 63,
                title: "Claim: ita-non-refundable-credits",
                authorLogin: "contributor",
                updatedAt: now.addingTimeInterval(-3600),
                url: "https://github.com/richardsondx/lean-canadian-law/issues/63"
            )
        ]
        controller.myMergedPRs = [
            CompletedPRInfo(
                number: 48,
                title: "verify: cross-family check on ita-corp-basics",
                headRefName: "judge/ita-corp-basics",
                mergedAt: now.addingTimeInterval(-86400),
                url: "https://github.com/richardsondx/lean-canadian-law/pull/48"
            )
        ]
        controller.runHistory = [
            RunLogEntry(
                timestamp: now.addingTimeInterval(-5400),
                provider: .claude,
                assignmentKind: .activeClaim,
                blockID: "ita-non-refundable-credits",
                succeeded: true,
                durationSeconds: 312,
                summary: "Stage 1 closure & worked patterns verified (zero sorry)",
                logFilePath: "/tmp/sample.log"
            )
        ]
        controller.setupChecks = [
            SetupCheckItem(id: "cli-claude", title: "Claude", ready: true, detail: "2.1.331 · Haiku + Sonnet"),
            SetupCheckItem(id: "cli-gemini", title: "Gemini (AGY)", ready: true, detail: "1.5.28 · Hydrogen + Neon"),
            SetupCheckItem(id: "cli-codex", title: "Codex", ready: true, detail: "0.172.0 · Luna + Sol"),
            SetupCheckItem(id: "gh", title: "GitHub CLI", ready: true, detail: "Signed in · fork ready"),
            SetupCheckItem(id: "lean", title: "Lean 4 / Lake", ready: true, detail: "Lean 4.23.0"),
            SetupCheckItem(id: "repo", title: "lean-canadian-law Repo", ready: true, detail: "Cloned, XML parsed, CaLaw built"),
            SetupCheckItem(id: "hub", title: "Single-Hub Control", ready: true, detail: "Unified under LeanLawBar (2 hooks parked)"),
            SetupCheckItem(id: "startup", title: "Starts with macOS", ready: true, detail: "LaunchAgent installed (RunAtLoad)"),
        ]
        controller.hubAudit = HubAuditReport(
            items: [
                ExternalRunnerItem(id: "claude-burn-state", provider: .claude, kind: .claudeBurnState, severity: .hubManaged, title: "Claude /burn parked (off)", detail: "Managed by LeanLawBar."),
                ExternalRunnerItem(id: "claude-burn-skill", provider: .claude, kind: .claudeBurnSkill, severity: .hubManaged, title: "Claude /burn skill integrated", detail: "Deferring autonomous runs to LeanLawBar.")
            ],
            burnHasWorkToAdopt: false,
            claudeBridgeFresh: true
        )
        for provider in ProviderID.allCases {
            let pcfg = cfg.providers[provider] ?? ProviderConfig.defaultConfig(for: provider)
            if let snap = controller.usageSnapshots[provider] {
                controller.paceDecisions[provider] = PaceEngine.evaluate(
                    masterEnabled: cfg.masterEnabled,
                    providerConfig: pcfg,
                    usage: snap,
                    now: now,
                    policy: cfg.autoDragPolicy,
                    onACPower: true
                )
            }
        }
        return controller
    }

    private static func render<V: View>(view: V, size: NSSize, dark: Bool, to fileURL: URL) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = appearance

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -12000, y: -12000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))

        let scale = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width) * scale,
            pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: fileURL, options: .atomic)
        }
        window.close()
    }
}
