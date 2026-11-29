import Foundation

public enum WorkKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case derivative

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "オリジナル"
        case .derivative: return "二次創作"
        }
    }
}

public enum ArtworkMediaKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case illustration
    case manga

    public static let reservedTagNames: Set<String> = ["イラスト", "漫画"]

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .illustration: return "イラスト"
        case .manga: return "漫画"
        }
    }

    /// Tag stored inside `Artwork.tags` for full Windows/Android sync compatibility.
    public var tagName: String {
        displayName
    }
}

public enum MediaKindFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case illustration
    case manga

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "すべて"
        case .illustration: return "イラスト"
        case .manga: return "漫画"
        }
    }
}

public struct SourceLink: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var urlString: String
    public var label: String?

    public init(id: UUID = UUID(), urlString: String, label: String? = nil) {
        self.id = id
        self.urlString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = label?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var url: URL? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") {
            return URL(string: trimmed)
        }
        return URL(string: "https://" + trimmed)
    }

    public var platformName: String {
        if let label, !label.isEmpty {
            return label
        }
        guard let host = url?.host?.lowercased() else {
            return "リンク"
        }
        let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if cleanHost.contains("pixiv.net") { return "pixiv" }
        if cleanHost == "x.com" || cleanHost.contains("twitter.com") { return "X" }
        if cleanHost.contains("bsky.app") { return "Bluesky" }
        if cleanHost.contains("fanbox.cc") { return "FANBOX" }
        if cleanHost.contains("fantia.jp") { return "Fantia" }
        if cleanHost.contains("skeb.jp") { return "Skeb" }
        if cleanHost.contains("booth.pm") { return "BOOTH" }
        if cleanHost.contains("artstation.com") { return "ArtStation" }
        if cleanHost.contains("misskey") { return "Misskey" }
        if cleanHost.contains("deviantart.com") { return "DeviantArt" }
        return cleanHost
    }
}

public struct ArtworkPage: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var relativePath: String
    public var originalFileName: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var fileSizeBytes: Int64

    public init(
        id: UUID = UUID(),
        relativePath: String,
        originalFileName: String,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        fileSizeBytes: Int64 = 0
    ) {
        self.id = id
        self.relativePath = relativePath
        self.originalFileName = originalFileName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSizeBytes = fileSizeBytes
    }
}

public struct VisualAnalysis: Codable, Hashable, Sendable {
    public var labels: [String]
    public var colorTags: [String]
    public var averageBrightness: Double
    public var averageSaturation: Double
    public var featurePrintData: Data?
    public var analyzedAt: Date

    public init(
        labels: [String] = [],
        colorTags: [String] = [],
        averageBrightness: Double = 0.5,
        averageSaturation: Double = 0.5,
        featurePrintData: Data? = nil,
        analyzedAt: Date = Date()
    ) {
        self.labels = labels
        self.colorTags = colorTags
        self.averageBrightness = averageBrightness
        self.averageSaturation = averageSaturation
        self.featurePrintData = featurePrintData
        self.analyzedAt = analyzedAt
    }
}

public struct Artwork: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var artist: String
    public var workKind: WorkKind
    public var sourceSeries: String
    public var characters: [String]
    public var tags: [String]
    public var sourceLinks: [SourceLink]
    public var pages: [ArtworkPage]
    public var note: String
    public var isFavorite: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var visualAnalysis: VisualAnalysis?

    public init(
        id: UUID = UUID(),
        title: String,
        artist: String = "",
        workKind: WorkKind = .original,
        sourceSeries: String = "",
        characters: [String] = [],
        tags: [String] = [],
        sourceLinks: [SourceLink] = [],
        pages: [ArtworkPage] = [],
        note: String = "",
        isFavorite: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        visualAnalysis: VisualAnalysis? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.workKind = workKind
        self.sourceSeries = sourceSeries
        self.characters = characters
        self.tags = tags
        self.sourceLinks = sourceLinks
        self.pages = pages
        self.note = note
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.visualAnalysis = visualAnalysis
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, artist, workKind, sourceSeries, characters, tags
        case sourceLinks, pages, note, isFavorite, createdAt, updatedAt, visualAnalysis
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        workKind = try c.decodeIfPresent(WorkKind.self, forKey: .workKind) ?? .original
        sourceSeries = try c.decodeIfPresent(String.self, forKey: .sourceSeries) ?? ""
        characters = try c.decodeIfPresent([String].self, forKey: .characters) ?? []
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        sourceLinks = try c.decodeIfPresent([SourceLink].self, forKey: .sourceLinks) ?? []
        pages = try c.decodeIfPresent([ArtworkPage].self, forKey: .pages) ?? []
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        visualAnalysis = try c.decodeIfPresent(VisualAnalysis.self, forKey: .visualAnalysis)
    }

    public var coverPage: ArtworkPage? {
        pages.first
    }

    public var pageCount: Int {
        pages.count
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "無題" : trimmed
    }

    public var displayArtist: String {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "作者未設定" : trimmed
    }

    /// Derives media kind from reserved compatibility tags (`"漫画"` -> manga, otherwise illustration).
    public var mediaKind: ArtworkMediaKind {
        tags.contains("漫画") ? .manga : .illustration
    }

    /// Tags excluding reserved media-kind compatibility tags for clean macOS UI display.
    public var userVisibleTags: [String] {
        tags.filter { !ArtworkMediaKind.reservedTagNames.contains($0) }
    }

    public mutating func setMediaKind(_ kind: ArtworkMediaKind) {
        var filtered = tags.filter { !ArtworkMediaKind.reservedTagNames.contains($0) }
        filtered.append(kind.tagName)
        tags = filtered
    }
}

