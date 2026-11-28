package io.github.burugou05.folio

import io.github.burugou05.folio.data.DriveFile
import io.github.burugou05.folio.data.DriveRootStructure
import io.github.burugou05.folio.data.GoogleDriveClient
import io.github.burugou05.folio.data.GoogleDriveTransport
import io.github.burugou05.folio.data.LibraryStorage
import io.github.burugou05.folio.data.LibrarySyncEngine
import io.github.burugou05.folio.data.SemanticSearchEngine
import io.github.burugou05.folio.data.XLinkKind
import io.github.burugou05.folio.data.XMediaDownloader
import io.github.burugou05.folio.model.Artwork
import io.github.burugou05.folio.model.ArtworkPage
import io.github.burugou05.folio.model.FolioDateUtils
import io.github.burugou05.folio.model.FolioJson
import io.github.burugou05.folio.model.LocalVisualAnalysis
import io.github.burugou05.folio.model.PortableArtwork
import io.github.burugou05.folio.model.SearchMode
import io.github.burugou05.folio.model.SourceLink
import io.github.burugou05.folio.model.SyncState
import io.github.burugou05.folio.model.WorkKind
import io.github.burugou05.folio.model.newFolioUuid
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class FolioCoreTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun portableArtworkInteroperabilityAndSourceLink() {
        val pixiv = SourceLink(urlString = "https://www.pixiv.net/artworks/123456")
        val xLink = SourceLink(urlString = "https://x.com/artist_a/status/999")
        assertEquals("pixiv", pixiv.platformName)
        assertEquals("X", xLink.platformName)

        // Ensure macOS-style JSON without schemaVersion or with fractional ISO dates decodes cleanly
        val macJson = """
            {
              "schemaVersion": 1,
              "id": "550E8400-E29B-41D4-A716-446655440000",
              "title": "星降る夜",
              "artist": "@mac_artist",
              "workKind": "derivative",
              "sourceSeries": "東方Project",
              "characters": ["霧雨魔理沙"],
              "tags": ["夜", "青"],
              "sourceLinks": [{"id": "11111111-1111-1111-1111-111111111111", "urlString": "https://x.com/mac_artist/status/1"}],
              "pages": [{"id": "22222222-2222-2222-2222-222222222222", "relativePath": "Artworks/550E8400-E29B-41D4-A716-446655440000/22222222-2222-2222-2222-222222222222.png", "originalFileName": "star.png", "pixelWidth": 1000, "pixelHeight": 1200, "fileSizeBytes": 12345}],
              "note": "memo",
              "isFavorite": true,
              "createdAt": "2026-11-28T04:40:00Z",
              "updatedAt": "2026-11-28T04:40:00.456Z"
            }
        """.trimIndent()

        val decoded = FolioJson.codec.decodeFromString<PortableArtwork>(macJson)
        assertEquals("星降る夜", decoded.title)
        assertEquals(WorkKind.DERIVATIVE, decoded.workKind)
        assertEquals(1, decoded.pages.size)
        assertTrue(FolioDateUtils.parseEpochMillis(decoded.updatedAt) > FolioDateUtils.parseEpochMillis(decoded.createdAt))
    }

    @Test
    fun xMediaDownloaderClassificationAndOrigCandidates() {
        val kind = XMediaDownloader.classify("https://x.com/test_user/status/123456789/photo/1")
        assertTrue(kind is XLinkKind.Post)
        val post = kind as XLinkKind.Post
        assertEquals("test_user", post.screenName)
        assertEquals("123456789", post.statusId)

        val candidates = XMediaDownloader.preferredOriginalMediaCandidates("https://pbs.twimg.com/media/Abc?format=jpg&name=small")
        assertTrue(candidates.first().contains("name=orig"))
        assertEquals("新作です", XMediaDownloader.cleanTitle("新作です\nhttps://t.co/xyz"))
    }

    @Test
    fun semanticSearchEngineTextAndAiConceptBridge() {
        val engine = SemanticSearchEngine()
        val nightId = newFolioUuid()
        val sunnyId = newFolioUuid()

        val night = Artwork(id = nightId, title = "静かな海辺", artist = "海野", tags = listOf("星"))
        val sunny = Artwork(id = sunnyId, title = "ひまわり畑", artist = "日向", tags = listOf("夏"))
        val cache = mapOf(
            nightId to LocalVisualAnalysis(
                labels = listOf("night", "sky", "ocean"),
                colorTags = listOf("青", "暗い"),
                featureVector = listOf(0.9f, 0.1f, 0.1f)
            ),
            sunnyId to LocalVisualAnalysis(
                labels = listOf("flower", "sun"),
                colorTags = listOf("黄", "明るい"),
                featureVector = listOf(0.1f, 0.9f, 0.1f)
            )
        )

        val textHit = engine.search("海野", listOf(night, sunny), cache, SearchMode.TEXT)
        assertEquals(listOf(nightId), textHit.map { it.artwork.id })

        val aiHit = engine.search("夜空", listOf(night, sunny), cache, SearchMode.AI)
        assertEquals(nightId, aiHit.first().artwork.id)
    }

    @Test
    fun twoWayDriveSyncBetweenAndroidAndSimulatedMac() = runBlocking {
        val drive = InMemoryDriveTransport()
        val androidStorage = LibraryStorage(tempFolder.newFolder("android_store"))
        val macStorage = LibraryStorage(tempFolder.newFolder("mac_store"))

        // 1. Android creates an artwork and syncs
        val androidArtId = newFolioUuid()
        val pageFile = tempFolder.newFile("sample.png").apply { writeBytes(byteArrayOf(1, 2, 3, 4, 5)) }
        val page = androidStorage.importImageFromFile(pageFile, androidArtId, "sample.png")
        val androidArtwork = Artwork(
            id = androidArtId,
            title = "Android追加作品",
            artist = "@android_user",
            tags = listOf("風景"),
            pages = listOf(page),
            createdAt = "2026-11-28T05:00:00.000Z",
            updatedAt = "2026-11-28T05:00:00.000Z"
        )
        androidStorage.saveArtworks(listOf(androidArtwork))

        val androidEngine = LibrarySyncEngine(drive)
        val res1 = androidEngine.sync(listOf(androidArtwork), SyncState(), androidStorage)
        assertEquals(1, res1.summary.uploadedCount)

        // 2. Simulated Mac syncs and receives Android's artwork + image bytes
        val macEngine = LibrarySyncEngine(drive)
        val macRes1 = macEngine.sync(emptyList(), SyncState(), macStorage)
        assertEquals(1, macRes1.summary.downloadedCount)
        assertEquals("Android追加作品", macRes1.artworks.first().title)
        val macPageFile = macStorage.fileFor(macRes1.artworks.first().pages.first())
        assertTrue(macPageFile.exists())
        assertEquals(5L, macPageFile.length())

        // 3. Mac edits tag & syncs; Android syncs and gets update
        val editedOnMac = macRes1.artworks.first().copy(
            tags = listOf("風景", "お気に入り"),
            updatedAt = "2026-11-28T05:01:00.000Z"
        )
        val macRes2 = macEngine.sync(listOf(editedOnMac), macRes1.syncState, macStorage)
        assertEquals(1, macRes2.summary.uploadedCount)

        val res2 = androidEngine.sync(res1.artworks, res1.syncState, androidStorage)
        assertEquals(1, res2.summary.downloadedCount)
        assertTrue("お気に入り" in res2.artworks.first().tags)

        // 4. Android deletes artwork -> tombstone propagates to Mac
        androidStorage.removeArtworkDirectory(androidArtId)
        val androidPendingDeleteState = res2.syncState.copy(
            pendingDeletions = mapOf(androidArtId to "2026-11-28T05:02:00.000Z")
        )
        val res3 = androidEngine.sync(emptyList(), androidPendingDeleteState, androidStorage)
        assertEquals(1, res3.summary.deletedRemotelyCount)

        val macRes3 = macEngine.sync(macRes2.artworks, macRes2.syncState, macStorage)
        assertEquals(1, macRes3.summary.deletedLocallyCount)
        assertTrue(macRes3.artworks.isEmpty())
    }
}

