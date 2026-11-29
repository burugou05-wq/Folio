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
            try check(artwork.userVisibleTags == ["青", "風景"], "Expected deduplicated tags")
            try check(artwork.mediaKind == .illustration && artwork.tags.contains("イラスト"), "Expected compatibility illustration tag")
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

        let unifiedText = engine.unifiedSearch(query: "海野", in: [nightArtwork, sunnyArtwork])
        try check(unifiedText.map(\.id) == [nightArtwork.id], "Expected unifiedSearch text hit without AI false positive")

        let unifiedAI = engine.unifiedSearch(query: "夜空", in: [nightArtwork, sunnyArtwork])
        try check(unifiedAI.first?.id == nightArtwork.id, "Expected unifiedSearch AI semantic match for 夜空")

        let unifiedNoHit = engine.unifiedSearch(query: "存在しない固有名詞XYZ", in: [nightArtwork, sunnyArtwork])
        try check(unifiedNoHit.isEmpty, "Expected unifiedSearch to return empty for unknown proper noun")

        print("[PASS] Visual indexing and AI semantic search")

        // 4. XMediaDownloader URL classification, orig normalization, and JSON parsing
        let postURL = try XCTOrRequire(URL(string: "https://x.com/artist_test/status/123456789012345/photo/1?s=20"))
        let postKind = XMediaDownloader.classify(postURL)
        try check(
            postKind == .post(screenName: "artist_test", statusID: "123456789012345", canonicalURL: "https://x.com/artist_test/status/123456789012345"),
            "Expected X post classification"
        )

        let mediaURL = try XCTOrRequire(URL(string: "https://pbs.twimg.com/media/AbCdEfG?format=jpg&name=small"))
        try check(XMediaDownloader.classify(mediaURL) == .directMedia(mediaURL), "Expected direct media classification")
        let candidates = XMediaDownloader.preferredOriginalMediaCandidates(for: mediaURL)
        try check(candidates.first?.absoluteString.contains("name=orig") == true, "Expected name=orig first candidate")

        let fxJSON = """
        {
          "code": 200,
          "tweet": {
            "url": "https://x.com/artist_test/status/999",
            "text": "新作イラストです\\nhttps://t.co/xyz",
            "author": { "name": "絵師A", "screen_name": "artist_test" },
            "media": {
              "photos": [
                { "url": "https://pbs.twimg.com/media/Img1.jpg" },
                { "url": "https://pbs.twimg.com/media/Img2.png" }
              ]
            }
          }
        }
        """.data(using: .utf8)!
        let parsedFx = XMediaDownloader.parseFxTwitterJSON(fxJSON, fallbackURL: "https://x.com/artist_test/status/999", statusID: "999")
        try check(parsedFx?.mediaURLs.count == 2, "Expected 2 photos from fxtwitter JSON")
        try check(parsedFx?.artist == "@artist_test", "Expected @handle artist from fxtwitter JSON")
        try check(parsedFx?.suggestedTitle == "新作イラストです", "Expected stripped title from fxtwitter JSON")

        let vxJSON = """
        {
          "tweetID": "888",
          "tweetURL": "https://twitter.com/artist_b/status/888",
          "text": "落書き",
          "user_name": "絵師B",
          "user_screen_name": "artist_b",
          "media_extended": [
            { "type": "image", "url": "https://pbs.twimg.com/media/VxImg1.jpg" }
          ]
        }
        """.data(using: .utf8)!
        let parsedVx = XMediaDownloader.parseVxTwitterJSON(vxJSON, fallbackURL: "https://x.com/artist_b/status/888", statusID: "888")
        try check(parsedVx?.mediaURLs.count == 1, "Expected 1 photo from vxtwitter JSON")
        try check(parsedVx?.artist == "@artist_b", "Expected @handle artist from vxtwitter JSON")
        try check(parsedVx?.canonicalURL == "https://x.com/artist_b/status/888", "Expected canonical x.com URL")

        print("[PASS] XMediaDownloader parsing and metadata extraction")

        // 5. Character metadata, legacy JSON backward-compatibility, and AppUpdater
        let legacyJSON = """
        [
          {
            "id": "00000000-0000-0000-0000-000000000001",
            "title": "旧バージョン作品",
            "artist": "作者X",
            "workKind": "original",
            "sourceSeries": "",
            "tags": ["風景"],
            "sourceLinks": [],
            "pages": [],
            "note": "",
            "isFavorite": false,
            "createdAt": "2026-11-28T00:00:00Z",
            "updatedAt": "2026-11-28T00:00:00Z"
          }
        ]
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedLegacy = try decoder.decode([Artwork].self, from: legacyJSON)
        try check(decodedLegacy.first?.characters == [], "Expected legacy artwork without characters key to decode cleanly")

        let charArtwork = Artwork(
            title: "魔法使いの夜",
            artist: "イラストレーター",
            workKind: .derivative,
            sourceSeries: "サンプル作品",
            characters: ["蒼崎青子", "久遠寺有珠"],
            tags: ["夜景"]
        )
        let charSearch = engine.search(query: "久遠寺有珠", in: [charArtwork, nightArtwork], mode: .text)
        try check(charSearch.map(\.id) == [charArtwork.id], "Expected character search match")

        try check(AppUpdater.isVersion("1.0.2", newerThan: "1.0.1"), "Expected 1.0.2 > 1.0.1")
        try check(!AppUpdater.isVersion("1.0.1", newerThan: "1.0.2"), "Expected 1.0.1 !> 1.0.2")
        try check(!AppUpdater.isVersion("v1.0.2", newerThan: "1.0.2"), "Expected equal versions false")

        let releaseJSON = """
        {
          "tag_name": "v1.0.2",
          "html_url": "https://github.com/burugou05-wq/Folio/releases/tag/v1.0.2",
          "body": "キャラクター設定と自動アップデートを追加",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "Folio-v1.0.2-macOS-x86_64.dmg",
              "size": 1900000,
              "browser_download_url": "https://github.com/burugou05-wq/Folio/releases/download/v1.0.2/Folio-v1.0.2-macOS-x86_64.dmg"
            }
          ]
        }
        """.data(using: .utf8)!
        let parsedRelease = AppUpdater.parseLatestReleaseJSON(releaseJSON)
        try check(parsedRelease?.version == "1.0.2", "Expected parsed release version 1.0.2")
        try check(parsedRelease?.dmgFileName == "Folio-v1.0.2-macOS-x86_64.dmg", "Expected parsed DMG filename")

        let extractedMessy = XMediaDownloader.extractURLs(from: "お気に入り作品 https://x.com/artist_test/status/123456789012345 ぜひ見て")
        try check(extractedMessy.count == 1 && XMediaDownloader.classify(extractedMessy[0]) != nil, "Expected NSDataDetector URL extraction from mixed text")

        // 6. Back / Forward navigation history
        try await MainActor.run {
            let navStorage = LibraryStorage(rootURL: root.appendingPathComponent("NavStore", isDirectory: true))
            let navStore = LibraryStore(storage: navStorage)
            let a1 = try navStore.createArtwork(
                imageURLs: [img1],
                title: "作品1",
                artist: "作者A",
                workKind: .original,
                sourceSeries: "",
                tags: ["空"],
                sourceLinks: []
            )
            let a2 = try navStore.createArtwork(
                imageURLs: [img2],
                title: "作品2",
                artist: "作者B",
                workKind: .original,
                sourceSeries: "",
                tags: ["海"],
                sourceLinks: []
            )

            try check(!navStore.canGoBack && !navStore.canGoForward, "Expected empty history initially")

            navStore.openArtwork(a1.id)
            try check(navStore.selectedArtworkID == a1.id && navStore.canGoBack, "Expected openArtwork to push history")

            navStore.navigateToFilter(.tag("海"))
            try check(navStore.selectedArtworkID == nil && navStore.selectedFilter == .tag("海"), "Expected tag filter navigation")

            navStore.openArtwork(a2.id)
            try check(navStore.selectedArtworkID == a2.id, "Expected second artwork opened")

            navStore.goBack()
            try check(navStore.selectedArtworkID == nil && navStore.selectedFilter == .tag("海") && navStore.canGoForward, "Expected goBack to tag filter")

            navStore.goBack()
            try check(navStore.selectedArtworkID == a1.id, "Expected goBack to first artwork")

            navStore.goForward()
            try check(navStore.selectedFilter == .tag("海"), "Expected goForward to tag filter")

            navStore.deleteArtwork(artworkID: a1.id)
            navStore.goBack()
            try check(navStore.selectedArtworkID != a1.id, "Expected deleted artwork skipped in back history")
        }

        print("[PASS] Characters backward compatibility, AppUpdater, and Navigation history")

        // 7. PortableArtwork, fractional ISO8601 dates, and vision-cache.json migration
        let legacyWithVisionRoot = root.appendingPathComponent("LegacyVisionStore", isDirectory: true)
        let legacyVisionStorage = LibraryStorage(rootURL: legacyWithVisionRoot)
        let legacyArtID = UUID()
        let legacyArt = Artwork(
            id: legacyArtID,
            title: "レガシー作品",
            artist: "作者L",
            pages: [
                ArtworkPage(
                    id: UUID(),
                    relativePath: "Artworks\\\(legacyArtID.uuidString)\\page1.png",
                    originalFileName: "page1.png"
                )
            ],
            visualAnalysis: VisualAnalysis(
                labels: ["sky"],
                colorTags: ["青"],
                featurePrintData: Data([1, 2, 3, 4])
            )
        )
        try legacyVisionStorage.ensureDirectories()
        let legacyEncoder = FolioDateCodec.makeSyncEncoder()
        try legacyEncoder.encode([legacyArt]).write(to: legacyVisionStorage.metadataURL)

        let migratedLoaded = try legacyVisionStorage.loadArtworks()
        try check(migratedLoaded.first?.visualAnalysis?.featurePrintData == Data([1, 2, 3, 4]), "Expected legacy visualAnalysis preserved after load")
        try check(FileManager.default.fileExists(atPath: legacyVisionStorage.visionDatabaseURL.path), "Expected vision-cache.sqlite created after migration")
        let cleanedLibraryJSON = try String(contentsOf: legacyVisionStorage.metadataURL, encoding: .utf8)
        try check(!cleanedLibraryJSON.contains("featurePrintData"), "Expected library.json stripped of featurePrintData")

        // Verify v1.1.3 helpers (SuggestionHelper, SyncErrorFormatter, ViewerGestureHelper, AppUpdater SHA-256)
        let filteredSugs = SuggestionHelper.filterSuggestions(
            candidates: ["風景", "青空", "星空", "夜景"],
            query: SuggestionHelper.extractActiveQuery("海, 空"),
            exclude: ["青空"],
            limit: 4
        )
        try check(filteredSugs == ["星空"], "Expected dynamic suffix/contains suggestion match")
        try check(SuggestionHelper.stripActiveQuery("海, 空") == "海, ", "Expected active query stripped")

        let formattedAuthErr = SyncErrorFormatter.format(GoogleDriveError.unauthorized)
        try check(formattedAuthErr.contains("再度サインイン"), "Expected Japanese formatted unauthorized message")
        try check(SyncErrorFormatter.format(URLError(.networkConnectionLost)).contains("-1005"), "Expected -1005 code in connection lost message")
        try check(SyncErrorFormatter.format(URLError(.notConnectedToInternet)).contains("-1009"), "Expected -1009 code in offline message")

        let swiper = ViewerGestureHelper.HorizontalSwipeAccumulator(threshold: 50)
        try check(swiper.feed(delta: 30, nowMs: 100) == 0 && swiper.feed(delta: 30, nowMs: 120) == 1, "Expected swipe accumulator page turn")

        let shaSample = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  Folio-v1.1.3-macOS-universal.dmg"
        try check(
            AppUpdater.parseSha256ForFile(shaSample, fileName: "Folio-v1.1.3-macOS-universal.dmg") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            "Expected SHA-256 parsing from checksum line"
        )
        let pixivURL = try XCTOrRequire(URL(string: "https://www.pixiv.net/artworks/115000002"))
        try check(
            XMediaDownloader.classify(pixivURL) == .pixivArtwork(illustID: "115000002", canonicalURL: "https://www.pixiv.net/artworks/115000002"),
            "Expected pixiv artwork URL classification"
        )
        let pixivEnURL = try XCTOrRequire(URL(string: "https://www.pixiv.net/en/artworks/115000002#1"))
        let pixivLegacyURL = try XCTOrRequire(URL(string: "https://www.pixiv.net/member_illust.php?mode=medium&illust_id=115000002"))
        let pixivShortURL = try XCTOrRequire(URL(string: "https://pixiv.net/i/115000002"))
        let pximgURL = try XCTOrRequire(URL(string: "https://i.pximg.net/img-original/img/2024/01/08/18/19/27/115000002_p0.jpg"))
        try check(XMediaDownloader.classify(pixivEnURL) == .pixivArtwork(illustID: "115000002", canonicalURL: "https://www.pixiv.net/artworks/115000002"), "Expected /en/artworks classification")
        try check(XMediaDownloader.classify(pixivLegacyURL) == .pixivArtwork(illustID: "115000002", canonicalURL: "https://www.pixiv.net/artworks/115000002"), "Expected member_illust.php classification")
        try check(XMediaDownloader.classify(pixivShortURL) == .pixivArtwork(illustID: "115000002", canonicalURL: "https://www.pixiv.net/artworks/115000002"), "Expected /i/ shortlink classification")
        try check(XMediaDownloader.classify(pximgURL) == .pixivDirectMedia(pximgURL), "Expected pximg direct media classification")

        let pixivSfwJSON = """
        {
          "error": false,
          "body": {
            "title": "青い夜空",
            "description": "新作です<br />よろしくお願いします&amp;感想歓迎",
            "userName": "絵師P",
            "xRestrict": 0,
            "pageCount": 2,
            "urls": {
              "regular": "https://i.pximg.net/img-master/p0_master1200.jpg",
              "original": "https://i.pximg.net/img-original/p0.jpg"
            },
            "tags": {
              "tags": [
                { "tag": "オリジナル" },
                { "tag": "夜空" },
                { "tag": "風景" }
              ]
            }
          }
        }
        """.data(using: .utf8)!
        let parsedPixiv = try XCTOrRequire(XMediaDownloader.parsePixivIllustJSON(
            pixivSfwJSON,
            illustID: "115000002",
            canonicalURL: "https://www.pixiv.net/artworks/115000002"
        ))
        try check(!parsedPixiv.isRestricted && parsedPixiv.suggestedTitle == "青い夜空" && parsedPixiv.artist == "絵師P", "Expected pixiv SFW metadata")
        try check(parsedPixiv.suggestedWorkKind == .original && parsedPixiv.suggestedTags == ["夜空", "風景"], "Expected pixiv tags & original workKind")
        try check(parsedPixiv.note == "新作です\nよろしくお願いします&感想歓迎", "Expected stripped pixiv HTML note")

        let pixivPagesJSON = """
        {
          "error": false,
          "body": [
            { "urls": { "original": "https://i.pximg.net/img-original/p0.jpg", "regular": "https://i.pximg.net/reg/p0.jpg" } },
            { "urls": { "original": "https://i.pximg.net/img-original/p1.png", "regular": "https://i.pximg.net/reg/p1.jpg" } }
          ]
        }
        """.data(using: .utf8)!
        let pixivPages = XMediaDownloader.parsePixivPagesJSON(pixivPagesJSON)
        try check(pixivPages.count == 2 && pixivPages[1].first?.absoluteString == "https://i.pximg.net/img-original/p1.png", "Expected 2 pixiv pages")

        let pixivR18JSON = """
        {
          "error": false,
          "body": {
            "title": "Restricted",
            "userName": "User",
            "xRestrict": 1,
            "pageCount": 1,
            "urls": { "original": null, "regular": null }
          }
        }
        """.data(using: .utf8)!
        let parsedR18 = try XCTOrRequire(XMediaDownloader.parsePixivIllustJSON(
            pixivR18JSON,
            illustID: "999",
            canonicalURL: "https://www.pixiv.net/artworks/999"
        ))
        try check(parsedR18.isRestricted, "Expected R-18 pixiv artwork without URLs marked restricted")

        let pixivR18LoggedInJSON = """
        {
          "error": false,
          "body": {
            "title": "Logged In R-18",
            "userName": "User",
            "xRestrict": 1,
            "pageCount": 1,
            "urls": {
              "original": "https://i.pximg.net/img-original/r18_p0.png",
              "regular": "https://i.pximg.net/img-master/r18_p0.jpg"
            }
          }
        }
        """.data(using: .utf8)!
        let parsedR18LoggedIn = try XCTOrRequire(XMediaDownloader.parsePixivIllustJSON(
            pixivR18LoggedInJSON,
            illustID: "1000",
            canonicalURL: "https://www.pixiv.net/artworks/1000"
        ))
        try check(!parsedR18LoggedIn.isRestricted && parsedR18LoggedIn.pageURLCandidates.first?.first?.absoluteString == "https://i.pximg.net/img-original/r18_p0.png", "Expected logged-in R-18 pixiv artwork with URLs allowed")

        // Verify SQLite upsert, reload, and stale entry cleanup
        let sqliteStore = SqliteCacheStore(dbPath: root.appendingPathComponent("unit-cache.sqlite").path)
        let sqlID1 = UUID()
        let sqlID2 = UUID()
        try sqliteStore.upsertVisualAnalysis(
            artworkID: sqlID1,
            analysis: VisualAnalysis(labels: ["sky"], colorTags: ["青"], averageBrightness: 0.3, averageSaturation: 0.6, featurePrintData: Data([9, 8, 7]))
        )
        let loadedMap = try sqliteStore.loadAllVisualAnalyses()
        try check(loadedMap[sqlID1.uuidString.uppercased()]?.featurePrintData == Data([9, 8, 7]), "Expected SQLite blob roundtrip")
        try sqliteStore.syncVisualAnalyses(for: [Artwork(id: sqlID2, title: "Only2", visualAnalysis: VisualAnalysis(colorTags: ["桃"]))])
        let syncedMap = try sqliteStore.loadAllVisualAnalyses()
        try check(syncedMap[sqlID1.uuidString.uppercased()] == nil && syncedMap[sqlID2.uuidString.uppercased()]?.colorTags == ["桃"], "Expected SQLite sync cleanup")

        // Verify SemanticSearchEngine tone heuristics & color fallback similarity
        let pastelArt = Artwork(
            title: "春の日差し",
            visualAnalysis: VisualAnalysis(labels: ["flower"], colorTags: ["桃", "明るい"], averageBrightness: 0.82, averageSaturation: 0.24)
        )
        let pastelArt2 = Artwork(
            title: "桜",
            visualAnalysis: VisualAnalysis(labels: ["blossom"], colorTags: ["桃", "明るい"], averageBrightness: 0.78, averageSaturation: 0.28)
        )
        let pastelResults = engine.search(query: "パステル", in: [nightArtwork, pastelArt], mode: .ai)
        try check(pastelResults.first?.id == pastelArt.id, "Expected pastel heuristic AI search match")
        let fallbackSimilar = engine.findVisuallySimilar(to: pastelArt, in: [pastelArt, nightArtwork, pastelArt2])
        try check(fallbackSimilar.first?.id == pastelArt2.id, "Expected color/tone fallback similarity match")

        // Verify SHA256 computation & release JSON checksum asset parsing
        let emptyFile = root.appendingPathComponent("empty.bin")
        try Data().write(to: emptyFile)
        try check(
            try AppUpdater.computeSHA256Hex(for: emptyFile) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            "Expected empty file SHA-256 digest"
        )
        let releaseWithSumsJSON = """
        {
          "tag_name": "v1.1.3",
          "html_url": "https://github.com/burugou05-wq/Folio/releases/tag/v1.1.3",
          "body": "pixiv対応",
          "draft": false,
          "prerelease": false,
          "assets": [
            { "name": "Folio-v1.1.3-macOS-universal.dmg", "size": 2500000, "browser_download_url": "https://example.com/Folio.dmg" },
            { "name": "SHA256SUMS.txt", "size": 120, "browser_download_url": "https://example.com/SHA256SUMS.txt" }
          ]
        }
        """.data(using: .utf8)!
        let parsedWithSums = AppUpdater.parseLatestReleaseJSON(releaseWithSumsJSON)
        try check(parsedWithSums?.checksumsDownloadURL?.absoluteString == "https://example.com/SHA256SUMS.txt", "Expected checksumsDownloadURL parsed")

        // Verify PixivAuthService session detection, normalization, persistence, and sign-out
        let pixivStorage1 = LibraryStorage(rootURL: root.appendingPathComponent("PixivAuthStore", isDirectory: true))
        let pixivAuth1 = await MainActor.run { PixivAuthService(storage: pixivStorage1) }
        try await MainActor.run {
            try check(!pixivAuth1.isSignedIn, "Expected signed out initially")
            try check(!PixivAuthService.isAuthenticatedSessionID("33ce8289d7deb2dbf422a07a094f5c95"), "Expected anonymous PHPSESSID rejected")
            try check(PixivAuthService.isAuthenticatedSessionID("12345678_abcDEF123"), "Expected authenticated PHPSESSID accepted")
            try check(PixivAuthService.extractUserID(fromSessionID: "PHPSESSID=12345678_abcDEF123; path=/") == "12345678", "Expected userID extracted from PHPSESSID=")
        }
        let pixivCookie = HTTPCookie(properties: [
            .domain: ".pixiv.net",
            .path: "/",
            .name: "PHPSESSID",
            .value: "98765432_tokentest",
            .secure: "TRUE"
        ])!
        let nonPixivCookie = HTTPCookie(properties: [
            .domain: ".example.com",
            .path: "/",
            .name: "PHPSESSID",
            .value: "111_bad",
            .secure: "TRUE"
        ])!
        let savedFromCookies = try await pixivAuth1.saveFromHTTPCookies([nonPixivCookie, pixivCookie])
        try await MainActor.run {
            try check(savedFromCookies && pixivAuth1.isSignedIn, "Expected cookie capture to succeed for pixiv.net")
            try check(pixivAuth1.session?.userID == "98765432", "Expected userID 98765432 extracted from cookie")
        }
        try await MainActor.run {
            let pixivStorage = LibraryStorage(rootURL: root.appendingPathComponent("PixivAuthStore2", isDirectory: true))
            let manualSession = PixivSession(phpSessionID: "55555_testtoken", cookieHeader: "PHPSESSID=55555_testtoken", userID: "55555", userName: "絵師Test")
            try pixivStorage.savePixivSession(manualSession)

            let reloadedAuth = PixivAuthService(storage: pixivStorage)
            try check(reloadedAuth.isSignedIn && reloadedAuth.cookieHeaderValue == "PHPSESSID=55555_testtoken", "Expected persisted pixiv session reloaded")
            try check(reloadedAuth.displayAccountLabel == "絵師Test", "Expected displayAccountLabel")

            reloadedAuth.signOut()
            try check(!reloadedAuth.isSignedIn && pixivStorage.loadPixivSession() == nil, "Expected signOut clears pixiv session")

            let helpStore = LibraryStore(storage: pixivStorage)
            helpStore.presentHelp()
            try check(helpStore.isHelpSheetPresented, "Expected presentHelp to open HelpSheet")
        }

        print("[PASS] v1.1.3/v1.1.4 helpers, pixiv parsing & auth, SQLite cache, tone heuristics, and SHA-256 checks")

        let portable = PortableArtwork(artwork: legacyArt)
        try check(portable.pages.first?.relativePath == "Artworks/\(legacyArtID.uuidString)/page1.png", "Expected backslash normalized to forward slash")
        let portableData = try FolioDateCodec.makeSyncEncoder().encode(portable)
        let portableText = String(data: portableData, encoding: .utf8) ?? ""
        try check(!portableText.contains("featurePrintData") && !portableText.contains("visualAnalysis"), "Expected PortableArtwork JSON without visualAnalysis")
        try check(FolioDateCodec.date(from: "2026-11-28T04:40:00.123456Z") != nil, "Expected fractional ISO8601 parse")
        print("[PASS] PortableArtwork normalization and vision-cache.json migration")

        // 8. Two-way Google Drive Sync simulation (Mac <-> Android)
        let mockDrive = MockGoogleDriveTransport()
        let macStorage = LibraryStorage(rootURL: root.appendingPathComponent("MacSyncStore", isDirectory: true))
        let secondDeviceStorage = LibraryStorage(rootURL: root.appendingPathComponent("SecondDeviceStore", isDirectory: true))

        let artworkAId: UUID = try await MainActor.run {
            let store = LibraryStore(storage: macStorage, driveTransport: mockDrive)
            let created = try store.createArtwork(
                imageURLs: [img1, img2],
                title: "Macから追加",
                artist: "絵師Mac",
                workKind: .original,
                sourceSeries: "",
                tags: ["青", "テスト"],
                sourceLinks: []
            )
            return created.id
        }

        // First sync: Mac uploads Artwork A
        let macStore = await MainActor.run { LibraryStore(storage: macStorage, driveTransport: mockDrive) }
        await macStore.syncWithGoogleDrive(userInitiated: true)
        let macSyncedA = await MainActor.run { macStore.artwork(withID: artworkAId) }
        try check(macSyncedA != nil, "Expected Artwork A on Mac after first sync")
        let driveFilesAfterMacUpload = try await mockDrive.listFolioFiles()
        try check(driveFilesAfterMacUpload.contains(where: { $0.name == "artwork.json" }), "Expected artwork.json on Drive")

        // Simulated Android adds Artwork B directly to Drive
        let androidArtID = UUID()
        let androidPageID = UUID()
        let androidImageData = try Data(contentsOf: img1)
        let rootStruct = try await mockDrive.ensureRootStructure(cachedRootId: nil, cachedArtworksId: nil, cachedTombstonesId: nil)
        let androidFolder = try await mockDrive.createFolder(
            name: androidArtID.uuidString,
            parentId: rootStruct.artworksFolderId,
            appProperties: ["folioKind": "artworkFolder", "artworkId": androidArtID.uuidString]
        )
        _ = try await mockDrive.uploadFile(
            name: "\(androidPageID.uuidString).png",
            mimeType: "image/png",
            parentId: androidFolder.id,
            data: androidImageData,
            appProperties: ["folioKind": "artworkPage", "artworkId": androidArtID.uuidString, "pageId": androidPageID.uuidString],
            existingFileId: nil
        )
        let androidCreatedAt = Date()
        let androidArtwork = Artwork(
            id: androidArtID,
            title: "Androidから追加",
            artist: "絵師Android",
            workKind: .derivative,
            sourceSeries: "テスト原作",
            tags: ["スマホ"],
            pages: [
                ArtworkPage(
                    id: androidPageID,
                    relativePath: "Artworks/\(androidArtID.uuidString)/\(androidPageID.uuidString).png",
                    originalFileName: "android.png",
                    pixelWidth: 120,
                    pixelHeight: 160,
                    fileSizeBytes: Int64(androidImageData.count)
                )
            ],
            createdAt: androidCreatedAt,
            updatedAt: androidCreatedAt
        )
        let androidMetaData = try FolioDateCodec.makeSyncEncoder().encode(PortableArtwork(artwork: androidArtwork))
        _ = try await mockDrive.uploadFile(
            name: "artwork.json",
            mimeType: "application/json",
            parentId: androidFolder.id,
            data: androidMetaData,
            appProperties: [
                "folioKind": "artworkMeta",
                "artworkId": androidArtID.uuidString,
                "updatedAt": FolioDateCodec.string(from: androidCreatedAt)
            ],
            existingFileId: nil
        )

        // Mac syncs -> should now see Android's artwork B and download its image
        await macStore.syncWithGoogleDrive(userInitiated: true)
        let downloadedB = await MainActor.run { macStore.artwork(withID: androidArtID) }
        try check(downloadedB?.title == "Androidから追加", "Expected Mac to receive Artwork B from Android")
        if let pageB = downloadedB?.pages.first {
            let localPageURL = macStorage.fileURL(for: pageB)
            try check(FileManager.default.fileExists(atPath: localPageURL.path), "Expected Artwork B image file downloaded locally on Mac")
        } else {
            throw NSError(domain: "FolioVerify", code: 5, userInfo: [NSLocalizedDescriptionKey: "Missing page on downloaded artwork B"])
        }

        // Second device syncs and gets both A and B
        let secondStore = await MainActor.run { LibraryStore(storage: secondDeviceStorage, driveTransport: mockDrive) }
        await secondStore.syncWithGoogleDrive(userInitiated: true)
        let secondCount = await MainActor.run { secondStore.artworks.count }
        try check(secondCount == 2, "Expected second device to receive both A and B")

        // Mac edits Artwork A tags and syncs; second device sees the update
        await MainActor.run {
            macStore.addTag("お気に入り追加", to: artworkAId)
        }
        await macStore.syncWithGoogleDrive(userInitiated: true)
        await secondStore.syncWithGoogleDrive(userInitiated: true)
        let updatedAOnSecond = await MainActor.run { secondStore.artwork(withID: artworkAId) }
        try check(updatedAOnSecond?.tags.contains("お気に入り追加") == true, "Expected tag edit synced to second device")

        // Mac deletes Artwork B -> Tombstone removes it on second device after sync
        await MainActor.run {
            macStore.deleteArtwork(artworkID: androidArtID)
        }
        await macStore.syncWithGoogleDrive(userInitiated: true)
        await secondStore.syncWithGoogleDrive(userInitiated: true)
        let deletedBOnSecond = await MainActor.run { secondStore.artwork(withID: androidArtID) }
        try check(deletedBOnSecond == nil, "Expected Artwork B deleted on second device via tombstone")

        // Sign-out clears syncState cleanly for safe account switching
        await MainActor.run {
            macStore.signOutFromGoogleDrive()
        }
        let macSyncCountAfterSignOut = await MainActor.run { macStore.syncState.syncedArtworks.count }
        let macRootAfterSignOut = await MainActor.run { macStore.syncState.rootFolderId }
        try check(macSyncCountAfterSignOut == 0 && macRootAfterSignOut == nil, "Expected signOutFromGoogleDrive to reset syncState")

        print("[PASS] Google Drive two-way sync, page downloads, edits, tombstones, and sign-out")

        // 9. ArtworkMediaKind, MediaKindFilter, compatibility tags, and unified store search
        let mediaStorage = LibraryStorage(rootURL: root.appendingPathComponent("MediaKindStore", isDirectory: true))
        try await MainActor.run {
            let store = LibraryStore(storage: mediaStorage)

            let illust = try store.createArtwork(
                imageURLs: [img1],
                title: "レガシー風イラスト",
                artist: "絵師One",
                workKind: .original,
                mediaKind: .illustration,
                sourceSeries: "",
                tags: ["空"],
                sourceLinks: []
            )
            let manga = try store.createArtwork(
                imageURLs: [img1, img2],
                title: "テスト漫画",
                artist: "絵師Two",
                workKind: .derivative,
                mediaKind: .manga,
                sourceSeries: "原作A",
                tags: ["イラスト", "4コマ"],
                sourceLinks: []
            )
            var legacyUntagged = Artwork(
                id: UUID(),
                title: "旧フォーマット作品",
                artist: "絵師Three",
                workKind: .original,
                sourceSeries: "",
                tags: ["旧タグ"],
                sourceLinks: [],
                pages: [],
                note: ""
            )

            try check(legacyUntagged.mediaKind == .illustration, "Expected untagged legacy artwork to default to .illustration")
            legacyUntagged.setMediaKind(.manga)
            try check(legacyUntagged.tags.contains("漫画") && !legacyUntagged.tags.contains("イラスト"), "Expected setMediaKind(.manga) to use compatibility tag")

            try check(illust.mediaKind == .illustration && illust.tags.contains("イラスト"), "Expected illustration artwork to carry compatibility tag")
            try check(manga.mediaKind == .manga && manga.tags.contains("漫画") && !manga.tags.contains("イラスト"), "Expected manga artwork to normalize reserved tags")
            try check(manga.userVisibleTags == ["4コマ"], "Expected reserved tags hidden from userVisibleTags")
            try check(store.allTags.map(\.name).sorted() == ["4コマ", "空"], "Expected reserved tags excluded from allTags")

            let portableManga = PortableArtwork(artwork: manga)
            try check(portableManga.tags.contains("漫画"), "Expected PortableArtwork to carry 漫画 tag for Android/Windows sync")
            let portableBytes = try FolioDateCodec.makeSyncEncoder().encode(portableManga)
            let decodedPortable = try FolioDateCodec.makeSyncDecoder().decode(PortableArtwork.self, from: portableBytes)
            try check(decodedPortable.toArtwork().mediaKind == .manga, "Expected PortableArtwork JSON roundtrip to preserve .manga")

            store.selectedMediaKindFilter = .all
            try check(Set(store.filteredResults.map(\.id)) == Set([illust.id, manga.id]), "Expected .all filter to show both")

            store.selectedMediaKindFilter = .illustration
            try check(store.filteredResults.map(\.id) == [illust.id], "Expected .illustration filter to match only illustrations")

            store.selectedMediaKindFilter = .manga
            try check(store.filteredResults.map(\.id) == [manga.id], "Expected .manga filter to match only manga")

            // Back/Forward snapshot preserves selectedMediaKindFilter across navigation transitions
            store.selectedMediaKindFilter = .illustration
            store.openArtwork(illust.id)
            store.selectedMediaKindFilter = .manga
            store.navigateToFilter(.favorites)
            try check(store.selectedMediaKindFilter == .manga, "Expected current filter still .manga")
            store.goBack()
            try check(store.selectedMediaKindFilter == .manga && store.selectedArtworkID == illust.id, "Expected first back step to restore open artwork")
            store.goBack()
            try check(store.selectedMediaKindFilter == .illustration && store.selectedArtworkID == nil, "Expected back navigation to restore .illustration filter")
            store.goForward()
            store.goForward()
            try check(store.selectedMediaKindFilter == .manga && store.selectedFilter == .favorites, "Expected forward navigation to restore .manga filter")
            store.navigateToFilter(.all)

            // Switching media kind via addTag or setMediaKind updates classification cleanly
            store.addTag("イラスト", to: manga.id)
            try check(store.artwork(withID: manga.id)?.mediaKind == .illustration, "Expected addTag(イラスト) to update mediaKind to .illustration")
            store.setMediaKind(.manga, for: manga.id)
            try check(store.artwork(withID: manga.id)?.mediaKind == .manga, "Expected setMediaKind(.manga) to update mediaKind back to .manga")

            // Unified search respects selectedMediaKindFilter
            store.selectedMediaKindFilter = .manga
            store.searchText = "テスト漫画"
            try check(store.filteredResults.map(\.id) == [manga.id], "Expected unified search to match inside selected media kind")
            store.selectedMediaKindFilter = .illustration
            try check(store.filteredResults.isEmpty, "Expected unified search to filter out non-matching media kind")
        }
        print("[PASS] ArtworkMediaKind, MediaKindFilter, compatibility tags, and unified search")
        print("All FolioVerify checks passed.")
    }

    private static func XCTOrRequire<T>(_ value: T?) throws -> T {
        guard let value else {
            throw NSError(domain: "FolioVerify", code: 99, userInfo: [NSLocalizedDescriptionKey: "Unexpected nil value"])
        }
        return value
    }
}

actor MockGoogleDriveTransport: GoogleDriveTransport {
    private var files: [String: DriveFile] = [:]
    private var contents: [String: Data] = [:]
    private var nextID: Int = 1

    private func allocateID() -> String {
        let id = "mock-file-\(nextID)"
        nextID += 1
        return id
    }

    func ensureRootStructure(
        cachedRootId: String?,
        cachedArtworksId: String?,
        cachedTombstonesId: String?
    ) async throws -> DriveRootStructure {
        let active = files.values.filter { $0.trashed != true }
        let root: DriveFile
        if let cachedRootId, let existing = files[cachedRootId], existing.trashed != true {
            root = existing
        } else if let existing = active.first(where: { $0.isFolder && $0.appProperties?["folioKind"] == "root" }) {
            root = existing
        } else {
            root = try await createFolder(name: "Folio", parentId: "root", appProperties: ["folioKind": "root"])
        }

        let artworks: DriveFile
        if let cachedArtworksId, let existing = files[cachedArtworksId], existing.trashed != true {
            artworks = existing
        } else if let existing = active.first(where: { $0.isFolder && $0.parents?.contains(root.id) == true && $0.name == "Artworks" }) {
            artworks = existing
        } else {
            artworks = try await createFolder(name: "Artworks", parentId: root.id, appProperties: ["folioKind": "artworksRoot"])
        }

        let tombstones: DriveFile
        if let cachedTombstonesId, let existing = files[cachedTombstonesId], existing.trashed != true {
            tombstones = existing
        } else if let existing = active.first(where: { $0.isFolder && $0.parents?.contains(root.id) == true && $0.name == "Tombstones" }) {
            tombstones = existing
        } else {
            tombstones = try await createFolder(name: "Tombstones", parentId: root.id, appProperties: ["folioKind": "tombstonesRoot"])
        }

        return DriveRootStructure(
            rootFolderId: root.id,
            artworksFolderId: artworks.id,
            tombstonesFolderId: tombstones.id,
            manifestFileId: nil
        )
    }

    func listFolioFiles() async throws -> [DriveFile] {
        files.values.filter { $0.trashed != true }
    }

    func createFolder(name: String, parentId: String, appProperties: [String: String]) async throws -> DriveFile {
        let id = allocateID()
        let file = DriveFile(
            id: id,
            name: name,
            mimeType: GoogleDriveClient.folderMimeType,
            parents: [parentId],
            modifiedTime: Date(),
            appProperties: appProperties,
            trashed: false
        )
        files[id] = file
        return file
    }

    func uploadFile(
        name: String,
        mimeType: String,
        parentId: String,
        data: Data,
        appProperties: [String: String],
        existingFileId: String?
    ) async throws -> DriveFile {
        let id = existingFileId ?? allocateID()
        let existingParents = existingFileId.flatMap { files[$0]?.parents } ?? [parentId]
        let file = DriveFile(
            id: id,
            name: name,
            mimeType: mimeType,
            parents: existingParents,
            modifiedTime: Date(),
            size: "\(data.count)",
            appProperties: appProperties,
            trashed: false
        )
        files[id] = file
        contents[id] = data
        return file
    }

    func downloadData(fileId: String) async throws -> Data {
        guard let data = contents[fileId] else {
            throw GoogleDriveError.apiError(statusCode: 404, message: "Not found")
        }
        return data
    }

    func trashFile(fileId: String) async throws {
        if var file = files[fileId] {
            file.trashed = true
            files[fileId] = file
        }
        for (childID, var child) in files where child.parents?.contains(fileId) == true {
            child.trashed = true
            files[childID] = child
        }
    }
}
