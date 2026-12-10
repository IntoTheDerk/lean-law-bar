import Foundation
import LeanLawBarCore
import XCTest

final class GitUpdaterTests: XCTestCase {
    func testParseLsRemoteMainAndSemVerReleaseTags() {
        let shaMain = "fa798e1702762c531ba6de50b7fc57a1cac8ab84"
        let mainOut = """
        \(shaMain)\trefs/heads/main
        0123456789abcdef0123456789abcdef01234567\trefs/heads/other
        """
        let mainTarget = GitUpdater.parseLsRemote(mainOut, channel: .mainBranch)
        XCTAssertEqual(mainTarget?.commitSHA, shaMain)
        XCTAssertEqual(mainTarget?.shortSHA, "fa798e1")
        XCTAssertEqual(mainTarget?.refName, "refs/heads/main")
        XCTAssertNil(mainTarget?.tagName)

        let sha120TagObj = "1111111111111111111111111111111111111111"
        let sha120Commit = "2222222222222222222222222222222222222222"
        let sha1100 = "3333333333333333333333333333333333333333"
        let shaBeta = "4444444444444444444444444444444444444444"
        let tagsOut = """
        \(sha120TagObj)\trefs/tags/v1.2.0
        \(sha120Commit)\trefs/tags/v1.2.0^{}
        \(shaBeta)\trefs/tags/v2.0.0-beta
        \(sha1100)\trefs/tags/v1.10.0
        """
        let relTarget = GitUpdater.parseLsRemote(tagsOut, channel: .releases)
        XCTAssertEqual(relTarget?.tagName, "v1.10.0")
        XCTAssertEqual(relTarget?.commitSHA, sha1100)
        XCTAssertEqual(relTarget?.refName, "refs/tags/v1.10.0")

        // Verify annotated tag dereferencing prefers ^{} over tag object SHA
        let singleTagOut = """
        \(sha120TagObj)\trefs/tags/v1.2.0
        \(sha120Commit)\trefs/tags/v1.2.0^{}
        """
        let derefTarget = GitUpdater.parseLsRemoteLatestReleaseTag(singleTagOut)
        XCTAssertEqual(derefTarget?.tagName, "v1.2.0")
        XCTAssertEqual(derefTarget?.commitSHA, sha120Commit)
    }

    func testIsUpdateAvailableAcrossStampedUnstampedAndDev() {
        let target = GitRemoteTarget(
            commitSHA: "fa798e1702762c531ba6de50b7fc57a1cac8ab84",
            refName: "refs/heads/main",
            channel: .mainBranch
        )

        let sameFull = InstalledBuildInfo(
            version: "1.0.0",
            gitSHA: "FA798E1702762C531BA6DE50B7FC57A1CAC8AB84",
            bundlePath: "/Users/example/Applications/LeanLawBar.app"
        )
        XCTAssertFalse(GitUpdater.isUpdateAvailable(current: sameFull, target: target))

        let sameShort = InstalledBuildInfo(
            version: "1.0.0",
            gitShortSHA: "fa798e1",
            bundlePath: "/Users/example/Applications/LeanLawBar.app"
        )
        XCTAssertFalse(GitUpdater.isUpdateAvailable(current: sameShort, target: target))

        let olderFull = InstalledBuildInfo(
            version: "1.0.0",
            gitSHA: "200f7dafaa7c2384acdc44d1a879e4a7396410e5",
            bundlePath: "/Users/example/Applications/LeanLawBar.app"
        )
        XCTAssertTrue(GitUpdater.isUpdateAvailable(current: olderFull, target: target))

        let unstampedBundle = InstalledBuildInfo(
            version: "1.0.0",
            bundlePath: "/Users/example/Applications/LeanLawBar.app"
        )
        XCTAssertTrue(GitUpdater.isUpdateAvailable(current: unstampedBundle, target: target))

        let unstampedNonBundle = InstalledBuildInfo(version: "1.0.0", bundlePath: nil)
        XCTAssertFalse(GitUpdater.isUpdateAvailable(current: unstampedNonBundle, target: target))
    }