public enum SidebarFilter: Hashable, Sendable {
    case all
    case favorites
    case original
    case derivative
    case multiPage
    case tag(String)
    case character(String)
    case artist(String)
    case series(String)
}

public enum SearchMode: String, CaseIterable, Identifiable, Sendable {
    case text
    case ai

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .text: return "文字検索"
        case .ai: return "AI検索"
        }
    }
}

public enum SortOrder: String, CaseIterable, Identifiable, Sendable {
    case newest
    case oldest
    case titleAscending
    case artistAscending

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newest: return "新しい順"
        case .oldest: return "古い順"
        case .titleAscending: return "タイトル順"
        case .artistAscending: return "作者順"
        }
    }
}

public enum ViewerLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case verticalScroll
    case singlePage

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .verticalScroll: return "連続スクロール"
        case .singlePage: return "1ページ表示"
        }
    }
}

public struct ArtworkSearchResult: Identifiable, Hashable, Sendable {
    public var id: UUID { artwork.id }
    public var artwork: Artwork
    public var score: Double
    public var matchReasons: [String]
}

// MARK: - Cross-Platform Sync & Auth Models

public enum FolioDateCodec {
    public static func string(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    public static func date(from string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = withFractional.date(from: string) {
            return parsed
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    public static func makeSyncEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(string(from: date))
        }
        return encoder
    }

    public static func makeSyncDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            guard let date = date(from: str) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO8601 date string: \(str)"
                )
            }
            return date
        }
        return decoder
    }
}

/// Platform-independent artwork payload shared via Google Drive (`Artworks/<id>/artwork.json`).
public struct PortableArtwork: Identifiable, Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var title: String
    public var artist: String
    public var workKind: WorkKind
    public var sourceSeries: String
    public var characters: [String]
    public var tags: [String]
    public var sourceLinks: [SourceLink]
    public var pages: [ArtworkPage]
    public var note: String
    public var isFavorite: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(artwork: Artwork, schemaVersion: Int = PortableArtwork.currentSchemaVersion) {
        self.schemaVersion = schemaVersion
        self.id = artwork.id
        self.title = artwork.title
        self.artist = artwork.artist
        self.workKind = artwork.workKind
        self.sourceSeries = artwork.sourceSeries
        self.characters = artwork.characters
        self.tags = artwork.tags
        self.sourceLinks = artwork.sourceLinks
        self.pages = artwork.pages.map { page in
            var normalized = page
            normalized.relativePath = page.relativePath.replacingOccurrences(of: "\\", with: "/")
            return normalized
        }
        self.note = artwork.note
        self.isFavorite = artwork.isFavorite
        self.createdAt = artwork.createdAt
        self.updatedAt = artwork.updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        workKind = try c.decodeIfPresent(WorkKind.self, forKey: .workKind) ?? .original
        sourceSeries = try c.decodeIfPresent(String.self, forKey: .sourceSeries) ?? ""
        characters = try c.decodeIfPresent([String].self, forKey: .characters) ?? []
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        sourceLinks = try c.decodeIfPresent([SourceLink].self, forKey: .sourceLinks) ?? []
        let rawPages = try c.decodeIfPresent([ArtworkPage].self, forKey: .pages) ?? []
        pages = rawPages.map { page in
            var normalized = page
            normalized.relativePath = page.relativePath.replacingOccurrences(of: "\\", with: "/")
            return normalized
        }
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public func toArtwork(preservingVisualAnalysis visualAnalysis: VisualAnalysis? = nil) -> Artwork {
        Artwork(
            id: id,
            title: title,
            artist: artist,
            workKind: workKind,
            sourceSeries: sourceSeries,
            characters: characters,
            tags: tags,
            sourceLinks: sourceLinks,
            pages: pages,
            note: note,
            isFavorite: isFavorite,
            createdAt: createdAt,
            updatedAt: updatedAt,
            visualAnalysis: visualAnalysis
        )
    }
}

public struct SyncManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var lastDevicePlatform: String

    public init(
        schemaVersion: Int = PortableArtwork.currentSchemaVersion,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastDevicePlatform: String = "macos"
    ) {
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastDevicePlatform = lastDevicePlatform
    }
}

public struct ArtworkTombstone: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var artworkId: UUID
    public var deletedAt: Date
    public var deletedByDeviceId: String

    public init(
        schemaVersion: Int = PortableArtwork.currentSchemaVersion,
        artworkId: UUID,
        deletedAt: Date = Date(),
        deletedByDeviceId: String
    ) {
        self.schemaVersion = schemaVersion
        self.artworkId = artworkId
        self.deletedAt = deletedAt
        self.deletedByDeviceId = deletedByDeviceId
    }
}

