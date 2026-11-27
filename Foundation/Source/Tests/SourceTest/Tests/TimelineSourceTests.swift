import Foundation
@testable import Source
import Storage
import XCTest

final class TimelineSourceTests: XCTestCase {
    private typealias Row = TimelineSource.Viewport.Row

    func testViewportKeepsDuplicateReplyInItsOriginalNodeAfterPrepend() {
        let original = Row(noteId: "reply", kind: "reply", occurrence: 0, nodeId: "root", nodePresentationID: UUID())
        let prepended = Row(noteId: "reply", kind: "reply", occurrence: 0, nodeId: "root", nodePresentationID: UUID())
        XCTAssertEqual(original.index(in: [original]), 0)
        XCTAssertEqual(original.index(in: [prepended, nil, original]), 2)
    }

    func testViewportRecoversRebuiltNodeOnlyWhenMatchIsUnique() {
        let original = Row(noteId: "reply", kind: "reply", occurrence: 1, nodeId: "root", nodePresentationID: UUID())
        let rebuiltID = UUID()
        let first = Row(noteId: "reply", kind: "reply", occurrence: 0, nodeId: "root", nodePresentationID: rebuiltID)
        let rebuilt = Row(noteId: "reply", kind: "reply", occurrence: 1, nodeId: "root", nodePresentationID: rebuiltID)
        let duplicate = Row(noteId: "reply", kind: "reply", occurrence: 1, nodeId: "root", nodePresentationID: UUID())
        XCTAssertEqual(original.index(in: [first, nil, rebuilt]), 2)
        XCTAssertNil(original.index(in: [first, nil, rebuilt, duplicate]))
        XCTAssertNil(original.index(in: [first]))
    }

    func testLegacyViewportUsesFeedWideOccurrenceAcrossNodes() {
        let first = Row(noteId: "reply", kind: "reply", occurrence: 0, nodeId: "first", nodePresentationID: UUID())
        let second = Row(noteId: "reply", kind: "reply", occurrence: 0, nodeId: "second", nodePresentationID: UUID())
        let legacy = Row(noteId: "reply", kind: "reply", occurrence: 1)
        XCTAssertEqual(legacy.index(in: [first, nil, second]), 2)
    }

    func testTimelineAvailabilityHonorsExplicitServerFlagsInTabOrder() {
        typealias Endpoint = TimelineSource.Endpoint
        XCTAssertEqual(Endpoint.available(using: [:]), [.home, .local, .hybrid, .global])
        XCTAssertEqual(Endpoint.available(using: [.globalTimeLine: false]), [.home, .local, .hybrid])
        XCTAssertEqual(Endpoint.available(using: [.localTimeLine: false]), [.home, .global])
        XCTAssertEqual(Endpoint.available(using: [.localTimeLine: false, .globalTimeLine: false]), [.home])
    }

    func testEndpointCachesStartEmptyAndDoNotModifyLegacyTimeline() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacyFile = root.appendingPathComponent("properties.list")
        let encoder = JSONEncoder()
        let legacy: [Properties.Key: Data] = [
            .timelineEndpoint: try encoder.encode(TimelineSource.Endpoint.hybrid),
            .timelineIR: try encoder.encode(Set(["legacy-note"])),
            .focus: try encoder.encode("legacy-note"),
        ]
        let legacyBytes = try encoder.encode(legacy)
        try legacyBytes.write(to: legacyFile)

        let cache = TimelineSource.makeCacheStorage(in: root)
        for endpoint in TimelineSource.Endpoint.allCases {
            XCTAssertEqual(cache.readProperty(fromKey: endpoint.cacheKey, defaultValue: Set<String>()), [])
            XCTAssertNil(cache.readProperty(fromKey: endpoint.focusKey, defaultValue: String?.none))
        }
        let hybrid = TimelineSource.Endpoint.hybrid
        let newValues: [Properties.Key: Data] = [
            hybrid.cacheKey: try encoder.encode(Set(["new-hybrid-note"])),
            hybrid.focusKey: try encoder.encode("new-hybrid-note"),
        ]
        try encoder.encode(newValues).write(to: root.appendingPathComponent("timeline.properties.list"))
        let reloaded = TimelineSource.makeCacheStorage(in: root)
        XCTAssertEqual(reloaded.readProperty(fromKey: hybrid.cacheKey, defaultValue: Set<String>()), ["new-hybrid-note"])
        XCTAssertEqual(reloaded.readProperty(fromKey: hybrid.focusKey, defaultValue: String?.none), "new-hybrid-note")
        XCTAssertEqual(reloaded.readProperty(fromKey: TimelineSource.Endpoint.home.cacheKey, defaultValue: Set<String>()), [])
        XCTAssertEqual(try Data(contentsOf: legacyFile), legacyBytes)
    }
}
