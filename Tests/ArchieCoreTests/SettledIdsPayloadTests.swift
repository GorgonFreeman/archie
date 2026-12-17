import XCTest
@testable import ArchieCore

final class SettledIdsPayloadTests: XCTestCase {
    func testLegacyPayloadCountsAsFinished() throws {
        let json = Data(#"{"assetIds":["a","b"]}"#.utf8)
        let body = try MessageCodec.decode(SettledIdsPayload.self, from: json)
        XCTAssertEqual(body.assetIds, ["a", "b"])
        XCTAssertTrue(body.finished)
    }

    func testStreamingChunkRoundTrip() throws {
        let payload = SettledIdsPayload(assetIds: ["x"], finished: false)
        let data = try MessageCodec.encode(payload)
        let body = try MessageCodec.decode(SettledIdsPayload.self, from: data)
        XCTAssertEqual(body.assetIds, ["x"])
        XCTAssertFalse(body.finished)
    }
}