public struct SyncedArtworkRecord: Codable, Hashable, Sendable {
    public var artworkId: UUID
    public var lastSyncedUpdatedAt: Date
    public var driveFolderId: String?
    public var driveMetadataFileId: String?
    public var coverPageId: UUID?

    public init(
        artworkId: UUID,
        lastSyncedUpdatedAt: Date,
        driveFolderId: String? = nil,
        driveMetadataFileId: String? = nil,
        coverPageId: UUID? = nil
    ) {
        self.artworkId = artworkId
        self.lastSyncedUpdatedAt = lastSyncedUpdatedAt
        self.driveFolderId = driveFolderId
        self.driveMetadataFileId = driveMetadataFileId
        self.coverPageId = coverPageId
    }
}

public struct SyncState: Codable, Equatable, Sendable {
    public var deviceId: String
    public var rootFolderId: String?
    public var artworksFolderId: String?
    public var tombstonesFolderId: String?
    public var lastSyncedAt: Date?
    public var syncedArtworks: [String: SyncedArtworkRecord]
    public var pendingDeletions: [String: Date]

    public init(
        deviceId: String = UUID().uuidString,
        rootFolderId: String? = nil,
        artworksFolderId: String? = nil,
        tombstonesFolderId: String? = nil,
        lastSyncedAt: Date? = nil,
        syncedArtworks: [String: SyncedArtworkRecord] = [:],
        pendingDeletions: [String: Date] = [:]
    ) {
        self.deviceId = deviceId
        self.rootFolderId = rootFolderId
        self.artworksFolderId = artworksFolderId
        self.tombstonesFolderId = tombstonesFolderId
        self.lastSyncedAt = lastSyncedAt
        self.syncedArtworks = syncedArtworks
        self.pendingDeletions = pendingDeletions
    }

    public func record(for artworkID: UUID) -> SyncedArtworkRecord? {
        syncedArtworks[artworkID.uuidString]
    }

    public mutating func setRecord(_ record: SyncedArtworkRecord, for artworkID: UUID) {
        syncedArtworks[artworkID.uuidString] = record
    }

    public mutating func removeRecord(for artworkID: UUID) {
        syncedArtworks.removeValue(forKey: artworkID.uuidString)
    }

    public func pendingDeletionDate(for artworkID: UUID) -> Date? {
        pendingDeletions[artworkID.uuidString]
    }

    public mutating func markPendingDeletion(artworkID: UUID, at date: Date = Date()) {
        pendingDeletions[artworkID.uuidString] = date
    }

    public mutating func clearPendingDeletion(for artworkID: UUID) {
        pendingDeletions.removeValue(forKey: artworkID.uuidString)
    }
}

public struct GoogleAuthTokens: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date
    public var tokenType: String
    public var scope: String?
    public var userEmail: String?
    public var userName: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date,
        tokenType: String = "Bearer",
        scope: String? = nil,
        userEmail: String? = nil,
        userName: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.tokenType = tokenType
        self.scope = scope
        self.userEmail = userEmail
        self.userName = userName
    }

    public var isAccessTokenExpired: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

public struct GoogleSyncConfig: Codable, Equatable, Sendable {
    public var clientID: String
    public var clientSecret: String
    public var autoSyncEnabled: Bool

    public init(
        clientID: String = "",
        clientSecret: String = "",
        autoSyncEnabled: Bool = true
    ) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        self.autoSyncEnabled = autoSyncEnabled
    }

    public var isConfigured: Bool {
        !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct SyncSummary: Equatable, Sendable {
    public var uploadedCount: Int
    public var downloadedCount: Int
    public var deletedLocallyCount: Int
    public var deletedRemotelyCount: Int
    public var skippedCount: Int
    public var completedAt: Date

    public init(
        uploadedCount: Int = 0,
        downloadedCount: Int = 0,
        deletedLocallyCount: Int = 0,
        deletedRemotelyCount: Int = 0,
        skippedCount: Int = 0,
        completedAt: Date = Date()
    ) {
        self.uploadedCount = uploadedCount
        self.downloadedCount = downloadedCount
        self.deletedLocallyCount = deletedLocallyCount
        self.deletedRemotelyCount = deletedRemotelyCount
        self.skippedCount = skippedCount
        self.completedAt = completedAt
    }

    public var summaryText: String {
        var parts: [String] = []
        if uploadedCount > 0 { parts.append("アップロード \(uploadedCount)件") }
        if downloadedCount > 0 { parts.append("ダウンロード \(downloadedCount)件") }
        if deletedLocallyCount > 0 { parts.append("ローカル削除 \(deletedLocallyCount)件") }
        if deletedRemotelyCount > 0 { parts.append("Drive削除 \(deletedRemotelyCount)件") }
        if parts.isEmpty {
            return "変更はありませんでした（最新です）"
        }
        return parts.joined(separator: " / ")
    }
}

public enum SyncStatus: Equatable, Sendable {
    case idle
    case authenticating
    case syncing(String)
    case succeeded(SyncSummary)
    case error(String)
}
