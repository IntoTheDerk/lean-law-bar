import Foundation

public enum UpdateChannel: String, Codable, CaseIterable, Identifiable, Sendable {
    case mainBranch = "main"
    case releases = "releases"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mainBranch: return "Main branch (latest)"
        case .releases: return "Release tags (v*)"
        }
    }
}

public struct UpdateConfig: Codable, Equatable, Sendable {
    public var repoURL: String
    public var channel: UpdateChannel
    public var autoCheckEnabled: Bool
    public var autoInstallWhenIdle: Bool
    public var checkIntervalHours: Int

    public init(
        repoURL: String = GitUpdater.defaultRepoURL,
        channel: UpdateChannel = .mainBranch,
        autoCheckEnabled: Bool = true,
        autoInstallWhenIdle: Bool = false,
        checkIntervalHours: Int = 4
    ) {
        self.repoURL = repoURL
        self.channel = channel
        self.autoCheckEnabled = autoCheckEnabled
        self.autoInstallWhenIdle = autoInstallWhenIdle
        self.checkIntervalHours = min(24, max(1, checkIntervalHours))
    }

    enum CodingKeys: String, CodingKey {
        case repoURL
        case channel
        case autoCheckEnabled
        case autoInstallWhenIdle
        case checkIntervalHours
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawRepo = try c.decodeIfPresent(String.self, forKey: .repoURL) ?? GitUpdater.defaultRepoURL
        self.repoURL = GitUpdater.validateRepoURL(rawRepo) ?? GitUpdater.defaultRepoURL
        self.channel = try c.decodeIfPresent(UpdateChannel.self, forKey: .channel) ?? .mainBranch
        self.autoCheckEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoCheckEnabled) ?? true
        self.autoInstallWhenIdle = try c.decodeIfPresent(Bool.self, forKey: .autoInstallWhenIdle) ?? false
        let rawHours = try c.decodeIfPresent(Int.self, forKey: .checkIntervalHours) ?? 4
        self.checkIntervalHours = min(24, max(1, rawHours))
    }

    public func normalized() -> UpdateConfig {
        var copy = self
        copy.repoURL = GitUpdater.validateRepoURL(copy.repoURL) ?? GitUpdater.defaultRepoURL
        copy.checkIntervalHours = min(24, max(1, copy.checkIntervalHours))
        return copy
    }
}

public struct InstalledBuildInfo: Equatable, Sendable {
    public var version: String
    public var gitSHA: String
    public var gitShortSHA: String
    public var gitTag: String
    public var gitBranch: String
    public var buildDate: String
    public var bundlePath: String?

    public init(
        version: String = "1.0.0",
        gitSHA: String = "",
        gitShortSHA: String = "",
        gitTag: String = "",
        gitBranch: String = "",
        buildDate: String = "",
        bundlePath: String? = nil
    ) {
        self.version = version.isEmpty ? "1.0.0" : version
        self.gitSHA = gitSHA
        if gitShortSHA.isEmpty && gitSHA.count >= 7 {
            self.gitShortSHA = String(gitSHA.prefix(7))
        } else {
            self.gitShortSHA = gitShortSHA
        }
        self.gitTag = gitTag
        self.gitBranch = gitBranch
        self.buildDate = buildDate
        self.bundlePath = bundlePath
    }

    public var isBundledApp: Bool {
        bundlePath?.hasSuffix(".app") == true
    }

    public var displayLabel: String {
        let verLabel = gitTag.isEmpty ? "v\(version)" : gitTag
        if !gitShortSHA.isEmpty {
            return "\(verLabel) · \(gitShortSHA)"
        }
        return isBundledApp ? "\(verLabel) · unstamped" : "\(verLabel) · dev"
    }

    public var cliVersionLine: String {
        var parts = ["LeanLawBar \(version)"]
        if !gitShortSHA.isEmpty {
            parts.append("(\(gitShortSHA))")
        }
        if !gitBranch.isEmpty {
            parts.append("[\(gitBranch)]")
        }
        if !gitTag.isEmpty {
            parts.append("tag=\(gitTag)")
        }
        return parts.joined(separator: " ")
    }
}

public struct GitRemoteTarget: Equatable, Sendable {
    public var commitSHA: String
    public var shortSHA: String
    public var refName: String
    public var tagName: String?
    public var channel: UpdateChannel

    public init(
        commitSHA: String,
        refName: String,
        tagName: String? = nil,
        channel: UpdateChannel
    ) {
        self.commitSHA = commitSHA.lowercased()
        self.shortSHA = String(commitSHA.lowercased().prefix(7))
        self.refName = refName
        self.tagName = tagName
        self.channel = channel
    }

