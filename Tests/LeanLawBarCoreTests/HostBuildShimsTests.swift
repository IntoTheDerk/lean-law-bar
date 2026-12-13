import Foundation
import XCTest
@testable import LeanLawBarCore

final class HostBuildShimsTests: XCTestCase {
    func testAppConfigDefaultsAndClampingForLeanLimits() throws {
        let oldJSON = #"{"masterEnabled": false}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppConfig.self, from: oldJSON)
        XCTAssertEqual(decoded.maxConcurrentLeanProcs, 1)
        XCTAssertEqual(decoded.leanThreadsPerProcess, 1)

        var cfg = AppConfig.default()
        cfg.maxConcurrentLeanProcs = 0
        cfg.leanThreadsPerProcess = 99
        let normalized = cfg.normalized()
        XCTAssertEqual(normalized.maxConcurrentLeanProcs, 1)
        XCTAssertEqual(normalized.leanThreadsPerProcess, 4)
    }

    func testLakeShimContainsBackgroundQoSAndSysrootOverrideHooks() throws {
        let script = HostBuildShims.lakeShimScript(shimsDirPath: "/tmp/shims")
        XCTAssertTrue(script.contains("LAKE_OVERRIDE_LEAN=1"))
        XCTAssertTrue(script.contains("LEAN_SYSROOT"))
        XCTAssertTrue(script.contains("taskpolicy -b -c background -d throttle /usr/bin/nice -n 20"))

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("shim-syntax-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let lakeFile = tmpDir.appendingPathComponent("lake")
        let leanFile = tmpDir.appendingPathComponent("lean")
        try HostBuildShims.lakeShimScript(shimsDirPath: tmpDir.path).write(to: lakeFile, atomically: true, encoding: .utf8)
        try HostBuildShims.leanShimScript(shimsDirPath: tmpDir.path).write(to: leanFile, atomically: true, encoding: .utf8)

        for file in [lakeFile, leanFile] {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = ["-n", file.path]
            try proc.run()
            proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 0, "Syntax check failed for \(file.lastPathComponent)")
        }
    }

    func testLeanShimSerializesConcurrentRunsInjectsThreadsPassesMetadataAndRestoresSysroot() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lean-shim-test-\(UUID().uuidString)", isDirectory: true)
        let shimsDir = root.appendingPathComponent("shims", isDirectory: true)
        let locksDir = root.appendingPathComponent("locks", isDirectory: true)
        let realSysroot = root.appendingPathComponent("real-sysroot", isDirectory: true)
        let realBin = realSysroot.appendingPathComponent("bin", isDirectory: true)
        let overlayDir = shimsDir.appendingPathComponent("sysroots/test-overlay", isDirectory: true)

