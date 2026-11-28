package io.github.burugou05.folio.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.net.URI
import java.time.Instant
import java.time.OffsetDateTime
import java.util.UUID

object FolioJson {
    val codec: Json = Json {
        prettyPrint = true
        ignoreUnknownKeys = true
        encodeDefaults = true
    }
}

object FolioDateUtils {
    fun nowIso(): String = Instant.now().toString()

    fun parseEpochMillis(iso: String?): Long {
        if (iso.isNullOrBlank()) return 0L
        return runCatching { Instant.parse(iso).toEpochMilli() }
            .recoverCatching { OffsetDateTime.parse(iso).toInstant().toEpochMilli() }
            .getOrDefault(0L)
    }

    fun formatEpochMillis(millis: Long): String = Instant.ofEpochMilli(millis).toString()
}

fun newFolioUuid(): String = UUID.randomUUID().toString().uppercase()

@Serializable
enum class WorkKind {
    @SerialName("original")
    ORIGINAL,

    @SerialName("derivative")
    DERIVATIVE;

    val displayName: String
        get() = when (this) {
            ORIGINAL -> "オリジナル"
            DERIVATIVE -> "二次創作"
        }
}

@Serializable
data class SourceLink(
    val id: String = newFolioUuid(),
    val urlString: String,
    val label: String? = null
) {
    val normalizedUrlString: String
        get() {
            val trimmed = urlString.trim()
            if (trimmed.isEmpty()) return ""
            return if (trimmed.contains("://")) trimmed else "https://$trimmed"
        }

    val platformName: String
        get() {
            val customLabel = label?.trim().orEmpty()
            if (customLabel.isNotEmpty()) return customLabel
            val host = runCatching { URI(normalizedUrlString).host?.lowercase() }.getOrNull()
                ?: return "リンク"
            val cleanHost = host.removePrefix("www.")
            return when {
                cleanHost.contains("pixiv.net") -> "pixiv"
                cleanHost == "x.com" || cleanHost.contains("twitter.com") -> "X"
                cleanHost.contains("bsky.app") -> "Bluesky"
                cleanHost.contains("fanbox.cc") -> "FANBOX"
                cleanHost.contains("fantia.jp") -> "Fantia"
                cleanHost.contains("skeb.jp") -> "Skeb"
                cleanHost.contains("booth.pm") -> "BOOTH"
                cleanHost.contains("artstation.com") -> "ArtStation"
                cleanHost.contains("misskey") -> "Misskey"
                cleanHost.contains("deviantart.com") -> "DeviantArt"
                else -> cleanHost
            }
        }
}

@Serializable
data class ArtworkPage(
    val id: String = newFolioUuid(),
    val relativePath: String,
    val originalFileName: String,
    val pixelWidth: Int = 0,
    val pixelHeight: Int = 0,
    val fileSizeBytes: Long = 0L
)

@Serializable
data class LocalVisualAnalysis(
    val labels: List<String> = emptyList(),
    val colorTags: List<String> = emptyList(),
    val averageBrightness: Double = 0.5,
    val averageSaturation: Double = 0.5,
    val featureVector: List<Float> = emptyList(),
    val analyzedAt: String = FolioDateUtils.nowIso()
)

@Serializable
data class Artwork(
    val id: String = newFolioUuid(),
    val title: String,
    val artist: String = "",
    val workKind: WorkKind = WorkKind.ORIGINAL,
    val sourceSeries: String = "",
    val characters: List<String> = emptyList(),
    val tags: List<String> = emptyList(),
    val sourceLinks: List<SourceLink> = emptyList(),
    val pages: List<ArtworkPage> = emptyList(),
    val note: String = "",
    val isFavorite: Boolean = false,
    val createdAt: String = FolioDateUtils.nowIso(),
    val updatedAt: String = FolioDateUtils.nowIso()
) {
    val coverPage: ArtworkPage? get() = pages.firstOrNull()
    val pageCount: Int get() = pages.size
    val displayTitle: String get() = title.trim().ifEmpty { "無題" }
    val displayArtist: String get() = artist.trim().ifEmpty { "作者未設定" }
    val createdAtMillis: Long get() = FolioDateUtils.parseEpochMillis(createdAt)
    val updatedAtMillis: Long get() = FolioDateUtils.parseEpochMillis(updatedAt)

    fun toPortableArtwork(): PortableArtwork = PortableArtwork(
        schemaVersion = PortableArtwork.CURRENT_SCHEMA_VERSION,
        id = id.uppercase(),
        title = title,
        artist = artist,
        workKind = workKind,
        sourceSeries = sourceSeries,
        characters = characters,
        tags = tags,
        sourceLinks = sourceLinks,
        pages = pages.map { it.copy(relativePath = it.relativePath.replace("\\", "/")) },
        note = note,
        isFavorite = isFavorite,
        createdAt = createdAt,
        updatedAt = updatedAt
    )
}

