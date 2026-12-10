import Foundation

public final class ConfigStore {
    public let baseDirectory: URL
    public let configURL: URL
    public let historyURL: URL
    public let logsDirectory: URL
    public let worktreesDirectory: URL
    public let adoptedWIPDirectory: URL
    public let promptsDirectory: URL
    public let shimsDirectory: URL
    public let locksDirectory: URL
    public let claudeUsageBridgeURL: URL
    private let fileManager: FileManager

    public init(
        baseDirectory: URL = ConfigStore.defaultBaseDirectory(),
        fileManager: FileManager = .default
    ) {
        self.baseDirectory = baseDirectory
        self.configURL = baseDirectory.appendingPathComponent("config.json", isDirectory: false)
        self.historyURL = baseDirectory.appendingPathComponent("history.json", isDirectory: false)
        self.logsDirectory = baseDirectory.appendingPathComponent("logs", isDirectory: true)
        self.worktreesDirectory = baseDirectory.appendingPathComponent("worktrees", isDirectory: true)
        self.adoptedWIPDirectory = baseDirectory.appendingPathComponent("adopted-wip", isDirectory: true)
        self.promptsDirectory = baseDirectory.appendingPathComponent("prompts", isDirectory: true)
        self.shimsDirectory = baseDirectory.appendingPathComponent("bin", isDirectory: true)
        self.locksDirectory = baseDirectory.appendingPathComponent("locks", isDirectory: true)
        self.claudeUsageBridgeURL = baseDirectory.appendingPathComponent("claude-usage-bridge.json", isDirectory: false)
        self.fileManager = fileManager
    }

    public static func defaultBaseDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("LeanLawBar", isDirectory: true)
    }

    public func ensureDirectories() throws {
        for dir in [baseDirectory, logsDirectory, worktreesDirectory, adoptedWIPDirectory, promptsDirectory, shimsDirectory, locksDirectory] {
            if !fileManager.fileExists(atPath: dir.path) {
                try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }

    public func loadConfig() throws -> AppConfig {
        guard fileManager.fileExists(atPath: configURL.path) else {
            return AppConfig.default(fileManager: fileManager)
        }
        let data = try Data(contentsOf: configURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AppConfig.self, from: data).normalized()
    }

    public func saveConfig(_ config: AppConfig) throws {
        try ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config.normalized())
        try data.write(to: configURL, options: .atomic)
    }

    public func loadHistory() throws -> [RunLogEntry] {
        guard fileManager.fileExists(atPath: historyURL.path) else {
            return []
        }
        let data = try Data(contentsOf: historyURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([RunLogEntry].self, from: data)
    }

    public func saveHistory(_ entries: [RunLogEntry]) throws {
        try ensureDirectories()
        let trimmed = Array(entries.prefix(100))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(trimmed)
        try data.write(to: historyURL, options: .atomic)
    }
}
