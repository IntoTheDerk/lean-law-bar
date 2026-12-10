import Darwin
import Foundation
import LeanLawBarCore

enum AppUpdaterError: LocalizedError {
    case invalidRepositoryURL
    case gitFailed(String)
    case remoteRefNotFound(String)
    case commitMismatch(expected: String, actual: String)
    case buildFailed(String)
    case smokeCheckFailed(String)
    case missingStagedBundle

    var errorDescription: String? {
        switch self {
        case .invalidRepositoryURL:
            return "Invalid updater repository URL (must be https://, ssh://, or git@ without shell characters)."
        case .gitFailed(let detail):
            return "Git update command failed: \(detail)"
        case .remoteRefNotFound(let channel):
            return "No matching commit or release tag found on origin (\(channel))."
        case .commitMismatch(let expected, let actual):
            return "Fetched commit mismatch (expected \(expected.prefix(7)), got \(actual.prefix(7)))."
        case .buildFailed(let detail):
            return "Build failed: \(detail)"
        case .smokeCheckFailed(let detail):
            return "New app failed pre-swap check: \(detail)"
        case .missingStagedBundle:
            return "Built LeanLawBar.app bundle was not found in updater staging."
        }
    }
}

enum AppUpdater {
    static func checkForUpdate(
        config: UpdateConfig,
        installed: InstalledBuildInfo
    ) async -> Result<(target: GitRemoteTarget?, available: Bool), Error> {
        guard let repoURL = GitUpdater.validateRepoURL(config.repoURL) else {
            return .failure(AppUpdaterError.invalidRepositoryURL)
        }

        let args: [String]
        switch config.channel {
        case .mainBranch:
            args = ["ls-remote", repoURL, "refs/heads/main"]
        case .releases:
            args = ["ls-remote", "--tags", repoURL, "refs/tags/v*"]
        }

        let res = await ShellHelper.run(
            executable: "git",
            arguments: args,
            timeoutSeconds: 20,
            extraEnv: ["GIT_TERMINAL_PROMPT": "0"]
        )
        guard res.succeeded else {
            let errText = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(AppUpdaterError.gitFailed(errText.isEmpty ? "exit \(res.exitCode)" : String(errText.prefix(160))))
        }

        guard let target = GitUpdater.parseLsRemote(res.stdout, channel: config.channel) else {
            if config.channel == .releases {
                return .success((nil, false))
            }
            return .failure(AppUpdaterError.remoteRefNotFound(config.channel.displayName))
        }

        let available = GitUpdater.isUpdateAvailable(current: installed, target: target)
        return .success((target, available))
    }

