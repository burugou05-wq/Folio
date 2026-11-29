import AppKit
import CryptoKit
import Foundation
import Network
import Observation
import os

public enum GoogleAuthError: LocalizedError, Sendable {
    case missingClientID
    case notSignedIn
    case listenerFailed(String)
    case authorizationCancelledOrTimedOut
    case authorizationFailed(String)
    case tokenExchangeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Google OAuth Client ID が設定されていません。同期設定から入力してください。"
        case .notSignedIn:
            return "Google アカウントにサインインしていません。"
        case .listenerFailed(let reason):
            return "認証コールバックの待ち受けを開始できませんでした: \(reason)"
        case .authorizationCancelledOrTimedOut:
            return "Google サインインがキャンセルされたかタイムアウトしました。"
        case .authorizationFailed(let reason):
            return "Google 認証に失敗しました: \(reason)"
        case .tokenExchangeFailed(let reason):
            return "トークンの取得・更新に失敗しました: \(reason)"
        }
    }
}

@MainActor
@Observable
public final class GoogleAuthService {
    public static let driveFileScope = "https://www.googleapis.com/auth/drive.file"
    private static let requestedScopes = [
        driveFileScope,
        "https://www.googleapis.com/auth/userinfo.email",
        "https://www.googleapis.com/auth/userinfo.profile"
    ].joined(separator: " ")

    public private(set) var tokens: GoogleAuthTokens?
    public private(set) var isAuthenticating: Bool = false
    public var config: GoogleSyncConfig {
        didSet {
            try? storage.saveSyncConfig(config)
        }
    }

    private let storage: LibraryStorage
    private let session: URLSession

    public init(storage: LibraryStorage, session: URLSession = .shared) {
        self.storage = storage
        self.session = session
        self.config = storage.loadSyncConfig()
        self.tokens = storage.loadAuthTokens()
    }

    public var isSignedIn: Bool {
        tokens != nil
    }

    public var signedInEmail: String? {
        tokens?.userEmail
    }

    public var signedInName: String? {
        tokens?.userName
    }

    public func signOut() {
        let tokenToRevoke = tokens?.refreshToken ?? tokens?.accessToken
        tokens = nil
        storage.clearAuthTokens()

        if let tokenToRevoke, !tokenToRevoke.isEmpty {
            let session = self.session
            let revokeBody = Self.formURLEncoded([("token", tokenToRevoke)]).data(using: .utf8)
            Task.detached(priority: .utility) {
                var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
                request.httpMethod = "POST"
                request.timeoutInterval = 10
                request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
                request.httpBody = revokeBody
                _ = try? await session.data(for: request)
            }
        }
    }

    public func signIn() async throws {
        let clientID = config.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            throw GoogleAuthError.missingClientID
        }
        guard !isAuthenticating else { return }

        isAuthenticating = true
        defer { isAuthenticating = false }

        let codeVerifier = Self.generateCodeVerifier()
        let codeChallenge = Self.codeChallenge(for: codeVerifier)
        let state = Self.randomURLSafeString(byteCount: 24)

