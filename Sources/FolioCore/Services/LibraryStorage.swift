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
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([Artwork].self, from: data)
    }

    public func saveArtworks(_ artworks: [Artwork]) throws {
        try ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(artworks)
        try data.write(to: metadataURL, options: [.atomic])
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
