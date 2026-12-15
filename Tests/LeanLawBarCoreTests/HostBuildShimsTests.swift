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
        let lakeScript = HostBuildShims.lakeShimScript(shimsDirPath: "/tmp/shims")
        XCTAssertTrue(lakeScript.contains("LAKE_OVERRIDE_LEAN=1"))
        XCTAssertTrue(lakeScript.contains("LEAN_SYSROOT"))
        XCTAssertTrue(lakeScript.contains("taskpolicy -b -c background -d throttle /usr/bin/nice -n 20"))
        XCTAssertTrue(lakeScript.contains("pkill -TERM -P"))
        XCTAssertTrue(lakeScript.contains("LEANLAWBAR_LAKE_SHIM_PID"))

        let leanScript = HostBuildShims.leanShimScript(shimsDirPath: "/tmp/shims")
        XCTAssertTrue(leanScript.contains("parent_gone"))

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

    func testLeanShimExitsWhenLakeShimDiesWhileQueued() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lean-orphan-test-\(UUID().uuidString)", isDirectory: true)
        let shimsDir = root.appendingPathComponent("shims", isDirectory: true)
        let locksDir = root.appendingPathComponent("locks", isDirectory: true)
        let leanLocksDir = locksDir.appendingPathComponent("lean", isDirectory: true)
        let lockFile = leanLocksDir.appendingPathComponent("slot-0.lock")
        let realSysroot = root.appendingPathComponent("real-sysroot", isDirectory: true)
        let realBin = realSysroot.appendingPathComponent("bin", isDirectory: true)
        let argsLog = root.appendingPathComponent("args.log")

        try fm.createDirectory(at: shimsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: leanLocksDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: realBin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let lockHolder = Process()
        lockHolder.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        lockHolder.arguments = ["-k", "-s", lockFile.path, "/bin/sleep", "5"]
        try lockHolder.run()
        defer {
            if lockHolder.isRunning { lockHolder.terminate() }
        }
        Thread.sleep(forTimeInterval: 0.15)

        let fakeLean = realBin.appendingPathComponent("lean")
        try """
        #!/bin/sh
        echo "ARGS=$*" >> "\(argsLog.path)"
        """.write(to: fakeLean, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeLean.path)

        let leanShim = shimsDir.appendingPathComponent("lean")
        try HostBuildShims.leanShimScript(shimsDirPath: shimsDir.path).write(to: leanShim, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: leanShim.path)

        let dummyLake = Process()
        dummyLake.executableURL = URL(fileURLWithPath: "/bin/sleep")
        dummyLake.arguments = ["0.35"]
        try dummyLake.run()
        defer {
            if dummyLake.isRunning { dummyLake.terminate() }
        }

        let leanProc = Process()
        leanProc.executableURL = leanShim
        leanProc.arguments = ["Orphaned.lean", "--json"]
        leanProc.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": root.path,
            "LEANLAWBAR_REAL_LEAN": fakeLean.path,
            "LEANLAWBAR_LAKE_LOCK_DIR": locksDir.path,
            "LEANLAWBAR_MAX_LEAN_PROCS": "1",
            "LEANLAWBAR_LEAN_THREADS": "1",
            "LEANLAWBAR_REAL_SYSROOT": realSysroot.path,
            "LEANLAWBAR_LAKE_SHIM_PID": "\(dummyLake.processIdentifier)"
        ]
        try leanProc.run()
        defer {
            if leanProc.isRunning { leanProc.terminate() }
        }

        dummyLake.waitUntilExit()
        let deadline = Date().addingTimeInterval(3.0)
        while leanProc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if leanProc.isRunning {
            leanProc.terminate()
            XCTFail("leanShim stayed running after LEANLAWBAR_LAKE_SHIM_PID exited")
        }
        leanProc.waitUntilExit()

        XCTAssertEqual(leanProc.terminationStatus, 143)
        XCTAssertFalse(fm.fileExists(atPath: argsLog.path))
        XCTAssertTrue(lockHolder.isRunning)
    }

    func testLakeShimCleanupTerminatesQueuedLeanChildrenOnSigterm() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lake-cleanup-test-\(UUID().uuidString)", isDirectory: true)
        let shimsDir = root.appendingPathComponent("shims", isDirectory: true)
        let locksDir = root.appendingPathComponent("locks", isDirectory: true)
        let leanLocksDir = locksDir.appendingPathComponent("lean", isDirectory: true)
        let lockFile = leanLocksDir.appendingPathComponent("slot-0.lock")
        let elanBin = root.appendingPathComponent(".elan/bin", isDirectory: true)
        let realSysroot = root.appendingPathComponent("real-sysroot", isDirectory: true)
        let realBin = realSysroot.appendingPathComponent("bin", isDirectory: true)
        let childPidFile = root.appendingPathComponent("queued-lean.pid")
        let argsLog = root.appendingPathComponent("args.log")

        try fm.createDirectory(at: shimsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: leanLocksDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: elanBin, withIntermediateDirectories: true)
        try fm.createDirectory(at: realBin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let lockHolder = Process()
        lockHolder.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        lockHolder.arguments = ["-k", "-s", lockFile.path, "/bin/sleep", "5"]
        try lockHolder.run()
        defer {
            if lockHolder.isRunning { lockHolder.terminate() }
        }
        Thread.sleep(forTimeInterval: 0.15)

        let fakeLean = realBin.appendingPathComponent("lean")
        try """
        #!/bin/sh
        echo "ARGS=$*" >> "\(argsLog.path)"
        """.write(to: fakeLean, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeLean.path)

        let leanShim = shimsDir.appendingPathComponent("lean")
        try HostBuildShims.leanShimScript(shimsDirPath: shimsDir.path).write(to: leanShim, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: leanShim.path)

        let fakeLake = elanBin.appendingPathComponent("lake")
        try """
        #!/bin/sh
        if [ "${1:-}" = "env" ]; then
          printf %s "\(realSysroot.path)"
          exit 0
        fi
        "$LEANLAWBAR_LEAN_SHIM" QueuedChild.lean --json &
        child=$!
        echo "$child" > "\(childPidFile.path)"
        wait "$child"
        """.write(to: fakeLake, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeLake.path)

        let lakeShim = shimsDir.appendingPathComponent("lake")
        try HostBuildShims.lakeShimScript(shimsDirPath: shimsDir.path).write(to: lakeShim, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lakeShim.path)

        let lakeProc = Process()
        lakeProc.executableURL = lakeShim
        lakeProc.arguments = ["build", "CaLaw"]
        lakeProc.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": root.path,
            "LEANLAWBAR_SHIMS_DIR": shimsDir.path,
            "LEANLAWBAR_LEAN_SHIM": leanShim.path,
            "LEANLAWBAR_LAKE_LOCK_DIR": locksDir.path,
            "LEANLAWBAR_MAX_LAKE_BUILDS": "1",
            "LEANLAWBAR_MAX_LEAN_PROCS": "1",
            "LEANLAWBAR_LEAN_THREADS": "1"
        ]
        try lakeProc.run()
        defer {
            if lakeProc.isRunning { lakeProc.terminate() }
        }

        let waitPidDeadline = Date().addingTimeInterval(3.0)
        var childPid: pid_t?
        while Date() < waitPidDeadline {
            if let raw = try? String(contentsOf: childPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
               let parsed = Int32(raw), parsed > 1 {
                childPid = parsed
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let targetChildPid = try XCTUnwrap(childPid, "Expected fakeLake to launch queued leanShim child")
        Thread.sleep(forTimeInterval: 0.1)

        lakeProc.terminate()
        let exitDeadline = Date().addingTimeInterval(2.5)
        while (lakeProc.isRunning || kill(targetChildPid, 0) == 0) && Date() < exitDeadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if lakeProc.isRunning {
            lakeProc.terminate()
            XCTFail("lakeShim stayed running after SIGTERM")
        }
        lakeProc.waitUntilExit()

        XCTAssertEqual(lakeProc.terminationStatus, 143)
        XCTAssertNotEqual(kill(targetChildPid, 0), 0, "Queued leanShim child was orphaned after lakeShim SIGTERM")

        let probeLock = Process()
        probeLock.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        probeLock.arguments = ["-k", "-s", "-t", "0", locksDir.appendingPathComponent("lake/slot-0.lock").path, "/usr/bin/true"]
        try probeLock.run()
        probeLock.waitUntilExit()
        XCTAssertEqual(probeLock.terminationStatus, 0, "Expected lake slot lock to be released immediately after SIGTERM")
        XCTAssertFalse(fm.fileExists(atPath: argsLog.path))
    }

    func testLeanShimConcurrentContentionEmitsZeroStderrAndRecoversFromSigkill() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lean-contention-test-\(UUID().uuidString)", isDirectory: true)
        let shimsDir = root.appendingPathComponent("shims", isDirectory: true)
        let locksDir = root.appendingPathComponent("locks", isDirectory: true)
        let leanLocksDir = locksDir.appendingPathComponent("lean", isDirectory: true)
        let lockFile = leanLocksDir.appendingPathComponent("slot-0.lock")
        let realSysroot = root.appendingPathComponent("real-sysroot", isDirectory: true)
        let realBin = realSysroot.appendingPathComponent("bin", isDirectory: true)
        let maxActiveFile = root.appendingPathComponent("max-active.txt")
        let curActiveFile = root.appendingPathComponent("cur-active.txt")
        let activeLockDir = root.appendingPathComponent("fake-count.lock")

        try fm.createDirectory(at: shimsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: leanLocksDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: realBin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // Simulate a prior lean slot holder dying via SIGKILL without cleanup
        let killedHolder = Process()
        killedHolder.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        killedHolder.arguments = ["-k", "-s", lockFile.path, "/bin/sleep", "5"]
        try killedHolder.run()
        Thread.sleep(forTimeInterval: 0.15)
        kill(killedHolder.processIdentifier, SIGKILL)
        killedHolder.waitUntilExit()

        let fakeLean = realBin.appendingPathComponent("lean")
        try """
        #!/bin/sh
        while ! mkdir "\(activeLockDir.path)" 2>/dev/null; do /bin/sleep 0.01; done
        cur=$(cat "\(curActiveFile.path)" 2>/dev/null || echo 0)
        cur=$((cur + 1))
        echo "$cur" > "\(curActiveFile.path)"
        prev_max=$(cat "\(maxActiveFile.path)" 2>/dev/null || echo 0)
        if [ "$cur" -gt "$prev_max" ]; then
          echo "$cur" > "\(maxActiveFile.path)"
        fi
        rmdir "\(activeLockDir.path)" 2>/dev/null || true

        /bin/sleep 0.08

        while ! mkdir "\(activeLockDir.path)" 2>/dev/null; do /bin/sleep 0.01; done
        cur=$(cat "\(curActiveFile.path)" 2>/dev/null || echo 1)
        cur=$((cur - 1))
        echo "$cur" > "\(curActiveFile.path)"
        rmdir "\(activeLockDir.path)" 2>/dev/null || true
        """.write(to: fakeLean, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeLean.path)

        let leanShim = shimsDir.appendingPathComponent("lean")
        try HostBuildShims.leanShimScript(shimsDirPath: shimsDir.path).write(to: leanShim, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: leanShim.path)

        var procs: [(Process, Pipe)] = []
        for idx in 0..<8 {
            let p = Process()
            p.executableURL = leanShim
            p.arguments = ["Mod\(idx).lean", "--json"]
            p.environment = [
                "PATH": "/usr/bin:/bin",
                "HOME": root.path,
                "LEANLAWBAR_REAL_LEAN": fakeLean.path,
                "LEANLAWBAR_LAKE_LOCK_DIR": locksDir.path,
                "LEANLAWBAR_MAX_LEAN_PROCS": "1",
                "LEANLAWBAR_LEAN_THREADS": "1",
                "LEANLAWBAR_REAL_SYSROOT": realSysroot.path
            ]
            let errPipe = Pipe()
            p.standardError = errPipe
            try p.run()
            procs.append((p, errPipe))
        }

        for (idx, item) in procs.enumerated() {
            item.0.waitUntilExit()
            XCTAssertEqual(item.0.terminationStatus, 0, "Worker \(idx) failed")
            let errText = String(data: item.1.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            XCTAssertEqual(errText, "", "Worker \(idx) emitted unexpected stderr: \(errText)")
        }

        let maxActive = Int((try? String(contentsOf: maxActiveFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? "0") ?? 0
        XCTAssertEqual(maxActive, 1, "Expected lockf serialization under 8-way contention")
    }

    func testZshLoginShellShimKeepsShimsDirFirstEvenWhenUserZprofilePrependsElan() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("zsh-shim-test-\(UUID().uuidString)", isDirectory: true)
        let fakeHome = root.appendingPathComponent("home", isDirectory: true)
        let elanBin = fakeHome.appendingPathComponent(".elan/bin", isDirectory: true)
        let shimsDir = root.appendingPathComponent("Application Support/LeanLawBar/bin", isDirectory: true)
        let zdotdir = shimsDir.appendingPathComponent("zdotdir", isDirectory: true)

        try fm.createDirectory(at: elanBin, withIntermediateDirectories: true)
        try fm.createDirectory(at: zdotdir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let elanLake = elanBin.appendingPathComponent("lake")
        try "#!/bin/sh\necho elan-lake\n".write(to: elanLake, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: elanLake.path)

        let shimLake = shimsDir.appendingPathComponent("lake")
        try "#!/bin/sh\necho shim-lake\n".write(to: shimLake, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shimLake.path)

        let userZprofile = """
        export PATH="$HOME/.elan/bin:$PATH"
        export LLB_TEST_USER_PROFILE_VAR="preserved"
        """
        try userZprofile.write(to: fakeHome.appendingPathComponent(".zprofile"), atomically: true, encoding: .utf8)

        for dotfile in HostBuildShims.zshStartupShimFiles {
            let url = zdotdir.appendingPathComponent(dotfile, isDirectory: false)
            let script = HostBuildShims.zshStartupShimScript(dotfileName: dotfile, shimsDirPath: shimsDir.path)
            try script.write(to: url, atomically: true, encoding: .utf8)

            let syntax = Process()
            syntax.executableURL = URL(fileURLWithPath: "/bin/zsh")
            syntax.arguments = ["-n", url.path]
            try syntax.run()
            syntax.waitUntilExit()
            XCTAssertEqual(syntax.terminationStatus, 0, "zsh syntax check failed for \(dotfile)")
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", #"printf "%s|%s" "$(command -v lake)" "${LLB_TEST_USER_PROFILE_VAR:-}""#]
        proc.environment = [
            "HOME": fakeHome.path,
            "ZDOTDIR": zdotdir.path,
            "LEANLAWBAR_ORIG_ZDOTDIR": fakeHome.path,
            "PATH": "\(shimsDir.path):/usr/bin:/bin"
        ]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        try proc.run()
        proc.waitUntilExit()

        let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(proc.terminationStatus, 0)
        XCTAssertEqual(stdout, "\(shimsDir.path)/lake|preserved")
    }
}