        let server = LoopbackOAuthServer(expectedState: state)
        let port = try await server.start()
        let redirectURI = "http://127.0.0.1:\(port)/callback"

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.requestedScopes),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state)
        ]

        guard let authURL = components.url else {
            server.cancel()
            throw GoogleAuthError.authorizationFailed("認証 URL を生成できませんでした")
        }

        NSWorkspace.shared.open(authURL)

        let code = try await server.waitForCode(timeoutSeconds: 180)
        var newTokens = try await exchangeAuthorizationCode(
            code: code,
            codeVerifier: codeVerifier,
            redirectURI: redirectURI,
            clientID: clientID,
            clientSecret: config.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        if let userInfo = try? await fetchUserInfo(accessToken: newTokens.accessToken) {
            newTokens.userEmail = userInfo.email
            newTokens.userName = userInfo.name
        }

        tokens = newTokens
        try storage.saveAuthTokens(newTokens)
    }

    public func validAccessToken() async throws -> String {
        guard var current = tokens else {
            throw GoogleAuthError.notSignedIn
        }
        if !current.isAccessTokenExpired {
            return current.accessToken
        }
        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            signOut()
            throw GoogleAuthError.notSignedIn
        }

        let clientID = config.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            throw GoogleAuthError.missingClientID
        }

        let refreshed = try await refreshAccessToken(
            refreshToken: refreshToken,
            clientID: clientID,
            clientSecret: config.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        current.accessToken = refreshed.accessToken
        current.expiresAt = refreshed.expiresAt
        if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
            current.refreshToken = newRefresh
        }
        if let scope = refreshed.scope {
            current.scope = scope
        }
        if current.userEmail == nil, let userInfo = try? await fetchUserInfo(accessToken: current.accessToken) {
            current.userEmail = userInfo.email
            current.userName = userInfo.name
        }

        tokens = current
        try storage.saveAuthTokens(current)
        return current.accessToken
    }

    // MARK: - Token Endpoints

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
        let token_type: String?
        let scope: String?
    }

    private struct OAuthErrorResponse: Decodable {
        let error: String
        let error_description: String?
    }

    private struct UserInfoResponse: Decodable {
        let email: String?
        let name: String?
    }

    private func exchangeAuthorizationCode(
        code: String,
        codeVerifier: String,
        redirectURI: String,
        clientID: String,
        clientSecret: String
    ) async throws -> GoogleAuthTokens {
        var params: [(String, String)] = [
            ("client_id", clientID),
            ("code", code),
            ("code_verifier", codeVerifier),
            ("grant_type", "authorization_code"),
            ("redirect_uri", redirectURI)
        ]
        if !clientSecret.isEmpty {
            params.append(("client_secret", clientSecret))
        }
        return try await postTokenRequest(parameters: params)
    }

    private func refreshAccessToken(
        refreshToken: String,
        clientID: String,
        clientSecret: String
    ) async throws -> GoogleAuthTokens {
        var params: [(String, String)] = [
            ("client_id", clientID),
            ("refresh_token", refreshToken),
            ("grant_type", "refresh_token")
        ]
        if !clientSecret.isEmpty {
            params.append(("client_secret", clientSecret))
        }
        return try await postTokenRequest(parameters: params)
    }

    private func postTokenRequest(parameters: [(String, String)]) async throws -> GoogleAuthTokens {
        let maxAttempts = 2
        var lastError: Error?

        for attempt in 1...maxAttempts {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.formURLEncoded(parameters).data(using: .utf8)

            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw GoogleAuthError.tokenExchangeFailed("無効なレスポンスです")
                }

                if !(200...299).contains(http.statusCode) {
                    if let err = try? JSONDecoder().decode(OAuthErrorResponse.self, from: data) {
                        let detail = err.error_description ?? err.error
                        throw GoogleAuthError.tokenExchangeFailed("\(err.error): \(detail)")
                    }
                    throw GoogleAuthError.tokenExchangeFailed("HTTP \(http.statusCode)")
                }

                let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
                return GoogleAuthTokens(
                    accessToken: decoded.access_token,
                    refreshToken: decoded.refresh_token,
                    expiresAt: Date().addingTimeInterval(TimeInterval(decoded.expires_in)),
                    tokenType: decoded.token_type ?? "Bearer",
                    scope: decoded.scope
                )
            } catch let urlError as URLError where urlError.code == .networkConnectionLost && attempt < maxAttempts {
                lastError = urlError
                try? await Task.sleep(for: .milliseconds(350))
            }
        }

        throw lastError ?? GoogleAuthError.tokenExchangeFailed("通信に失敗しました")
    }

    private func fetchUserInfo(accessToken: String) async throws -> UserInfoResponse {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v2/userinfo")!)
        request.timeoutInterval = 15
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw GoogleAuthError.tokenExchangeFailed("ユーザー情報の取得に失敗しました")
        }
        return try JSONDecoder().decode(UserInfoResponse.self, from: data)
    }

    // MARK: - PKCE & Form Helpers

    private static func generateCodeVerifier() -> String {
        randomURLSafeString(byteCount: 48)
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func randomURLSafeString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formURLEncoded(_ pairs: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }
}

// MARK: - Loopback Redirect HTTP Listener

private final class LoopbackOAuthServer: @unchecked Sendable {
    private let expectedState: String
    private let queue = DispatchQueue(label: "local.folio.oauth.loopback")
    private let lock = OSAllocatedUnfairLock()
    private var listener: NWListener?
    private var startContinuation: CheckedContinuation<UInt16, Error>?
    private var codeContinuation: CheckedContinuation<String, Error>?
    private var isFinished = false