    public var displayLabel: String {
        if let tagName, !tagName.isEmpty {
            return "\(tagName) (\(shortSHA))"
        }
        return shortSHA
    }
}

public enum AppUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(GitRemoteTarget)
    case building(GitRemoteTarget, step: String)
    case readyToInstall(GitRemoteTarget, stagedAppPath: String)
    case waitingForIdle(GitRemoteTarget, stagedAppPath: String)
    case installing(GitRemoteTarget)
    case failed(String)

    public var target: GitRemoteTarget? {
        switch self {
        case .available(let t),
             .building(let t, _),
             .readyToInstall(let t, _),
             .waitingForIdle(let t, _),
             .installing(let t):
            return t
        case .idle, .checking, .upToDate, .failed:
            return nil
        }
    }

    public var isBusy: Bool {
        switch self {
        case .checking, .building, .installing:
            return true
        case .idle, .upToDate, .available, .readyToInstall, .waitingForIdle, .failed:
            return false
        }
    }

    public var statusSummary: String {
        switch self {
        case .idle:
            return "Not checked yet"
        case .checking:
            return "Checking origin..."
        case .upToDate:
            return "Up to date"
        case .available(let target):
            return "Update \(target.displayLabel) available"
        case .building(let target, let step):
            return "Building \(target.shortSHA): \(step)"
        case .readyToInstall(let target, _):
            return "Ready to restart (\(target.displayLabel))"
        case .waitingForIdle(let target, _):
            return "Staged \(target.displayLabel) — waiting for active run"
        case .installing(let target):
            return "Installing \(target.displayLabel) & restarting..."
        case .failed(let msg):
            return "Update failed: \(msg)"
        }
    }
}

public enum GitUpdater {
    public static let defaultRepoURL = "https://github.com/IntoTheDerk/lean-law-bar.git"
    public static let updaterLaunchAgentLabel = "com.intothederk.leanlawbar.updater"

    public static func defaultUpdaterCacheDirectory(fileManager: FileManager = .default) -> URL {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        return caches.appendingPathComponent("LeanLawBar/updater", isDirectory: true)
    }

