package io.github.burugou05.folio.data

import android.content.Context
import io.github.burugou05.folio.model.SourceLink
import io.github.burugou05.folio.model.newFolioUuid
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.net.URI
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

sealed interface XLinkKind {
    data class Post(val screenName: String?, val statusId: String, val canonicalUrl: String) : XLinkKind
    data class DirectMedia(val url: String) : XLinkKind
}

data class XDownloadResult(
    val imageFiles: List<File>,
    val suggestedTitle: String,
    val suggestedArtist: String,
    val sourceLink: SourceLink?,
    val note: String,
    val stagingDir: File
)

class XMediaDownloader(
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build()
) {
    private val json = Json { ignoreUnknownKeys = true }

    companion object {
        private val urlRegex = Regex("https?://[^\\s,<>\"'\\]\\)]+", RegexOption.IGNORE_CASE)
        private val supportedPostHosts = setOf(
            "x.com", "twitter.com", "mobile.twitter.com", "mobile.x.com",
            "fxtwitter.com", "vxtwitter.com", "fixupx.com", "fixvx.com"
        )

        fun extractUrls(text: String): List<String> {
            val matches = urlRegex.findAll(text).map { it.value.trimEnd('.', ',', ')', ']') }.toList()
            if (matches.isNotEmpty()) return matches
            return text.split(Regex("[\\s,]+"))
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .map { if (it.contains("://")) it else "https://$it" }
        }

        fun classify(rawUrl: String): XLinkKind? {
            val uri = runCatching { URI(rawUrl) }.getOrNull() ?: return null
            val host = uri.host?.lowercase()?.removePrefix("www.") ?: return null
            val path = uri.path.orEmpty()

            if (host == "pbs.twimg.com" || host.endsWith(".twimg.com")) {
                return if (path.contains("/media/") || path.contains("/ext_tw_video_thumb/")) {
                    XLinkKind.DirectMedia(rawUrl)
                } else null
            }

            if (host !in supportedPostHosts) return null
            val segments = path.split('/').filter { it.isNotEmpty() }
            val statusIdx = segments.indexOf("status")
            if (statusIdx < 0 || statusIdx + 1 >= segments.size) return null

            val statusId = segments[statusIdx + 1].takeWhile { it.isDigit() }
            if (statusId.isEmpty()) return null

            val screenName = if (statusIdx >= 1 && segments[statusIdx - 1] != "web" && segments[statusIdx - 1] != "i") {
                segments[statusIdx - 1]
            } else null
            val canonicalUser = screenName ?: "i"
            return XLinkKind.Post(
                screenName = screenName,
                statusId = statusId,
                canonicalUrl = "https://x.com/$canonicalUser/status/$statusId"
            )
        }

        fun containsXUrl(text: String): Boolean = extractUrls(text).any { classify(it) != null }

        fun preferredOriginalMediaCandidates(rawUrl: String): List<String> {
            val cleaned = rawUrl.replace(Regex(":[a-zA-Z]+(?=\\?|$)"), "")
            val base = cleaned.substringBefore('?')
            val query = cleaned.substringAfter('?', "")
            val params = query.split('&')
                .filter { it.isNotEmpty() && !it.startsWith("name=") }

            fun withName(name: String): String {
                val all = params + "name=$name"
                return "$base?${all.joinToString("&")}"
            }

            val result = mutableListOf(withName("orig"), withName("large"))
            if (rawUrl !in result) result += rawUrl
            return result.distinct()
        }

        fun cleanTitle(text: String): String {
            val stripped = text
                .replace(Regex("https?://t\\.co/\\S+"), "")
                .lines()
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .joinToString(" ")
                .trim()
            return if (stripped.length > 80) stripped.take(80) + "…" else stripped
        }
    }

    suspend fun download(context: Context, input: String): XDownloadResult = withContext(Dispatchers.IO) {
        val urls = extractUrls(input)
        if (urls.isEmpty()) throw IllegalArgumentException("X の投稿 URL または画像 URL を入力してください。")

        val classified = urls.mapNotNull { url -> classify(url)?.let { url to it } }
        if (classified.isEmpty()) {
            throw IllegalArgumentException("x.com / twitter.com の投稿リンク、または pbs.twimg.com の画像リンクを入力してください。")
        }

        val stagingDir = File(context.cacheDir, "XDownloads/${newFolioUuid()}").apply { mkdirs() }
        val postKind = classified.mapNotNull { it.second as? XLinkKind.Post }.firstOrNull()

        if (postKind != null) {
            val metadata = fetchPostMetadata(postKind)
            if (metadata.mediaUrls.isEmpty()) {
                throw IllegalStateException("この投稿にはダウンロードできる画像が含まれていませんでした。")
            }
            val files = downloadMediaList(metadata.mediaUrls, stagingDir)
            if (files.isEmpty()) {
                throw IllegalStateException("画像のダウンロードに失敗しました。")
            }
            return@withContext XDownloadResult(
                imageFiles = files,
                suggestedTitle = metadata.suggestedTitle,
                suggestedArtist = metadata.artist,
                sourceLink = SourceLink(urlString = metadata.canonicalUrl, label = "X"),
                note = metadata.note,
                stagingDir = stagingDir
            )
        } else {
            val mediaUrls = classified.mapNotNull { (it.second as? XLinkKind.DirectMedia)?.url }
            val files = downloadMediaList(mediaUrls, stagingDir)
            if (files.isEmpty()) {
                throw IllegalStateException("画像のダウンロードに失敗しました。")
            }
            return@withContext XDownloadResult(
                imageFiles = files,
                suggestedTitle = "",
                suggestedArtist = "",
                sourceLink = SourceLink(urlString = mediaUrls.first(), label = "X"),
                note = "",
                stagingDir = stagingDir
            )
        }
    }

    private data class ParsedPost(
        val mediaUrls: List<String>,
        val suggestedTitle: String,
        val artist: String,
        val canonicalUrl: String,
        val note: String
    )

    private fun fetchPostMetadata(post: XLinkKind.Post): ParsedPost {
        val userSegment = post.screenName ?: "i"
        val fxUrl = "https://api.fxtwitter.com/$userSegment/status/${post.statusId}"
        fetchString(fxUrl)?.let { body ->
            parseFxTwitterJson(body, post.canonicalUrl)?.let { return it }
        }

        val vxUrl = "https://api.vxtwitter.com/$userSegment/status/${post.statusId}"
        fetchString(vxUrl)?.let { body ->
            parseVxTwitterJson(body, post.canonicalUrl)?.let { return it }
        }

        throw IllegalStateException("投稿を取得できませんでした。非公開・削除済み・通信エラーの可能性があります。")
    }

    private fun parseFxTwitterJson(body: String, fallbackUrl: String): ParsedPost? {
        val root = runCatching { json.parseToJsonElement(body).jsonObject }.getOrNull() ?: return null
        if (root["code"]?.jsonPrimitive?.intOrNull != 200) return null
        val tweet = root["tweet"]?.jsonObject ?: return null

        val photos = tweet["media"]?.jsonObject?.get("photos")?.jsonArray
            ?.mapNotNull { it.jsonObject["url"]?.jsonPrimitive?.contentOrNull }
            .orEmpty()
        if (photos.isEmpty()) return null

        val author = tweet["author"]?.jsonObject
        val screenName = author?.get("screen_name")?.jsonPrimitive?.contentOrNull.orEmpty()
        val artistName = author?.get("name")?.jsonPrimitive?.contentOrNull.orEmpty()
        val artist = if (screenName.isNotEmpty()) "@$screenName" else artistName
        val text = tweet["text"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val canonical = tweet["url"]?.jsonPrimitive?.contentOrNull ?: fallbackUrl

        return ParsedPost(
            mediaUrls = photos,
            suggestedTitle = cleanTitle(text),
            artist = artist,
            canonicalUrl = canonical.replace("twitter.com/", "x.com/"),
            note = text.trim()
        )
    }

    private fun parseVxTwitterJson(body: String, fallbackUrl: String): ParsedPost? {
        val root = runCatching { json.parseToJsonElement(body).jsonObject }.getOrNull() ?: return null
        val media = root["media_extended"]?.jsonArray
            ?.filter { it.jsonObject["type"]?.jsonPrimitive?.contentOrNull == "image" }
            ?.mapNotNull { it.jsonObject["url"]?.jsonPrimitive?.contentOrNull }
            .orEmpty()
        if (media.isEmpty()) return null

        val screenName = root["user_screen_name"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val userName = root["user_name"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val artist = if (screenName.isNotEmpty()) "@$screenName" else userName
        val text = root["text"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val tweetUrl = root["tweetURL"]?.jsonPrimitive?.contentOrNull ?: fallbackUrl

        return ParsedPost(
            mediaUrls = media,
            suggestedTitle = cleanTitle(text),
            artist = artist,
            canonicalUrl = tweetUrl.replace("twitter.com/", "x.com/"),
            note = text.trim()
        )
    }

    private fun downloadMediaList(urls: List<String>, stagingDir: File): List<File> {
        val result = mutableListOf<File>()
        urls.forEachIndexed { index, rawUrl ->
            val candidates = preferredOriginalMediaCandidates(rawUrl)
            var savedFile: File? = null
            for (candidate in candidates) {
                val bytesAndExt = fetchImageBytes(candidate) ?: continue
                val ext = bytesAndExt.second
                val file = File(stagingDir, "x_${index + 1}.$ext")
                file.writeBytes(bytesAndExt.first)
                savedFile = file
                break
            }
            if (savedFile != null) result += savedFile
        }
        return result
    }

    private fun fetchString(url: String): String? {
        val req = Request.Builder()
            .url(url)
            .header("User-Agent", "Folio-Android/1.1.0")
            .build()
        return runCatching {
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return null
                resp.body?.string()
            }
        }.getOrNull()
    }

    private fun fetchImageBytes(url: String): Pair<ByteArray, String>? {
        val req = Request.Builder()
            .url(url)
            .header("User-Agent", "Folio-Android/1.1.0")
            .build()
        return runCatching {
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return null
                val bytes = resp.body?.bytes() ?: return null
                if (bytes.isEmpty()) return null
                val contentType = resp.header("Content-Type").orEmpty().lowercase()
                val ext = when {
                    contentType.contains("png") -> "png"
                    contentType.contains("webp") -> "webp"
                    contentType.contains("gif") -> "gif"
                    contentType.contains("jpeg") || contentType.contains("jpg") -> "jpg"
                    url.contains("format=png") -> "png"
                    url.contains("format=webp") -> "webp"
                    else -> "jpg"
                }
                bytes to ext
            }
        }.getOrNull()
    }
}
