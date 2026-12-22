import Foundation

public struct CaptureSessionManifest: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date
    public var isSaved: Bool
    public var records: [TrafficRecord]

    public init(
        id: UUID = UUID(),
        name: String = "临时会话",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isSaved: Bool = false,
        records: [TrafficRecord] = []
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isSaved = isSaved
        self.records = records
    }
}

public actor SessionStore {
    private let temporaryRoot: URL
    private let savedRoot: URL

    public init(temporaryRoot: URL? = nil, savedRoot: URL? = nil) {
        let fileManager = FileManager.default
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser

        self.temporaryRoot = temporaryRoot
            ?? caches.appendingPathComponent("com.ovo.app/Sessions", isDirectory: true)
        self.savedRoot = savedRoot
            ?? support.appendingPathComponent("com.ovo.app/Sessions", isDirectory: true)
    }

    public func discardUnsavedSessions() throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: temporaryRoot.path) {
            try manager.removeItem(at: temporaryRoot)
        }
        try manager.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    public func writeTemporary(_ session: CaptureSessionManifest) throws {
        var value = session
        value.updatedAt = Date()
        value.isSaved = false
        try write(value, to: temporaryURL(id: value.id))
    }

    @discardableResult
    public func save(_ session: CaptureSessionManifest, named name: String) throws -> CaptureSessionManifest {
        var value = session
        value.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "已保存会话" : name
        value.updatedAt = Date()
        value.isSaved = true
        try write(value, to: savedURL(id: value.id))

        let temporary = temporaryURL(id: value.id)
        if FileManager.default.fileExists(atPath: temporary.path) {
            try FileManager.default.removeItem(at: temporary)
        }
        return value
    }

    public func savedSessions() throws -> [CaptureSessionManifest] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: savedRoot.path) else { return [] }
        return try manager.contentsOfDirectory(
            at: savedRoot,
            includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension == "json" }
        .compactMap { try? read(from: $0) }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func deleteSavedSession(id: UUID) throws {
        let url = savedURL(id: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func write(_ session: CaptureSessionManifest, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(session).write(to: url, options: .atomic)
    }

    private func read(from url: URL) throws -> CaptureSessionManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CaptureSessionManifest.self, from: Data(contentsOf: url))
    }

    private func temporaryURL(id: UUID) -> URL {
        temporaryRoot.appendingPathComponent("\(id.uuidString).json")
    }

    private func savedURL(id: UUID) -> URL {
        savedRoot.appendingPathComponent("\(id.uuidString).json")
    }
}