    static func stageUpdate(
        target: GitRemoteTarget,
        repoURL rawRepoURL: String,
        cacheDirectory: URL = GitUpdater.defaultUpdaterCacheDirectory(),
        logURL: URL,
        onStep: @escaping @Sendable (String) -> Void
    ) async -> Result<String, Error> {
        guard let repoURL = GitUpdater.validateRepoURL(rawRepoURL) else {
            return .failure(AppUpdaterError.invalidRepositoryURL)
        }
        guard GitUpdater.validateCommitSHA(target.commitSHA) else {
            return .failure(AppUpdaterError.gitFailed("Invalid target commit SHA"))
        }

        let fm = FileManager.default
        let srcDir = cacheDirectory.appendingPathComponent("src", isDirectory: true)
        let stagingDir = cacheDirectory.appendingPathComponent("staging", isDirectory: true)
        let stagedAppURL = stagingDir.appendingPathComponent("LeanLawBar.app", isDirectory: true)

        do {
            try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return .failure(error)
        }

        appendLog("Starting staged update to \(target.displayLabel) (\(target.refName)) from \(repoURL)", to: logURL)
        onStep("Fetching \(target.shortSHA)...")

        let gitEnv = ["GIT_TERMINAL_PROMPT": "0"]
        let gitDirExists = fm.fileExists(atPath: srcDir.appendingPathComponent(".git", isDirectory: true).path)
        if !gitDirExists {
            let initRes = await ShellHelper.run(executable: "git", arguments: ["init"], workingDirectory: srcDir.path, timeoutSeconds: 15, extraEnv: gitEnv)
            guard initRes.succeeded else {
                appendLog("git init failed: \(initRes.stderr)", to: logURL)
                return .failure(AppUpdaterError.gitFailed(String(initRes.stderr.prefix(160))))
            }
            let addRes = await ShellHelper.run(executable: "git", arguments: ["remote", "add", "origin", repoURL], workingDirectory: srcDir.path, timeoutSeconds: 15, extraEnv: gitEnv)
            guard addRes.succeeded else {
                appendLog("git remote add failed: \(addRes.stderr)", to: logURL)
                return .failure(AppUpdaterError.gitFailed(String(addRes.stderr.prefix(160))))
            }
        } else {
            _ = await ShellHelper.run(executable: "git", arguments: ["remote", "set-url", "origin", repoURL], workingDirectory: srcDir.path, timeoutSeconds: 15, extraEnv: gitEnv)
        }

        let fetchRes = await ShellHelper.run(
            executable: "git",
            arguments: ["fetch", "--depth", "1", "origin", target.refName],
            workingDirectory: srcDir.path,
            timeoutSeconds: 90,
            extraEnv: gitEnv
        )
        guard fetchRes.succeeded else {
            appendLog("git fetch failed: \(fetchRes.stderr)", to: logURL)
            return .failure(AppUpdaterError.gitFailed(String(fetchRes.stderr.prefix(160))))
        }

        let checkoutRes = await ShellHelper.run(
            executable: "git",
            arguments: ["checkout", "--force", "FETCH_HEAD"],
            workingDirectory: srcDir.path,
            timeoutSeconds: 30,
            extraEnv: gitEnv
        )
        guard checkoutRes.succeeded else {
            appendLog("git checkout failed: \(checkoutRes.stderr)", to: logURL)
            return .failure(AppUpdaterError.gitFailed(String(checkoutRes.stderr.prefix(160))))
        }

        _ = await ShellHelper.run(
            executable: "git",
            arguments: ["clean", "-fd", "--exclude=.build", "--exclude=dist"],
            workingDirectory: srcDir.path,
            timeoutSeconds: 20,
            extraEnv: gitEnv
        )

        let headRes = await ShellHelper.run(
            executable: "git",
            arguments: ["rev-parse", "HEAD"],
            workingDirectory: srcDir.path,
            timeoutSeconds: 10,
            extraEnv: gitEnv
        )
        let actualSHA = headRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard headRes.succeeded, actualSHA == target.commitSHA else {
            appendLog("HEAD mismatch: expected \(target.commitSHA), got \(actualSHA)", to: logURL)
            return .failure(AppUpdaterError.commitMismatch(expected: target.commitSHA, actual: actualSHA))
        }

        // Preserve tag metadata even in detached shallow FETCH_HEAD checkout
        if let tagName = target.tagName, !tagName.isEmpty {
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["tag", "-f", tagName, "HEAD"],
                workingDirectory: srcDir.path,
                timeoutSeconds: 10,
                extraEnv: gitEnv
            )
        }

        onStep("Building LeanLawBar.app...")
        appendLog("Running scripts/build-app.sh in \(srcDir.path)", to: logURL)
        var buildEnv: [String: String] = [:]
        if let authority = await detectCurrentBundleSigningAuthority() {
            buildEnv["APP_SIGN_IDENTITY"] = authority
            appendLog("Preserving signing authority for update build", to: logURL)
        }
        let buildRes = await ShellHelper.run(
            executable: "/bin/bash",
            arguments: ["scripts/build-app.sh"],
            workingDirectory: srcDir.path,
            timeoutSeconds: 300,
            extraEnv: buildEnv
        )
        if !buildRes.stdout.isEmpty {
            appendLog(buildRes.stdout, to: logURL)
        }
        if !buildRes.stderr.isEmpty {
            appendLog(buildRes.stderr, to: logURL)
        }
        guard buildRes.succeeded else {
            let errText = buildRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(AppUpdaterError.buildFailed(errText.isEmpty ? "exit \(buildRes.exitCode)" : String(errText.prefix(180))))
        }

        let builtAppURL = srcDir.appendingPathComponent("dist/LeanLawBar.app", isDirectory: true)
        let builtExeURL = builtAppURL.appendingPathComponent("Contents/MacOS/LeanLawBar", isDirectory: false)
        guard fm.isExecutableFile(atPath: builtExeURL.path) else {
            appendLog("Missing built executable at \(builtExeURL.path)", to: logURL)
            return .failure(AppUpdaterError.missingStagedBundle)
        }

