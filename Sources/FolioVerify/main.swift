import CoreGraphics
import FolioCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw NSError(domain: "FolioVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

func makeTempDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("FolioVerify-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func createTestPNG(at url: URL, r: CGFloat, g: CGFloat, b: CGFloat, width: Int = 64, height: Int = 64) throws {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "FolioVerify", code: 2)
    }
    ctx.setFillColor(red: r, green: g, blue: b, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let cgImage = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "FolioVerify", code: 3)
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    CGImageDestinationFinalize(dest)
}

@main
struct FolioVerifyMain {
    static func main() async throws {
        // 1. SourceLink platform recognition
        let pixiv = SourceLink(urlString: "https://www.pixiv.net/artworks/12345678")
        let xLink = SourceLink(urlString: "https://x.com/artist/status/999")
        let booth = SourceLink(urlString: "booth.pm/ja/items/100")
        try check(pixiv.platformName == "pixiv", "Expected pixiv platform")
        try check(xLink.platformName == "X", "Expected X platform")
        try check(booth.platformName == "BOOTH", "Expected BOOTH platform")
        try check(booth.url?.scheme == "https", "Expected https scheme fallback")
        print("[PASS] SourceLink platform detection")

        // 2. Multi-page artwork lifecycle & persistence
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let imgDir = root.appendingPathComponent("Input", isDirectory: true)
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
        let img1 = imgDir.appendingPathComponent("p1.png")
        let img2 = imgDir.appendingPathComponent("p2.png")
        try createTestPNG(at: img1, r: 0.1, g: 0.3, b: 0.9, width: 120, height: 160)
        try createTestPNG(at: img2, r: 0.9, g: 0.2, b: 0.2, width: 200, height: 100)

        let storage = LibraryStorage(rootURL: root.appendingPathComponent("Store", isDirectory: true))
        let artworkID: UUID = try await MainActor.run {
            let store = LibraryStore(storage: storage)
            let artwork = try store.createArtwork(
                imageURLs: [img1, img2],
                title: "蒼の境界",
                artist: "テスト作者",
                workKind: .derivative,
                sourceSeries: "東方Project",
                tags: ["青", "風景", "青"],
                sourceLinks: [SourceLink(urlString: "https://www.pixiv.net/artworks/12345")]
            )
            try check(artwork.pageCount == 2, "Expected 2 pages")
            try check(artwork.pages[0].pixelWidth == 120, "Expected first page width 120")
            try check(artwork.pages[1].pixelWidth == 200, "Expected second page width 200")
            try check(artwork.tags == ["青", "風景"], "Expected deduplicated tags")
            try check(artwork.workKind == .derivative, "Expected derivative workKind")
            try check(artwork.sourceSeries == "東方Project", "Expected sourceSeries")

            store.setCoverPage(artworkID: artwork.id, pageID: artwork.pages[1].id)
            return artwork.id
        }

        try await MainActor.run {
            let reloadedStore = LibraryStore(storage: storage)
            guard let reloaded = reloadedStore.artwork(withID: artworkID) else {
                throw NSError(domain: "FolioVerify", code: 4, userInfo: [NSLocalizedDescriptionKey: "Reload failed"])
            }
            try check(reloaded.pages[0].pixelWidth == 200, "Expected reordered cover width 200")
            try check(reloaded.pages[1].pixelWidth == 120, "Expected reordered second page width 120")

            reloadedStore.removePage(artworkID: artworkID, pageID: reloaded.pages[1].id)
            try check(reloadedStore.artwork(withID: artworkID)?.pageCount == 1, "Expected 1 page after removal")

            reloadedStore.deleteArtwork(artworkID: artworkID)
            try check(reloadedStore.artworks.isEmpty, "Expected empty library after delete")
        }
        print("[PASS] Multi-page artwork lifecycle and persistence")

        // 3. Visual color profile, Vision indexing, and AI search
        let blueURL = root.appendingPathComponent("blue_night.png")
        try createTestPNG(at: blueURL, r: 0.05, g: 0.12, b: 0.45, width: 128, height: 128)
        let indexer = VisualIndexer()
        let analysis = await indexer.analyzeImage(at: blueURL)
        try check(analysis != nil, "Expected VisualIndexer analysis result")
        try check(analysis?.colorTags.contains("青") == true, "Expected blue color tag")
        try check(analysis?.featurePrintData != nil, "Expected serialized VNFeaturePrintObservation")

        let nightArtwork = Artwork(
            title: "静かな海辺",
            artist: "海野",
            workKind: .original,
            tags: ["星", "海"],
            visualAnalysis: VisualAnalysis(
                labels: ["night", "ocean", "sky"],
                colorTags: analysis?.colorTags ?? ["青", "暗い"],
                averageBrightness: analysis?.averageBrightness ?? 0.3,
                averageSaturation: analysis?.averageSaturation ?? 0.6,
                featurePrintData: analysis?.featurePrintData
            )
        )
        let sunnyArtwork = Artwork(
            title: "ひまわり畑",
            artist: "日向",
            workKind: .original,
            tags: ["花", "夏"],
            visualAnalysis: VisualAnalysis(
                labels: ["flower", "daylight", "sun"],
                colorTags: ["黄", "明るい", "暖色"],
                averageBrightness: 0.9,
                averageSaturation: 0.7
            )
        )

        let engine = SemanticSearchEngine()
        let textResults = engine.search(query: "海野", in: [nightArtwork, sunnyArtwork], mode: .text)
        try check(textResults.map(\.id) == [nightArtwork.id], "Expected text search match")

        let aiNight = engine.search(query: "夜空", in: [nightArtwork, sunnyArtwork], mode: .ai)
        try check(aiNight.first?.id == nightArtwork.id, "Expected AI semantic search match for 夜空")

        let aiColor = engine.search(query: "青い", in: [nightArtwork, sunnyArtwork], mode: .ai)
        try check(aiColor.first?.id == nightArtwork.id, "Expected AI color search match for 青い")

        print("[PASS] Visual indexing and AI semantic search")
        print("All FolioVerify checks passed.")
    }
}
