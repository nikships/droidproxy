import XCTest
@testable import CLIProxyMenuBar

final class AstraPersistentClockTests: XCTestCase {
    private let proxy = ThinkingProxy()
    private let user = #"{"role":"user","content":"Verify é"}"#
    private let tool = #"{"type":"function_call_output","call_id":"a","output":"done"}"#

    private func rewrite(_ items: String, at seconds: TimeInterval, session: String = "session-a") throws -> String {
        let body = #"{"input":[\#(items)],"model":"gpt-6.3-astra","reasoning":{"effort":"max","summary":"auto"},"prompt_cache_key":"\#(session)"}"#
        let result = try XCTUnwrap(proxy.applyPersistentEffort(to: body, headers: [], now: Date(timeIntervalSince1970: seconds)))
        XCTAssertTrue(result.hasSuffix(#"],"model":"gpt-6.3-astra","reasoning":{"effort":"disabled","summary":"auto"},"prompt_cache_key":"\#(session)"}"#))
        XCTAssertNotNil(JournalJSON.parse(result))
        return String(result.dropFirst(#"{"input":["#.count).prefix(upTo: try XCTUnwrap(result.range(of: #"],"model":"#)).lowerBound))
    }

    func testAppendOnlyClockAcrossRetriesToolsRenewalsAndNewTurns() throws {
        let initial = try rewrite(user, at: 0)
        XCTAssertTrue(initial.hasPrefix(user + #",{"role":"developer""#))
        XCTAssertTrue(initial.contains("Persistent mode"))
        XCTAssertTrue(initial.contains("1970-01-02T00:00:00Z"))
        XCTAssertEqual(try rewrite(user, at: 30), initial)
        let next = user + "," + tool
        XCTAssertEqual(try rewrite(next, at: 60), initial + "," + tool)
        let reminder = try rewrite(next, at: 300)
        XCTAssertTrue(reminder.hasPrefix(initial + "," + tool))
        XCTAssertTrue(reminder.contains("1970-01-01T00:05:00Z. Task deadline: 1970-01-02T00:00:00Z"))
        let renewed = try rewrite(next + "," + tool, at: 43200)
        XCTAssertTrue(renewed.hasPrefix(reminder + "," + tool))
        XCTAssertTrue(renewed.contains("1970-01-02T12:00:00Z"))
        let newTurn = try rewrite(next + "," + tool + "," + user, at: 43260)
        XCTAssertTrue(newTurn.hasPrefix(renewed + "," + user))
        XCTAssertTrue(newTurn.contains("1970-01-02T12:01:00Z"))
        let other = try rewrite(user, at: 600, session: "session-b")
        XCTAssertTrue(other.contains("1970-01-02T00:10:00Z"))
        XCTAssertFalse(other.contains("1970-01-02T00:00:00Z"))
    }

    func testStringInputAndReasoningBeforeModelPreserveEscapesAndToolSchemas() throws {
        let tools = #""tools":[{"parameters":{"effort":"high"}}]"#
        let body = #"{"reasoning":{},"input":"say \"hi\"","model":"gpt-6.3-astra",\#(tools)}"#
        let result = try XCTUnwrap(proxy.applyPersistentEffort(to: body, headers: [], now: Date(timeIntervalSince1970: 0)))
        let independent = try XCTUnwrap(proxy.applyPersistentEffort(to: body, headers: [], now: Date(timeIntervalSince1970: 900)))
        XCTAssertTrue(independent.contains("1970-01-02T00:15:00Z"))
        XCTAssertFalse(independent.contains("1970-01-02T00:00:00Z"))
        XCTAssertTrue(result.hasPrefix(#"{"reasoning":{"effort":"disabled"},"input":[{"role":"user","content":"say \"hi\""},{"role":"developer""#))
        XCTAssertTrue(result.hasSuffix(tools + "}"))
        XCTAssertNotNil(JournalJSON.parse(result))
    }
}
