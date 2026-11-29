import AppKit
import CryptoKit
import Foundation
import Observation

public struct GitHubReleaseInfo: Equatable, Sendable {
    public let tagName: String
    public let version: String
    public let releaseURL: URL
    public let dmgDownloadURL: URL?
    public let dmgFileName: String?
    public let dmgSizeBytes: Int64?
    public let checksumsDownloadURL: URL?
    public let expectedSha256: String?
    public let releaseNotes: String

    public init(
        tagName: String,
        version: String,
        releaseURL: URL,
        dmgDownloadURL: URL?,
        dmgFileName: String?,
        dmgSizeBytes: Int64?,
        checksumsDownloadURL: URL? = nil,
        expectedSha256: String? = nil,
        releaseNotes: String
    ) {
        self.tagName = tagName
        self.version = version
        self.releaseURL = releaseURL
        self.dmgDownloadURL = dmgDownloadURL
        self.dmgFileName = dmgFileName
        self.dmgSizeBytes = dmgSizeBytes
        self.checksumsDownloadURL = checksumsDownloadURL
        self.expectedSha256 = expectedSha256
        self.releaseNotes = releaseNotes
    }
}

public enum UpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(GitHubReleaseInfo)
    case downloading
    case verifying
    case installing
    case error(String)
}

@MainActor
@Observable
public final class AppUpdater {
    public private(set) var status: UpdateStatus = .idle
    public private(set) var downloadProgress: Double = 0
    public var isUpdateSheetPresented: Bool = false