    func testValidateRepoURLAndCommitSHARejectsInjection() {
        XCTAssertNotNil(GitUpdater.validateRepoURL("https://github.com/IntoTheDerk/lean-law-bar.git"))
        XCTAssertNotNil(GitUpdater.validateRepoURL("git@github.com:IntoTheDerk/lean-law-bar.git"))
        XCTAssertNotNil(GitUpdater.validateRepoURL("ssh://git@github.com/IntoTheDerk/lean-law-bar.git"))

        XCTAssertNil(GitUpdater.validateRepoURL("--upload-pack=evil"))
        XCTAssertNil(GitUpdater.validateRepoURL("https://github.com/a/b.git;rm -rf /"))
        XCTAssertNil(GitUpdater.validateRepoURL("https://github.com/a/b.git $(whoami)"))
        XCTAssertNil(GitUpdater.validateRepoURL("file:///tmp/repo"))
        XCTAssertNil(GitUpdater.validateRepoURL(""))

        XCTAssertTrue(GitUpdater.validateCommitSHA("fa798e1702762c531ba6de50b7fc57a1cac8ab84"))
        XCTAssertFalse(GitUpdater.validateCommitSHA("fa798e1"))
        XCTAssertFalse(GitUpdater.validateCommitSHA("zz798e1702762c531ba6de50b7fc57a1cac8ab84"))
    }

