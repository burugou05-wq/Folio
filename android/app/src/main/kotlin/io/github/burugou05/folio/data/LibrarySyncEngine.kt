package io.github.burugou05.folio.data

import io.github.burugou05.folio.model.Artwork
import io.github.burugou05.folio.model.ArtworkPage
import io.github.burugou05.folio.model.ArtworkTombstone
import io.github.burugou05.folio.model.FolioDateUtils
import io.github.burugou05.folio.model.FolioJson
import io.github.burugou05.folio.model.PortableArtwork
import io.github.burugou05.folio.model.SyncState
import io.github.burugou05.folio.model.SyncSummary
import io.github.burugou05.folio.model.SyncedArtworkRecord
import kotlinx.serialization.encodeToString
import java.io.File

data class SyncExecutionResult(
    val artworks: List<Artwork>,
    val syncState: SyncState,
    val summary: SyncSummary,
    val artworkIdsNeedingAnalysis: List<String>
)

class LibrarySyncEngine(
    private val transport: GoogleDriveTransport
) {
    private val equalityToleranceMs = 50L

    suspend fun sync(
        localArtworks: List<Artwork>,
        initialState: SyncState,
        storage: LibraryStorage,
        onProgress: suspend (String) -> Unit = {}
    ): SyncExecutionResult {
        var rootFolderId = initialState.rootFolderId
        var artworksFolderId = initialState.artworksFolderId
        var tombstonesFolderId = initialState.tombstonesFolderId
        val syncedMap = initialState.syncedArtworks.toMutableMap()
        val pendingDeletions = initialState.pendingDeletions.toMutableMap()

        var uploadedCount = 0
        var downloadedCount = 0
        var deletedLocallyCount = 0
        var deletedRemotelyCount = 0
        var skippedCount = 0
        val needsAnalysis = mutableListOf<String>()

        onProgress("Google Drive の Folio フォルダを確認しています...")
        val root = transport.ensureRootStructure(rootFolderId, artworksFolderId, tombstonesFolderId)
        rootFolderId = root.rootFolderId
        artworksFolderId = root.artworksFolderId
        tombstonesFolderId = root.tombstonesFolderId

        onProgress("リモートライブラリの一覧を取得しています...")
        val allFiles = transport.listFolioFiles()
        val remoteIndex = buildRemoteIndex(allFiles, root)

        val workingById = localArtworks.associateBy { it.id.uppercase() }.toMutableMap()
        val localOrder = localArtworks.map { it.id.uppercase() }
        val newlyAddedIds = mutableListOf<String>()

        val allKnownIds = LinkedHashSet<String>().apply {
            addAll(workingById.keys)
            addAll(remoteIndex.artworkFolders.keys)
            addAll(remoteIndex.tombstones.keys)
            addAll(pendingDeletions.keys.map { it.uppercase() })
        }.sorted()

        val total = allKnownIds.size.coerceAtLeast(1)

        allKnownIds.forEachIndexed { idx, artworkId ->
            val local = workingById[artworkId]
            val remoteFolder = remoteIndex.artworkFolders[artworkId]
            val remoteChildren = remoteFolder?.let { remoteIndex.childrenByParent[it.id] }.orEmpty()
            val remoteMetaFile = remoteChildren.firstOrNull {
                !it.isFolder && (it.appProperties?.get("folioKind") == "artworkMeta" || it.name == "artwork.json")
            }
            val remoteTombstoneFile = remoteIndex.tombstones[artworkId]
            val localDeletedAt = pendingDeletions[artworkId]

            val remoteUpdatedAtMs = remoteMetaFile?.let { meta ->
                meta.appProperties?.get("updatedAt")?.let { FolioDateUtils.parseEpochMillis(it) }?.takeIf { it > 0L }
                    ?: FolioDateUtils.parseEpochMillis(meta.modifiedTime)
            }

            val remoteDeletedAtMs = remoteTombstoneFile?.let { tomb ->
                val fromProp = tomb.appProperties?.get("deletedAt")?.let { FolioDateUtils.parseEpochMillis(it) }?.takeIf { it > 0L }
                if (fromProp != null) {
                    fromProp
                } else {
                    val decoded = runCatching {
                        val data = transport.downloadData(tomb.id)
                        FolioJson.codec.decodeFromString<ArtworkTombstone>(data.toString(Charsets.UTF_8))
                    }.getOrNull()
                    decoded?.deletedAt?.let { FolioDateUtils.parseEpochMillis(it) }
                        ?: FolioDateUtils.parseEpochMillis(tomb.modifiedTime)
                }
            }

            val previousRecord = syncedMap[artworkId]

            // 1. Evaluate deletions / tombstones first
            val localDeletedAtMs = localDeletedAt?.let { FolioDateUtils.parseEpochMillis(it) }
            val effectiveDeletedAtMs = listOfNotNull(localDeletedAtMs, remoteDeletedAtMs).maxOrNull()

            if (effectiveDeletedAtMs != null) {
                val localEditedAfterDelete = local?.let { isNewer(it.updatedAtMillis, effectiveDeletedAtMs) } ?: false
                val remoteChangedSinceLastSync = if (previousRecord != null) {
                    val lastSyncedMs = FolioDateUtils.parseEpochMillis(previousRecord.lastSyncedUpdatedAt)
                    remoteUpdatedAtMs != null && isNewer(remoteUpdatedAtMs, lastSyncedMs)
                } else {
                    remoteUpdatedAtMs != null
                }
                val remoteEditedAfterDelete = remoteChangedSinceLastSync &&
                    (remoteUpdatedAtMs != null && isNewer(remoteUpdatedAtMs, effectiveDeletedAtMs))

                if (!localEditedAfterDelete && !remoteEditedAfterDelete) {
                    if (localDeletedAt != null) {
                        onProgress("削除を Drive に反映しています (${idx + 1}/$total)...")
                        if (remoteFolder != null) {
                            transport.trashFile(remoteFolder.id)
                        }
                        if (remoteTombstoneFile == null) {
                            val tombstone = ArtworkTombstone(
                                artworkId = artworkId,
                                deletedAt = localDeletedAt,
                                deletedByDeviceId = initialState.deviceId
                            )
                            val data = FolioJson.codec.encodeToString(tombstone).toByteArray(Charsets.UTF_8)
                            transport.uploadFile(
                                name = "$artworkId.json",
                                mimeType = "application/json",
                                parentId = tombstonesFolderId,
                                data = data,
                                appProperties = mapOf(
                                    "folioKind" to "tombstone",
                                    "artworkId" to artworkId,
                                    "deletedAt" to localDeletedAt,
                                    "folioSchema" to "${PortableArtwork.CURRENT_SCHEMA_VERSION}"
                                ),
                                existingFileId = null
                            )
                        }
                        pendingDeletions.remove(artworkId)
                        syncedMap.remove(artworkId)
                        deletedRemotelyCount += 1
                    } else if (local != null) {
                        onProgress("リモート削除をローカルに反映しています (${idx + 1}/$total)...")
                        workingById.remove(artworkId)
                        storage.removeArtworkDirectory(artworkId)
                        syncedMap.remove(artworkId)
                        deletedLocallyCount += 1
                    } else {
                        syncedMap.remove(artworkId)
                        skippedCount += 1
                    }
                    return@forEachIndexed
                } else {
                    pendingDeletions.remove(artworkId)
                }
            }

            // 2. Compare local vs remote
            when {
                local != null && remoteFolder != null && remoteMetaFile != null -> {
                    var prefetchedPortable: PortableArtwork? = null
                    val resolvedRemoteUpdatedMs = if (remoteUpdatedAtMs != null && remoteUpdatedAtMs > 0L) {
                        remoteUpdatedAtMs
                    } else {
                        val bytes = transport.downloadData(remoteMetaFile.id)
                        val portable = FolioJson.codec.decodeFromString<PortableArtwork>(bytes.toString(Charsets.UTF_8))
                        prefetchedPortable = portable
                        FolioDateUtils.parseEpochMillis(portable.updatedAt)
                    }

                    val localChanged: Boolean
                    val remoteChanged: Boolean
                    if (previousRecord != null) {
                        val lastSyncedMs = FolioDateUtils.parseEpochMillis(previousRecord.lastSyncedUpdatedAt)
                        localChanged = isNewer(local.updatedAtMillis, lastSyncedMs)
                        remoteChanged = isNewer(resolvedRemoteUpdatedMs, lastSyncedMs)
                    } else {
                        localChanged = true
                        remoteChanged = true
                    }

                    when {
                        !localChanged && !remoteChanged -> skippedCount += 1
                        localChanged && !remoteChanged -> {
                            onProgress("「${local.displayTitle}」をアップロードしています...")
                            syncedMap[artworkId] = uploadArtwork(local, remoteFolder, remoteChildren, artworksFolderId, storage)
                            uploadedCount += 1
                        }
                        !localChanged && remoteChanged -> {
                            onProgress("「${local.displayTitle}」の更新をダウンロードしています...")
                            val (downloaded, changedCover) = downloadArtwork(
                                artworkId, remoteFolder, remoteMetaFile, prefetchedPortable, remoteChildren, local, storage
                            )
                            workingById[artworkId] = downloaded
                            if (changedCover) needsAnalysis += artworkId
                            syncedMap[artworkId] = SyncedArtworkRecord(
                                artworkId = artworkId,
                                lastSyncedUpdatedAt = downloaded.updatedAt,
                                driveFolderId = remoteFolder.id,
                                driveMetadataFileId = remoteMetaFile.id,
                                coverPageId = downloaded.coverPage?.id
                            )
                            downloadedCount += 1
                        }
                        isNewer(local.updatedAtMillis, resolvedRemoteUpdatedMs) -> {
                            onProgress("「${local.displayTitle}」をアップロードしています...")
                            syncedMap[artworkId] = uploadArtwork(local, remoteFolder, remoteChildren, artworksFolderId, storage)
                            uploadedCount += 1
                        }
                        isNewer(resolvedRemoteUpdatedMs, local.updatedAtMillis) -> {
                            onProgress("「${local.displayTitle}」の更新をダウンロードしています...")
                            val (downloaded, changedCover) = downloadArtwork(
                                artworkId, remoteFolder, remoteMetaFile, prefetchedPortable, remoteChildren, local, storage
                            )
                            workingById[artworkId] = downloaded
                            if (changedCover) needsAnalysis += artworkId
                            syncedMap[artworkId] = SyncedArtworkRecord(
                                artworkId = artworkId,
                                lastSyncedUpdatedAt = downloaded.updatedAt,
                                driveFolderId = remoteFolder.id,
                                driveMetadataFileId = remoteMetaFile.id,
                                coverPageId = downloaded.coverPage?.id
                            )
                            downloadedCount += 1
                        }
                        else -> {
                            syncedMap[artworkId] = SyncedArtworkRecord(
                                artworkId = artworkId,
                                lastSyncedUpdatedAt = local.updatedAt,
                                driveFolderId = remoteFolder.id,
                                driveMetadataFileId = remoteMetaFile.id,
                                coverPageId = local.coverPage?.id
                            )
                            skippedCount += 1
                        }
                    }
                }

                local != null && remoteMetaFile == null -> {
                    val lastSyncedMs = previousRecord?.let { FolioDateUtils.parseEpochMillis(it.lastSyncedUpdatedAt) }
                    if (previousRecord != null && remoteFolder == null && lastSyncedMs != null && !isNewer(local.updatedAtMillis, lastSyncedMs)) {
                        onProgress("Drive から削除された作品を整理しています...")
                        workingById.remove(artworkId)
                        storage.removeArtworkDirectory(artworkId)
                        syncedMap.remove(artworkId)
                        deletedLocallyCount += 1
                    } else {
                        onProgress("「${local.displayTitle}」をアップロードしています...")
                        syncedMap[artworkId] = uploadArtwork(local, remoteFolder, remoteChildren, artworksFolderId, storage)
                        uploadedCount += 1
                    }
                }

                local == null && remoteFolder != null && remoteMetaFile != null -> {
                    onProgress("新しい作品をダウンロードしています (${idx + 1}/$total)...")
                    val (downloaded, needsIdx) = downloadArtwork(
                        artworkId, remoteFolder, remoteMetaFile, null, remoteChildren, null, storage
                    )
                    workingById[artworkId] = downloaded
                    newlyAddedIds += artworkId
                    if (needsIdx) needsAnalysis += artworkId
                    syncedMap[artworkId] = SyncedArtworkRecord(
                        artworkId = artworkId,
                        lastSyncedUpdatedAt = downloaded.updatedAt,
                        driveFolderId = remoteFolder.id,
                        driveMetadataFileId = remoteMetaFile.id,
                        coverPageId = downloaded.coverPage?.id
                    )
                    downloadedCount += 1
                }

                else -> skippedCount += 1
            }
        }

        val newSet = newlyAddedIds.toSet()
        val sortedNew = newlyAddedIds.mapNotNull { workingById[it] }.sortedByDescending { it.createdAtMillis }
        val merged = mutableListOf<Artwork>().apply {
            addAll(sortedNew)
            for (id in localOrder) {
                if (id !in newSet) workingById[id]?.let { add(it) }
            }
        }

        val nowIso = FolioDateUtils.nowIso()
        val newState = SyncState(
            deviceId = initialState.deviceId,
            rootFolderId = rootFolderId,
            artworksFolderId = artworksFolderId,
            tombstonesFolderId = tombstonesFolderId,
            lastSyncedAt = nowIso,
            syncedArtworks = syncedMap,
            pendingDeletions = pendingDeletions
        )

        val summary = SyncSummary(
            uploadedCount = uploadedCount,
            downloadedCount = downloadedCount,
            deletedLocallyCount = deletedLocallyCount,
            deletedRemotelyCount = deletedRemotelyCount,
            skippedCount = skippedCount
        )

        return SyncExecutionResult(
            artworks = merged,
            syncState = newState,
            summary = summary,
            artworkIdsNeedingAnalysis = needsAnalysis
        )
    }

    private data class RemoteIndex(
        val artworkFolders: Map<String, DriveFile>,
        val tombstones: Map<String, DriveFile>,
        val childrenByParent: Map<String, List<DriveFile>>
    )

    private fun buildRemoteIndex(files: List<DriveFile>, root: DriveRootStructure): RemoteIndex {
        val artworkFolders = mutableMapOf<String, DriveFile>()
        val tombstones = mutableMapOf<String, DriveFile>()
        val childrenByParent = mutableMapOf<String, MutableList<DriveFile>>()

        for (file in files) {
            if (file.trashed == true) continue
            for (parentId in file.parents.orEmpty()) {
                childrenByParent.getOrPut(parentId) { mutableListOf() }.add(file)
            }

            if (file.isFolder && file.parents?.contains(root.artworksFolderId) == true) {
                val id = (file.appProperties?.get("artworkId") ?: file.name).uppercase()
                if (isUuid(id)) artworkFolders[id] = file
            } else if (!file.isFolder && file.parents?.contains(root.tombstonesFolderId) == true) {
                val baseName = file.name.removeSuffix(".json")
                val id = (file.appProperties?.get("artworkId") ?: baseName).uppercase()
                if (isUuid(id)) tombstones[id] = file
            }
        }

        return RemoteIndex(artworkFolders, tombstones, childrenByParent)
    }

    private suspend fun uploadArtwork(
        artwork: Artwork,
        existingFolder: DriveFile?,
        existingChildren: List<DriveFile>,
        artworksFolderId: String,
        storage: LibraryStorage
    ): SyncedArtworkRecord {
        val artworkId = artwork.id.uppercase()
        val folder = existingFolder ?: transport.createFolder(
            name = artworkId,
            parentId = artworksFolderId,
            appProperties = mapOf(
                "folioKind" to "artworkFolder",
                "artworkId" to artworkId,
                "folioSchema" to "${PortableArtwork.CURRENT_SCHEMA_VERSION}"
            )
        )

        val existingMeta = existingChildren.firstOrNull {
            !it.isFolder && (it.appProperties?.get("folioKind") == "artworkMeta" || it.name == "artwork.json")
        }
        val existingPages = existingChildren.filter { !it.isFolder && it.id != existingMeta?.id }
        val byPageId = mutableMapOf<String, DriveFile>()
        val byName = mutableMapOf<String, DriveFile>()
        for (file in existingPages) {
            file.appProperties?.get("pageId")?.let { byPageId[it.uppercase()] = file }
            byName[file.name] = file
        }

        val keptIds = mutableSetOf<String>()
        for (page in artwork.pages) {
            val localFile = storage.fileFor(page)
            if (!localFile.exists()) continue
            val bytes = localFile.readBytes()
            val fileName = remoteFileName(page)
            val existingRemote = byPageId[page.id.uppercase()] ?: byName[fileName]
            if (existingRemote != null && existingRemote.parsedSize == bytes.size.toLong()) {
                keptIds += existingRemote.id
                continue
            }
            val uploaded = transport.uploadFile(
                name = fileName,
                mimeType = mimeTypeForFileName(fileName),
                parentId = folder.id,
                data = bytes,
                appProperties = mapOf(
                    "folioKind" to "artworkPage",
                    "artworkId" to artworkId,
                    "pageId" to page.id.uppercase()
                ),
                existingFileId = existingRemote?.id
            )
            keptIds += uploaded.id
        }

        for (remotePage in existingPages) {
            if (remotePage.id !in keptIds) {
                transport.trashFile(remotePage.id)
            }
        }

        val portable = artwork.toPortableArtwork()
        val metaBytes = FolioJson.codec.encodeToString(portable).toByteArray(Charsets.UTF_8)
        val uploadedMeta = transport.uploadFile(
            name = "artwork.json",
            mimeType = "application/json",
            parentId = folder.id,
            data = metaBytes,
            appProperties = mapOf(
                "folioKind" to "artworkMeta",
                "artworkId" to artworkId,
                "updatedAt" to artwork.updatedAt,
                "folioSchema" to "${PortableArtwork.CURRENT_SCHEMA_VERSION}"
            ),
            existingFileId = existingMeta?.id
        )

        return SyncedArtworkRecord(
            artworkId = artworkId,
            lastSyncedUpdatedAt = artwork.updatedAt,
            driveFolderId = folder.id,
            driveMetadataFileId = uploadedMeta.id,
            coverPageId = artwork.coverPage?.id
        )
    }

    private suspend fun downloadArtwork(
        artworkId: String,
        folder: DriveFile,
        metaFile: DriveFile,
        prefetchedPortable: PortableArtwork?,
        children: List<DriveFile>,
        existingLocal: Artwork?,
        storage: LibraryStorage
    ): Pair<Artwork, Boolean> {
        val portable = prefetchedPortable ?: run {
            val data = transport.downloadData(metaFile.id)
            FolioJson.codec.decodeFromString<PortableArtwork>(data.toString(Charsets.UTF_8))
        }

        val pageFiles = children.filter { !it.isFolder && it.id != metaFile.id }
        val byPageId = mutableMapOf<String, DriveFile>()
        val byName = mutableMapOf<String, DriveFile>()
        for (file in pageFiles) {
            file.appProperties?.get("pageId")?.let { byPageId[it.uppercase()] = file }
            byName[file.name] = file
        }

        val keptNames = mutableSetOf<String>()
        val normalizedPages = mutableListOf<ArtworkPage>()

        for (page in portable.pages) {
            val fileName = remoteFileName(page)
            val normalizedPage = page.copy(relativePath = "Artworks/${artworkId.uppercase()}/$fileName")
            keptNames += fileName

            val localFile = storage.fileFor(normalizedPage)
            val needsDownload = if (localFile.exists()) {
                normalizedPage.fileSizeBytes > 0L && localFile.length() != normalizedPage.fileSizeBytes
            } else true

            var finalPage = normalizedPage
            if (needsDownload) {
                val remotePage = byPageId[page.id.uppercase()] ?: byName[fileName]
                if (remotePage != null) {
                    val bytes = transport.downloadData(remotePage.id)
                    val savedFile = storage.writeSyncedPageData(bytes, artworkId, normalizedPage)
                    if (finalPage.fileSizeBytes == 0L || finalPage.pixelWidth == 0 || finalPage.pixelHeight == 0) {
                        val dims = storage.readPixelDimensions(savedFile)
                        finalPage = finalPage.copy(
                            fileSizeBytes = savedFile.length(),
                            pixelWidth = if (finalPage.pixelWidth == 0) dims.first else finalPage.pixelWidth,
                            pixelHeight = if (finalPage.pixelHeight == 0) dims.second else finalPage.pixelHeight
                        )
                    }
                }
            }
            normalizedPages += finalPage
        }

        val artworkDir = File(storage.artworksDir, artworkId.uppercase())
        if (artworkDir.exists()) {
            artworkDir.listFiles()?.forEach { file ->
                if (file.name !in keptNames) file.delete()
            }
        }

        val artwork = portable.toArtwork().copy(pages = normalizedPages)
        val sameCover = existingLocal?.coverPage?.id?.equals(artwork.coverPage?.id, ignoreCase = true) == true
        val needsAnalysis = !sameCover && artwork.coverPage != null
        return artwork to needsAnalysis
    }

    private fun isNewer(lhsMillis: Long, rhsMillis: Long): Boolean = lhsMillis - rhsMillis > equalityToleranceMs

    private fun isUuid(value: String): Boolean =
        runCatching { java.util.UUID.fromString(value); true }.getOrDefault(false)

    private fun remoteFileName(page: ArtworkPage): String {
        val last = page.relativePath.replace("\\", "/").substringAfterLast('/')
        if (last.isNotEmpty()) return last
        val ext = page.originalFileName.substringAfterLast('.', "").lowercase().ifEmpty { "png" }
        return "${page.id.uppercase()}.$ext"
    }

    private fun mimeTypeForFileName(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
        "png" -> "image/png"
        "jpg", "jpeg" -> "image/jpeg"
        "webp" -> "image/webp"
        "gif" -> "image/gif"
        "heic" -> "image/heic"
        "heif" -> "image/heif"
        "bmp" -> "image/bmp"
        else -> "application/octet-stream"
    }
}
