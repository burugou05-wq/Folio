import Foundation
import Observation
import WebKit

public struct PixivSession: Codable, Equatable, Sendable {
    public var phpSessionID: String
    public var cookieHeader: String
    public var userID: String?
    public var userName: String?
    public var savedAt: Date

    public init(
        phpSessionID: String,
        cookieHeader: String,
        userID: String? = nil,
        userName: String? = nil,
        savedAt: Date = Date()
    ) {
        self.phpSessionID = phpSessionID
        self.cookieHeader = cookieHeader
        self.userID = userID
        self.userName = userName
        self.savedAt = savedAt
    }
}

@MainActor
@Observable
public final class PixivAuthService {
    public private(set) var session: PixivSession?

    private let storage: LibraryStorage

    public init(storage: LibraryStorage) {
        self.storage = storage
        self.session = storage.loadPixivSession()
    }

    public var isSignedIn: Bool {
        guard let session else { return false }
        return !session.phpSessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var cookieHeaderValue: String? {
        guard let session else { return nil }
        let rawHeader = session.cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedHeader = Self.stripEphemeralCloudflareCookies(from: rawHeader)
        if !cleanedHeader.isEmpty {
            return cleanedHeader
        }
        let sid = session.phpSessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        return sid.isEmpty ? nil : "PHPSESSID=\(sid)"
    }

    private static func stripEphemeralCloudflareCookies(from cookieHeader: String) -> String {
        guard !cookieHeader.isEmpty else { return "" }
        let ignoredNames: Set<String> = ["__cf_bm", "_cfuvid", "cf_clearance"]
        return cookieHeader
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { pair in
                guard let eq = pair.firstIndex(of: "=") else { return false }
                let name = String(pair[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return !name.isEmpty && !ignoredNames.contains(name)
            }
            .joined(separator: "; ")
    }

    public var displayAccountLabel: String {
        guard let session else { return "未ログイン" }
        if let name = session.userName, !name.isEmpty {
            return name
        }
        if let userID = session.userID, !userID.isEmpty {
            return "ID: \(userID)"
        }
        return "ログイン済み"
    }

    /// Checks whether a PHPSESSID looks like an authenticated pixiv session (`<user_id>_<token>`).
    public static func isAuthenticatedSessionID(_ rawValue: String) -> Bool {
        let sid = normalizePHPSessionID(rawValue)
        guard let underscore = sid.firstIndex(of: "_") else { return false }
        let prefix = sid[..<underscore]
        let suffix = sid[sid.index(after: underscore)...]
        return !prefix.isEmpty && prefix.allSatisfy(\.isNumber) && !suffix.isEmpty
    }

    public static func extractUserID(fromSessionID rawValue: String) -> String? {
        let sid = normalizePHPSessionID(rawValue)
        guard isAuthenticatedSessionID(sid),
              let underscore = sid.firstIndex(of: "_") else {
            return nil
        }
        return String(sid[..<underscore])
    }

    public static func normalizePHPSessionID(_ rawInput: String) -> String {
        var cleaned = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = cleaned.range(of: "PHPSESSID=", options: .caseInsensitive) {
            cleaned = String(cleaned[range.upperBound...])
            if let semi = cleaned.firstIndex(of: ";") {
                cleaned = String(cleaned[..<semi])
            }
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    public func saveManualSessionID(_ rawInput: String) async throws -> Bool {
        let sid = Self.normalizePHPSessionID(rawInput)
        guard !sid.isEmpty else { return false }
        let userID = Self.extractUserID(fromSessionID: sid)
        var userName: String?
        if let userID {
            userName = await Self.fetchUserName(userID: userID, cookieHeader: "PHPSESSID=\(sid)")
        }
        let newSession = PixivSession(
            phpSessionID: sid,
            cookieHeader: "PHPSESSID=\(sid)",
            userID: userID,
            userName: userName,
            savedAt: Date()
        )
        session = newSession
        try storage.savePixivSession(newSession)
        return true
    }

    @discardableResult
    public func saveFromHTTPCookies(_ cookies: [HTTPCookie]) async throws -> Bool {
        let ignoredNames: Set<String> = ["__cf_bm", "_cfuvid", "cf_clearance"]
        let pixivCookies = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            let name = cookie.name.lowercased()
            return domain.contains("pixiv.net") && !ignoredNames.contains(name)
        }
        guard let phpCookie = pixivCookies.first(where: { $0.name == "PHPSESSID" }),
              Self.isAuthenticatedSessionID(phpCookie.value) else {
            return false
        }

        let header = pixivCookies
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
        let userID = Self.extractUserID(fromSessionID: phpCookie.value)
        var userName: String?
        if let userID {
            userName = await Self.fetchUserName(userID: userID, cookieHeader: header)
        }

        let newSession = PixivSession(
            phpSessionID: phpCookie.value,
            cookieHeader: header,
            userID: userID,
            userName: userName,
            savedAt: Date()
        )
        session = newSession
        try storage.savePixivSession(newSession)
        return true
    }

    public func signOut() {
        session = nil
        storage.clearPixivSession()

        let dataStore = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.fetchDataRecords(ofTypes: types) { records in
            let pixivRecords = records.filter {
                let name = $0.displayName.lowercased()
                return name.contains("pixiv") || name.contains("pximg")
            }
            if !pixivRecords.isEmpty {
                dataStore.removeData(ofTypes: types, for: pixivRecords) {}
            }
        }
    }

    private static func fetchUserName(userID: String, cookieHeader: String) async -> String? {
        guard let url = URL(string: "https://www.pixiv.net/ajax/user/\(userID)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.httpShouldHandleCookies = false
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://www.pixiv.net/", forHTTPHeaderField: "Referer")
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["error"] as? Bool) != true,
              let body = root["body"] as? [String: Any],
              let name = (body["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else {
            return nil
        }
        return name
    }
}