    func testUpdateConfigBackwardCompatibleDecodingAndNormalization() throws {
        // Legacy JSON with no updateConfig key must decode defaults cleanly
        let legacyJSON = """
        {
          "masterEnabled": false,
          "runIntervalMinutes": 30
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(AppConfig.self, from: legacyJSON)
        XCTAssertEqual(decoded.updateConfig, UpdateConfig())
        XCTAssertEqual(decoded.updateConfig.channel, .mainBranch)
        XCTAssertEqual(decoded.updateConfig.checkIntervalHours, 4)

        // Clamping & invalid repoURL sanitization
        let dirty = UpdateConfig(
            repoURL: "--upload-pack=evil",
            channel: .releases,
            autoCheckEnabled: true,
            autoInstallWhenIdle: true,
            checkIntervalHours: 999
        ).normalized()
        XCTAssertEqual(dirty.repoURL, GitUpdater.defaultRepoURL)
        XCTAssertEqual(dirty.checkIntervalHours, 24)
        XCTAssertEqual(dirty.channel, .releases)
    }

    func testDetachedSwapScriptSyntaxAndEndToEndSwapAndRollback() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("leanlawbar-swap-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        func writeMockApp(at appURL: URL, versionOutput: String, launchShouldStayAlive: Bool) throws {
            let macOS = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
            try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
            let exe = macOS.appendingPathComponent("LeanLawBar", isDirectory: false)
            let body: String
            if launchShouldStayAlive {
                body = """
                #!/usr/bin/env bash
                if [[ "${1:-}" == "--version" ]]; then
                  echo "\(versionOutput)"
                  exit 0
                fi
                sleep 30
                """
            } else {
                body = """
                #!/usr/bin/env bash
                if [[ "${1:-}" == "--version" ]]; then
                  echo "\(versionOutput)"
                  exit 0
                fi
                exit 1
                """
            }
            try body.write(to: exe, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        }

        // Case 1: Successful swap removes backup and starts healthy replacement
        let case1 = tmp.appendingPathComponent("case1", isDirectory: true)
        let target1 = case1.appendingPathComponent("LeanLawBar.app", isDirectory: true)
        let staged1 = case1.appendingPathComponent("staged/LeanLawBar.app", isDirectory: true)
        let backup1 = case1.appendingPathComponent("LeanLawBar.app.bak", isDirectory: true)
        let log1 = case1.appendingPathComponent("updater.log", isDirectory: false)
        try writeMockApp(at: target1, versionOutput: "LeanLawBar 1.0.0 (old1111)", launchShouldStayAlive: true)
        try writeMockApp(at: staged1, versionOutput: "LeanLawBar 1.0.0 (new2222)", launchShouldStayAlive: true)

        // Start a mock "old" process
        let oldProc1 = Process()
        oldProc1.executableURL = target1.appendingPathComponent("Contents/MacOS/LeanLawBar")
        try oldProc1.run()
        defer {
            if oldProc1.isRunning { oldProc1.terminate() }
        }

        let script1 = GitUpdater.makeDetachedSwapScript(
            stagedAppPath: staged1.path,
            targetAppPath: target1.path,
            backupAppPath: backup1.path,
            logPath: log1.path,
            mainLaunchAgentLabel: "com.example.test",
            mainPlistPath: case1.appendingPathComponent("missing.plist").path,
            updaterLaunchAgentLabel: "com.example.test.updater",
            oldPID: oldProc1.processIdentifier,
            healthWaitSeconds: 1,
            testMode: true
        )
        let script1URL = case1.appendingPathComponent("swap.sh", isDirectory: false)
        try script1.write(to: script1URL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script1URL.path)

        // Verify shell syntax first (`bash -n`)
        let syntaxCheck = Process()
        syntaxCheck.executableURL = URL(fileURLWithPath: "/bin/bash")
        syntaxCheck.arguments = ["-n", script1URL.path]
        try syntaxCheck.run()
        syntaxCheck.waitUntilExit()
        XCTAssertEqual(syntaxCheck.terminationStatus, 0)

        let runSwap1 = Process()
        runSwap1.executableURL = URL(fileURLWithPath: "/bin/bash")
        runSwap1.arguments = [script1URL.path]
        try runSwap1.run()
        runSwap1.waitUntilExit()
        XCTAssertEqual(runSwap1.terminationStatus, 0)

        defer {
            let killer = Process()
            killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killer.arguments = ["-f", target1.path]
            try? killer.run()
            killer.waitUntilExit()
        }

        // Verify target now runs new version and backup was cleaned up
        let ver1 = Process()
        let outPipe1 = Pipe()
        ver1.executableURL = target1.appendingPathComponent("Contents/MacOS/LeanLawBar")
        ver1.arguments = ["--version"]
        ver1.standardOutput = outPipe1
        try ver1.run()
        ver1.waitUntilExit()
        let verText1 = String(data: outPipe1.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(verText1.contains("new2222"))
        XCTAssertFalse(fm.fileExists(atPath: backup1.path))

        // Case 2: Crashing replacement triggers automatic rollback to backup
        let case2 = tmp.appendingPathComponent("case2", isDirectory: true)
        let target2 = case2.appendingPathComponent("LeanLawBar.app", isDirectory: true)
        let staged2 = case2.appendingPathComponent("staged/LeanLawBar.app", isDirectory: true)
        let backup2 = case2.appendingPathComponent("LeanLawBar.app.bak", isDirectory: true)
        let log2 = case2.appendingPathComponent("updater.log", isDirectory: false)
        try writeMockApp(at: target2, versionOutput: "LeanLawBar 1.0.0 (good111)", launchShouldStayAlive: true)
        try writeMockApp(at: staged2, versionOutput: "LeanLawBar 1.0.0 (bad9999)", launchShouldStayAlive: false)

        let script2 = GitUpdater.makeDetachedSwapScript(
            stagedAppPath: staged2.path,
            targetAppPath: target2.path,
            backupAppPath: backup2.path,
            logPath: log2.path,
            mainLaunchAgentLabel: "com.example.test",
            mainPlistPath: case2.appendingPathComponent("missing.plist").path,
            updaterLaunchAgentLabel: "com.example.test.updater",
            oldPID: 0,
            healthWaitSeconds: 1,
            testMode: true
        )
        let script2URL = case2.appendingPathComponent("swap.sh", isDirectory: false)
        try script2.write(to: script2URL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script2URL.path)

        let runSwap2 = Process()
        runSwap2.executableURL = URL(fileURLWithPath: "/bin/bash")
        runSwap2.arguments = [script2URL.path]
        try runSwap2.run()
        runSwap2.waitUntilExit()
        XCTAssertNotEqual(runSwap2.terminationStatus, 0)

        defer {
            let killer = Process()
            killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killer.arguments = ["-f", target2.path]
            try? killer.run()
            killer.waitUntilExit()
        }

        let ver2 = Process()
        let outPipe2 = Pipe()
        ver2.executableURL = target2.appendingPathComponent("Contents/MacOS/LeanLawBar")
        ver2.arguments = ["--version"]
        ver2.standardOutput = outPipe2
        try ver2.run()
        ver2.waitUntilExit()
        let verText2 = String(data: outPipe2.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(verText2.contains("good111"))
        XCTAssertTrue(fm.fileExists(atPath: case2.appendingPathComponent("LeanLawBar.app.failed").path))
    }

    func testParseSigningAuthorityFromCodesignOutput() {
        let adhoc = """
        Executable=/Applications/LeanLawBar.app/Contents/MacOS/LeanLawBar
        Identifier=com.intothederk.leanlawbar
        Signature=adhoc
        TeamIdentifier=not set
        """
        XCTAssertNil(GitUpdater.parseSigningAuthority(fromCodesignOutput: adhoc))

        let devSigned = """
        Executable=/Applications/LeanLawBar.app/Contents/MacOS/LeanLawBar
        Identifier=com.intothederk.leanlawbar
        Authority=Apple Development: Example User (TEAM123456)
        Authority=Apple Worldwide Developer Relations Certification Authority
        Authority=Apple Root CA
        TeamIdentifier=TEAM123456
        """
        XCTAssertEqual(
            GitUpdater.parseSigningAuthority(fromCodesignOutput: devSigned),
            "Apple Development: Example User (TEAM123456)"
        )
    }
}