    init(expectedState: String) {
        self.expectedState = expectedState
    }

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let nwListener = try NWListener(using: params)
        self.listener = nwListener

        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                self.startContinuation = continuation
            }

            nwListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = nwListener.port?.rawValue {
                        self.resolveStart(.success(port))
                    } else {
                        self.resolveStart(.failure(GoogleAuthError.listenerFailed("ポート番号を取得できませんでした")))
                    }
                case .failed(let error):
                    self.resolveStart(.failure(GoogleAuthError.listenerFailed(error.localizedDescription)))
                    self.resolveCode(.failure(GoogleAuthError.listenerFailed(error.localizedDescription)))
                case .cancelled:
                    self.resolveStart(.failure(GoogleAuthError.authorizationCancelledOrTimedOut))
                default:
                    break
                }
            }

            nwListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            nwListener.start(queue: queue)
        }
    }

    func waitForCode(timeoutSeconds: TimeInterval) async throws -> String {
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            guard !Task.isCancelled, let self else { return }
            self.resolveCode(.failure(GoogleAuthError.authorizationCancelledOrTimedOut))
            self.cancel()
        }
        defer { timeoutTask.cancel() }

        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                self.codeContinuation = continuation
            }
        }
    }

    func cancel() {
        lock.withLock {
            isFinished = true
        }
        listener?.cancel()
        listener = nil
    }

    private func resolveStart(_ result: Result<UInt16, Error>) {
        let cont = lock.withLock { () -> CheckedContinuation<UInt16, Error>? in
            let c = startContinuation
            startContinuation = nil
            return c
        }
        cont?.resume(with: result)
    }

    private func resolveCode(_ result: Result<String, Error>) {
        let cont = lock.withLock { () -> CheckedContinuation<String, Error>? in
            guard !isFinished else { return nil }
            isFinished = true
            let c = codeContinuation
            codeContinuation = nil
            return c
        }
        if let cont {
            listener?.cancel()
            listener = nil
            cont.resume(with: result)
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data, let requestText = String(data: data, encoding: .utf8),
                  let firstLine = requestText.components(separatedBy: "\r\n").first else {
                connection.cancel()
                return
            }

            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                connection.cancel()
                return
            }

            let rawTarget = String(parts[1])
            if rawTarget.hasPrefix("/favicon.ico") {
                self.sendHTTPResponse(connection: connection, status: "404 Not Found", body: "")
                return
            }

            guard let components = URLComponents(string: "http://127.0.0.1" + rawTarget),
                  components.path == "/callback" else {
                self.sendHTTPResponse(connection: connection, status: "404 Not Found", body: "Not Found")
                return
            }

            let queryItems = Dictionary(
                (components.queryItems ?? []).compactMap { item in
                    item.value.map { (item.name, $0) }
                },
                uniquingKeysWith: { first, _ in first }
            )

            if let err = queryItems["error"] {
                let html = """
                <!doctype html><html lang="ja"><meta charset="utf-8">
                <body style="font-family:-apple-system,sans-serif;padding:40px;text-align:center;">
                <h2>Google 連携をキャンセルしました</h2>
                <p>エラー: \(err)</p><p>このタブを閉じて Folio に戻ってください。</p>
                </body></html>
                """
                self.sendHTTPResponse(connection: connection, status: "200 OK", body: html)
                self.resolveCode(.failure(GoogleAuthError.authorizationFailed(err)))
                return
            }

            guard queryItems["state"] == self.expectedState,
                  let code = queryItems["code"], !code.isEmpty else {
                let html = """
                <!doctype html><html lang="ja"><meta charset="utf-8">
                <body style="font-family:-apple-system,sans-serif;padding:40px;text-align:center;">
                <h2>認証パラメータが一致しませんでした</h2>
                <p>このタブを閉じて Folio からもう一度お試しください。</p>
                </body></html>
                """
                self.sendHTTPResponse(connection: connection, status: "400 Bad Request", body: html)
                self.resolveCode(.failure(GoogleAuthError.authorizationFailed("state が一致しません")))
                return
            }

            let html = """
            <!doctype html><html lang="ja"><meta charset="utf-8">
            <body style="font-family:-apple-system,sans-serif;padding:48px;text-align:center;">
            <h2>Folio の Google アカウント連携が完了しました</h2>
            <p>このタブを閉じて Folio アプリに戻ってください。</p>
            </body></html>
            """
            self.sendHTTPResponse(connection: connection, status: "200 OK", body: html)
            self.resolveCode(.success(code))
        }
    }

    private func sendHTTPResponse(connection: NWConnection, status: String, body: String) {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var responseData = Data(header.utf8)
        responseData.append(bodyData)
        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
