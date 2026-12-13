import Foundation
import LeanLawBarCore
import XCTest

final class StreamEventParserTests: XCTestCase {
    func testParsesAgyStreamJSONInitStepAndResult() {
        let initLine = #"{"event":"init","conversation_id":"abc","init":{"model":"gemini-4-hydrogen-high"}}"#
        let u1 = StreamEventParser.parseLine(initLine, provider: .gemini)
        XCTAssertEqual(u1.phase, "Initialized")
        XCTAssertTrue(u1.detailLine?.contains("gemini-4-hydrogen-high") == true)

        let stepLine = #"{"event":"step_update","step_update":{"step_index":2,"state":"ACTIVE","step_type":"run_command","text_delta":"python3 tools/check_golden.py --committed-only"}}"#
        let u2 = StreamEventParser.parseLine(stepLine, provider: .gemini)
        XCTAssertEqual(u2.phase, "Running checks")
        XCTAssertEqual(u2.detailLine, "python3 tools/check_golden.py --committed-only")

        let resultLine = #"{"event":"result","result":{"status":"SUCCESS","response":"All checks passed.\nOpened PR #84","num_turns":5}}"#
        let u3 = StreamEventParser.parseLine(resultLine, provider: .gemini)
        XCTAssertEqual(u3.phase, "Finished")
        XCTAssertEqual(u3.finalSummary, "Opened PR #84")
        XCTAssertEqual(u3.waitingOnLakeLock, false)
    }

    func testParsesClaudeStreamJSONToolUseAndResult() {
        let toolLine = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"lake build CaLaw"}}]}}"#
        let u1 = StreamEventParser.parseLine(toolLine, provider: .claude)
        XCTAssertEqual(u1.phase, "Building Lean")
        XCTAssertEqual(u1.detailLine, "Bash: lake build CaLaw")
        XCTAssertEqual(u1.waitingOnLakeLock, false)

        let resultLine = #"{"type":"result","is_error":false,"result":"Verification complete.\nPR #90 ready"}"#
        let u2 = StreamEventParser.parseLine(resultLine, provider: .claude)
        XCTAssertEqual(u2.phase, "Finished")
        XCTAssertEqual(u2.finalSummary, "PR #90 ready")
    }

    func testDetectsLakeBuildLockMarkersAndStripsANSI() {
        let waitLine = "[LeanLawBar] Waiting for lake build slot (1 max)..."
        let u1 = StreamEventParser.parseLine(waitLine, provider: .gemini)
        XCTAssertEqual(u1.phase, "Waiting on Lean build lock")
        XCTAssertEqual(u1.waitingOnLakeLock, true)

        let acqLine = "[LeanLawBar] Acquired lake build slot"
        let u2 = StreamEventParser.parseLine(acqLine, provider: .gemini)
        XCTAssertEqual(u2.phase, "Building Lean (CaLaw)")
        XCTAssertEqual(u2.waitingOnLakeLock, false)

        let ansiPlain = "\u{1B}[32mpython3 tools/check_counts.py passed\u{1B}[0m"
        let u3 = StreamEventParser.parseLine(ansiPlain, provider: .codex)
        XCTAssertEqual(u3.phase, "Running checks")
        XCTAssertEqual(u3.detailLine, "python3 tools/check_counts.py passed")
    }

    func testParsesRealAgyToolStepUpdatePayloads() {
        let readToolLine = #"{"event":"step_update","step_update":{"step_index":2,"state":"ACTIVE","step_type":"tool","tool_name":"read_file","tool_info":{"name":"read_file","parameters":{"EndLine":5,"Path":"/Users/jessefederkiewicz/Documents/GitHub/lean-canadian-law/lakefile.toml","StartLine":1}}}}"#
        let u1 = StreamEventParser.parseLine(readToolLine, provider: .gemini)
        XCTAssertEqual(u1.phase, "Step 2 · Reading files")
        XCTAssertEqual(u1.detailLine, "read_file: lean-canadian-law/lakefile.toml")
        XCTAssertEqual(u1.logLine, "[step 2] read_file: lean-canadian-law/lakefile.toml")

        let cmdToolLine = #"{"event":"step_update","step_update":{"step_index":4,"state":"ACTIVE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"lake build CaLaw"}}}}"#
        let u2 = StreamEventParser.parseLine(cmdToolLine, provider: .gemini)
        XCTAssertEqual(u2.phase, "Step 4 · Building Lean")
        XCTAssertEqual(u2.detailLine, "run_command: lake build CaLaw")
        XCTAssertEqual(u2.waitingOnLakeLock, false)
    }

    func testShouldTerminateForSilentStallRespectsThresholdLakeLockAndBuildChildren() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertFalse(
            StreamEventParser.shouldTerminateForSilentStall(
                now: start.addingTimeInterval(11 * 60 + 59),
                lastOutputAt: start,
                waitingOnLakeLock: false,
                hasActiveBuildChild: false
            )
        )
        XCTAssertTrue(
            StreamEventParser.shouldTerminateForSilentStall(
                now: start.addingTimeInterval(12 * 60),
                lastOutputAt: start,
                waitingOnLakeLock: false,
                hasActiveBuildChild: false
            )
        )
        XCTAssertFalse(
            StreamEventParser.shouldTerminateForSilentStall(
                now: start.addingTimeInterval(25 * 60),
                lastOutputAt: start,
                waitingOnLakeLock: true,
                hasActiveBuildChild: false
            )
        )
        XCTAssertFalse(
            StreamEventParser.shouldTerminateForSilentStall(
                now: start.addingTimeInterval(25 * 60),
                lastOutputAt: start,
                waitingOnLakeLock: false,
                hasActiveBuildChild: true
            )
        )
    }

    func testBestSummaryLineSkipsCodexTokenTrailersAndNoise() {
        XCTAssertEqual(
            StreamEventParser.bestSummaryLine(
                from: ["Posted Gate 3 determination: Confirmed.", "tokens used", "49,835"],
                explicitFinalSummary: nil
            ),
            "Posted Gate 3 determination: Confirmed."
        )
        XCTAssertEqual(
            StreamEventParser.bestSummaryLine(
                from: ["Checks complete.", "---", "}", "38,674"],
                explicitFinalSummary: nil
            ),
            "Checks complete."
        )
        XCTAssertEqual(
            StreamEventParser.bestSummaryLine(
                from: ["Posted Gate 3 determination: Confirmed.", "tokens used", "49,835"],
                explicitFinalSummary: "Explicit final summary"
            ),
            "Explicit final summary"
        )
    }
}
