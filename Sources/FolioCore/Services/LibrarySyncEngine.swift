import Foundation

public struct SyncExecutionResult: Sendable {
    public var artworks: [Artwork]
    public var syncState: SyncState
    public var summary: SyncSummary
    public var artworkIDsNeedingVisualIndex: [UUID]

    public init(
        artworks: [Artwork],
        syncState: SyncState,
        summary: SyncSummary,
        artworkIDsNeedingVisualIndex: [UUID]
    ) {
        self.artworks = artworks
        self.syncState = syncState
        self.summary = summary
        self.artworkIDsNeedingVisualIndex = artworkIDsNeedingVisualIndex
    }
}

public final class LibrarySyncEngine: Sendable {
    private let transport: any GoogleDriveTransport
    private let dateEqualityTolerance: TimeInterval = 0.05

    public init(transport: any GoogleDriveTransport) {
        self.transport = transport
    }

    public func sync(
        localArtworks: [Artwork],
        syncState initialState: SyncState,
        storage: LibraryStorage,
        onProgress: @Sendable (String) async -> Void = { _ in }
    ) async throws -> SyncExecutionResult {
        var state = initialState
        var summary = SyncSummary()
        var needsVisualIndex: [UUID] = []

        await onProgress("Google Drive の Folio フォルダを確認しています...")
        let root = try await transport.ensureRootStructure(
            cachedRootId: state.rootFolderId,
            cachedArtworksId: state.artworksFolderId,
            cachedTombstonesId: state.tombstonesFolderId
        )
        state.rootFolderId = root.rootFolderId
        state.artworksFolderId = root.artworksFolderId
        state.tombstonesFolderId = root.tombstonesFolderId

        await onProgress("リモートライブラリの一覧を取得しています...")
        let allFiles = try await transport.listFolioFiles()
        let remoteIndex = buildRemoteIndex(files: allFiles, root: root)

        var workingByID = Dictionary(uniqueKeysWithValues: localArtworks.map { ($0.id, $0) })
        let localOrder = localArtworks.map(\.id)
        var newlyAddedIDs: [UUID] = []

        var allKnownIDs = Set(workingByID.keys)
        allKnownIDs.formUnion(remoteIndex.artworkFolders.keys)
        allKnownIDs.formUnion(remoteIndex.tombstones.keys)
        for key in state.pendingDeletions.keys {
            if let uuid = UUID(uuidString: key) {
                allKnownIDs.insert(uuid)
            }
        }

        let sortedIDs = allKnownIDs.sorted { $0.uuidString < $1.uuidString }
        let total = max(sortedIDs.count, 1)

        for (offset, artworkID) in sortedIDs.enumerated() {
            let local = workingByID[artworkID]
            let remoteFolder = remoteIndex.artworkFolders[artworkID]
            let remoteChildren = remoteFolder.map { remoteIndex.childrenByParent[$0.id] ?? [] } ?? []
            let remoteMetaFile = remoteChildren.first(where: {
                !$0.isFolder && ($0.appProperties?["folioKind"] == "artworkMeta" || $0.name == "artwork.json")
            })
            let remoteTombstoneFile = remoteIndex.tombstones[artworkID]
            let localDeletedAt = state.pendingDeletionDate(for: artworkID)

            // Resolve remote updatedAt if metadata file exists
            var remoteUpdatedAt: Date?
            if let remoteMetaFile {
                if let prop = remoteMetaFile.appProperties?["updatedAt"],
                   let parsed = FolioDateCodec.date(from: prop) {
                    remoteUpdatedAt = parsed
                } else {
                    remoteUpdatedAt = remoteMetaFile.modifiedTime
                }
            }

            // Resolve remote tombstone timestamp if present
            var remoteDeletedAt: Date?
            if let remoteTombstoneFile {
                if let prop = remoteTombstoneFile.appProperties?["deletedAt"],
                   let parsed = FolioDateCodec.date(from: prop) {
                    remoteDeletedAt = parsed
                } else if let data = try? await transport.downloadData(fileId: remoteTombstoneFile.id),
                          let decoded = try? FolioDateCodec.makeSyncDecoder().decode(ArtworkTombstone.self, from: data) {
                    remoteDeletedAt = decoded.deletedAt
                } else {
                    remoteDeletedAt = remoteTombstoneFile.modifiedTime ?? Date.distantPast
                }
            }

            let previousRecord = state.record(for: artworkID)

            // 1. Evaluate deletions / tombstones first
            let effectiveDeletedAt = [localDeletedAt, remoteDeletedAt].compactMap { $0 }.max()
            if let deletedAt = effectiveDeletedAt {
                let localEditedAfterDelete = local.map { isDate($0.updatedAt, newerThan: deletedAt) } ?? false
                let remoteChangedSinceLastSync = previousRecord.map { record in
                    remoteUpdatedAt.map { isDate($0, newerThan: record.lastSyncedUpdatedAt) } ?? false
                } ?? (remoteUpdatedAt != nil)
                let remoteEditedAfterDelete = remoteChangedSinceLastSync && (remoteUpdatedAt.map { isDate($0, newerThan: deletedAt) } ?? false)

                if !localEditedAfterDelete && !remoteEditedAfterDelete {
                    if let localDeletedAt {
                        await onProgress("削除を Drive に反映しています (\(offset + 1)/\(total))...")
                        if let remoteFolder {
                            try await transport.trashFile(fileId: remoteFolder.id)
                        }
                        if remoteTombstoneFile == nil {
                            let tombstone = ArtworkTombstone(
                                artworkId: artworkID,
                                deletedAt: localDeletedAt,
                                deletedByDeviceId: state.deviceId
                            )
                            let data = try FolioDateCodec.makeSyncEncoder().encode(tombstone)
                            _ = try await transport.uploadFile(
                                name: "\(artworkID.uuidString).json",
                                mimeType: "application/json",
                                parentId: root.tombstonesFolderId,
                                data: data,
                                appProperties: [
                                    "folioKind": "tombstone",
                                    "artworkId": artworkID.uuidString,
                                    "deletedAt": FolioDateCodec.string(from: localDeletedAt),
                                    "folioSchema": "\(PortableArtwork.currentSchemaVersion)"
                                ],
                                existingFileId: nil
                            )
                        }
                        state.clearPendingDeletion(for: artworkID)
                        state.removeRecord(for: artworkID)
                        summary.deletedRemotelyCount += 1
                    } else if local != nil {
                        await onProgress("リモート削除をローカルに反映しています (\(offset + 1)/\(total))...")
                        workingByID.removeValue(forKey: artworkID)
                        storage.removeArtworkDirectory(artworkID: artworkID)
                        state.removeRecord(for: artworkID)
                        summary.deletedLocallyCount += 1
                    } else {
                        state.removeRecord(for: artworkID)
                        summary.skippedCount += 1
                    }
                    continue
                } else {
                    // An edit happened after the tombstone timestamp; clear stale pending deletion
                    state.clearPendingDeletion(for: artworkID)
                }
            }

            // 2. Compare local vs remote
            switch (local, remoteFolder, remoteMetaFile) {
            case let (.some(localArtwork), .some(folder), .some(metaFile)):
                // If appProperties lacked updatedAt and modifiedTime wasn't provided, download meta to inspect
                let resolvedRemoteUpdatedAt: Date
                var prefetchedPortable: PortableArtwork?
                if let remoteUpdatedAt {
                    resolvedRemoteUpdatedAt = remoteUpdatedAt
                } else {
                    let metaData = try await transport.downloadData(fileId: metaFile.id)
                    let portable = try FolioDateCodec.makeSyncDecoder().decode(PortableArtwork.self, from: metaData)
                    prefetchedPortable = portable
                    resolvedRemoteUpdatedAt = portable.updatedAt
                }

                let localChanged: Bool
                let remoteChanged: Bool
                if let previousRecord {
                    localChanged = isDate(localArtwork.updatedAt, newerThan: previousRecord.lastSyncedUpdatedAt)
                    remoteChanged = isDate(resolvedRemoteUpdatedAt, newerThan: previousRecord.lastSyncedUpdatedAt)
                } else {
                    localChanged = true
                    remoteChanged = true
                }

                if !localChanged && !remoteChanged {
                    summary.skippedCount += 1
                } else if localChanged && !remoteChanged {
                    await onProgress("「\(localArtwork.displayTitle)」をアップロードしています...")
                    let record = try await uploadArtwork(
                        localArtwork,
                        existingFolder: folder,
                        existingChildren: remoteChildren,
                        artworksFolderId: root.artworksFolderId,
                        storage: storage
                    )
                    state.setRecord(record, for: artworkID)
                    summary.uploadedCount += 1
                } else if !localChanged && remoteChanged {
                    await onProgress("「\(localArtwork.displayTitle)」の更新をダウンロードしています...")
                    let (downloaded, needsIndex) = try await downloadArtwork(
                        artworkID: artworkID,
                        folder: folder,
                        metaFile: metaFile,
                        prefetchedPortable: prefetchedPortable,
                        children: remoteChildren,
                        existingLocal: localArtwork,
                        storage: storage
                    )
                    workingByID[artworkID] = downloaded
                    if needsIndex {
                        needsVisualIndex.append(artworkID)
                    }
                    state.setRecord(
                        SyncedArtworkRecord(
                            artworkId: artworkID,
                            lastSyncedUpdatedAt: downloaded.updatedAt,
                            driveFolderId: folder.id,
                            driveMetadataFileId: metaFile.id,
                            coverPageId: downloaded.coverPage?.id
                        ),
                        for: artworkID
                    )
                    summary.downloadedCount += 1
                } else {
                    // Both changed (or first sync with same UUID on both sides): Last-Write-Wins
                    if isDate(localArtwork.updatedAt, newerThan: resolvedRemoteUpdatedAt) {
                        await onProgress("「\(localArtwork.displayTitle)」をアップロードしています...")
                        let record = try await uploadArtwork(
                            localArtwork,
                            existingFolder: folder,
                            existingChildren: remoteChildren,
                            artworksFolderId: root.artworksFolderId,
                            storage: storage
                        )
                        state.setRecord(record, for: artworkID)
                        summary.uploadedCount += 1
                    } else if isDate(resolvedRemoteUpdatedAt, newerThan: localArtwork.updatedAt) {
                        await onProgress("「\(localArtwork.displayTitle)」の更新をダウンロードしています...")
                        let (downloaded, needsIndex) = try await downloadArtwork(
                            artworkID: artworkID,
                            folder: folder,
                            metaFile: metaFile,
                            prefetchedPortable: prefetchedPortable,
                            children: remoteChildren,
                            existingLocal: localArtwork,
                            storage: storage
                        )
                        workingByID[artworkID] = downloaded
                        if needsIndex {
                            needsVisualIndex.append(artworkID)
                        }
                        state.setRecord(
                            SyncedArtworkRecord(
                                artworkId: artworkID,
                                lastSyncedUpdatedAt: downloaded.updatedAt,
                                driveFolderId: folder.id,
                                driveMetadataFileId: metaFile.id,
                                coverPageId: downloaded.coverPage?.id
                            ),
                            for: artworkID
                        )
                        summary.downloadedCount += 1
                    } else {
                        // Same updatedAt: ensure sync record is recorded
                        state.setRecord(
                            SyncedArtworkRecord(
                                artworkId: artworkID,
                                lastSyncedUpdatedAt: localArtwork.updatedAt,
                                driveFolderId: folder.id,
                                driveMetadataFileId: metaFile.id,
                                coverPageId: localArtwork.coverPage?.id
                            ),
                            for: artworkID
                        )
                        summary.skippedCount += 1
                    }
                }

            case let (.some(localArtwork), _, .none):
                // If previously synced and untouched locally, but folder disappeared from Drive (manual Drive deletion), remove locally
                if let previousRecord,
                   remoteFolder == nil,
                   !isDate(localArtwork.updatedAt, newerThan: previousRecord.lastSyncedUpdatedAt) {
                    await onProgress("Drive から削除された作品を整理しています...")
                    workingByID.removeValue(forKey: artworkID)
                    storage.removeArtworkDirectory(artworkID: artworkID)
                    state.removeRecord(for: artworkID)
                    summary.deletedLocallyCount += 1
                } else {
                    await onProgress("「\(localArtwork.displayTitle)」をアップロードしています...")
                    let record = try await uploadArtwork(
                        localArtwork,
                        existingFolder: remoteFolder,
                        existingChildren: remoteChildren,
                        artworksFolderId: root.artworksFolderId,
                        storage: storage
                    )
                    state.setRecord(record, for: artworkID)
                    summary.uploadedCount += 1
                }

            case let (.none, .some(folder), .some(metaFile)):
                await onProgress("新しい作品をダウンロードしています (\(offset + 1)/\(total))...")
                let (downloaded, needsIndex) = try await downloadArtwork(
                    artworkID: artworkID,
                    folder: folder,
                    metaFile: metaFile,
                    prefetchedPortable: nil,
                    children: remoteChildren,
                    existingLocal: nil,
                    storage: storage
                )
                workingByID[artworkID] = downloaded
                newlyAddedIDs.append(artworkID)
                if needsIndex {
                    needsVisualIndex.append(artworkID)
                }
                state.setRecord(
                    SyncedArtworkRecord(
                        artworkId: artworkID,
                        lastSyncedUpdatedAt: downloaded.updatedAt,
                        driveFolderId: folder.id,
                        driveMetadataFileId: metaFile.id,
                        coverPageId: downloaded.coverPage?.id
                    ),
                    for: artworkID
                )
                summary.downloadedCount += 1

            default:
                summary.skippedCount += 1
            }
        }

        // Preserve existing order, prepend newly downloaded artworks sorted newest-first
        var mergedArtworks: [Artwork] = []
        let newSet = Set(newlyAddedIDs)
        let sortedNew = newlyAddedIDs
            .compactMap { workingByID[$0] }
            .sorted { $0.createdAt > $1.createdAt }
        mergedArtworks.append(contentsOf: sortedNew)
        for id in localOrder where !newSet.contains(id) {
            if let item = workingByID[id] {
                mergedArtworks.append(item)
            }
        }

        state.lastSyncedAt = Date()
        summary.completedAt = state.lastSyncedAt ?? Date()

        return SyncExecutionResult(
            artworks: mergedArtworks,
            syncState: state,
            summary: summary,
            artworkIDsNeedingVisualIndex: needsVisualIndex
        )
    }

