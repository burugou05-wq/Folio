import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum XLinkKind: Equatable, Sendable {
    case post(screenName: String?, statusID: String, canonicalURL: String)
    case directMedia(URL)
    case pixivArtwork(illustID: String, canonicalURL: String)
    case pixivDirectMedia(URL)
}

public struct XDownloadResult: Sendable {
    public let imageURLs: [URL]
    public let suggestedTitle: String
    public let suggestedArtist: String
    public let suggestedWorkKind: WorkKind?
    public let suggestedMediaKind: ArtworkMediaKind?
    public let suggestedTags: [String]
    public let sourceLink: SourceLink?
    public let note: String
    public let stagingDirectory: URL

    public init(
        imageURLs: [URL],
        suggestedTitle: String,
        suggestedArtist: String,
        suggestedWorkKind: WorkKind? = nil,
        suggestedMediaKind: ArtworkMediaKind? = nil,
        suggestedTags: [String] = [],
        sourceLink: SourceLink?,
        note: String,
        stagingDirectory: URL
    ) {
        self.imageURLs = imageURLs
        self.suggestedTitle = suggestedTitle
        self.suggestedArtist = suggestedArtist
        self.suggestedWorkKind = suggestedWorkKind
        self.suggestedMediaKind = suggestedMediaKind
        self.suggestedTags = suggestedTags
        self.sourceLink = sourceLink
        self.note = note
        self.stagingDirectory = stagingDirectory
    }
}

public enum XDownloadError: LocalizedError, Sendable {
    case emptyInput
    case unsupportedURL
    case postNotFoundOrRestricted
    case pixivRestrictedOrLoginRequired
    case pixivRestrictedWithAccountSettings
    case pixivFetchFailed(String)
    case noImagesInPost
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "X または pixiv の投稿 URL・画像 URL を入力してください。"
        case .unsupportedURL:
            return "対応していない URL です。x.com / twitter.com / pixiv.net の作品リンク、または pbs.twimg.com / i.pximg.net の画像リンクを入力してください。"
        case .postNotFoundOrRestricted:
            return "投稿を取得できませんでした。非公開アカウント・年齢制限・削除済み、または一時的な通信エラーの可能性があります。"
        case .pixivRestrictedOrLoginRequired:
            return "年齢制限（R-18等）またはログインが必要な pixiv 作品のため、未ログイン状態では画像を取得できません。「pixiv にログイン」してからお試しください。"
        case .pixivRestrictedWithAccountSettings:
            return "この pixiv 作品は現在のアカウント設定（R-18 表示設定が OFF 等）または非公開・削除済みのため取得できません。"
        case .pixivFetchFailed(let detail):
            return "pixiv 作品を取得できませんでした（\(detail)）。"
        case .noImagesInPost:
            return "この投稿・作品にはダウンロードできる画像が含まれていませんでした。"
        case .downloadFailed(let detail):
            return "画像のダウンロードに失敗しました: \(detail)"
        }
    }
}

public struct XMediaDownloader: Sendable {
    public init() {}

    // MARK: - URL Parsing & Normalization