@Serializable
data class PortableArtwork(
    val schemaVersion: Int = CURRENT_SCHEMA_VERSION,
    val id: String,
    val title: String = "",
    val artist: String = "",
    val workKind: WorkKind = WorkKind.ORIGINAL,
    val sourceSeries: String = "",
    val characters: List<String> = emptyList(),
    val tags: List<String> = emptyList(),
    val sourceLinks: List<SourceLink> = emptyList(),
    val pages: List<ArtworkPage> = emptyList(),
    val note: String = "",
    val isFavorite: Boolean = false,
    val createdAt: String = FolioDateUtils.nowIso(),
    val updatedAt: String = FolioDateUtils.nowIso()
) {
    fun toArtwork(): Artwork = Artwork(
        id = id.uppercase(),
        title = title,
        artist = artist,
        workKind = workKind,
        sourceSeries = sourceSeries,
        characters = characters,
        tags = tags,
        sourceLinks = sourceLinks,
        pages = pages.map { it.copy(relativePath = it.relativePath.replace("\\", "/")) },
        note = note,
        isFavorite = isFavorite,
        createdAt = createdAt,
        updatedAt = updatedAt
    )

    companion object {
        const val CURRENT_SCHEMA_VERSION = 1
    }
}

@Serializable
data class SyncManifest(
    val schemaVersion: Int = PortableArtwork.CURRENT_SCHEMA_VERSION,
    val createdAt: String = FolioDateUtils.nowIso(),
    val updatedAt: String = FolioDateUtils.nowIso(),
    val lastDevicePlatform: String = "android"
)

@Serializable
data class ArtworkTombstone(
    val schemaVersion: Int = PortableArtwork.CURRENT_SCHEMA_VERSION,
    val artworkId: String,
    val deletedAt: String = FolioDateUtils.nowIso(),
    val deletedByDeviceId: String
)

@Serializable
data class SyncedArtworkRecord(
    val artworkId: String,
    val lastSyncedUpdatedAt: String,
    val driveFolderId: String? = null,
    val driveMetadataFileId: String? = null,
    val coverPageId: String? = null
)

@Serializable
data class SyncState(
    val deviceId: String = newFolioUuid(),
    val rootFolderId: String? = null,
    val artworksFolderId: String? = null,
    val tombstonesFolderId: String? = null,
    val lastSyncedAt: String? = null,
    val syncedArtworks: Map<String, SyncedArtworkRecord> = emptyMap(),
    val pendingDeletions: Map<String, String> = emptyMap()
) {
    fun recordFor(artworkId: String): SyncedArtworkRecord? = syncedArtworks[artworkId.uppercase()]
    fun pendingDeletionFor(artworkId: String): String? = pendingDeletions[artworkId.uppercase()]
}

@Serializable
data class GoogleAuthTokens(
    val accessToken: String,
    val refreshToken: String? = null,
    val expiresAtMillis: Long,
    val tokenType: String = "Bearer",
    val scope: String? = null,
    val userEmail: String? = null,
    val userName: String? = null
) {
    val isAccessTokenExpired: Boolean
        get() = System.currentTimeMillis() + 60_000L >= expiresAtMillis
}

@Serializable
data class GoogleSyncConfig(
    val clientId: String = "",
    val clientSecret: String = "",
    val autoSyncEnabled: Boolean = true
) {
    val isConfigured: Boolean
        get() = clientId.trim().isNotEmpty()
}

data class SyncSummary(
    val uploadedCount: Int = 0,
    val downloadedCount: Int = 0,
    val deletedLocallyCount: Int = 0,
    val deletedRemotelyCount: Int = 0,
    val skippedCount: Int = 0,
    val completedAtMillis: Long = System.currentTimeMillis()
) {
    val summaryText: String
        get() {
            val parts = mutableListOf<String>()
            if (uploadedCount > 0) parts += "アップロード ${uploadedCount}件"
            if (downloadedCount > 0) parts += "ダウンロード ${downloadedCount}件"
            if (deletedLocallyCount > 0) parts += "ローカル削除 ${deletedLocallyCount}件"
            if (deletedRemotelyCount > 0) parts += "Drive削除 ${deletedRemotelyCount}件"
            return if (parts.isEmpty()) "変更はありませんでした（最新です）" else parts.joinToString(" / ")
        }
}

sealed interface SyncStatus {
    data object Idle : SyncStatus
    data object Authenticating : SyncStatus
    data class Syncing(val message: String) : SyncStatus
    data class Succeeded(val summary: SyncSummary) : SyncStatus
    data class Error(val message: String) : SyncStatus
}

sealed interface SidebarFilter {
    data object All : SidebarFilter
    data object Favorites : SidebarFilter
    data object Original : SidebarFilter
    data object Derivative : SidebarFilter
    data object MultiPage : SidebarFilter
    data class Tag(val name: String) : SidebarFilter
    data class Character(val name: String) : SidebarFilter
    data class Artist(val name: String) : SidebarFilter
    data class Series(val name: String) : SidebarFilter

    val title: String
        get() = when (this) {
            All -> "すべての作品"
            Favorites -> "お気に入り"
            Original -> "オリジナル"
            Derivative -> "二次創作"
            MultiPage -> "複数ページ作品"
            is Tag -> "タグ: $name"
            is Character -> "キャラクター: $name"
            is Artist -> "作者: $name"
            is Series -> "元作品: $name"
        }
}

enum class SearchMode(val title: String) {
    TEXT("文字検索"),
    AI("AI検索")
}

enum class SortOrder(val title: String) {
    NEWEST("新しい順"),
    OLDEST("古い順"),
    TITLE_ASC("タイトル順"),
    ARTIST_ASC("作者順")
}

enum class ViewerLayoutMode(val title: String) {
    VERTICAL_SCROLL("連続スクロール"),
    SINGLE_PAGE("1ページ表示")
}

data class ArtworkSearchResult(
    val artwork: Artwork,
    val score: Double = 1.0,
    val matchReasons: List<String> = emptyList()
)