    // MARK: - Remote Index

    private struct RemoteIndex {
        var artworkFolders: [UUID: DriveFile]
        var tombstones: [UUID: DriveFile]
        var childrenByParent: [String: [DriveFile]]
    }

    private func buildRemoteIndex(files: [DriveFile], root: DriveRootStructure) -> RemoteIndex {
        var artworkFolders: [UUID: DriveFile] = [:]
        var tombstones: [UUID: DriveFile] = [:]
        var childrenByParent: [String: [DriveFile]] = [:]

        for file in files {
            guard file.trashed != true else { continue }
            for parentId in file.parents ?? [] {
                childrenByParent[parentId, default: []].append(file)
            }

            if file.isFolder, file.parents?.contains(root.artworksFolderId) == true {
                let rawID = file.appProperties?["artworkId"] ?? file.name
                if let uuid = UUID(uuidString: rawID) {
                    artworkFolders[uuid] = file
                }
            } else if !file.isFolder, file.parents?.contains(root.tombstonesFolderId) == true {
                let baseName = file.name.hasSuffix(".json") ? String(file.name.dropLast(5)) : file.name
                let rawID = file.appProperties?["artworkId"] ?? baseName
                if let uuid = UUID(uuidString: rawID) {
                    tombstones[uuid] = file
                }
            }
        }

        return RemoteIndex(
            artworkFolders: artworkFolders,
            tombstones: tombstones,
            childrenByParent: childrenByParent
        )
    }

