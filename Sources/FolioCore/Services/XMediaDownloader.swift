import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum XLinkKind: Equatable, Sendable {
    case post(screenName: String?, statusID: String, canonicalURL: String)
    case directMedia(URL)
}

public struct XDownloadResult: Sendable {
    public let imageURLs: [URL]
    public let suggestedTitle: String
    public let suggestedArtist: String
    public let sourceLink: SourceLink?
    public let note: String
    public let stagingDirectory: URL
}

public enum XDownloadError: LocalizedError, Sendable {
    case emptyInput
    case unsupportedURL
    case postNotFoundOrRestricted
    case noImagesInPost
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "X の投稿 URL または画像 URL を入力してください。"
        case .unsupportedURL:
            return "対応していない URL です。x.com / twitter.com の投稿リンク、または pbs.twimg.com の画像リンクを入力してください。"
        case .postNotFoundOrRestricted:
            return "投稿を取得できませんでした。非公開アカウント・年齢制限・削除済み、または一時的な通信エラーの可能性があります。"
        case .noImagesInPost:
            return "この投稿にはダウンロードできる画像が含まれていませんでした。"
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

    public func download(fromInput input: String) async throws -> XDownloadResult {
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
            // If there's a post URL, resolve the post metadata & all images inside it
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
                    sourceLink: SourceLink(urlString: postData.canonicalURL, label: "X"),
                    note: postData.note,
                    stagingDirectory: stagingDir
                )
            }

            // Otherwise, treat all classified items as direct pbs.twimg.com media links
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

    // MARK: - HTTP Fetch Helpers

    private func fetchJSONData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Folio/1.0.1", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw XDownloadError.postNotFoundOrRestricted
        }
        return data
    }

    private func downloadImage(candidates: [URL], toDirectory dir: URL, index: Int) async throws -> URL {
        var lastError: String = "HTTPエラー"

        for candidate in candidates {
            var request = URLRequest(url: candidate)
            request.timeoutInterval = 20
            request.setValue("Folio/1.0.1", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                    lastError = "HTTPステータス異常"
                    continue
                }
                guard let ext = detectImageExtension(data: data, response: http, url: candidate) else {
                    lastError = "画像データとして認識できませんでした"
                    continue
                }

                let fileURL = dir.appendingPathComponent(String(format: "x_image_%02d.%@", index, ext))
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
