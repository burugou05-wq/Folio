import Foundation

public struct DriveFile: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var mimeType: String
    public var parents: [String]?
    public var modifiedTime: Date?
    public var size: String?
    public var md5Checksum: String?
    public var appProperties: [String: String]?
    public var trashed: Bool?

    public init(
        id: String,
        name: String,
        mimeType: String,
        parents: [String]? = nil,
        modifiedTime: Date? = nil,
        size: String? = nil,
        md5Checksum: String? = nil,
        appProperties: [String: String]? = nil,
        trashed: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.parents = parents
        self.modifiedTime = modifiedTime
        self.size = size
        self.md5Checksum = md5Checksum
        self.appProperties = appProperties
        self.trashed = trashed
    }

    public var isFolder: Bool {
        mimeType == GoogleDriveClient.folderMimeType
    }

    public var parsedSize: Int64? {
        size.flatMap(Int64.init)
    }
}

public struct DriveRootStructure: Equatable, Sendable {
    public var rootFolderId: String
    public var artworksFolderId: String
    public var tombstonesFolderId: String
    public var manifestFileId: String?

    public init(
        rootFolderId: String,
        artworksFolderId: String,
        tombstonesFolderId: String,
        manifestFileId: String? = nil
    ) {
        self.rootFolderId = rootFolderId
        self.artworksFolderId = artworksFolderId
        self.tombstonesFolderId = tombstonesFolderId
        self.manifestFileId = manifestFileId
    }
}

public protocol GoogleDriveTransport: Sendable {
    func ensureRootStructure(
        cachedRootId: String?,
        cachedArtworksId: String?,
        cachedTombstonesId: String?
    ) async throws -> DriveRootStructure

    func listFolioFiles() async throws -> [DriveFile]

    func createFolder(
        name: String,
        parentId: String,
        appProperties: [String: String]
    ) async throws -> DriveFile

    func uploadFile(
        name: String,
        mimeType: String,
        parentId: String,
        data: Data,
        appProperties: [String: String],
        existingFileId: String?
    ) async throws -> DriveFile

    func downloadData(fileId: String) async throws -> Data

    func trashFile(fileId: String) async throws
}

public enum GoogleDriveError: LocalizedError, Sendable {
    case unauthorized
    case apiError(statusCode: Int, message: String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "Google Drive の認証が期限切れか無効です。再サインインしてください。"
        case .apiError(let code, let message):
            return "Google Drive API エラー (HTTP \(code)): \(message)"
        case .invalidResponse:
            return "Google Drive からの応答を解析できませんでした。"
        }
    }
}

public final class GoogleDriveClient: GoogleDriveTransport, Sendable {
    public static let folderMimeType = "application/vnd.google-apps.folder"
    public static let rootFolderName = "Folio"
    public static let artworksFolderName = "Artworks"
    public static let tombstonesFolderName = "Tombstones"
    public static let manifestFileName = "sync-manifest.json"

    private let tokenProvider: @Sendable () async throws -> String
    private let session: URLSession
    private let usesCustomSession: Bool

    public init(
        session: URLSession? = nil,
        tokenProvider: @escaping @Sendable () async throws -> String
    ) {
        if let session {
            self.session = session
            self.usesCustomSession = true
        } else {
            self.session = Self.makeDriveSession()
            self.usesCustomSession = false
        }
        self.tokenProvider = tokenProvider
    }