    public static func validateRepoURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else { return nil }
        guard trimmed.hasPrefix("https://") || trimmed.hasPrefix("ssh://") || trimmed.hasPrefix("git@") else {
            return nil
        }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ";|&$`\"'<>\\"))
        guard trimmed.rangeOfCharacter(from: forbidden) == nil else {
            return nil
        }
        return trimmed
    }

    public static func validateCommitSHA(_ sha: String) -> Bool {
        let trimmed = sha.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 40 else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 70)
                || (scalar.value >= 97 && scalar.value <= 102)
        }
    }

    public static func shellSingleQuote(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    public static func readInstalledBuildInfo(
        infoDictionary: [String: Any]?,
        bundleURL: URL?
    ) -> InstalledBuildInfo {
        let version = (infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "1.0.0"
        let sha = (infoDictionary?["LeanLawBarGitSHA"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shortSHA = (infoDictionary?["LeanLawBarGitShortSHA"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tag = (infoDictionary?["LeanLawBarGitTag"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let branch = (infoDictionary?["LeanLawBarGitBranch"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let buildDate = (infoDictionary?["LeanLawBarBuildDate"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bundlePath = (bundleURL?.path.hasSuffix(".app") == true) ? bundleURL?.path : nil

        return InstalledBuildInfo(
            version: version,
            gitSHA: sha,
            gitShortSHA: shortSHA,
            gitTag: tag,
            gitBranch: branch,
            buildDate: buildDate,
            bundlePath: bundlePath
        )
    }

    public static func parseLsRemote(
        _ stdout: String,
        channel: UpdateChannel
    ) -> GitRemoteTarget? {
        switch channel {
        case .mainBranch:
            return parseLsRemoteMain(stdout)
        case .releases:
            return parseLsRemoteLatestReleaseTag(stdout)
        }
    }

    public static func parseLsRemoteMain(_ stdout: String) -> GitRemoteTarget? {
        for rawLine in stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let cols = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard cols.count >= 2 else { continue }
            let sha = String(cols[0])
            let ref = String(cols[1])
            if ref == "refs/heads/main" && validateCommitSHA(sha) {
                return GitRemoteTarget(
                    commitSHA: sha,
                    refName: "refs/heads/main",
                    tagName: nil,
                    channel: .mainBranch
                )
            }
        }
        return nil
    }

    private struct SemVerTag: Comparable {
        let major: Int
        let minor: Int
        let patch: Int
        let tagName: String
        let commitSHA: String
        let isDereferenced: Bool

        static func < (lhs: SemVerTag, rhs: SemVerTag) -> Bool {
            if lhs.major != rhs.major { return lhs.major < rhs.major }
            if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
            return lhs.patch < rhs.patch
        }
    }

    public static func parseLsRemoteLatestReleaseTag(_ stdout: String) -> GitRemoteTarget? {
        var tagsByName: [String: SemVerTag] = [:]

        for rawLine in stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let cols = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard cols.count >= 2 else { continue }
            let sha = String(cols[0])
            let ref = String(cols[1])
            guard validateCommitSHA(sha), ref.hasPrefix("refs/tags/") else { continue }

            let isDeref = ref.hasSuffix("^{}")
            var tagPart = String(ref.dropFirst("refs/tags/".count))
            if isDeref {
                tagPart = String(tagPart.dropLast(3))
            }
            guard let (major, minor, patch) = parseStrictSemVerTag(tagPart) else {
                continue
            }

            let candidate = SemVerTag(
                major: major,
                minor: minor,
                patch: patch,
                tagName: tagPart,
                commitSHA: sha,
                isDereferenced: isDeref
            )
            if let existing = tagsByName[tagPart] {
                if !existing.isDereferenced && candidate.isDereferenced {
                    tagsByName[tagPart] = candidate
                }
            } else {
                tagsByName[tagPart] = candidate
            }
        }

        guard let best = tagsByName.values.max() else { return nil }
        return GitRemoteTarget(
            commitSHA: best.commitSHA,
            refName: "refs/tags/\(best.tagName)",
            tagName: best.tagName,
            channel: .releases
        )
    }

    private static func parseStrictSemVerTag(_ tag: String) -> (Int, Int, Int)? {
        guard tag.hasPrefix("v") else { return nil }
        let parts = tag.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = Int(parts[0]),
              let minor = Int(parts[1]),
              let patch = Int(parts[2]),
              major >= 0, minor >= 0, patch >= 0 else {
            return nil
        }
        return (major, minor, patch)
    }

    public static func isUpdateAvailable(
        current: InstalledBuildInfo,
        target: GitRemoteTarget
    ) -> Bool {
        if validateCommitSHA(current.gitSHA) {
            return current.gitSHA.lowercased() != target.commitSHA.lowercased()
        }
        let short = current.gitShortSHA.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if short.count >= 7 {
            return !target.commitSHA.lowercased().hasPrefix(short)
        }
        return current.isBundledApp
    }

    public static func makeDetachedSwapScript(
        stagedAppPath: String,
        targetAppPath: String,
        backupAppPath: String,
        logPath: String,
        mainLaunchAgentLabel: String,
        mainPlistPath: String,
        updaterLaunchAgentLabel: String,
        oldPID: Int32,
        healthWaitSeconds: Int = 3,
        testMode: Bool = false
    ) -> String {
        let qStaged = shellSingleQuote(stagedAppPath)
        let qTarget = shellSingleQuote(targetAppPath)
        let qBackup = shellSingleQuote(backupAppPath)
        let qFailed = shellSingleQuote(targetAppPath + ".failed")
        let qLog = shellSingleQuote(logPath)
        let qMainLabel = shellSingleQuote(mainLaunchAgentLabel)
        let qMainPlist = shellSingleQuote(mainPlistPath)
        let qUpdaterLabel = shellSingleQuote(updaterLaunchAgentLabel)

        return """
        #!/usr/bin/env bash
        set -euo pipefail

        STAGED=\(qStaged)
        TARGET=\(qTarget)
        BACKUP=\(qBackup)
        FAILED_APP=\(qFailed)
        LOG_PATH=\(qLog)
        MAIN_LABEL=\(qMainLabel)
        MAIN_PLIST=\(qMainPlist)
        UPDATER_LABEL=\(qUpdaterLabel)
        OLD_PID=\(oldPID)
        HEALTH_WAIT=\(max(1, healthWaitSeconds))
        TEST_MODE=\(testMode ? 1 : 0)
        USER_UID="$(id -u)"

        mkdir -p "$(dirname "$LOG_PATH")" "$(dirname "$TARGET")"

        log() {
          printf '[%s] %s\\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >> "$LOG_PATH"
        }

        find_new_pid() {
          local pid=""
          if [[ "$TEST_MODE" -eq 0 ]] && launchctl print "gui/$USER_UID/$MAIN_LABEL" >/dev/null 2>&1; then
            pid="$(launchctl print "gui/$USER_UID/$MAIN_LABEL" 2>/dev/null | awk -F' = ' '/^[[:space:]]*pid = /{print $2; exit}' | tr -d '[:space:]' || true)"
            if [[ -n "$pid" && "$pid" -gt 0 ]] 2>/dev/null && [[ "$pid" -ne "$OLD_PID" ]] && kill -0 "$pid" 2>/dev/null; then
              echo "$pid"
              return 0
            fi
          fi
          while IFS= read -r candidate; do
            if [[ -n "$candidate" && "$candidate" -ne "$OLD_PID" ]] && kill -0 "$candidate" 2>/dev/null; then
              echo "$candidate"
              return 0
            fi
          done < <(pgrep -f "$TARGET/Contents/MacOS/LeanLawBar" 2>/dev/null || true)
          return 1
        }

        terminate_old_pid() {
          if [[ "$OLD_PID" -gt 0 ]] && kill -0 "$OLD_PID" 2>/dev/null; then
            kill -TERM "$OLD_PID" 2>/dev/null || true
            local i=0
            while kill -0 "$OLD_PID" 2>/dev/null && [[ "$i" -lt 25 ]]; do
              sleep 0.2
              i=$((i + 1))
            done
            if kill -0 "$OLD_PID" 2>/dev/null; then
              kill -KILL "$OLD_PID" 2>/dev/null || true
            fi
          fi
        }

        start_target_app() {
          if [[ "$TEST_MODE" -eq 1 ]]; then
            terminate_old_pid
            nohup "$TARGET/Contents/MacOS/LeanLawBar" >/dev/null 2>&1 &
            return 0
          fi
          if launchctl print "gui/$USER_UID/$MAIN_LABEL" >/dev/null 2>&1; then
            launchctl kickstart -k "gui/$USER_UID/$MAIN_LABEL"
            return 0
          fi
          terminate_old_pid
          if [[ -f "$MAIN_PLIST" ]]; then
            launchctl bootstrap "gui/$USER_UID" "$MAIN_PLIST"
            return 0
          fi
          open -n "$TARGET"
        }

        cleanup_updater_agent() {
          if [[ "$TEST_MODE" -eq 0 ]]; then
            launchctl bootout "gui/$USER_UID/$UPDATER_LABEL" >/dev/null 2>&1 || true
          fi
        }
        trap cleanup_updater_agent EXIT

        log "Starting swap from staged=$STAGED -> target=$TARGET (old_pid=$OLD_PID)"

        if [[ ! -x "$STAGED/Contents/MacOS/LeanLawBar" ]]; then
          log "ERROR: Staged binary missing at $STAGED/Contents/MacOS/LeanLawBar"
          exit 1
        fi

        if ! "$STAGED/Contents/MacOS/LeanLawBar" --version >> "$LOG_PATH" 2>&1; then
          log "ERROR: Staged --version smoke check failed"
          exit 1
        fi

        rm -rf "$BACKUP"
        if [[ -d "$TARGET" ]]; then
          mv "$TARGET" "$BACKUP"
        fi
        mv "$STAGED" "$TARGET"

        log "Swapped bundle into place; restarting LeanLawBar..."
        start_target_app || true

        sleep "$HEALTH_WAIT"
        if new_pid="$(find_new_pid)"; then
          log "Update verified healthy (new_pid=$new_pid). Removing backup."
          rm -rf "$BACKUP"
          exit 0
        fi

        log "ERROR: New app failed health check after ${HEALTH_WAIT}s; rolling back!"
        rm -rf "$FAILED_APP"
        if [[ -d "$TARGET" ]]; then
          mv "$TARGET" "$FAILED_APP"
        fi
        if [[ -d "$BACKUP" ]]; then
          mv "$BACKUP" "$TARGET"
          start_target_app || true
          log "Rollback complete from $BACKUP"
        else
          log "ERROR: No backup bundle found to restore"
        fi
        exit 1
        """
    }

    public static func makeUpdaterLaunchAgentPlist(
        label: String = updaterLaunchAgentLabel,
        scriptPath: String,
        logPath: String
    ) -> Data {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/bin/bash", scriptPath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "StandardOutPath": logPath,
            "StandardErrorPath": logPath
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data()
    }

    /// Parses the leaf signing authority from `codesign -dvv` stderr output, returning nil for ad-hoc signatures.
    public static func parseSigningAuthority(fromCodesignOutput output: String) -> String? {
        let lines = output.components(separatedBy: .newlines)
        var firstAuthority: String?

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "Signature=adhoc" {
                return nil
            }
            if firstAuthority == nil, line.hasPrefix("Authority=") {
                let candidate = String(line.dropFirst("Authority=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\";|&$`'<>\\"))
                if !candidate.isEmpty, candidate.rangeOfCharacter(from: forbidden) == nil {
                    firstAuthority = candidate
                }
            }
        }
        return firstAuthority
    }
}