    public var autoCheckOnLaunch: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckOnLaunch, forKey: Self.autoCheckDefaultsKey)
        }
    }

    private static let autoCheckDefaultsKey = "Folio.AutoCheckUpdatesOnLaunch"
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/burugou05-wq/Folio/releases/latest")!

    public let currentVersion: String
    private var hasPerformedLaunchCheck = false

    public init(currentVersion: String? = nil) {
        if let currentVersion {
            self.currentVersion = currentVersion
        } else {
            self.currentVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.10"
        }

        if UserDefaults.standard.object(forKey: Self.autoCheckDefaultsKey) == nil {
            self.autoCheckOnLaunch = true
        } else {
            self.autoCheckOnLaunch = UserDefaults.standard.bool(forKey: Self.autoCheckDefaultsKey)
        }
    }

    public var availableRelease: GitHubReleaseInfo? {
        if case .available(let info) = status {
            return info
        }
        return nil
    }

    public func performLaunchCheckIfNeeded() {
        guard autoCheckOnLaunch, !hasPerformedLaunchCheck else { return }
        hasPerformedLaunchCheck = true
        Task {
            await checkForUpdates(userInitiated: false)
        }
    }

    public func checkForUpdates(userInitiated: Bool) async {
        if case .checking = status { return }
        if case .downloading = status { return }
        if case .verifying = status { return }
        if case .installing = status { return }

        status = .checking
        if userInitiated {
            isUpdateSheetPresented = true
        }

        do {
            var request = URLRequest(url: Self.latestReleaseAPI)
            request.timeoutInterval = 12
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Folio/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw NSError(
                    domain: "AppUpdater",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "GitHub Releases から最新情報を取得できませんでした。"]
                )
            }

            guard let release = Self.parseLatestReleaseJSON(data) else {
                throw NSError(
                    domain: "AppUpdater",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "リリース情報の解析に失敗しました。"]
                )
            }

            if Self.isVersion(release.version, newerThan: currentVersion) {
                status = .available(release)
                isUpdateSheetPresented = true
            } else {
                status = .upToDate(currentVersion: currentVersion)
            }
        } catch {
            if userInitiated {
                status = .error(error.localizedDescription)
                isUpdateSheetPresented = true
            } else {
                status = .idle
            }
        }
    }

    public func installAvailableUpdate() async {
        guard let release = availableRelease else { return }
        guard let dmgURL = release.dmgDownloadURL else {
            NSWorkspace.shared.open(release.releaseURL)
            return
        }

        status = .downloading
        downloadProgress = 0
        do {
            var expectedHash = release.expectedSha256
            if (expectedHash ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let checksumsURL = release.checksumsDownloadURL,
               let dmgFileName = release.dmgFileName {
                var sumReq = URLRequest(url: checksumsURL)
                sumReq.timeoutInterval = 15
                sumReq.setValue("Folio/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                if let (sumData, sumResp) = try? await URLSession.shared.data(for: sumReq),
                   let http = sumResp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                   let sumText = String(data: sumData, encoding: .utf8) {
                    expectedHash = Self.parseSha256ForFile(sumText, fileName: dmgFileName)
                }
            }

            let tempDMGURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(release.dmgFileName ?? "Folio-update.dmg")
            try? FileManager.default.removeItem(at: tempDMGURL)

            var request = URLRequest(url: dmgURL)
            request.timeoutInterval = 120
            request.setValue("Folio/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let dlHelper = DownloadTaskHelper(fallbackTotalBytes: release.dmgSizeBytes ?? -1) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.downloadProgress = progress
                }
            }
            _ = try await dlHelper.download(request: request, destinationURL: tempDMGURL)
            downloadProgress = 1.0

            if let expectedHash, !expectedHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                status = .verifying
                let actualHash = try await Task.detached(priority: .userInitiated) {
                    try Self.computeSHA256Hex(for: tempDMGURL)
                }.value
                if actualHash.lowercased() != expectedHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                    try? FileManager.default.removeItem(at: tempDMGURL)
                    throw NSError(
                        domain: "AppUpdater",
                        code: 7,
                        userInfo: [NSLocalizedDescriptionKey: "更新パッケージの SHA-256 検証に失敗しました（期待値: \(expectedHash), 実測値: \(actualHash)）。"]
                    )
                }
            }

            status = .installing

            let currentBundleURL = Bundle.main.bundleURL
            let canReplaceRunningApp = currentBundleURL.pathExtension.lowercased() == "app"
                && FileManager.default.isWritableFile(atPath: currentBundleURL.deletingLastPathComponent().path)

            if !canReplaceRunningApp {
                // e.g. running from swift run or read-only volume: open DMG directly for user drag-install
                NSWorkspace.shared.open(tempDMGURL)
                status = .available(release)
                isUpdateSheetPresented = false
                return
            }

            try Self.mountCopyAndRelaunch(dmgURL: tempDMGURL, destinationAppURL: currentBundleURL)

            // Dismiss SwiftUI/AppKit modal sheets first so NSApplication.terminate is never blocked
            isUpdateSheetPresented = false
            for window in NSApplication.shared.windows {
                if let sheet = window.attachedSheet {
                    window.endSheet(sheet)
                }
            }
            try? await Task.sleep(for: .milliseconds(150))

            NSApplication.shared.terminate(nil)

            // Guaranteed exit fallback in case AppKit defers termination
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                Darwin.exit(0)
            }
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    // MARK: - Helpers (Testable)

    public static func parseLatestReleaseJSON(_ data: Data) -> GitHubReleaseInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = root["tag_name"] as? String,
              let htmlURLString = root["html_url"] as? String,
              let htmlURL = URL(string: htmlURLString) else {
            return nil
        }

        let draft = root["draft"] as? Bool ?? false
        let prerelease = root["prerelease"] as? Bool ?? false
        if draft || prerelease {
            return nil
        }

        let cleanVersion = tagName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)

        var dmgURL: URL?
        var dmgName: String?
        var dmgSize: Int64?
        var checksumsURL: URL?

        if let assets = root["assets"] as? [[String: Any]] {
            for asset in assets {
                let name = asset["name"] as? String ?? ""
                let lower = name.lowercased()
                guard let urlStr = asset["browser_download_url"] as? String,
                      let url = URL(string: urlStr) else { continue }

                if lower == "sha256sums.txt" || lower == "checksums.txt" || lower.hasSuffix(".sha256") {
                    if checksumsURL == nil {
                        checksumsURL = url
                    }
                    continue
                }

                if lower.hasSuffix(".dmg"), dmgURL == nil {
                    dmgURL = url
                    dmgName = name
                    dmgSize = (asset["size"] as? NSNumber)?.int64Value
                }
            }
        }

        let body = (root["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let expectedSha256 = dmgName.flatMap { parseSha256ForFile(body, fileName: $0) }

        return GitHubReleaseInfo(
            tagName: tagName,
            version: cleanVersion,
            releaseURL: htmlURL,
            dmgDownloadURL: dmgURL,
            dmgFileName: dmgName,
            dmgSizeBytes: dmgSize,
            checksumsDownloadURL: checksumsURL,
            expectedSha256: expectedSha256,
            releaseNotes: body
        )
    }

    public static func parseSha256ForFile(_ text: String, fileName: String) -> String? {
        let trimmedName = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !trimmedName.isEmpty else { return nil }

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.localizedCaseInsensitiveContains(trimmedName) else { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "*" })
            for part in parts {
                if part.count == 64 && part.allSatisfy(\.isHexDigit) {
                    return String(part).lowercased()
                }
            }
        }
        return nil
    }

    nonisolated public static func computeSHA256Hex(for fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = parseVersionComponents(candidate)
        let b = parseVersionComponents(current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv {
                return av > bv
            }
        }
        return false
    }

    private static func parseVersionComponents(_ version: String) -> [Int] {
        let cleaned = version
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
        return cleaned
            .split(separator: ".")
            .map { part in
                let digits = part.prefix(while: { $0.isNumber })
                return Int(digits) ?? 0
            }
    }

    private static func mountCopyAndRelaunch(dmgURL: URL, destinationAppURL: URL) throws {
        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmgURL.path, "-nobrowse", "-readonly", "-plist"]
        let pipe = Pipe()
        attach.standardOutput = pipe
        try attach.run()
        attach.waitUntilExit()

        guard attach.terminationStatus == 0 else {
            throw NSError(
                domain: "AppUpdater",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "ダウンロードした DMG をマウントできませんでした。"]
            )
        }

        let plistData = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPoint = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw NSError(
                domain: "AppUpdater",
                code: 5,
                userInfo: [NSLocalizedDescriptionKey: "DMG のマウント先を特定できませんでした。"]
            )
        }

        let sourceAppURL = URL(fileURLWithPath: mountPoint).appendingPathComponent("Folio.app")
        guard FileManager.default.fileExists(atPath: sourceAppURL.path) else {
            detachVolume(mountPoint: mountPoint)
            throw NSError(
                domain: "AppUpdater",
                code: 6,
                userInfo: [NSLocalizedDescriptionKey: "DMG 内に Folio.app が見つかりませんでした。"]
            )
        }

        let pid = ProcessInfo.processInfo.processIdentifier
        let srcQ = shellQuote(sourceAppURL.path)
        let dstQ = shellQuote(destinationAppURL.path)
        let mntQ = shellQuote(mountPoint)
        let dmgQ = shellQuote(dmgURL.path)
        let script = """
        #!/bin/sh
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        /bin/rm -rf \(dstQ)
        /usr/bin/ditto \(srcQ) \(dstQ)
        /usr/bin/xattr -dr com.apple.quarantine \(dstQ) >/dev/null 2>&1 || true
        /usr/bin/hdiutil detach \(mntQ) -quiet || /usr/bin/hdiutil detach \(mntQ) -force >/dev/null 2>&1 || true
        /bin/rm -f \(dmgQ)
        /usr/bin/open -n \(dstQ)
        /bin/rm -f "$0"
        
        """

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("folio-update-\(UUID().uuidString).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let runner = Process()
        runner.executableURL = URL(fileURLWithPath: "/bin/sh")
        runner.arguments = [scriptURL.path]
        runner.standardInput = FileHandle.nullDevice
        runner.standardOutput = FileHandle.nullDevice
        runner.standardError = FileHandle.nullDevice
        try runner.run()
    }

    private static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func detachVolume(mountPoint: String) {
        let detach = Process()
        detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        detach.arguments = ["detach", mountPoint, "-quiet"]
        try? detach.run()
        detach.waitUntilExit()
    }
}