    private static func makeDriveSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 180
        return URLSession(configuration: config)
    }

    public func ensureRootStructure(
        cachedRootId: String?,
        cachedArtworksId: String?,
        cachedTombstonesId: String?
    ) async throws -> DriveRootStructure {
        let allFiles = try await listFolioFiles()
        let byId = Dictionary(uniqueKeysWithValues: allFiles.map { ($0.id, $0) })

        let rootFolder: DriveFile
        if let cachedRootId,
           let cached = byId[cachedRootId],
           cached.isFolder,
           cached.trashed != true {
            rootFolder = cached
        } else if let existingRoot = allFiles.first(where: {
            $0.isFolder && $0.appProperties?["folioKind"] == "root"
        }) ?? allFiles.first(where: {
            $0.isFolder && $0.name == Self.rootFolderName
        }) {
            rootFolder = existingRoot
        } else {
            rootFolder = try await createFolder(
                name: Self.rootFolderName,
                parentId: "root",
                appProperties: [
                    "folioKind": "root",
                    "folioSchema": "\(PortableArtwork.currentSchemaVersion)"
                ]
            )
        }

        let artworksFolder: DriveFile
        if let cachedArtworksId,
           let cached = byId[cachedArtworksId],
           cached.isFolder,
           cached.parents?.contains(rootFolder.id) == true {
            artworksFolder = cached
        } else if let existing = allFiles.first(where: {
            $0.isFolder &&
            $0.parents?.contains(rootFolder.id) == true &&
            ($0.appProperties?["folioKind"] == "artworksRoot" || $0.name == Self.artworksFolderName)
        }) {
            artworksFolder = existing
        } else {
            artworksFolder = try await createFolder(
                name: Self.artworksFolderName,
                parentId: rootFolder.id,
                appProperties: [
                    "folioKind": "artworksRoot",
                    "folioSchema": "\(PortableArtwork.currentSchemaVersion)"
                ]
            )
        }

        let tombstonesFolder: DriveFile
        if let cachedTombstonesId,
           let cached = byId[cachedTombstonesId],
           cached.isFolder,
           cached.parents?.contains(rootFolder.id) == true {
            tombstonesFolder = cached
        } else if let existing = allFiles.first(where: {
            $0.isFolder &&
            $0.parents?.contains(rootFolder.id) == true &&
            ($0.appProperties?["folioKind"] == "tombstonesRoot" || $0.name == Self.tombstonesFolderName)
        }) {
            tombstonesFolder = existing
        } else {
            tombstonesFolder = try await createFolder(
                name: Self.tombstonesFolderName,
                parentId: rootFolder.id,
                appProperties: [
                    "folioKind": "tombstonesRoot",
                    "folioSchema": "\(PortableArtwork.currentSchemaVersion)"
                ]
            )
        }

        var manifestId = allFiles.first(where: {
            !$0.isFolder &&
            $0.parents?.contains(rootFolder.id) == true &&
            ($0.appProperties?["folioKind"] == "manifest" || $0.name == Self.manifestFileName)
        })?.id

        if manifestId == nil {
            let manifest = SyncManifest()
            let data = try FolioDateCodec.makeSyncEncoder().encode(manifest)
            let created = try await uploadFile(
                name: Self.manifestFileName,
                mimeType: "application/json",
                parentId: rootFolder.id,
                data: data,
                appProperties: [
                    "folioKind": "manifest",
                    "folioSchema": "\(PortableArtwork.currentSchemaVersion)"
                ],
                existingFileId: nil
            )
            manifestId = created.id
        }

        return DriveRootStructure(
            rootFolderId: rootFolder.id,
            artworksFolderId: artworksFolder.id,
            tombstonesFolderId: tombstonesFolder.id,
            manifestFileId: manifestId
        )
    }

    public func listFolioFiles() async throws -> [DriveFile] {
        var collected: [DriveFile] = []
        var pageToken: String?

        repeat {
            var components = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
            var items: [URLQueryItem] = [
                URLQueryItem(name: "q", value: "trashed = false"),
                URLQueryItem(
                    name: "fields",
                    value: "nextPageToken,files(id,name,mimeType,parents,modifiedTime,size,md5Checksum,appProperties,trashed)"
                ),
                URLQueryItem(name: "pageSize", value: "1000"),
                URLQueryItem(name: "spaces", value: "drive")
            ]
            if let pageToken {
                items.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            components.queryItems = items

            let data = try await authorizedRequest(url: components.url!, method: "GET")
            let decoded = try FolioDateCodec.makeSyncDecoder().decode(FileListResponse.self, from: data)
            collected.append(contentsOf: decoded.files)
            pageToken = decoded.nextPageToken
        } while pageToken != nil

        return collected
    }

    public func createFolder(
        name: String,
        parentId: String,
        appProperties: [String: String]
    ) async throws -> DriveFile {
        var components = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        components.queryItems = [
            URLQueryItem(name: "fields", value: "id,name,mimeType,parents,modifiedTime,size,md5Checksum,appProperties,trashed")
        ]
        let payload = CreateMetadataPayload(
            name: name,
            mimeType: Self.folderMimeType,
            parents: [parentId],
            appProperties: appProperties
        )
        let body = try JSONEncoder().encode(payload)
        let data = try await authorizedRequest(
            url: components.url!,
            method: "POST",
            contentType: "application/json; charset=utf-8",
            body: body
        )
        return try FolioDateCodec.makeSyncDecoder().decode(DriveFile.self, from: data)
    }

    public func uploadFile(
        name: String,
        mimeType: String,
        parentId: String,
        data: Data,
        appProperties: [String: String],
        existingFileId: String?
    ) async throws -> DriveFile {
        let boundary = "FolioDriveBoundary-\(UUID().uuidString)"
        let metadataJSON: Data
        let urlString: String
        let method: String

        if let existingFileId {
            let patch = UpdateMetadataPayload(
                name: name,
                mimeType: mimeType,
                appProperties: appProperties
            )
            metadataJSON = try JSONEncoder().encode(patch)
            urlString = "https://www.googleapis.com/upload/drive/v3/files/\(existingFileId)?uploadType=multipart&fields=id,name,mimeType,parents,modifiedTime,size,md5Checksum,appProperties,trashed"
            method = "PATCH"
        } else {
            let create = CreateMetadataPayload(
                name: name,
                mimeType: mimeType,
                parents: [parentId],
                appProperties: appProperties
            )
            metadataJSON = try JSONEncoder().encode(create)
            urlString = "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,mimeType,parents,modifiedTime,size,md5Checksum,appProperties,trashed"
            method = "POST"
        }

        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(metadataJSON)
        body.append(Data("\r\n--\(boundary)\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let responseData = try await authorizedRequest(
            url: URL(string: urlString)!,
            method: method,
            contentType: "multipart/related; boundary=\(boundary)",
            body: body
        )
        return try FolioDateCodec.makeSyncDecoder().decode(DriveFile.self, from: responseData)
    }

    public func downloadData(fileId: String) async throws -> Data {
        let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)?alt=media")!
        return try await authorizedRequest(url: url, method: "GET")
    }

    public func trashFile(fileId: String) async throws {
        let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)")!
        let body = Data("{\"trashed\":true}".utf8)
        _ = try await authorizedRequest(
            url: url,
            method: "PATCH",
            contentType: "application/json; charset=utf-8",
            body: body
        )
    }

    // MARK: - HTTP Helper

    private struct FileListResponse: Decodable {
        let nextPageToken: String?
        let files: [DriveFile]
    }

    private struct CreateMetadataPayload: Encodable {
        let name: String
        let mimeType: String
        let parents: [String]
        let appProperties: [String: String]
    }

    private struct UpdateMetadataPayload: Encodable {
        let name: String
        let mimeType: String
        let appProperties: [String: String]
    }

    private struct DriveErrorEnvelope: Decodable {
        struct ErrorDetail: Decodable {
            let message: String?
        }
        let error: ErrorDetail?
    }

    private func authorizedRequest(
        url: URL,
        method: String,
        contentType: String? = nil,
        body: Data? = nil
    ) async throws -> Data {
        let token = try await tokenProvider()
        let maxAttempts = 3
        var lastError: Error?

        for attempt in 1...maxAttempts {
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.timeoutInterval = 120
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let contentType {
                request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            }
            request.httpBody = body

            // Use a fresh ephemeral session on retries so a broken pooled HTTP/2 connection isn't reused
            let activeSession: URLSession
            let ephemeralSession: URLSession?
            if attempt > 1 && !usesCustomSession {
                let freshConfig = URLSessionConfiguration.ephemeral
                freshConfig.waitsForConnectivity = true
                freshConfig.timeoutIntervalForRequest = 60
                freshConfig.timeoutIntervalForResource = 180
                let fresh = URLSession(configuration: freshConfig)
                activeSession = fresh
                ephemeralSession = fresh
            } else {
                activeSession = session
                ephemeralSession = nil
            }
            defer { ephemeralSession?.finishTasksAndInvalidate() }

            do {
                let (data, response) = try await activeSession.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw GoogleDriveError.invalidResponse
                }
                if http.statusCode == 401 {
                    throw GoogleDriveError.unauthorized
                }
                if (http.statusCode == 429 || (500...504).contains(http.statusCode)) && attempt < maxAttempts {
                    try? await Task.sleep(for: .milliseconds(attempt * 500))
                    continue
                }
                guard (200...299).contains(http.statusCode) else {
                    let message = (try? JSONDecoder().decode(DriveErrorEnvelope.self, from: data).error?.message)
                        ?? String(data: data, encoding: .utf8)
                        ?? "Unknown error"
                    throw GoogleDriveError.apiError(statusCode: http.statusCode, message: message)
                }
                return data
            } catch let urlError as URLError where Self.isTransientNetworkError(urlError) && attempt < maxAttempts {
                lastError = urlError
                try? await Task.sleep(for: .milliseconds(attempt * 400))
            } catch {
                let nsErr = error as NSError
                if nsErr.domain == NSURLErrorDomain,
                   Self.isTransientNetworkError(URLError(URLError.Code(rawValue: nsErr.code))),
                   attempt < maxAttempts {
                    lastError = error
                    try? await Task.sleep(for: .milliseconds(attempt * 400))
                    continue
                }
                throw error
            }
        }

        throw lastError ?? GoogleDriveError.invalidResponse
    }

    private static func isTransientNetworkError(_ error: URLError) -> Bool {
        switch error.code {
        case .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet:
            return true
        default:
            return false
        }
    }
}
