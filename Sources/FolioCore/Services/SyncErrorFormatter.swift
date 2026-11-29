import Foundation

/// Translates raw network, OAuth, and Google Drive API errors into clear Japanese user-facing messages.
public enum SyncErrorFormatter {
    public static func format(_ error: Error) -> String {
        if let authError = error as? GoogleAuthError, let description = authError.errorDescription {
            return formatRawMessage(description)
        }

        if let driveError = error as? GoogleDriveError {
            switch driveError {
            case .unauthorized:
                return "Google アカウントの認証が期限切れ、または無効になりました。Google Drive 同期設定から再度サインインしてください。"
            case .invalidResponse:
                return "Google Drive からの応答データの解析に失敗しました。"
            case .apiError(let statusCode, let message):
                return formatHTTPStatus(statusCode, detail: message)
            }
        }

        if let urlError = extractURLError(from: error) {
            let code = urlError.errorCode
            switch urlError.code {
            case .timedOut:
                return "Google サーバーとの通信がタイムアウトしました (エラー \(code))。通信環境を確認してからもう一度お試しください。"
            case .networkConnectionLost:
                return "Google サーバーとの通信が途中で切断されました (エラー \(code))。もう一度同期をお試しください。"
            case .notConnectedToInternet:
                return "インターネットに接続されていません (エラー \(code))。Wi-Fi 等のネットワーク接続を確認してからもう一度お試しください。"
            case .cannotFindHost, .dnsLookupFailed:
                return "Google サーバーのアドレスが見つかりませんでした (エラー \(code))。DNS やネットワーク接続を確認してからもう一度お試しください。"
            case .cannotConnectToHost:
                return "Google サーバーへ接続できませんでした (エラー \(code))。プロキシやファイアウォール設定・ネットワーク接続をご確認ください。"
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                return "安全な通信の確立に失敗しました (エラー \(code))。Mac の日時設定やネットワーク環境をご確認ください。"
            case .cancelled:
                return "同期処理がキャンセルされました。"
            default:
                return "Google サーバーとの通信エラーが発生しました (エラー \(code): \(urlError.localizedDescription))。"
            }
        }

        if error is DecodingError {
            return "Google Drive からの応答データの解析に失敗しました。"
        }

        return formatRawMessage(error.localizedDescription)
    }

    private static func formatHTTPStatus(_ statusCode: Int, detail: String) -> String {
        let lower = detail.lowercased()
        if statusCode == 401 {
            return "Google アカウントの認証が期限切れ、または無効になりました。Google Drive 同期設定から再度サインインしてください。"
        }
        if lower.contains("storagequotaexceeded") || (lower.contains("quota") && lower.contains("exceeded")) {
            return "Google ドライブの空き容量が不足しているためアップロードできません。"
        }
        if statusCode == 429 || lower.contains("ratelimitexceeded") || lower.contains("userratelimitexceeded") {
            return "Google Drive へのアクセスが一時的に集中しています。少し時間を置いてから再試行してください。"
        }
        if statusCode == 403 {
            return "Google Drive へのアクセス権限が不足しています。再度サインインして権限を許可してください。"
        }
        if (500...504).contains(statusCode) {
            return "Google Drive サーバー側で一時的なエラーが発生しています。しばらく待ってからもう一度お試しください。"
        }
        return formatRawMessage("HTTP \(statusCode): \(detail)")
    }

    private static func formatRawMessage(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Google Drive との同期中に不明なエラーが発生しました。"
        }

        let lower = trimmed.lowercased()
        if lower.contains("timed out") || lower.contains("timeout") {
            return "Google サーバーとの通信がタイムアウトしました。通信環境を確認してからもう一度お試しください。"
        }
        if lower.contains("offline") || lower.contains("could not connect") || lower.contains("cannot find host") || lower.contains("network connection") {
            return "ネットワークに接続できないか、Google サーバーへ到達できませんでした。インターネット接続を確認してからもう一度お試しください。"
        }
        if lower.contains("invalid_grant") || lower.contains("token has been expired or revoked") || lower.contains("http 401") || lower.contains("401") && lower.contains("unauthorized") {
            return "Google アカウントの認証が期限切れ、または無効になりました。Google Drive 同期設定から再度サインインしてください。"
        }
        if lower.contains("access_denied") {
            return "Google アカウントのアクセス許可がキャンセルまたは拒否されました。"
        }
        if lower.contains("invalid_client") || lower.contains("unauthorized_client") {
            return "Google OAuth クライアント設定が無効です。同期設定を確認してください。"
        }
        if lower.contains("storagequotaexceeded") || (lower.contains("quota") && lower.contains("exceeded")) {
            return "Google ドライブの空き容量が不足しているためアップロードできません。"
        }
        if lower.contains("ratelimitexceeded") || lower.contains("userratelimitexceeded") || lower.contains("http 429") {
            return "Google Drive へのアクセスが一時的に集中しています。少し時間を置いてから再試行してください。"
        }
        if lower.contains("http 403") {
            return "Google Drive へのアクセス権限が不足しています。再度サインインして権限を許可してください。"
        }
        if lower.contains("http 500") || lower.contains("http 502") || lower.contains("http 503") || lower.contains("http 504") {
            return "Google Drive サーバー側で一時的なエラーが発生しています。しばらく待ってからもう一度お試しください。"
        }
        if containsJapanese(trimmed) {
            return trimmed
        }
        return "Google Drive との通信中にエラーが発生しました（\(trimmed)）。"
    }

    private static func extractURLError(from error: Error) -> URLError? {
        if let urlError = error as? URLError {
            return urlError
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return URLError(URLError.Code(rawValue: nsError.code), userInfo: nsError.userInfo)
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return extractURLError(from: underlying)
        }
        return nil
    }

    private static func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (v >= 0x3040 && v <= 0x30FF) || (v >= 0x4E00 && v <= 0x9FFF)
        }
    }
}
