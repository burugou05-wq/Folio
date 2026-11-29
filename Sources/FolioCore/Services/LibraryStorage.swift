import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct LibraryStorage: Sendable {
    public let rootURL: URL

    public init(rootURL: URL? = nil) {
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.rootURL = appSupport.appendingPathComponent("Folio", isDirectory: true)
        }
    }

    public var metadataURL: URL {
        rootURL.appendingPathComponent("library.json", isDirectory: false)
    }

    public var visionCacheURL: URL {
        rootURL.appendingPathComponent("vision-cache.json", isDirectory: false)
    }

    public var visionDatabaseURL: URL {
        rootURL.appendingPathComponent("vision-cache.sqlite", isDirectory: false)
    }

    private var cacheStore: SqliteCacheStore {
        SqliteCacheStore(dbPath: visionDatabaseURL.path)
    }

    public var syncStateURL: URL {
        rootURL.appendingPathComponent("sync-state.json", isDirectory: false)
    }

    public var authTokensURL: URL {
        rootURL.appendingPathComponent("auth-tokens.json", isDirectory: false)
    }

    public var syncConfigURL: URL {
        rootURL.appendingPathComponent("sync-config.json", isDirectory: false)
    }

    public var pixivSessionURL: URL {
        rootURL.appendingPathComponent("pixiv-session.json", isDirectory: false)
    }

    public var artworksDirectoryURL: URL {
        rootURL.appendingPathComponent("Artworks", isDirectory: true)
    }

    public func ensureDirectories() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: rootURL.path) {
            try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: artworksDirectoryURL.path) {
            try fm.createDirectory(at: artworksDirectoryURL, withIntermediateDirectories: true)
        }
    }

    public func loadArtworks() throws -> [Artwork] {
        try ensureDirectories()
        let fm = FileManager.default
        guard fm.fileExists(atPath: metadataURL.path) else {
            return []
        }
        let data = try Data(contentsOf: metadataURL)
        let decoder = FolioDateCodec.makeSyncDecoder()
        var artworks = try decoder.decode([Artwork].self, from: data)
        var sqliteCache = (try? cacheStore.loadAllVisualAnalyses()) ?? [:]
        var migratedToSqlite = false

        // One-time migration from legacy vision-cache.json if entries aren't in SQLite yet
        let legacyJSONCache = loadVisionCache()
        if !legacyJSONCache.isEmpty {
            for (rawKey, analysis) in legacyJSONCache {
                let normalizedKey = rawKey.uppercased()
                if sqliteCache[normalizedKey] == nil {
                    sqliteCache[normalizedKey] = analysis
                    migratedToSqlite = true
                }
            }
        }

        var migratedLegacyVisualAnalysis = false
        for idx in artworks.indices {
            let key = artworks[idx].id.uuidString.uppercased()
            if let embedded = artworks[idx].visualAnalysis {
                if sqliteCache[key] == nil {
                    sqliteCache[key] = embedded
                    migratedToSqlite = true
                }
                migratedLegacyVisualAnalysis = true
            } else if let cached = sqliteCache[key] {
                artworks[idx].visualAnalysis = cached
            }
        }

        if migratedToSqlite {
            try? cacheStore.syncVisualAnalyses(for: artworks)
        }
        if migratedLegacyVisualAnalysis {
            try? saveMetadataOnly(artworks)
        }

        return artworks
    }

    public func saveArtworks(_ artworks: [Artwork]) throws {
        try ensureDirectories()
        try saveMetadataOnly(artworks)
        try cacheStore.syncVisualAnalyses(for: artworks)
    }

    public func saveVisualAnalysis(_ analysis: VisualAnalysis, for artworkID: UUID) throws {
        try ensureDirectories()
        try cacheStore.upsertVisualAnalysis(artworkID: artworkID, analysis: analysis)
    }

    public func removeVisualAnalysis(for artworkID: UUID) {
        try? cacheStore.removeVisualAnalysis(artworkID: artworkID)
    }

    private func saveMetadataOnly(_ artworks: [Artwork]) throws {
        let stripped = artworks.map { artwork -> Artwork in
            var copy = artwork
            copy.visualAnalysis = nil
            return copy
        }
        let encoder = FolioDateCodec.makeSyncEncoder()
        let data = try encoder.encode(stripped)
        try data.write(to: metadataURL, options: [.atomic])
    }

    public func loadVisionCache() -> [String: VisualAnalysis] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: visionCacheURL.path),
              let data = try? Data(contentsOf: visionCacheURL) else {
            return [:]
        }
        let decoder = FolioDateCodec.makeSyncDecoder()
        return (try? decoder.decode([String: VisualAnalysis].self, from: data)) ?? [:]
    }

    public func saveVisionCache(_ cache: [String: VisualAnalysis]) throws {
        try ensureDirectories()
        let encoder = FolioDateCodec.makeSyncEncoder()
        let data = try encoder.encode(cache)
        try data.write(to: visionCacheURL, options: [.atomic])
    }

    public func loadSyncState() -> SyncState {
        let fm = FileManager.default
        guard fm.fileExists(atPath: syncStateURL.path),
              let data = try? Data(contentsOf: syncStateURL) else {
            return SyncState()
        }
        let decoder = FolioDateCodec.makeSyncDecoder()
        return (try? decoder.decode(SyncState.self, from: data)) ?? SyncState()
    }

    public func saveSyncState(_ state: SyncState) throws {
        try ensureDirectories()
        let encoder = FolioDateCodec.makeSyncEncoder()
        let data = try encoder.encode(state)
        try data.write(to: syncStateURL, options: [.atomic])
    }

    public func loadAuthTokens() -> GoogleAuthTokens? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: authTokensURL.path),
              let data = try? Data(contentsOf: authTokensURL) else {
            return nil
        }
        let decoder = FolioDateCodec.makeSyncDecoder()
        return try? decoder.decode(GoogleAuthTokens.self, from: data)
    }

    public func saveAuthTokens(_ tokens: GoogleAuthTokens) throws {
        try ensureDirectories()
        let encoder = FolioDateCodec.makeSyncEncoder()
        let data = try encoder.encode(tokens)
        try data.write(to: authTokensURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: authTokensURL.path)
    }

    public func clearAuthTokens() {
        try? FileManager.default.removeItem(at: authTokensURL)
    }

    public func loadPixivSession() -> PixivSession? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pixivSessionURL.path),
              let data = try? Data(contentsOf: pixivSessionURL) else {
            return nil
        }
        let decoder = FolioDateCodec.makeSyncDecoder()
        return try? decoder.decode(PixivSession.self, from: data)
    }

    public func savePixivSession(_ session: PixivSession) throws {
        try ensureDirectories()
        let encoder = FolioDateCodec.makeSyncEncoder()
        let data = try encoder.encode(session)
        try data.write(to: pixivSessionURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pixivSessionURL.path)
    }

    public func clearPixivSession() {
        try? FileManager.default.removeItem(at: pixivSessionURL)
    }

    public static func bundledDefaultSyncConfig() -> GoogleSyncConfig {
        let envID = ProcessInfo.processInfo.environment["FOLIO_GOOGLE_CLIENT_ID"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envSecret = ProcessInfo.processInfo.environment["FOLIO_GOOGLE_CLIENT_SECRET"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !envID.isEmpty {
            return GoogleSyncConfig(clientID: envID, clientSecret: envSecret, autoSyncEnabled: true)
        }

        let plistID = (Bundle.main.infoDictionary?["FolioGoogleClientID"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let plistSecret = (Bundle.main.infoDictionary?["FolioGoogleClientSecret"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return GoogleSyncConfig(clientID: plistID, clientSecret: plistSecret, autoSyncEnabled: true)
    }

    public func loadSyncConfig() -> GoogleSyncConfig {
        let defaults = Self.bundledDefaultSyncConfig()
        let fm = FileManager.default
        if fm.fileExists(atPath: syncConfigURL.path),
           let data = try? Data(contentsOf: syncConfigURL) {
            let decoder = FolioDateCodec.makeSyncDecoder()
            if let decoded = try? decoder.decode(GoogleSyncConfig.self, from: data) {
                if !decoded.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return decoded
                }
                return GoogleSyncConfig(
                    clientID: defaults.clientID,
                    clientSecret: defaults.clientSecret,
                    autoSyncEnabled: decoded.autoSyncEnabled
                )
            }
        }
        return defaults
    }

    public func saveSyncConfig(_ config: GoogleSyncConfig) throws {
        try ensureDirectories()
        let encoder = FolioDateCodec.makeSyncEncoder()
        let data = try encoder.encode(config)
        try data.write(to: syncConfigURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: syncConfigURL.path)
    }

    @discardableResult
    public func writeSyncedPageData(_ data: Data, artworkID: UUID, page: ArtworkPage) throws -> URL {
        try ensureDirectories()
        let fm = FileManager.default
        let artworkDir = artworksDirectoryURL.appendingPathComponent(artworkID.uuidString, isDirectory: true)
        if !fm.fileExists(atPath: artworkDir.path) {
            try fm.createDirectory(at: artworkDir, withIntermediateDirectories: true)
        }
        let rawName = URL(fileURLWithPath: page.relativePath.replacingOccurrences(of: "\\", with: "/")).lastPathComponent
        let ext = URL(fileURLWithPath: rawName).pathExtension
        let safeFileName = rawName.isEmpty
            ? "\(page.id.uuidString).\(ext.isEmpty ? "png" : ext.lowercased())"
            : rawName
        let destinationURL = artworkDir.appendingPathComponent(safeFileName, isDirectory: false)
        try data.write(to: destinationURL, options: [.atomic])
        return destinationURL
    }

    public func fileURL(for page: ArtworkPage) -> URL {
        rootURL.appendingPathComponent(page.relativePath, isDirectory: false)
    }

    public func importImageFile(from sourceURL: URL, artworkID: UUID) throws -> ArtworkPage {
        try ensureDirectories()
        let fm = FileManager.default
        let artworkDir = artworksDirectoryURL.appendingPathComponent(artworkID.uuidString, isDirectory: true)
        if !fm.fileExists(atPath: artworkDir.path) {
            try fm.createDirectory(at: artworkDir, withIntermediateDirectories: true)
        }

        let pageID = UUID()
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let fileName = "\(pageID.uuidString).\(ext)"
        let destinationURL = artworkDir.appendingPathComponent(fileName, isDirectory: false)

        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.copyItem(at: sourceURL, to: destinationURL)

        let dimensions = readPixelDimensions(at: destinationURL)
        let fileSize = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let relativePath = "Artworks/\(artworkID.uuidString)/\(fileName)"

        return ArtworkPage(
            id: pageID,
            relativePath: relativePath,
            originalFileName: sourceURL.lastPathComponent,
            pixelWidth: dimensions.width,
            pixelHeight: dimensions.height,
            fileSizeBytes: fileSize
        )
    }

    public func removePageFile(_ page: ArtworkPage) {
        let url = fileURL(for: page)
        try? FileManager.default.removeItem(at: url)
    }

    public func removeArtworkDirectory(artworkID: UUID) {
        let dir = artworksDirectoryURL.appendingPathComponent(artworkID.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    public static func isSupportedImageURL(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
            return type.conforms(to: .image)
        }
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "gif", "heic", "heif", "tiff", "tif", "bmp"].contains(ext)
    }

    private func readPixelDimensions(at url: URL) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        let rawWidth = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let rawHeight = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        // Orientations 5..8 swap width and height
        if orientation >= 5 && orientation <= 8 {
            return (rawHeight, rawWidth)
        }
        return (rawWidth, rawHeight)
    }
}