private class InMemoryDriveTransport : GoogleDriveTransport {
    private val files = linkedMapOf<String, DriveFile>()
    private val contents = linkedMapOf<String, ByteArray>()
    private var seq = 1

    private fun nextId() = "mock-${seq++}"

    override suspend fun ensureRootStructure(
        cachedRootId: String?,
        cachedArtworksId: String?,
        cachedTombstonesId: String?
    ): DriveRootStructure {
        val active = files.values.filter { it.trashed != true }
        val root = cachedRootId?.let { files[it] }?.takeIf { it.trashed != true }
            ?: active.firstOrNull { it.isFolder && it.appProperties?.get("folioKind") == "root" }
            ?: createFolder("Folio", "root", mapOf("folioKind" to "root"))
        val artworks = cachedArtworksId?.let { files[it] }?.takeIf { it.trashed != true }
            ?: active.firstOrNull { it.isFolder && it.parents?.contains(root.id) == true && it.name == "Artworks" }
            ?: createFolder("Artworks", root.id, mapOf("folioKind" to "artworksRoot"))
        val tombstones = cachedTombstonesId?.let { files[it] }?.takeIf { it.trashed != true }
            ?: active.firstOrNull { it.isFolder && it.parents?.contains(root.id) == true && it.name == "Tombstones" }
            ?: createFolder("Tombstones", root.id, mapOf("folioKind" to "tombstonesRoot"))
        return DriveRootStructure(root.id, artworks.id, tombstones.id, null)
    }

    override suspend fun listFolioFiles(): List<DriveFile> = files.values.filter { it.trashed != true }

    override suspend fun createFolder(name: String, parentId: String, appProperties: Map<String, String>): DriveFile {
        val id = nextId()
        val file = DriveFile(id, name, GoogleDriveClient.FOLDER_MIME_TYPE, listOf(parentId), FolioDateUtils.nowIso(), null, null, appProperties, false)
        files[id] = file
        return file
    }

    override suspend fun uploadFile(
        name: String,
        mimeType: String,
        parentId: String,
        data: ByteArray,
        appProperties: Map<String, String>,
        existingFileId: String?
    ): DriveFile {
        val id = existingFileId ?: nextId()
        val parents = existingFileId?.let { files[it]?.parents } ?: listOf(parentId)
        val file = DriveFile(id, name, mimeType, parents, FolioDateUtils.nowIso(), data.size.toString(), null, appProperties, false)
        files[id] = file
        contents[id] = data
        return file
    }

    override suspend fun downloadData(fileId: String): ByteArray = contents[fileId] ?: error("Not found: $fileId")

    override suspend fun trashFile(fileId: String) {
        files[fileId]?.let { files[fileId] = it.copy(trashed = true) }
        files.entries.filter { it.value.parents?.contains(fileId) == true }.forEach { (k, v) ->
            files[k] = v.copy(trashed = true)
        }
    }
}
