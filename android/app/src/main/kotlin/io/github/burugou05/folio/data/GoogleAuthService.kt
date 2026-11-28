package io.github.burugou05.folio.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Base64
import androidx.browser.customtabs.CustomTabsIntent
import io.github.burugou05.folio.MainActivity
import io.github.burugou05.folio.model.GoogleAuthTokens
import io.github.burugou05.folio.model.GoogleSyncConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.FormBody
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.InetAddress
import java.net.ServerSocket
import java.net.URLDecoder
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.TimeUnit

class GoogleAuthService(
    private val storage: LibraryStorage,
    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()
) {
    companion object {
        const val DRIVE_FILE_SCOPE = "https://www.googleapis.com/auth/drive.file"
        private val REQUESTED_SCOPES = listOf(
            DRIVE_FILE_SCOPE,
            "https://www.googleapis.com/auth/userinfo.email",
            "https://www.googleapis.com/auth/userinfo.profile"
        ).joinToString(" ")
    }

    private val json = Json { ignoreUnknownKeys = true }

    var config: GoogleSyncConfig = storage.loadSyncConfig()
        private set

    var tokens: GoogleAuthTokens? = storage.loadAuthTokens()
        private set

    val isSignedIn: Boolean get() = tokens != null

    fun updateConfig(newConfig: GoogleSyncConfig) {
        val cleaned = newConfig.copy(
            clientId = newConfig.clientId.trim(),
            clientSecret = newConfig.clientSecret.trim()
        )
        config = cleaned
        storage.saveSyncConfig(cleaned)
    }

    fun signOut() {
        tokens = null
        storage.clearAuthTokens()
    }

    suspend fun signIn(context: Context): GoogleAuthTokens = withContext(Dispatchers.IO) {
        val clientId = config.clientId.trim()
        require(clientId.isNotEmpty()) {
            "Google OAuth Client ID が設定されていません。同期設定から入力してください。"
        }

        val codeVerifier = randomUrlSafeString(48)
        val codeChallenge = sha256Base64Url(codeVerifier)
        val expectedState = randomUrlSafeString(24)

        val server = ServerSocket(0, 10, InetAddress.getByName("127.0.0.1"))
        val port = server.localPort
        val redirectUri = "http://127.0.0.1:$port/callback"

        try {
            val authUrl = Uri.Builder()
                .scheme("https")
                .authority("accounts.google.com")
                .path("/o/oauth2/v2/auth")
                .appendQueryParameter("client_id", clientId)
                .appendQueryParameter("redirect_uri", redirectUri)
                .appendQueryParameter("response_type", "code")
                .appendQueryParameter("scope", REQUESTED_SCOPES)
                .appendQueryParameter("code_challenge", codeChallenge)
                .appendQueryParameter("code_challenge_method", "S256")
                .appendQueryParameter("access_type", "offline")
                .appendQueryParameter("prompt", "consent")
                .appendQueryParameter("state", expectedState)
                .build()

            withContext(Dispatchers.Main) {
                val customTabs = CustomTabsIntent.Builder().build()
                customTabs.launchUrl(context, authUrl)
            }

            val code = withTimeout(180_000L) {
                waitForLoopbackCode(server, expectedState, context)
            }

            var newTokens = exchangeCode(
                code = code,
                codeVerifier = codeVerifier,
                redirectUri = redirectUri,
                clientId = clientId,
                clientSecret = config.clientSecret.trim()
            )

            fetchUserInfo(newTokens.accessToken)?.let { info ->
                newTokens = newTokens.copy(userEmail = info.email, userName = info.name)
            }

            tokens = newTokens
            storage.saveAuthTokens(newTokens)
            newTokens
        } finally {
            runCatching { server.close() }
        }
    }

    suspend fun validAccessToken(): String = withContext(Dispatchers.IO) {
        val current = tokens ?: error("Google アカウントにサインインしていません。")
        if (!current.isAccessTokenExpired) {
            return@withContext current.accessToken
        }

        val refreshToken = current.refreshToken
        if (refreshToken.isNullOrBlank()) {
            signOut()
            error("認証期限が切れました。再サインインしてください。")
        }

        val clientId = config.clientId.trim()
        require(clientId.isNotEmpty()) {
            "Google OAuth Client ID が設定されていません。"
        }

        val refreshed = refreshAccessToken(
            refreshToken = refreshToken,
            clientId = clientId,
            clientSecret = config.clientSecret.trim()
        )
        var updated = current.copy(
            accessToken = refreshed.accessToken,
            expiresAtMillis = refreshed.expiresAtMillis,
            refreshToken = refreshed.refreshToken ?: current.refreshToken,
            scope = refreshed.scope ?: current.scope
        )
        if (updated.userEmail == null) {
            fetchUserInfo(updated.accessToken)?.let { info ->
                updated = updated.copy(userEmail = info.email, userName = info.name)
            }
        }
        tokens = updated
        storage.saveAuthTokens(updated)
        updated.accessToken
    }

    private fun waitForLoopbackCode(
        server: ServerSocket,
        expectedState: String,
        context: Context
    ): String {
        while (true) {
            val socket = server.accept()
            socket.use { s ->
                val reader = BufferedReader(InputStreamReader(s.getInputStream()))
                val requestLine = reader.readLine() ?: return@use
                val target = requestLine.split(' ').getOrNull(1) ?: return@use
                if (target.startsWith("/favicon.ico")) {
                    sendHttpResponse(s, "404 Not Found", "")
                    return@use
                }
                if (!target.startsWith("/callback")) {
                    sendHttpResponse(s, "404 Not Found", "Not Found")
                    return@use
                }

                val query = target.substringAfter('?', "")
                val params = parseQueryParams(query)
                val err = params["error"]
                if (!err.isNullOrBlank()) {
                    sendHttpResponse(
                        s,
                        "200 OK",
                        "<html><meta charset='utf-8'><body style='font-family:sans-serif;text-align:center;padding:32px'><h2>Google 連携をキャンセルしました</h2><p>Folio に戻ってください。</p></body></html>"
                    )
                    bringAppToFront(context)
                    error("Google 認証に失敗しました: $err")
                }

                val state = params["state"]
                val code = params["code"]
                if (state != expectedState || code.isNullOrBlank()) {
                    sendHttpResponse(
                        s,
                        "400 Bad Request",
                        "<html><meta charset='utf-8'><body style='font-family:sans-serif;text-align:center;padding:32px'><h2>認証パラメータが一致しませんでした</h2></body></html>"
                    )
                    error("認証 state が一致しません")
                }

                sendHttpResponse(
                    s,
                    "200 OK",
                    "<html><meta charset='utf-8'><body style='font-family:sans-serif;text-align:center;padding:32px'><h2>Folio の Google 連携が完了しました</h2><p>左上の閉じるボタンからアプリに戻ってください。</p></body></html>"
                )
                bringAppToFront(context)
                return code
            }
        }
    }

    private fun bringAppToFront(context: Context) {
        val intent = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        runCatching { context.startActivity(intent) }
    }

    private fun sendHttpResponse(socket: java.net.Socket, status: String, html: String) {
        val body = html.toByteArray(Charsets.UTF_8)
        val header = "HTTP/1.1 $status\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n"
        socket.getOutputStream().apply {
            write(header.toByteArray(Charsets.UTF_8))
            write(body)
            flush()
        }
    }

    private fun parseQueryParams(query: String): Map<String, String> {
        if (query.isBlank()) return emptyMap()
        return query.split('&').mapNotNull { part ->
            val idx = part.indexOf('=')
            if (idx <= 0) null
            else {
                val k = URLDecoder.decode(part.substring(0, idx), "UTF-8")
                val v = URLDecoder.decode(part.substring(idx + 1), "UTF-8")
                k to v
            }
        }.toMap()
    }

    @Serializable
    private data class TokenResponse(
        val access_token: String,
        val expires_in: Long,
        val refresh_token: String? = null,
        val token_type: String? = null,
        val scope: String? = null
    )

    @Serializable
    private data class OAuthErrorResponse(
        val error: String,
        val error_description: String? = null
    )

    @Serializable
    private data class UserInfoResponse(
        val email: String? = null,
        val name: String? = null
    )

    private fun exchangeCode(
        code: String,
        codeVerifier: String,
        redirectUri: String,
        clientId: String,
        clientSecret: String
    ): GoogleAuthTokens {
        val form = FormBody.Builder()
            .add("client_id", clientId)
            .add("code", code)
            .add("code_verifier", codeVerifier)
            .add("grant_type", "authorization_code")
            .add("redirect_uri", redirectUri)
        if (clientSecret.isNotEmpty()) form.add("client_secret", clientSecret)
        return postToken(form.build())
    }

    private fun refreshAccessToken(
        refreshToken: String,
        clientId: String,
        clientSecret: String
    ): GoogleAuthTokens {
        val form = FormBody.Builder()
            .add("client_id", clientId)
            .add("refresh_token", refreshToken)
            .add("grant_type", "refresh_token")
        if (clientSecret.isNotEmpty()) form.add("client_secret", clientSecret)
        return postToken(form.build())
    }

    private fun postToken(body: FormBody): GoogleAuthTokens {
        val req = Request.Builder()
            .url("https://oauth2.googleapis.com/token")
            .post(body)
            .build()
        httpClient.newCall(req).execute().use { resp ->
            val text = resp.body?.string().orEmpty()
            if (!resp.isSuccessful) {
                val err = runCatching { json.decodeFromString<OAuthErrorResponse>(text) }.getOrNull()
                val detail = err?.let { "${it.error}: ${it.error_description ?: ""}" } ?: "HTTP ${resp.code}"
                error("トークン取得に失敗しました ($detail)")
            }
            val parsed = json.decodeFromString<TokenResponse>(text)
            return GoogleAuthTokens(
                accessToken = parsed.access_token,
                refreshToken = parsed.refresh_token,
                expiresAtMillis = System.currentTimeMillis() + parsed.expires_in * 1000L,
                tokenType = parsed.token_type ?: "Bearer",
                scope = parsed.scope
            )
        }
    }

    private fun fetchUserInfo(accessToken: String): UserInfoResponse? {
        val req = Request.Builder()
            .url("https://www.googleapis.com/oauth2/v2/userinfo")
            .header("Authorization", "Bearer $accessToken")
            .build()
        return runCatching {
            httpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return null
                val text = resp.body?.string() ?: return null
                json.decodeFromString<UserInfoResponse>(text)
            }
        }.getOrNull()
    }

    private fun randomUrlSafeString(byteCount: Int): String {
        val bytes = ByteArray(byteCount)
        SecureRandom().nextBytes(bytes)
        return Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    }

    private fun sha256Base64Url(input: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(digest, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    }
}