    public static func extractURLs(from text: String) -> [URL] {
        var detected: [URL] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            detector.enumerateMatches(in: text, options: [], range: nsRange) { match, _, _ in
                if let url = match?.url {
                    detected.append(url)
                }
            }
        }
        if !detected.isEmpty {
            return detected
        }

        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))
        return text
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .compactMap { raw in
                let normalized = raw.contains("://") ? raw : "https://\(raw)"
                return URL(string: normalized)
            }
    }

    public static func classify(_ url: URL) -> XLinkKind? {
        guard let host = url.host?.lowercased() else { return nil }
        let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host

        if cleanHost == "pbs.twimg.com" || cleanHost.hasSuffix(".twimg.com") {
            if url.path.contains("/media/") || url.path.contains("/ext_tw_video_thumb/") {
                return .directMedia(url)
            }
            return nil
        }

        if cleanHost == "i.pximg.net" || cleanHost.hasSuffix(".pximg.net") {
            return .pixivDirectMedia(url)
        }

        if cleanHost == "pixiv.net" || cleanHost == "touch.pixiv.net" {
            let segments = url.pathComponents.filter { $0 != "/" }
            if let artworksIdx = segments.firstIndex(of: "artworks"), artworksIdx + 1 < segments.count {
                let rawID = segments[artworksIdx + 1].prefix(while: { $0.isNumber })
                if !rawID.isEmpty {
                    let illustID = String(rawID)
                    return .pixivArtwork(illustID: illustID, canonicalURL: "https://www.pixiv.net/artworks/\(illustID)")
                }
            }
            if segments.first == "i", segments.count >= 2 {
                let rawID = segments[1].prefix(while: { $0.isNumber })
                if !rawID.isEmpty {
                    let illustID = String(rawID)
                    return .pixivArtwork(illustID: illustID, canonicalURL: "https://www.pixiv.net/artworks/\(illustID)")
                }
            }
            if url.path.contains("member_illust.php"),
               let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let rawID = comps.queryItems?.first(where: { $0.name == "illust_id" })?.value?.prefix(while: { $0.isNumber }),
               !rawID.isEmpty {
                let illustID = String(rawID)
                return .pixivArtwork(illustID: illustID, canonicalURL: "https://www.pixiv.net/artworks/\(illustID)")
            }
            return nil
        }

        let supportedPostHosts = [
            "x.com", "twitter.com", "mobile.twitter.com", "mobile.x.com",
            "fxtwitter.com", "vxtwitter.com", "fixupx.com", "fixvx.com"
        ]
        guard supportedPostHosts.contains(cleanHost) else { return nil }

        let segments = url.pathComponents.filter { $0 != "/" }
        // Format: /<user>/status/<id> or /i/web/status/<id>
        if let statusIdx = segments.firstIndex(of: "status"), statusIdx + 1 < segments.count {
            let rawID = segments[statusIdx + 1]
            let statusID = rawID.prefix(while: { $0.isNumber })
            guard !statusID.isEmpty else { return nil }

            let screenName: String? = if statusIdx >= 1, segments[statusIdx - 1] != "web" {
                segments[statusIdx - 1]
            } else {
                nil
            }

            let canonicalUser = screenName ?? "i"
            let canonical = "https://x.com/\(canonicalUser)/status/\(statusID)"
            return .post(screenName: screenName, statusID: String(statusID), canonicalURL: canonical)
        }

        return nil
    }

    public static func containsXURL(_ text: String) -> Bool {
        extractURLs(from: text).contains { classify($0) != nil }
    }

    public static func preferredOriginalMediaCandidates(for url: URL) -> [URL] {
        var candidates: [URL] = []

        // Handle legacy ":small" / ":large" suffix on path
        var baseURL = url
        let path = url.path
        if let colonRange = path.range(of: ":[a-zA-Z]+$", options: .regularExpression) {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.path = String(path[..<colonRange.lowerBound])
            if let stripped = comps?.url {
                baseURL = stripped
            }
        }

        if var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) {
            var items = comps.queryItems ?? []
            items.removeAll { $0.name == "name" }
            items.append(URLQueryItem(name: "name", value: "orig"))
            comps.queryItems = items
            if let origURL = comps.url {
                candidates.append(origURL)
            }

            items.removeAll { $0.name == "name" }
            items.append(URLQueryItem(name: "name", value: "large"))
            comps.queryItems = items
            if let largeURL = comps.url {
                candidates.append(largeURL)
            }
        }

        if !candidates.contains(url) {
            candidates.append(url)
        }
        return candidates
    }

    // MARK: - Download Execution

    public func download(fromInput input: String, pixivCookieHeader: String? = nil) async throws -> XDownloadResult {
        let urls = Self.extractURLs(from: input)
        guard !urls.isEmpty else {
            throw XDownloadError.emptyInput
        }

        let classified = urls.compactMap { url -> (URL, XLinkKind)? in
            guard let kind = Self.classify(url) else { return nil }
            return (url, kind)
        }
        guard !classified.isEmpty else {
            throw XDownloadError.unsupportedURL
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolioXImport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        do {
            // 1. Pixiv artwork page URL
            if let (_, firstPixiv) = classified.first(where: {
                if case .pixivArtwork = $0.1 { return true }
                return false
            }), case let .pixivArtwork(illustID, canonicalURL) = firstPixiv {
                let pixivData = try await fetchPixivArtwork(
                    illustID: illustID,
                    canonicalURL: canonicalURL,
                    cookieHeader: pixivCookieHeader
                )
                guard !pixivData.pageURLCandidates.isEmpty else {
                    throw XDownloadError.noImagesInPost
                }

                var downloadedFiles: [URL] = []
                for (index, candidates) in pixivData.pageURLCandidates.enumerated() {
                    let saved = try await downloadImage(
                        candidates: candidates,
                        toDirectory: stagingDir,
                        index: index + 1,
                        referer: "https://www.pixiv.net/",
                        cookieHeader: pixivCookieHeader,
                        filePrefix: "pixiv_\(illustID)"
                    )
                    downloadedFiles.append(saved)
                }

                return XDownloadResult(
                    imageURLs: downloadedFiles,
                    suggestedTitle: pixivData.suggestedTitle,
                    suggestedArtist: pixivData.artist,
                    suggestedWorkKind: pixivData.suggestedWorkKind,
                    suggestedMediaKind: pixivData.suggestedMediaKind,
                    suggestedTags: pixivData.suggestedTags,
                    sourceLink: SourceLink(urlString: pixivData.canonicalURL, label: "pixiv"),
                    note: pixivData.note,
                    stagingDirectory: stagingDir
                )
            }

            // 2. X post URL
            if let (_, firstKind) = classified.first(where: {
                if case .post = $0.1 { return true }
                return false
            }), case let .post(screenName, statusID, canonicalURL) = firstKind {
                let postData = try await fetchPostMetadata(screenName: screenName, statusID: statusID, canonicalURL: canonicalURL)
                guard !postData.mediaURLs.isEmpty else {
                    throw XDownloadError.noImagesInPost
                }

                var downloadedFiles: [URL] = []
                for (index, mediaURL) in postData.mediaURLs.enumerated() {
                    let saved = try await downloadImage(
                        candidates: Self.preferredOriginalMediaCandidates(for: mediaURL),
                        toDirectory: stagingDir,
                        index: index + 1
                    )
                    downloadedFiles.append(saved)
                }

                return XDownloadResult(
                    imageURLs: downloadedFiles,
                    suggestedTitle: postData.suggestedTitle,
                    suggestedArtist: postData.artist,
                    suggestedMediaKind: downloadedFiles.count > 1 ? .manga : .illustration,
                    sourceLink: SourceLink(urlString: postData.canonicalURL, label: "X"),
                    note: postData.note,
                    stagingDirectory: stagingDir
                )
            }

            // 3. Direct pximg.net image links
            let pixivDirectURLs = classified.compactMap { item -> URL? in
                if case .pixivDirectMedia(let mediaURL) = item.1 { return mediaURL }
                return nil
            }
            if !pixivDirectURLs.isEmpty {
                var downloadedFiles: [URL] = []
                for (index, mediaURL) in pixivDirectURLs.enumerated() {
                    let saved = try await downloadImage(
                        candidates: [mediaURL],
                        toDirectory: stagingDir,
                        index: index + 1,
                        referer: "https://www.pixiv.net/",
                        cookieHeader: pixivCookieHeader,
                        filePrefix: "pixiv_image"
                    )
                    downloadedFiles.append(saved)
                }

                return XDownloadResult(
                    imageURLs: downloadedFiles,
                    suggestedTitle: downloadedFiles.first?.deletingPathExtension().lastPathComponent ?? "pixiv画像",
                    suggestedArtist: "",
                    suggestedMediaKind: downloadedFiles.count > 1 ? .manga : .illustration,
                    sourceLink: SourceLink(urlString: pixivDirectURLs[0].absoluteString, label: "pixiv"),
                    note: "",
                    stagingDirectory: stagingDir
                )
            }

            // 4. Direct pbs.twimg.com media links
            let directURLs = classified.compactMap { item -> URL? in
                if case .directMedia(let mediaURL) = item.1 { return mediaURL }
                return nil
            }
            guard !directURLs.isEmpty else {
                throw XDownloadError.unsupportedURL
            }

            var downloadedFiles: [URL] = []
            for (index, mediaURL) in directURLs.enumerated() {
                let saved = try await downloadImage(
                    candidates: Self.preferredOriginalMediaCandidates(for: mediaURL),
                    toDirectory: stagingDir,
                    index: index + 1
                )
                downloadedFiles.append(saved)
            }

            return XDownloadResult(
                imageURLs: downloadedFiles,
                suggestedTitle: downloadedFiles.first?.deletingPathExtension().lastPathComponent ?? "X画像",
                suggestedArtist: "",
                suggestedMediaKind: downloadedFiles.count > 1 ? .manga : .illustration,
                sourceLink: SourceLink(urlString: directURLs[0].absoluteString, label: "X"),
                note: "",
                stagingDirectory: stagingDir
            )
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            throw error
        }
    }

    // MARK: - Post Metadata Resolution

    public struct ResolvedPost: Sendable {
        public let mediaURLs: [URL]
        public let artist: String
        public let suggestedTitle: String
        public let canonicalURL: String
        public let note: String
    }

    private func fetchPostMetadata(screenName: String?, statusID: String, canonicalURL: String) async throws -> ResolvedPost {
        let userSegment = screenName ?? "i"
        if let fxURL = URL(string: "https://api.fxtwitter.com/\(userSegment)/status/\(statusID)"),
           let data = try? await fetchJSONData(from: fxURL),
           let parsed = Self.parseFxTwitterJSON(data, fallbackURL: canonicalURL, statusID: statusID) {
            return parsed
        }

        if let vxURL = URL(string: "https://api.vxtwitter.com/\(userSegment)/status/\(statusID)"),
           let data = try? await fetchJSONData(from: vxURL),
           let parsed = Self.parseVxTwitterJSON(data, fallbackURL: canonicalURL, statusID: statusID) {
            return parsed
        }

        throw XDownloadError.postNotFoundOrRestricted
    }

    public static func parseFxTwitterJSON(_ data: Data, fallbackURL: String, statusID: String) -> ResolvedPost? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tweet = root["tweet"] as? [String: Any] else {
            return nil
        }

        let author = tweet["author"] as? [String: Any]
        let authorName = (author?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let screenName = (author?["screen_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = formatArtistHandle(screenName: screenName, fallbackName: authorName)

        let rawText = (tweet["text"] as? String) ?? ""
        let canonical = (tweet["url"] as? String) ?? fallbackURL

        var mediaURLs: [URL] = []
        if let media = tweet["media"] as? [String: Any] {
            if let photos = media["photos"] as? [[String: Any]] {
                for photo in photos {
                    if let urlStr = photo["url"] as? String, let url = URL(string: urlStr) {
                        mediaURLs.append(url)
                    }
                }
            }
            if mediaURLs.isEmpty, let allMedia = media["all"] as? [[String: Any]] {
                for item in allMedia {
                    let type = (item["type"] as? String)?.lowercased() ?? ""
                    if type == "photo" || type == "image" {
                        if let urlStr = item["url"] as? String, let url = URL(string: urlStr) {
                            mediaURLs.append(url)
                        }
                    }
                }
            }
        }

        let cleanTitle = buildSuggestedTitle(from: rawText, fallback: "X_\(statusID)")
        return ResolvedPost(
            mediaURLs: mediaURLs,
            artist: artist,
            suggestedTitle: cleanTitle,
            canonicalURL: canonical,
            note: rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    public static func parseVxTwitterJSON(_ data: Data, fallbackURL: String, statusID: String) -> ResolvedPost? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["tweetID"] != nil else {
            return nil
        }

        let userName = (root["user_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let screenName = (root["user_screen_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = formatArtistHandle(screenName: screenName, fallbackName: userName)

        let rawText = (root["text"] as? String) ?? ""
        let tweetURL = (root["tweetURL"] as? String)?
            .replacingOccurrences(of: "https://twitter.com/", with: "https://x.com/")
            ?? fallbackURL

        var mediaURLs: [URL] = []
        if let extended = root["media_extended"] as? [[String: Any]] {
            for item in extended {
                let type = (item["type"] as? String)?.lowercased() ?? ""
                if type == "image" || type == "photo" {
                    if let urlStr = item["url"] as? String, let url = URL(string: urlStr) {
                        mediaURLs.append(url)
                    }
                }
            }
        }
        if mediaURLs.isEmpty, let urls = root["mediaURLs"] as? [String] {
            for urlStr in urls {
                if let url = URL(string: urlStr),
                   !url.pathExtension.lowercased().hasSuffix("mp4") {
                    mediaURLs.append(url)
                }
            }
        }

        let cleanTitle = buildSuggestedTitle(from: rawText, fallback: "X_\(statusID)")
        return ResolvedPost(
            mediaURLs: mediaURLs,
            artist: artist,
            suggestedTitle: cleanTitle,
            canonicalURL: tweetURL,
            note: rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func formatArtistHandle(screenName: String, fallbackName: String) -> String {
        let cleanedHandle = screenName.trimmingCharacters(in: CharacterSet(charactersIn: "@ \t\n\r"))
        if !cleanedHandle.isEmpty {
            return "@\(cleanedHandle)"
        }
        return fallbackName
    }

    private static func buildSuggestedTitle(from rawText: String, fallback: String) -> String {
        let strippedLinks = rawText
            .replacingOccurrences(of: #"https?://t\.co/\S+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = strippedLinks
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""

        if firstLine.isEmpty {
            return fallback
        }
        if firstLine.count > 48 {
            return String(firstLine.prefix(48))
        }
        return firstLine
    }

    // MARK: - Pixiv Metadata Resolution

    public struct ResolvedPixivIllust: Sendable {
        public let pageURLCandidates: [[URL]]
        public let artist: String
        public let suggestedTitle: String
        public let suggestedWorkKind: WorkKind?
        public let suggestedMediaKind: ArtworkMediaKind
        public let suggestedTags: [String]
        public let canonicalURL: String
        public let note: String
        public let pageCount: Int
        public let isRestricted: Bool
    }

    private static let pixivSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    private func fetchPixivArtwork(
        illustID: String,
        canonicalURL: String,
        cookieHeader: String?
    ) async throws -> ResolvedPixivIllust {
        guard let illustURL = URL(string: "https://www.pixiv.net/ajax/illust/\(illustID)") else {
            throw XDownloadError.unsupportedURL
        }
        let (data, statusCode) = try await fetchPixivData(
            from: illustURL,
            referer: "https://www.pixiv.net/",
            cookieHeader: cookieHeader
        )

        if let errMessage = Self.extractPixivErrorMessage(from: data) {
            if statusCode == 401 || statusCode == 403 {
                throw XDownloadError.pixivFetchFailed("HTTP \(statusCode): \(errMessage) — 再ログインをお試しください")
            }
            throw XDownloadError.pixivFetchFailed(errMessage)
        }

        guard (200...299).contains(statusCode) else {
            if statusCode == 401 || statusCode == 403 {
                throw XDownloadError.pixivFetchFailed("HTTP \(statusCode) アクセス拒否 — pixiv を一度ログアウトして再ログインをお試しください")
            }
            if statusCode == 404 {
                throw XDownloadError.pixivFetchFailed("作品が見つかりませんでした (404)")
            }
            throw XDownloadError.pixivFetchFailed("HTTP \(statusCode)")
        }

        guard let parsed = Self.parsePixivIllustJSON(data, illustID: illustID, canonicalURL: canonicalURL) else {
            throw XDownloadError.pixivFetchFailed("作品データの解析に失敗しました")
        }
        if parsed.isRestricted {
            if let cookieHeader, !cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw XDownloadError.pixivRestrictedWithAccountSettings
            }
            throw XDownloadError.pixivRestrictedOrLoginRequired
        }

        if parsed.pageCount > 1,
           let pagesURL = URL(string: "https://www.pixiv.net/ajax/illust/\(illustID)/pages"),
           let (pagesData, pagesStatus) = try? await fetchPixivData(
               from: pagesURL,
               referer: canonicalURL,
               cookieHeader: cookieHeader
           ),
           (200...299).contains(pagesStatus) {
            let pageCandidates = Self.parsePixivPagesJSON(pagesData)
            if !pageCandidates.isEmpty {
                return ResolvedPixivIllust(
                    pageURLCandidates: pageCandidates,
                    artist: parsed.artist,
                    suggestedTitle: parsed.suggestedTitle,
                    suggestedWorkKind: parsed.suggestedWorkKind,
                    suggestedMediaKind: parsed.suggestedMediaKind,
                    suggestedTags: parsed.suggestedTags,
                    canonicalURL: parsed.canonicalURL,
                    note: parsed.note,
                    pageCount: parsed.pageCount,
                    isRestricted: false
                )
            }
        }

        if parsed.pageURLCandidates.isEmpty {
            throw XDownloadError.noImagesInPost
        }
        return parsed
    }

    private static func extractPixivErrorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["error"] as? Bool) == true else {
            return nil
        }
        let msg = (root["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return msg.isEmpty ? "非公開・削除済み、またはアクセス制限されています" : msg
    }

    public static func parsePixivIllustJSON(_ data: Data, illustID: String, canonicalURL: String) -> ResolvedPixivIllust? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["error"] as? Bool) != true,
              let body = root["body"] as? [String: Any] else {
            return nil
        }

        let illustType = body["illustType"] as? Int ?? 0
        let rawTitle = (body["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let userName = (body["userName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawDescription = (body["description"] as? String) ?? ""
        let pageCount = body["pageCount"] as? Int ?? 1

        var candidateURLs: [URL] = []
        if let urls = body["urls"] as? [String: Any] {
            if let orig = urls["original"] as? String, let origURL = URL(string: orig) {
                candidateURLs.append(origURL)
            }
            if let reg = urls["regular"] as? String, let regURL = URL(string: reg), !candidateURLs.contains(regURL) {
                candidateURLs.append(regURL)
            }
        }

        let isRestricted = candidateURLs.isEmpty

        var rawTags: [String] = []
        if let tagsContainer = body["tags"] as? [String: Any],
           let tagEntries = tagsContainer["tags"] as? [[String: Any]] {
            for entry in tagEntries {
                if let tag = (entry["tag"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !tag.isEmpty {
                    rawTags.append(tag)
                }
            }
        }

        let isOriginal = rawTags.contains { $0 == "オリジナル" || $0.lowercased() == "original" }
        let isManga = illustType == 1
            || pageCount > 1
            || rawTags.contains { $0 == "漫画" || $0 == "マンガ" || $0.lowercased() == "manga" }
        let filteredTags = rawTags.filter {
            let lower = $0.lowercased()
            return $0 != "オリジナル"
                && !ArtworkMediaKind.reservedTagNames.contains($0)
                && lower != "original"
                && lower != "r-18"
                && lower != "r-18g"
        }

        let cleanTitle = rawTitle.isEmpty ? "pixiv_\(illustID)" : rawTitle
        let cleanNote = stripHTMLTags(rawDescription)

        return ResolvedPixivIllust(
            pageURLCandidates: candidateURLs.isEmpty ? [] : [candidateURLs],
            artist: userName,
            suggestedTitle: cleanTitle,
            suggestedWorkKind: isOriginal ? .original : nil,
            suggestedMediaKind: isManga ? .manga : .illustration,
            suggestedTags: Array(filteredTags.prefix(8)),
            canonicalURL: canonicalURL,
            note: cleanNote,
            pageCount: pageCount,
            isRestricted: isRestricted
        )
    }

    public static func parsePixivPagesJSON(_ data: Data) -> [[URL]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["error"] as? Bool) != true,
              let pages = root["body"] as? [[String: Any]] else {
            return []
        }

        var result: [[URL]] = []
        for page in pages {
            guard let urls = page["urls"] as? [String: Any] else { continue }
            var candidates: [URL] = []
            if let orig = urls["original"] as? String, let origURL = URL(string: orig) {
                candidates.append(origURL)
            }
            if let reg = urls["regular"] as? String, let regURL = URL(string: reg), !candidates.contains(regURL) {
                candidates.append(regURL)
            }
            if !candidates.isEmpty {
                result.append(candidates)
            }
        }
        return result
    }

    private static func stripHTMLTags(_ html: String) -> String {
        guard !html.isEmpty else { return "" }
        let withNewlines = html
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return withNewlines
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - HTTP Fetch Helpers

    private func fetchPixivData(from url: URL, referer: String, cookieHeader: String?) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.httpShouldHandleCookies = false
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ja,en-US;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        if let cookieHeader, !cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await Self.pixivSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw XDownloadError.pixivFetchFailed("無効なサーバー応答")
        }
        return (data, http.statusCode)
    }

    private func fetchJSONData(from url: URL, referer: String? = nil, cookieHeader: String? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.httpShouldHandleCookies = false
        if referer != nil {
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        } else {
            request.setValue("Folio/1.1.7", forHTTPHeaderField: "User-Agent")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let referer {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let cookieHeader, !cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw XDownloadError.postNotFoundOrRestricted
        }
        return data
    }

    private func downloadImage(
        candidates: [URL],
        toDirectory dir: URL,
        index: Int,
        referer: String? = nil,
        cookieHeader: String? = nil,
        filePrefix: String = "x_image"
    ) async throws -> URL {
        var lastError: String = "HTTPエラー"
        let session = referer != nil ? Self.pixivSession : URLSession.shared

        for candidate in candidates {
            var request = URLRequest(url: candidate)
            request.timeoutInterval = 25
            request.httpShouldHandleCookies = false
            request.setValue(
                referer != nil
                    ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
                    : "Folio/1.1.7",
                forHTTPHeaderField: "User-Agent"
            )
            if let referer {
                request.setValue(referer, forHTTPHeaderField: "Referer")
            }
            if let cookieHeader, !cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }

            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                    lastError = "HTTPステータス異常"
                    continue
                }
                guard let ext = detectImageExtension(data: data, response: http, url: candidate) else {
                    lastError = "画像データとして認識できませんでした"
                    continue
                }

                let fileURL = dir.appendingPathComponent(String(format: "\(filePrefix)_%02d.%@", index, ext))
                try data.write(to: fileURL, options: [.atomic])
                return fileURL
            } catch {
                lastError = error.localizedDescription
            }
        }

        throw XDownloadError.downloadFailed(lastError)
    }

    private func detectImageExtension(data: Data, response: HTTPURLResponse, url: URL) -> String? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let utiString = CGImageSourceGetType(source) as String?,
           let type = UTType(utiString),
           type.conforms(to: .image),
           let ext = type.preferredFilenameExtension {
            return ext.lowercased()
        }
        if let mime = response.mimeType?.lowercased(),
           let type = UTType(mimeType: mime),
           type.conforms(to: .image),
           let ext = type.preferredFilenameExtension {
            return ext.lowercased()
        }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let format = comps.queryItems?.first(where: { $0.name == "format" })?.value?.lowercased(),
           ["jpg", "jpeg", "png", "webp", "gif"].contains(format) {
            return format
        }
        let ext = url.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp", "gif"].contains(ext) ? ext : nil
    }
}
