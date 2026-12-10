import AppKit
import Combine
import LeanLawBarCore
import SwiftUI

@main
@MainActor
final class LeanLawBarApp: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var controller: AppController?
    private var cancellables: Set<AnyCancellable> = []

    static func main() {
        let args = CommandLine.arguments
        if args.contains("--version") {
            let info = GitUpdater.readInstalledBuildInfo(
                infoDictionary: Bundle.main.infoDictionary,
                bundleURL: Bundle.main.bundleURL
            )
            print(info.cliVersionLine)
            return
        }
        if let idx = args.firstIndex(of: "--render-snapshots"), idx + 1 < args.count {
            let outPath = args[idx + 1]
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            SnapshotRenderer.renderAll(to: URL(fileURLWithPath: outPath, isDirectory: true))
            return
        }

        let app = NSApplication.shared
        let delegate = LeanLawBarApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
                NSApp.terminate(nil)
                return
            }
        }

        let appController = AppController()
        self.controller = appController

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.statusItem = item

        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.imagePosition = .imageOnly
        }

        let pop = NSPopover()
        pop.contentSize = NSSize(width: 470, height: 660)
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(rootView: PopoverView(controller: appController))
        self.popover = pop

        bindStatusItem(to: appController)
        updateStatusItemAppearance()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }

    private func bindStatusItem(to controller: AppController) {
        controller.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateStatusItemAppearance()
                }
            }
            .store(in: &cancellables)
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button, let controller else { return }

        let iconState: GavelIconState
        let toolTip: String
        let cpu = Int(round(controller.hostMetrics.cpuUsagePct))
        if !controller.activeRuns.isEmpty {
            iconState = .running
            let summary = controller.activeRunSummaryText
            if controller.concurrencyPlan.isDraining {
                toolTip = "LeanLawBar — Running \(controller.activeRuns.count) (→ \(controller.concurrencyPlan.effectiveGlobalTarget)) · CPU \(cpu)%: \(summary)"
            } else {
                toolTip = "LeanLawBar — Running \(controller.activeRuns.count) · CPU \(cpu)%: \(summary)"
            }
        } else if !controller.hubAudit.isUnifiedHub {
            iconState = controller.config.masterEnabled ? .armed : .paused
            toolTip = "LeanLawBar — External runner conflict detected (open popover to review)"
        } else if controller.config.masterEnabled {
            iconState = .armed
            let reason = controller.idleStatusExplanation ?? "every \(controller.config.runIntervalMinutes)m"
            toolTip = "LeanLawBar — \(reason)"
        } else {
            iconState = .paused
            toolTip = "LeanLawBar — Hub paused (0 token burn)"
        }

        button.image = MenuBarIcon.statusBarImage(state: iconState)
        button.toolTip = toolTip
        button.title = ""
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
