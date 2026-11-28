package io.github.burugou05.folio.data

import io.github.burugou05.folio.model.FolioJson
import io.github.burugou05.folio.model.PortableArtwork
import io.github.burugou05.folio.model.SyncManifest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.ByteArrayOutputStream
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.TimeUnit

@Serializable
data class DriveFile(
    val id: String,
    val name: String,
    val mimeType: String,
    val parents: List<String>? = null,
    val modifiedTime: String? = null,
    val size: String? = null,
    val md5Checksum: String? = null,
    val appProperties: Map<String, String>? = null,
    val trashed: Boolean? = null
) {
    val isFolder: Boolean get() = mimeType == GoogleDriveClient.FOLDER_MIME_TYPE
    val parsedSize: Long? get() = size?.toLongOrNull()
}

data class DriveRootStructure(
    val rootFolderId: String,
    val artworksFolderId: String,
    val tombstonesFolderId: String,
    val manifestFileId: String? = null
)

interface GoogleDriveTransport {
    suspend fun ensureRootStructure(
        cachedRootId: String?,
        cachedArtworksId: String?,
        cachedTombstonesId: String?
    ): DriveRootStructure

    suspend fun listFolioFiles(): List<DriveFile>

    suspend fun createFolder(
        name: String,
        parentId: String,
        appProperties: Map<String, String>
    ): DriveFile

    suspend fun uploadFile(
        name: String,
        mimeType: String,
        parentId: String,
        data: ByteArray,
        appProperties: Map<String, String>,
        existingFileId: String?
    ): DriveFile

    suspend fun downloadData(fileId: String): ByteArray

    suspend fun trashFile(fileId: String)
}