    // MARK: - Upload & Download Helpers

    private func uploadArtwork(
        _ artwork: Artwork,
        existingFolder: DriveFile?,
        existingChildren: [DriveFile],
        artworksFolderId: String,
        storage: LibraryStorage
    ) async throws -> SyncedArtworkRecord {
        let folder: DriveFile
        if let existingFolder {
            folder = existingFolder
        } else {
            folder = try await transport.createFolder(
                name: artwork.id.uuidString,
                parentId: artworksFolderId,
                appProperties: [
                    "folioKind": "artworkFolder",
                    "artworkId": artwork.id.uuidString,
                    "folioSchema": "\(PortableArtwork.currentSchemaVersion)"
                ]
            )
        }

        let existingMetaFile = existingChildren.first(where: {
            !$0.isFolder && ($0.appProperties?["folioKind"] == "artworkMeta" || $0.name == "artwork.json")
        })
        let existingPageFiles = existingChildren.filter {
            !$0.isFolder && $0.id != existingMetaFile?.id
        }

        var existingByPageID: [String: DriveFile] = [:]
        var existingByName: [String: DriveFile] = [:]
        for file in existingPageFiles {
            if let pageID = file.appProperties?["pageId"] {
                existingByPageID[pageID.uppercased()] = file
            }
            existingByName[file.name] = file
        }

        var keptRemoteFileIDs: Set<String> = []

        for page in artwork.pages {
            let localURL = storage.fileURL(for: page)
            guard let pageData = try? Data(contentsOf: localURL) else { continue }
            let fileName = remoteFileName(for: page)
            let existingRemote = existingByPageID[page.id.uuidString.uppercased()] ?? existingByName[fileName]

            if let existingRemote,
               let remoteSize = existingRemote.parsedSize,
               remoteSize == Int64(pageData.count) {
                keptRemoteFileIDs.insert(existingRemote.id)
                continue
            }

            let uploaded = try await transport.uploadFile(
                name: fileName,
                mimeType: mimeType(forFileName: fileName),
                parentId: folder.id,
                data: pageData,
                appProperties: [
                    "folioKind": "artworkPage",
                    "artworkId": artwork.id.uuidString,
                    "pageId": page.id.uuidString
                ],
                existingFileId: existingRemote?.id
            )
            keptRemoteFileIDs.insert(uploaded.id)
        }

        for remoteFile in existingPageFiles where !keptRemoteFileIDs.contains(remoteFile.id) {
            try await transport.trashFile(fileId: remoteFile.id)
        }

        let portable = PortableArtwork(artwork: artwork)
        let metaData = try FolioDateCodec.makeSyncEncoder().encode(portable)
        let uploadedMeta = try await transport.uploadFile(
            name: "artwork.json",
            mimeType: "application/json",
            parentId: folder.id,
            data: metaData,
            appProperties: [
                "folioKind": "artworkMeta",
                "artworkId": artwork.id.uuidString,
                "updatedAt": FolioDateCodec.string(from: artwork.updatedAt),
                "folioSchema": "\(PortableArtwork.currentSchemaVersion)"
            ],
            existingFileId: existingMetaFile?.id
        )

        return SyncedArtworkRecord(
            artworkId: artwork.id,
            lastSyncedUpdatedAt: artwork.updatedAt,
            driveFolderId: folder.id,
            driveMetadataFileId: uploadedMeta.id,
            coverPageId: artwork.coverPage?.id
        )
    }

