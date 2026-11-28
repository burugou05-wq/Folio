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
