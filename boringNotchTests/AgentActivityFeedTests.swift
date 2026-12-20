//
//  AgentActivityFeedTests.swift
//  boringNotchTests
//
//  The activity feed reads files that any local process can write, so the
//  parser must reject anything unexpected rather than show it.
//

import XCTest
@testable import boringNotch

final class AgentActivityFeedTests: XCTestCase {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var nowISO: String { ISO8601DateFormatter().string(from: now) }

    // MARK: - Parsing

    func testParsesActivityWithISODate() {
        let item = AgentActivityFeed.parseItem(
            data(#"{"v":1,"source":"claude-code","project":"my-app","state":"waiting","updatedAt":"\#(nowISO)"}"#),
            id: "claude-code-1"
        )
        guard case .activity(let activity) = item else { return XCTFail("expected activity") }
        XCTAssertEqual(activity.project, "my-app")
        XCTAssertEqual(activity.state, .waiting)
        XCTAssertEqual(activity.updatedAt, now)
        XCTAssertEqual(activity.sourceDisplayName, "Claude")
    }

    func testParsesEpochAndFractionalDates() {
        let epoch = AgentActivityFeed.parseItem(
            data(#"{"source":"codex","project":"p","state":"done","updatedAt":1800000000}"#), id: "a")
        let fractional = AgentActivityFeed.parseItem(
            data(#"{"source":"codex","project":"p","state":"done","updatedAt":"2027-01-15T08:00:00.250Z"}"#), id: "b")
        XCTAssertNotNil(epoch)
        XCTAssertNotNil(fractional)
    }

    func testRejectsUnknownSchemaStateAndMissingFields() {
        let rejected = [
            #"{"v":2,"source":"x","project":"p","state":"done","updatedAt":1800000000}"#,
            #"{"source":"x","project":"p","state":"sleeping","updatedAt":1800000000}"#,
            #"{"source":"x","project":"p","state":"done"}"#,
            #"{"source":"","project":"p","state":"done","updatedAt":1800000000}"#,
            #"{"kind":"weather","source":"x","updatedAt":1800000000}"#,
            #"not json"#,
        ]
        for json in rejected {
            XCTAssertNil(AgentActivityFeed.parseItem(data(json), id: "x"), json)
        }
    }

    func testSanitizesControlCharactersAndLength() {
        let long = String(repeating: "a", count: 200)
        let item = AgentActivityFeed.parseItem(
            data(#"{"source":"codex","project":"bad\u0007\nname\#(long)","state":"done","updatedAt":1800000000}"#),
            id: "x"
        )
        guard case .activity(let activity) = item else { return XCTFail("expected activity") }
        XCTAssertFalse(activity.project.contains("\n"))
        XCTAssertFalse(activity.project.unicodeScalars.contains { $0.properties.generalCategory == .control })
        XCTAssertLessThanOrEqual(activity.project.count, AgentActivityFeed.maximumProjectLength)
    }

    func testQuotaIsClampedAndKeepsReset() {
        let item = AgentActivityFeed.parseItem(
            data(#"{"kind":"quota","source":"claude","label":"Weekly","usedPercent":140,"resetsAt":1800003600,"updatedAt":1800000000}"#),
            id: "limits-claude-weekly"
        )
        guard case .quota(let quota) = item else { return XCTFail("expected quota") }
        XCTAssertEqual(quota.usedPercent, 100)
        XCTAssertEqual(quota.resetsAt, now.addingTimeInterval(3600))
    }

    func testApprovalNeedsSafeIdentifierAndExpiry() {
        let json = #"{"kind":"approval","source":"claude-code","project":"p","summary":"Bash: ls","expiresAt":1800000045,"updatedAt":1800000000}"#
        XCTAssertNotNil(AgentActivityFeed.parseItem(data(json), id: "claude-code-approval-1"))
        XCTAssertNil(AgentActivityFeed.parseItem(data(json), id: "../escape"))
        XCTAssertNil(AgentActivityFeed.parseItem(data(json), id: ".hidden"))
        XCTAssertNil(AgentActivityFeed.parseItem(
            data(#"{"kind":"approval","source":"claude-code","project":"p","summary":"Bash: ls","updatedAt":1800000000}"#),
            id: "no-expiry"))
    }

    func testSafeIdentifier() {
        XCTAssertTrue(AgentActivityFeed.isSafeIdentifier("codex-t9_a.b"))
        XCTAssertFalse(AgentActivityFeed.isSafeIdentifier(""))
        XCTAssertFalse(AgentActivityFeed.isSafeIdentifier("a/b"))
        XCTAssertFalse(AgentActivityFeed.isSafeIdentifier("a b"))
        XCTAssertFalse(AgentActivityFeed.isSafeIdentifier(String(repeating: "a", count: 129)))
    }

    // MARK: - Selection

    private func activity(_ id: String, _ state: AgentActivityState, ago seconds: TimeInterval) -> AgentActivity {
        AgentActivity(id: id, source: "codex", project: id, state: state, updatedAt: now.addingTimeInterval(-seconds))
    }

    func testAttentionPutsWaitingFirstAndDropsExpiredAndRunning() {
        let list = AgentActivityFeed.attentionActivities(from: [
            activity("done-new", .done, ago: 5),
            activity("waiting-old", .waiting, ago: 600),
            activity("done-expired", .done, ago: 200),
            activity("running", .running, ago: 1),
            activity("waiting-expired", .waiting, ago: 3 * 60 * 60),
        ], now: now)
        XCTAssertEqual(list.map(\.id), ["waiting-old", "done-new"])
    }

    func testQuotasAndApprovalsFiltering() {
        let items: [FeedItem] = [
            .quota(QuotaReading(id: "a", source: "codex", label: "Weekly", usedPercent: 40, resetsAt: nil, updatedAt: now)),
            .quota(QuotaReading(id: "b", source: "claude", label: "Weekly", usedPercent: 90, resetsAt: nil, updatedAt: now)),
            .quota(QuotaReading(id: "stale", source: "claude", label: "Old", usedPercent: 99, resetsAt: nil, updatedAt: now.addingTimeInterval(-2 * 86_400))),
            .approval(ApprovalRequest(id: "late", source: "c", project: "p", summary: "s", expiresAt: now.addingTimeInterval(30), updatedAt: now)),
            .approval(ApprovalRequest(id: "early", source: "c", project: "p", summary: "s", expiresAt: now.addingTimeInterval(30), updatedAt: now.addingTimeInterval(-10))),
            .approval(ApprovalRequest(id: "expired", source: "c", project: "p", summary: "s", expiresAt: now.addingTimeInterval(-1), updatedAt: now)),
        ]
        XCTAssertEqual(AgentActivityFeed.currentQuotas(from: items, now: now).map(\.id), ["b", "a"])
        XCTAssertEqual(AgentActivityFeed.pendingApprovals(from: items, now: now).map(\.id), ["early", "late"])
    }

    // MARK: - Reading the folder

    func testReadItemsSkipsSymlinksHiddenLargeAndOtherFiles() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentActivityFeedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let valid = #"{"source":"codex","project":"p","state":"done","updatedAt":1800000000}"#
        try data(valid).write(to: folder.appendingPathComponent("good.json"))
        try data(valid).write(to: folder.appendingPathComponent(".hidden.json"))
        try data(valid).write(to: folder.appendingPathComponent("notes.txt"))
        try data(valid).write(to: folder.appendingPathComponent("x.decision"))
        try Data(repeating: 0x20, count: AgentActivityFeed.maximumFileSize + 1)
            .write(to: folder.appendingPathComponent("big.json"))

        let outside = folder.appendingPathComponent("outside.data")
        try data(valid).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link.json"), withDestinationURL: outside)

        let items = AgentActivityFeed.readItems(in: folder)
        XCTAssertEqual(items.count, 1)
        guard case .activity(let activity) = items.first else { return XCTFail("expected activity") }
        XCTAssertEqual(activity.id, "good")
    }
}