    private func downloadArtwork(
        artworkID: UUID,
        folder: DriveFile,
        metaFile: DriveFile,
        prefetchedPortable: PortableArtwork?,
        children: [DriveFile],
        existingLocal: Artwork?,
        storage: LibraryStorage
    ) async throws -> (Artwork, Bool) {
        let portable: PortableArtwork
        if let prefetchedPortable {
            portable = prefetchedPortable
        } else {
            let data = try await transport.downloadData(fileId: metaFile.id)
            portable = try FolioDateCodec.makeSyncDecoder().decode(PortableArtwork.self, from: data)
        }

        let pageFiles = children.filter { !$0.isFolder && $0.id != metaFile.id }
        var byPageID: [String: DriveFile] = [:]
        var byName: [String: DriveFile] = [:]
        for file in pageFiles {
            if let pageID = file.appProperties?["pageId"] {
                byPageID[pageID.uppercased()] = file
            }
            byName[file.name] = file
        }

        let fm = FileManager.default
        var keptLocalFileNames: Set<String> = []
        var normalizedPages: [ArtworkPage] = []

        for var page in portable.pages {
            let fileName = remoteFileName(for: page)
            page.relativePath = "Artworks/\(artworkID.uuidString)/\(fileName)"
            keptLocalFileNames.insert(fileName)

            let localURL = storage.fileURL(for: page)
            let localSize = (try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            let needsDownload: Bool
            if fm.fileExists(atPath: localURL.path) {
                if page.fileSizeBytes > 0, let localSize {
                    needsDownload = localSize != page.fileSizeBytes
                } else {
                    needsDownload = false
                }
            } else {
                needsDownload = true
            }

            if needsDownload,
               let remotePage = byPageID[page.id.uuidString.uppercased()] ?? byName[fileName] {
                let bytes = try await transport.downloadData(fileId: remotePage.id)
                let savedURL = try storage.writeSyncedPageData(bytes, artworkID: artworkID, page: page)
                if page.fileSizeBytes == 0 {
                    page.fileSizeBytes = Int64(bytes.count)
                }
                if page.pixelWidth == 0 || page.pixelHeight == 0 {
                    // Best effort fallback if remote client omitted dimensions
                    _ = savedURL
                }
            }

            normalizedPages.append(page)
        }

        // Remove stale local page files that were removed remotely
        let artworkDir = storage.artworksDirectoryURL.appendingPathComponent(artworkID.uuidString, isDirectory: true)
        if let existingFiles = try? fm.contentsOfDirectory(at: artworkDir, includingPropertiesForKeys: nil) {
            for fileURL in existingFiles where !keptLocalFileNames.contains(fileURL.lastPathComponent) {
                try? fm.removeItem(at: fileURL)
            }
        }

        let sameCover = existingLocal?.coverPage?.id == normalizedPages.first?.id
        let preservedAnalysis = sameCover ? existingLocal?.visualAnalysis : nil
        var result = portable.toArtwork(preservingVisualAnalysis: preservedAnalysis)
        result.pages = normalizedPages

        let needsIndex = (result.visualAnalysis == nil && result.coverPage != nil)
        return (result, needsIndex)
    }

    // MARK: - Utilities

    private func isDate(_ lhs: Date, newerThan rhs: Date) -> Bool {
        lhs.timeIntervalSince(rhs) > dateEqualityTolerance
    }

    private func remoteFileName(for page: ArtworkPage) -> String {
        let normalized = page.relativePath.replacingOccurrences(of: "\\", with: "/")
        let last = URL(fileURLWithPath: normalized).lastPathComponent
        if !last.isEmpty {
            return last
        }
        let ext = URL(fileURLWithPath: page.originalFileName).pathExtension.lowercased()
        return "\(page.id.uuidString).\(ext.isEmpty ? "png" : ext)"
    }

    private func mimeType(forFileName name: String) -> String {
        switch URL(fileURLWithPath: name).pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "heic": return "image/heic"
        case "heif": return "image/heif"
        case "tiff", "tif": return "image/tiff"
        case "bmp": return "image/bmp"
        default: return "application/octet-stream"
        }
    }
}