        onStep("Verifying bundle...")
        let smokeRes = await ShellHelper.run(
            executable: builtExeURL.path,
            arguments: ["--version"],
            timeoutSeconds: 10
        )
        guard smokeRes.succeeded, smokeRes.stdout.lowercased().contains(target.shortSHA) else {
            appendLog("Smoke check failed: exit=\(smokeRes.exitCode) out=\(smokeRes.stdout) err=\(smokeRes.stderr)", to: logURL)
            return .failure(AppUpdaterError.smokeCheckFailed("Expected --version to include \(target.shortSHA), got '\(smokeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines))'"))
        }

        do {
            if fm.fileExists(atPath: stagedAppURL.path) {
                try fm.removeItem(at: stagedAppURL)
            }
            try fm.copyItem(at: builtAppURL, to: stagedAppURL)
        } catch {
            appendLog("Staging copy failed: \(error.localizedDescription)", to: logURL)
            return .failure(error)
        }

        appendLog("Staged verified update at \(stagedAppURL.path): \(smokeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines))", to: logURL)
        return .success(stagedAppURL.path)
    }

    static func applyStagedUpdate(
        stagedAppPath: String,
        targetAppPath: String,
        cacheDirectory: URL = GitUpdater.defaultUpdaterCacheDirectory(),
        logURL: URL,
        mainPlistPath: String
    ) async -> Result<Void, Error> {
        let fm = FileManager.default
        let backupPath = targetAppPath + ".bak"
        let scriptURL = cacheDirectory.appendingPathComponent("apply-update.sh", isDirectory: false)
        let plistURL = cacheDirectory.appendingPathComponent("\(GitUpdater.updaterLaunchAgentLabel).plist", isDirectory: false)

        do {
            try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            let script = GitUpdater.makeDetachedSwapScript(
                stagedAppPath: stagedAppPath,
                targetAppPath: targetAppPath,
                backupAppPath: backupPath,
                logPath: logURL.path,
                mainLaunchAgentLabel: LaunchAgentManager.label,
                mainPlistPath: mainPlistPath,
                updaterLaunchAgentLabel: GitUpdater.updaterLaunchAgentLabel,
                oldPID: ProcessInfo.processInfo.processIdentifier
            )
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

            let plistData = GitUpdater.makeUpdaterLaunchAgentPlist(
                label: GitUpdater.updaterLaunchAgentLabel,
                scriptPath: scriptURL.path,
                logPath: logURL.path
            )
            try plistData.write(to: plistURL, options: .atomic)
        } catch {
            appendLog("Failed preparing detached updater script: \(error.localizedDescription)", to: logURL)
            return .failure(error)
        }

        let uid = getuid()
        _ = await ShellHelper.run(
            executable: "/bin/launchctl",
            arguments: ["bootout", "gui/\(uid)/\(GitUpdater.updaterLaunchAgentLabel)"],
            timeoutSeconds: 8
        )
        let bootRes = await ShellHelper.run(
            executable: "/bin/launchctl",
            arguments: ["bootstrap", "gui/\(uid)", plistURL.path],
            timeoutSeconds: 10
        )
        if bootRes.succeeded {
            appendLog("Bootstrapped detached updater LaunchAgent \(GitUpdater.updaterLaunchAgentLabel)", to: logURL)
            return .success(())
        }

        // Detached fallback if launchctl bootstrap is unavailable in current session context
        appendLog("launchctl bootstrap returned \(bootRes.exitCode) (\(bootRes.stderr)); using detached nohup fallback.", to: logURL)
        do {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
            proc.arguments = ["/bin/bash", scriptURL.path]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            return .success(())
        } catch {
            appendLog("Detached nohup fallback failed: \(error.localizedDescription)", to: logURL)
            return .failure(error)
        }
    }

    private static func detectCurrentBundleSigningAuthority() async -> String? {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return nil }
        let res = await ShellHelper.run(
            executable: "/usr/bin/codesign",
            arguments: ["-dvv", bundleURL.path],
            timeoutSeconds: 5
        )
        return GitUpdater.parseSigningAuthority(fromCodesignOutput: res.stderr)
    }

    private static func appendLog(_ message: String, to logURL: URL) {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let stamp = iso.string(from: Date())
        let line = "[\(stamp)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: logURL.path),
           let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logURL, options: .atomic)
        }
    }
}
