import Foundation

public enum FrameType: UInt8, Sendable {
    case hello = 1
    case assetBegin = 2
    case chunk = 3
    case resourceEnd = 4
    case receipt = 5
    case fail = 6
    case sessionEnd = 7
    case assetSettle = 8
    case assetSettled = 9
    /// Phone → Mac: start streaming archive verification.
    case archiveIndex = 10
    /// Mac → Phone: final ack after progress stream (`ArchiveIndexPayload`, assetIds usually empty).
    case archiveIndexResult = 11
    /// Mac → Phone: `ArchiveIndexProgressPayload` (deltas while verifying).
    case archiveIndexProgress = 12
    /// Phone → Mac: request protected assetIds already verified in the archive.
    case protectedSeenFetch = 13
    /// Mac → Phone: `ProtectedSeenPayload`.
    case protectedSeenResult = 14
    /// Phone → Mac: mark one protected asset as verified (`ProtectedSeenMarkPayload`); Mac acks with result.
    case protectedSeenMark = 15
    /// Phone → Mac: liveness probe (empty payload).
    case ping = 16
    /// Mac → Phone: liveness ack (empty payload).
    case pong = 17
    /// Phone → Mac: request settled assetIds present in the archive (fast, no SHA verify).
    case settledIdsFetch = 18
    /// Mac → Phone: `SettledIdsPayload` (may stream; last frame has `finished` true).
    case settledIdsResult = 19
    /// Phone → Mac: start pushing a library inventory (`LibraryInventoryBeginPayload`).
    case libraryInventoryBegin = 20
    /// Phone → Mac: chunk of assetIds (`SettledIdsPayload`).
    case libraryInventoryChunk = 21
    /// Phone → Mac: inventory stream finished (empty payload).
    case libraryInventoryEnd = 22
    /// Mac → Phone: inventory saved (`LibraryInventoryAckPayload`).
    case libraryInventoryAck = 23
    /// Phone → Mac: request recent-window assetIds (protect last 30 days).
    case recentSeenFetch = 24
    /// Mac → Phone: `RecentSeenPayload`.
    case recentSeenResult = 25
    /// Phone → Mac: mark one recent-protected asset (`RecentSeenMarkPayload`).
    case recentSeenMark = 26
    /// Phone → Mac: drop one id after delete (`RecentSeenMarkPayload` assetId only).
    case recentSeenRemove = 27
}

public struct HelloPayload: Codable, Sendable {
    public var role: String
    public var pin: String?
    public var deviceName: String?

    public init(role: String, pin: String? = nil, deviceName: String? = nil) {
        self.role = role
        self.pin = pin
        self.deviceName = deviceName
    }
}

public struct AssetBeginPayload: Codable, Sendable {
    public var assetId: String
    public var resourceType: String
    public var originalFilename: String
    public var creationDate: Date?
    public var size: Int64
    public var declaredSha256: String
    public var isSidecar: Bool

    public init(
        assetId: String,
        resourceType: String,
        originalFilename: String,
        creationDate: Date?,
        size: Int64,
        declaredSha256: String,
        isSidecar: Bool = false
    ) {
        self.assetId = assetId
        self.resourceType = resourceType
        self.originalFilename = originalFilename
        self.creationDate = creationDate
        self.size = size
        self.declaredSha256 = declaredSha256
        self.isSidecar = isSidecar
    }
}

public struct ResourceEndPayload: Codable, Sendable {
    public var sha256: String
    public var size: Int64

    public init(sha256: String, size: Int64) {
        self.sha256 = sha256
        self.size = size
    }
}

public struct ReceiptPayload: Codable, Sendable {
    public var sha256: String
    public var size: Int64
    public var relativePath: String

    public init(sha256: String, size: Int64, relativePath: String) {
        self.sha256 = sha256
        self.size = size
        self.relativePath = relativePath
    }
}

public struct FailPayload: Codable, Sendable {
    public var reason: String

    public init(reason: String) {
        self.reason = reason
    }
}

public struct AssetSettlePayload: Codable, Sendable {
    public var assetId: String

    public init(assetId: String) {
        self.assetId = assetId
    }
}

public struct PathMapping: Codable, Sendable {
    public var from: String
    public var to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }
}

public struct AssetSettledPayload: Codable, Sendable {
    public var assetId: String
    public var paths: [PathMapping]

    public init(assetId: String, paths: [PathMapping]) {
        self.assetId = assetId
        self.paths = paths
    }
}

public struct ArchiveIndexPayload: Codable, Sendable {
    /// Legacy/final field — prefer progress deltas; may be empty when streaming.
    public var assetIds: [String]
    public var incompleteCount: Int

    public init(assetIds: [String], incompleteCount: Int = 0) {
        self.assetIds = assetIds
        self.incompleteCount = incompleteCount
    }
}

public struct ArchiveIndexProgressPayload: Codable, Sendable {
    public var scanned: Int
    public var total: Int
    public var incompleteCount: Int
    /// Newly verified-complete assetIds since last progress frame.
    public var completeAssetIds: [String]
    public var finished: Bool

    public init(
        scanned: Int,
        total: Int,
        incompleteCount: Int,
        completeAssetIds: [String],
        finished: Bool
    ) {
        self.scanned = scanned
        self.total = total
        self.incompleteCount = incompleteCount
        self.completeAssetIds = completeAssetIds
        self.finished = finished
    }
}

public struct ProtectedSeenPayload: Codable, Sendable {
    public var assetIds: [String]

    public init(assetIds: [String]) {
        self.assetIds = assetIds
    }
}

public struct ProtectedSeenMarkPayload: Codable, Sendable {
    public var assetId: String

    public init(assetId: String) {
        self.assetId = assetId
    }
}

public struct SettledIdsPayload: Codable, Sendable {
    public var assetIds: [String]
    /// Stream terminator for settled-id fetch. Omitted/legacy payloads count as finished.
    public var finished: Bool

    public init(assetIds: [String], finished: Bool = true) {
        self.assetIds = assetIds
        self.finished = finished
    }

    enum CodingKeys: String, CodingKey {
        case assetIds
        case finished
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assetIds = try c.decode([String].self, forKey: .assetIds)
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished) ?? true
    }
}

public struct LibraryInventoryBeginPayload: Codable, Sendable {
    public var deviceName: String
    public var total: Int
    /// Optional label: `baseline`, `pre-import`, `post-import`, `manual`, …
    public var label: String

    public init(deviceName: String, total: Int, label: String = "manual") {
        self.deviceName = deviceName
        self.total = total
        self.label = label
    }
}

public struct LibraryInventoryAckPayload: Codable, Sendable {
    public var assetCount: Int
    public var path: String

    public init(assetCount: Int, path: String) {
        self.assetCount = assetCount
        self.path = path
    }
}

public struct RecentSeenEntry: Codable, Sendable, Hashable {
    public var assetId: String
    public var creationDate: Date?

    public init(assetId: String, creationDate: Date? = nil) {
        self.assetId = assetId
        self.creationDate = creationDate
    }
}

public struct RecentSeenPayload: Codable, Sendable {
    public var entries: [RecentSeenEntry]

    public init(entries: [RecentSeenEntry]) {
        self.entries = entries
    }
}

public struct RecentSeenMarkPayload: Codable, Sendable {
    public var assetId: String
    public var creationDate: Date?

    public init(assetId: String, creationDate: Date? = nil) {
        self.assetId = assetId
        self.creationDate = creationDate
    }
}

public enum MessageCodec {
    public static let jsonDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public static let jsonEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try jsonEncoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try jsonDecoder.decode(type, from: data)
    }
}