private final class DownloadTaskHelper: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let fallbackTotalBytes: Int64
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var lastReportedProgress: Double = -1

    init(fallbackTotalBytes: Int64, onProgress: @escaping @Sendable (Double) -> Void) {
        self.fallbackTotalBytes = fallbackTotalBytes
        self.onProgress = onProgress
    }

    func download(request: URLRequest, destinationURL: URL) async throws -> URL {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let tempLocation = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            lock.lock()
            self.continuation = cont
            lock.unlock()
            let task = session.downloadTask(with: request)
            task.resume()
        }

        try? FileManager.default.removeItem(at: destinationURL)
        try FileManager.default.moveItem(at: tempLocation, to: destinationURL)
        return destinationURL
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : fallbackTotalBytes
        guard total > 0 else { return }
        let progress = min(max(Double(totalBytesWritten) / Double(total), 0), 1)
        lock.lock()
        let shouldReport = (progress - lastReportedProgress) >= 0.01 || progress >= 1.0
        if shouldReport {
            lastReportedProgress = progress
        }
        lock.unlock()
        if shouldReport {
            onProgress(progress)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(with: .failure(NSError(
                domain: "AppUpdater",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "DMG のダウンロードに失敗しました (HTTP \(http.statusCode))。"]
            )))
            return
        }

        let stagedTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("folio-dl-\(UUID().uuidString).dmg")
        do {
            try FileManager.default.moveItem(at: location, to: stagedTemp)
            finish(with: .success(stagedTemp))
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(with: .failure(error))
        }
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }
}