        try fm.createDirectory(at: shimsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: locksDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: realBin, withIntermediateDirectories: true)
        try fm.createDirectory(at: overlayDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let argsLog = root.appendingPathComponent("args.log")
        let maxActiveFile = root.appendingPathComponent("max-active.txt")
        let curActiveFile = root.appendingPathComponent("cur-active.txt")
        let activeLockDir = root.appendingPathComponent("fake-count.lock")

        let fakeLean = realBin.appendingPathComponent("lean")
        let fakeScript = """
        #!/bin/sh
        echo "SYSROOT=${LEAN_SYSROOT:-unset}|ARGS=$*" >> "\(argsLog.path)"
        case "$*" in
          *--version*|*--githash*)
            echo "fake-lean 4.23.0"
            exit 0
            ;;
        esac
        while ! mkdir "\(activeLockDir.path)" 2>/dev/null; do /bin/sleep 0.02; done
        cur=$(cat "\(curActiveFile.path)" 2>/dev/null || echo 0)
        cur=$((cur + 1))
        echo "$cur" > "\(curActiveFile.path)"
        prev_max=$(cat "\(maxActiveFile.path)" 2>/dev/null || echo 0)
        if [ "$cur" -gt "$prev_max" ]; then
          echo "$cur" > "\(maxActiveFile.path)"
        fi
        rmdir "\(activeLockDir.path)" 2>/dev/null || true

        /bin/sleep 0.35

        while ! mkdir "\(activeLockDir.path)" 2>/dev/null; do /bin/sleep 0.02; done
        cur=$(cat "\(curActiveFile.path)" 2>/dev/null || echo 1)
        cur=$((cur - 1))
        echo "$cur" > "\(curActiveFile.path)"
        rmdir "\(activeLockDir.path)" 2>/dev/null || true
        echo '{"severity":"information","data":"ok"}'
        """
        try fakeScript.write(to: fakeLean, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeLean.path)

        let leanShim = shimsDir.appendingPathComponent("lean")
        try HostBuildShims.leanShimScript(shimsDirPath: shimsDir.path).write(to: leanShim, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: leanShim.path)

        func makeEnv(sysroot: String? = overlayDir.path) -> [String: String] {
            var env: [String: String] = [
                "PATH": "/usr/bin:/bin",
                "HOME": root.path,
                "LEANLAWBAR_REAL_LEAN": fakeLean.path,
                "LEANLAWBAR_LAKE_LOCK_DIR": locksDir.path,
                "LEANLAWBAR_MAX_LEAN_PROCS": "1",
                "LEANLAWBAR_LEAN_THREADS": "1",
                "LEANLAWBAR_REAL_SYSROOT": realSysroot.path
            ]
            if let sysroot {
                env["LEAN_SYSROOT"] = sysroot
            }
            return env
        }

        // 1. Metadata pass-through: no -j added, restores real sysroot
        let metaProc = Process()
        metaProc.executableURL = leanShim
        metaProc.arguments = ["--version"]
        metaProc.environment = makeEnv()
        try metaProc.run()
        metaProc.waitUntilExit()
        XCTAssertEqual(metaProc.terminationStatus, 0)

        // 2. Two concurrent compile runs + explicit -j 3 preservation run
        let p1 = Process()
        p1.executableURL = leanShim
        p1.arguments = ["Foo.lean", "--json"]
        p1.environment = makeEnv()
        let p1Err = Pipe()
        p1.standardError = p1Err

        let p2 = Process()
        p2.executableURL = leanShim
        p2.arguments = ["Bar.lean", "--json"]
        p2.environment = makeEnv()
        let p2Err = Pipe()
        p2.standardError = p2Err

        try p1.run()
        try p2.run()
        p1.waitUntilExit()
        p2.waitUntilExit()
        XCTAssertEqual(p1.terminationStatus, 0)
        XCTAssertEqual(p2.terminationStatus, 0)
        XCTAssertEqual(String(data: p1Err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8), "")
        XCTAssertEqual(String(data: p2Err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8), "")

        let maxActive = Int((try? String(contentsOf: maxActiveFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? "0") ?? 0
        XCTAssertEqual(maxActive, 1, "Expected lean shim to strictly serialize concurrent lean runs")

        let p3 = Process()
        p3.executableURL = leanShim
        p3.arguments = ["-j", "3", "Baz.lean"]
        p3.environment = makeEnv()
        try p3.run()
        p3.waitUntilExit()
        XCTAssertEqual(p3.terminationStatus, 0)

        let logged = try String(contentsOf: argsLog, encoding: .utf8)
        XCTAssertTrue(logged.contains("SYSROOT=\(realSysroot.path)|ARGS=--version\n"))
        XCTAssertTrue(logged.contains("SYSROOT=\(realSysroot.path)|ARGS=-j 1 Foo.lean --json"))
        XCTAssertTrue(logged.contains("SYSROOT=\(realSysroot.path)|ARGS=-j 1 Bar.lean --json"))
        XCTAssertTrue(logged.contains("SYSROOT=\(realSysroot.path)|ARGS=-j 3 Baz.lean"))
        XCTAssertFalse(logged.contains("-j 1 -j 3"))
    }

    func testShouldWarmSharedLakeCacheDetectsStaleOleanAndMissingSeed() {
        let headDate = Date(timeIntervalSince1970: 1_800_000_000)
        let olderOlean = headDate.addingTimeInterval(-3600)
        let newerOlean = headDate.addingTimeInterval(60)

        XCTAssertTrue(HostBuildShims.shouldWarmSharedLakeCache(
            updatedHead: true,
            oleanModifiedAt: newerOlean,
            headCommitDate: headDate,
            seedExists: true
        ))
        XCTAssertTrue(HostBuildShims.shouldWarmSharedLakeCache(
            updatedHead: false,
            oleanModifiedAt: nil,
            headCommitDate: headDate,
            seedExists: true
        ))
        XCTAssertTrue(HostBuildShims.shouldWarmSharedLakeCache(
            updatedHead: false,
            oleanModifiedAt: newerOlean,
            headCommitDate: headDate,
            seedExists: false
        ))
        XCTAssertTrue(HostBuildShims.shouldWarmSharedLakeCache(
            updatedHead: false,
            oleanModifiedAt: olderOlean,
            headCommitDate: headDate,
            seedExists: true
        ))
        XCTAssertFalse(HostBuildShims.shouldWarmSharedLakeCache(
            updatedHead: false,
            oleanModifiedAt: newerOlean,
            headCommitDate: headDate,
            seedExists: true
        ))
    }
}