class GoogleDriveClient(
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .build(),
    private val tokenProvider: suspend () -> String
) : GoogleDriveTransport {

    companion object {
        const val FOLDER_MIME_TYPE = "application/vnd.google-apps.folder"
        const val ROOT_FOLDER_NAME = "Folio"
        const val ARTWORKS_FOLDER_NAME = "Artworks"
        const val TOMBSTONES_FOLDER_NAME = "Tombstones"
        const val MANIFEST_FILE_NAME = "sync-manifest.json"
    }

    @Serializable
    private data class FileListResponse(
        val nextPageToken: String? = null,
        val files: List<DriveFile> = emptyList()
    )

    @Serializable
    private data class CreateMetadataPayload(
        val name: String,
        val mimeType: String,
        val parents: List<String>,
        val appProperties: Map<String, String>
    )

    @Serializable
    private data class UpdateMetadataPayload(
        val name: String,
        val mimeType: String,
        val appProperties: Map<String, String>
    )

    override suspend fun ensureRootStructure(
        cachedRootId: String?,
        cachedArtworksId: String?,
        cachedTombstonesId: String?
    ): DriveRootStructure {
        val allFiles = listFolioFiles()
        val byId = allFiles.associateBy { it.id }

        val rootFolder = cachedRootId?.let { byId[it] }?.takeIf { it.isFolder && it.trashed != true }
            ?: allFiles.firstOrNull { it.isFolder && it.appProperties?.get("folioKind") == "root" }
            ?: allFiles.firstOrNull { it.isFolder && it.name == ROOT_FOLDER_NAME }
            ?: createFolder(
                name = ROOT_FOLDER_NAME,
                parentId = "root",
                appProperties = mapOf(
                    "folioKind" to "root",
                    "folioSchema" to "${PortableArtwork.CURRENT_SCHEMA_VERSION}"
                )
            )

        val artworksFolder = cachedArtworksId?.let { byId[it] }
            ?.takeIf { it.isFolder && it.parents?.contains(rootFolder.id) == true }
            ?: allFiles.firstOrNull {
                it.isFolder &&
                    it.parents?.contains(rootFolder.id) == true &&
                    (it.appProperties?.get("folioKind") == "artworksRoot" || it.name == ARTWORKS_FOLDER_NAME)
            }
            ?: createFolder(
                name = ARTWORKS_FOLDER_NAME,
                parentId = rootFolder.id,
                appProperties = mapOf(
                    "folioKind" to "artworksRoot",
                    "folioSchema" to "${PortableArtwork.CURRENT_SCHEMA_VERSION}"
                )
            )

        val tombstonesFolder = cachedTombstonesId?.let { byId[it] }
            ?.takeIf { it.isFolder && it.parents?.contains(rootFolder.id) == true }
            ?: allFiles.firstOrNull {
                it.isFolder &&
                    it.parents?.contains(rootFolder.id) == true &&
                    (it.appProperties?.get("folioKind") == "tombstonesRoot" || it.name == TOMBSTONES_FOLDER_NAME)
            }
            ?: createFolder(
                name = TOMBSTONES_FOLDER_NAME,
                parentId = rootFolder.id,
                appProperties = mapOf(
                    "folioKind" to "tombstonesRoot",
                    "folioSchema" to "${PortableArtwork.CURRENT_SCHEMA_VERSION}"
                )
            )

        var manifestId = allFiles.firstOrNull {
            !it.isFolder &&
                it.parents?.contains(rootFolder.id) == true &&
                (it.appProperties?.get("folioKind") == "manifest" || it.name == MANIFEST_FILE_NAME)
        }?.id

        if (manifestId == null) {
            val manifestBytes = FolioJson.codec.encodeToString(SyncManifest()).toByteArray(Charsets.UTF_8)
            val created = uploadFile(
                name = MANIFEST_FILE_NAME,
                mimeType = "application/json",
                parentId = rootFolder.id,
                data = manifestBytes,
                appProperties = mapOf(
                    "folioKind" to "manifest",
                    "folioSchema" to "${PortableArtwork.CURRENT_SCHEMA_VERSION}"
                ),
                existingFileId = null
            )
            manifestId = created.id
        }

        return DriveRootStructure(
            rootFolderId = rootFolder.id,
            artworksFolderId = artworksFolder.id,
            tombstonesFolderId = tombstonesFolder.id,
            manifestFileId = manifestId
        )
    }

    override suspend fun listFolioFiles(): List<DriveFile> {
        val collected = mutableListOf<DriveFile>()
        var pageToken: String? = null
        val fields = URLEncoder.encode(
            "nextPageToken,files(id,name,mimeType,parents,modifiedTime,size,md5Checksum,appProperties,trashed)",
            "UTF-8"
        )
        val query = URLEncoder.encode("trashed = false", "UTF-8")

        do {
            val tokenPart = pageToken?.let { "&pageToken=${URLEncoder.encode(it, "UTF-8")}" }.orEmpty()
            val url = "https://www.googleapis.com/drive/v3/files?q=$query&fields=$fields&pageSize=1000&spaces=drive$tokenPart"
            val raw = authorizedRequest(url = url, method = "GET")
            val decoded = FolioJson.codec.decodeFromString<FileListResponse>(raw.toString(Charsets.UTF_8))
            collected += decoded.files
            pageToken = decoded.nextPageToken
        } while (pageToken != null)

        return collected
    }

    override suspend fun createFolder(
        name: String,
        parentId: String,
        appProperties: Map<String, String>
    ): DriveFile {
        val fields = URLEncoder.encode(
            "id,name,mimeType,parents,modifiedTime,size,md5Checksum,appProperties,trashed",
            "UTF-8"
        )
        val payload = FolioJson.codec.encodeToString(
            CreateMetadataPayload(
                name = name,
                mimeType = FOLDER_MIME_TYPE,
                parents = listOf(parentId),
                appProperties = appProperties
            )
        )
        val raw = authorizedRequest(
            url = "https://www.googleapis.com/drive/v3/files?fields=$fields",
            method = "POST",
            contentType = "application/json; charset=utf-8",
            body = payload.toByteArray(Charsets.UTF_8)
        )
        return FolioJson.codec.decodeFromString(raw.toString(Charsets.UTF_8))
    }

    override suspend fun uploadFile(
        name: String,
        mimeType: String,
        parentId: String,
        data: ByteArray,
        appProperties: Map<String, String>,
        existingFileId: String?
    ): DriveFile {
        val boundary = "FolioDriveBoundary-${UUID.randomUUID()}"
        val fields = URLEncoder.encode(
            "id,name,mimeType,parents,modifiedTime,size,md5Checksum,appProperties,trashed",
            "UTF-8"
        )
        val metadataJson: String
        val url: String
        val method: String

        if (existingFileId != null) {
            metadataJson = FolioJson.codec.encodeToString(
                UpdateMetadataPayload(
                    name = name,
                    mimeType = mimeType,
                    appProperties = appProperties
                )
            )
            url = "https://www.googleapis.com/upload/drive/v3/files/$existingFileId?uploadType=multipart&fields=$fields"
            method = "PATCH"
        } else {
            metadataJson = FolioJson.codec.encodeToString(
                CreateMetadataPayload(
                    name = name,
                    mimeType = mimeType,
                    parents = listOf(parentId),
                    appProperties = appProperties
                )
            )
            url = "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=$fields"
            method = "POST"
        }

        val out = ByteArrayOutputStream()
        out.write("--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".toByteArray(Charsets.UTF_8))
        out.write(metadataJson.toByteArray(Charsets.UTF_8))
        out.write("\r\n--$boundary\r\nContent-Type: $mimeType\r\n\r\n".toByteArray(Charsets.UTF_8))
        out.write(data)
        out.write("\r\n--$boundary--\r\n".toByteArray(Charsets.UTF_8))

        val raw = authorizedRequest(
            url = url,
            method = method,
            contentType = "multipart/related; boundary=$boundary",
            body = out.toByteArray()
        )
        return FolioJson.codec.decodeFromString(raw.toString(Charsets.UTF_8))
    }

    override suspend fun downloadData(fileId: String): ByteArray {
        return authorizedRequest(
            url = "https://www.googleapis.com/drive/v3/files/$fileId?alt=media",
            method = "GET"
        )
    }

    override suspend fun trashFile(fileId: String) {
        authorizedRequest(
            url = "https://www.googleapis.com/drive/v3/files/$fileId",
            method = "PATCH",
            contentType = "application/json; charset=utf-8",
            body = """{"trashed":true}""".toByteArray(Charsets.UTF_8)
        )
    }

    private suspend fun authorizedRequest(
        url: String,
        method: String,
        contentType: String? = null,
        body: ByteArray? = null
    ): ByteArray {
        val token = tokenProvider()
        return withContext(Dispatchers.IO) {
            val builder = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $token")
            when (method) {
                "GET" -> builder.get()
                "POST" -> builder.post((body ?: ByteArray(0)).toRequestBody(contentType?.toMediaType()))
                "PATCH" -> builder.patch((body ?: ByteArray(0)).toRequestBody(contentType?.toMediaType()))
                else -> error("Unsupported method $method")
            }
            client.newCall(builder.build()).execute().use { resp ->
                val bytes = resp.body?.bytes() ?: ByteArray(0)
                if (resp.code == 401) {
                    error("Google Drive の認証が期限切れか無効です。再サインインしてください。")
                }
                if (!resp.isSuccessful) {
                    val detail = bytes.toString(Charsets.UTF_8)
                    error("Google Drive API エラー (HTTP ${resp.code}): $detail")
                }
                bytes
            }
        }
    }
}
