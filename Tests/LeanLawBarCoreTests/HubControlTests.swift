import Foundation
import LeanLawBarCore
import XCTest

final class HubControlTests: XCTestCase {
    private func makeTempHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leanlawbar-hub-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testAuditAndTakeOverClaudeBurnAndSkill() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default

        let burnDir = home.appendingPathComponent(".claude/burn", isDirectory: true)
        let draftsDir = burnDir.appendingPathComponent("work/lean-canadian-law/docs/drafts", isDirectory: true)
        let skillDir = home.appendingPathComponent(".claude/skills/burn", isDirectory: true)
        let bridgeURL = home.appendingPathComponent("Library/Application Support/LeanLawBar/claude-usage-bridge.json", isDirectory: false)
        try fm.createDirectory(at: draftsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)

        try #"{"mode":"auto"}"#.write(to: burnDir.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        try "Standalone burn skill instructions".write(to: skillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "# Stage 1 draft".write(to: draftsDir.appendingPathComponent("ita-non-refundable-credits-stage1.md"), atomically: true, encoding: .utf8)

        let before = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { _ in false })
        XCTAssertFalse(before.isUnifiedHub)
        XCTAssertEqual(before.activeConflicts.count, 2)
        XCTAssertTrue(before.burnHasWorkToAdopt)
        XCTAssertFalse(before.claudeBridgeFresh)

        let result = HubControl.takeOverAsHub(homeDirectory: home, bridgeURL: bridgeURL)
        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.actionsTaken.count, 2)
        XCTAssertTrue(fm.fileExists(atPath: skillDir.appendingPathComponent("SKILL.md.pre-hub.bak").path))

        let updatedState = try Data(contentsOf: burnDir.appendingPathComponent("state.json"))
        let obj = try JSONSerialization.jsonObject(with: updatedState) as? [String: Any]
        XCTAssertEqual(obj?["mode"] as? String, "off")
        XCTAssertEqual(obj?["managedBy"] as? String, "LeanLawBar")

        let after = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { _ in false })
        XCTAssertTrue(after.isUnifiedHub)
        XCTAssertTrue(after.activeConflicts.isEmpty)
        XCTAssertEqual(after.items.filter { $0.severity == .hubManaged }.count, 2)
    }

    func testGeminiSidecarConflictPreservesUnrelatedSidecars() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default

        let geminiCfgDir = home.appendingPathComponent(".gemini/config", isDirectory: true)
        let matchingSidecar = geminiCfgDir.appendingPathComponent("sidecars/lean-canadian-law-worker", isDirectory: true)
        let unrelatedSidecar = geminiCfgDir.appendingPathComponent("sidecars/daily-pqc-remediation", isDirectory: true)
        try fm.createDirectory(at: matchingSidecar, withIntermediateDirectories: true)
        try fm.createDirectory(at: unrelatedSidecar, withIntermediateDirectories: true)

        try "Work on https://law.nshipyard.com".write(to: matchingSidecar.appendingPathComponent("prompt.md"), atomically: true, encoding: .utf8)
        try "PQC remediation".write(to: unrelatedSidecar.appendingPathComponent("prompt.md"), atomically: true, encoding: .utf8)

        let configObj: [String: Any] = [
            "sidecars": [
                "lean-canadian-law-worker": ["enabled": true],
                "daily-pqc-remediation": ["enabled": true]
            ]
        ]
        let cfgURL = geminiCfgDir.appendingPathComponent("config.json")
        try JSONSerialization.data(withJSONObject: configObj, options: [.prettyPrinted]).write(to: cfgURL)

        let bridgeURL = home.appendingPathComponent("bridge.json")
        let before = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { _ in false })
        XCTAssertEqual(before.activeConflicts.count, 1)
        XCTAssertEqual(before.activeConflicts.first?.kind, .geminiSidecar)

        _ = HubControl.takeOverAsHub(homeDirectory: home, bridgeURL: bridgeURL)

        let afterData = try Data(contentsOf: cfgURL)
        let afterRoot = try JSONSerialization.jsonObject(with: afterData) as? [String: Any]
        let sidecars = afterRoot?["sidecars"] as? [String: [String: Any]]
        XCTAssertEqual(sidecars?["lean-canadian-law-worker"]?["enabled"] as? Bool, false)
        XCTAssertEqual(sidecars?["daily-pqc-remediation"]?["enabled"] as? Bool, true)

        let after = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { _ in false })
        XCTAssertTrue(after.isUnifiedHub)
    }

    func testUnrelatedScheduledTasksAndCodexAutomationsAreIgnored() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default

        let kaTask = home.appendingPathComponent(".claude/scheduled-tasks/ka-artifact-report-daily", isDirectory: true)
        let lawTask = home.appendingPathComponent(".claude/scheduled-tasks/law-worker", isDirectory: true)
        let unrelatedAuto = home.appendingPathComponent(".codex/automations/kal-security-fixes", isDirectory: true)
        let lawAuto = home.appendingPathComponent(".codex/automations/law-codex-loop", isDirectory: true)

        try fm.createDirectory(at: kaTask, withIntermediateDirectories: true)
        try fm.createDirectory(at: lawTask, withIntermediateDirectories: true)
        try fm.createDirectory(at: unrelatedAuto, withIntermediateDirectories: true)
        try fm.createDirectory(at: lawAuto, withIntermediateDirectories: true)

        try "Knight Armor report".write(to: kaTask.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "Automate lean-canadian-law".write(to: lawTask.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try #"status = "ACTIVE"\nprompt = "Audit kalvora""#.write(to: unrelatedAuto.appendingPathComponent("automation.toml"), atomically: true, encoding: .utf8)
        try "status = \"ACTIVE\"\nprompt = \"Run https://law.nshipyard.com\"".write(to: lawAuto.appendingPathComponent("automation.toml"), atomically: true, encoding: .utf8)

        let report = HubControl.audit(
            homeDirectory: home,
            bridgeURL: home.appendingPathComponent("bridge.json"),
            isProcessAlive: { _ in false }
        )
        XCTAssertEqual(report.activeConflicts.count, 2)
        XCTAssertEqual(Set(report.activeConflicts.map(\.kind)), Set([.claudeScheduledTask, .codexAutomation]))
    }

    func testClaudeDesktopSessionDowngradesFromConflictToInfoWhenParked() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default

        let burnDir = home.appendingPathComponent(".claude/burn", isDirectory: true)
        let sessionsDir = home.appendingPathComponent(".claude/sessions", isDirectory: true)
        try fm.createDirectory(at: burnDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        try #"{"mode":"auto"}"#.write(to: burnDir.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        try #"{"pid":59481,"name":"Compute burn control system","cwd":"/tmp/Knight-Armor"}"#
            .write(to: sessionsDir.appendingPathComponent("59481.json"), atomically: true, encoding: .utf8)

        let bridgeURL = home.appendingPathComponent("bridge.json")
        let before = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { $0 == 59481 })
        XCTAssertTrue(before.items.contains(where: { $0.kind == .claudeDesktopSession && $0.severity == .conflict }))

        _ = HubControl.takeOverAsHub(homeDirectory: home, bridgeURL: bridgeURL)
        let after = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { $0 == 59481 })
        XCTAssertTrue(after.isUnifiedHub)
        XCTAssertTrue(after.items.contains(where: { $0.kind == .claudeDesktopSession && $0.severity == .info }))
    }

    func testPauseCodexAutomationTOML() {
        let activeTOML = "version = 1\nstatus = \"ACTIVE\"\nprompt = \"Run\"\n"
        let r1 = HubControl.pauseCodexAutomationTOML(activeTOML)
        XCTAssertTrue(r1.changed)
        XCTAssertTrue(HubControl.isCodexAutomationPaused(r1.updated))
        XCTAssertTrue(r1.updated.contains(#"status = "PAUSED""#))

        let r2 = HubControl.pauseCodexAutomationTOML(r1.updated)
        XCTAssertFalse(r2.changed)
        XCTAssertEqual(r2.updated, r1.updated)

        let enabledTOML = "enabled = true\nprompt = \"Run\"\n"
        let r3 = HubControl.pauseCodexAutomationTOML(enabledTOML)
        XCTAssertTrue(r3.changed)
        XCTAssertTrue(HubControl.isCodexAutomationPaused(r3.updated))
        XCTAssertTrue(r3.updated.contains("enabled = false"))

        let minimalTOML = "prompt = \"Run\"\n"
        let r4 = HubControl.pauseCodexAutomationTOML(minimalTOML)
        XCTAssertTrue(r4.changed)
        XCTAssertTrue(HubControl.isCodexAutomationPaused(r4.updated))
    }

    func testTakeOverAsHubPausesMatchingCodexAutomationOnly() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default

        let lawAuto = home.appendingPathComponent(".codex/automations/law-codex-loop", isDirectory: true)
        let unrelatedAuto = home.appendingPathComponent(".codex/automations/kal-security-fixes", isDirectory: true)
        let lawTask = home.appendingPathComponent(".claude/scheduled-tasks/law-worker", isDirectory: true)
        try fm.createDirectory(at: lawAuto, withIntermediateDirectories: true)
        try fm.createDirectory(at: unrelatedAuto, withIntermediateDirectories: true)
        try fm.createDirectory(at: lawTask, withIntermediateDirectories: true)

        let lawTOML = lawAuto.appendingPathComponent("automation.toml")
        let unrelatedTOML = unrelatedAuto.appendingPathComponent("automation.toml")
        try "status = \"ACTIVE\"\nprompt = \"Run https://law.nshipyard.com\"\n".write(to: lawTOML, atomically: true, encoding: .utf8)
        try "status = \"ACTIVE\"\nprompt = \"Audit kalvora\"\n".write(to: unrelatedTOML, atomically: true, encoding: .utf8)
        try "Automate lean-canadian-law".write(to: lawTask.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let bridgeURL = home.appendingPathComponent("bridge.json")
        let res = HubControl.takeOverAsHub(homeDirectory: home, bridgeURL: bridgeURL)
        XCTAssertTrue(res.warnings.isEmpty)
        XCTAssertTrue(res.actionsTaken.contains("Paused Codex automation: law-codex-loop"))
        XCTAssertTrue(fm.fileExists(atPath: lawAuto.appendingPathComponent("automation.toml.pre-hub.bak").path))
        XCTAssertFalse(fm.fileExists(atPath: unrelatedAuto.appendingPathComponent("automation.toml.pre-hub.bak").path))

        let updatedLawText = try String(contentsOf: lawTOML, encoding: .utf8)
        let unrelatedText = try String(contentsOf: unrelatedTOML, encoding: .utf8)
        XCTAssertTrue(HubControl.isCodexAutomationPaused(updatedLawText))
        XCTAssertFalse(HubControl.isCodexAutomationPaused(unrelatedText))

        let audit = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { _ in false })
        XCTAssertTrue(audit.items.contains(where: { $0.kind == .codexAutomation && $0.severity == .hubManaged }))
        XCTAssertEqual(audit.activeConflicts.map(\.kind), [.claudeScheduledTask])
    }

    func testBusyNativeSessionTrackedAfterTakeover() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default

        let burnDir = home.appendingPathComponent(".claude/burn", isDirectory: true)
        let sessionsDir = home.appendingPathComponent(".claude/sessions", isDirectory: true)
        try fm.createDirectory(at: burnDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        try #"{"mode":"auto"}"#.write(to: burnDir.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        try #"{"pid":61234,"name":"Compute burn control system","cwd":"/tmp/Repo","status":"busy"}"#
            .write(to: sessionsDir.appendingPathComponent("61234.json"), atomically: true, encoding: .utf8)

        let bridgeURL = home.appendingPathComponent("bridge.json")
        let before = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { $0 == 61234 })
        XCTAssertEqual(before.busyNativeSessionCount, 1)

        _ = HubControl.takeOverAsHub(homeDirectory: home, bridgeURL: bridgeURL)
        let after = HubControl.audit(homeDirectory: home, bridgeURL: bridgeURL, isProcessAlive: { $0 == 61234 })
        XCTAssertEqual(after.busyNativeSessionCount, 1)
        let sessionItem = after.items.first(where: { $0.kind == .claudeDesktopSession })
        XCTAssertEqual(sessionItem?.severity, .info)
        XCTAssertTrue(sessionItem?.title.contains("Claude session finishing current turn") == true)
    }

    func testBurnHasWorkToAdoptDetectsNonMainBranchWithoutDrafts() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default

        let gitDir = home.appendingPathComponent(".claude/burn/work/lean-canadian-law/.git", isDirectory: true)
        try fm.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try "ref: refs/heads/poc/ita-nrc-basic-personal-amount\n".write(
            to: gitDir.appendingPathComponent("HEAD"),
            atomically: true,
            encoding: .utf8
        )

        let report = HubControl.audit(
            homeDirectory: home,
            bridgeURL: home.appendingPathComponent("bridge.json"),
            isProcessAlive: { _ in false }
        )
        XCTAssertTrue(report.burnHasWorkToAdopt)
    }
}
