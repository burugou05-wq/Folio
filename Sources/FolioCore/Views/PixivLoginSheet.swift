import SwiftUI
@preconcurrency import WebKit

public struct PixivLoginSheet: View {
    @Bindable var authService: PixivAuthService
    var onSuccess: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    @State private var isLoading = true
    @State private var isSaving = false
    @State private var statusMessage: String?
    @State private var isManualExpanded = false
    @State private var manualSessionID = ""
    @State private var webViewRef: WKWebView?

    public init(authService: PixivAuthService, onSuccess: (() -> Void)? = nil) {
        self.authService = authService
        self.onSuccess = onSuccess
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("pixiv にログイン", systemImage: "person.crop.circle.badge.checkmark")
                    .font(.headline)
                Spacer()
                if isLoading || isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("公式ページで pixiv にサインインすると、あなたのアカウント設定（R-18 表示など）で閲覧できる作品をリンクから保存できます。ログインが完了すると自動で閉じます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                PixivWebLoginView(
                    isLoading: $isLoading,
                    onWebViewReady: { webView in
                        webViewRef = webView
                    },
                    onPossibleLoginRedirect: {
                        Task {
                            await captureCookies(autoDismissIfValid: true)
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .padding(.horizontal, 16)

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                }

                DisclosureGroup("上級者向け: PHPSESSID を直接入力", isExpanded: $isManualExpanded) {
                    HStack(spacing: 8) {
                        SecureField("PHPSESSID（例: 12345678_xxxxxxxx...）", text: $manualSessionID)
                            .textFieldStyle(.roundedBorder)
                        Button("保存") {
                            saveManual()
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .disabled(isSaving || manualSessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.top, 6)
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            Divider()

            HStack {
                Button("閉じる") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("ログイン状態を反映") {
                    Task {
                        await captureCookies(autoDismissIfValid: false)
                    }
                }
                .buttonStyle(.glass)
                .disabled(isSaving)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 560, height: 660)
    }

    private func captureCookies(autoDismissIfValid: Bool) async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        let store = webViewRef?.configuration.websiteDataStore.httpCookieStore ?? WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies()
        do {
            let saved = try await authService.saveFromHTTPCookies(cookies)
            if saved {
                onSuccess?()
                dismiss()
            } else if !autoDismissIfValid {
                statusMessage = "ログイン済みの pixiv セッションがまだ確認できません。サインイン完了後にもう一度お試しください。"
            }
        } catch {
            statusMessage = "セッションの保存に失敗しました: \(error.localizedDescription)"
        }
    }

    private func saveManual() {
        let input = manualSessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        isSaving = true
        statusMessage = nil
        Task {
            defer { isSaving = false }
            do {
                let ok = try await authService.saveManualSessionID(input)
                if ok {
                    onSuccess?()
                    dismiss()
                } else {
                    statusMessage = "有効な PHPSESSID を入力してください。"
                }
            } catch {
                statusMessage = "保存に失敗しました: \(error.localizedDescription)"
            }
        }
    }
}

private struct PixivWebLoginView: NSViewRepresentable {
    @Binding var isLoading: Bool
    let onWebViewReady: @MainActor (WKWebView) -> Void
    let onPossibleLoginRedirect: @MainActor () -> Void

    private static let loginURL = URL(string: "https://accounts.pixiv.net/login?return_to=https%3A%2F%2Fwww.pixiv.net%2F")!

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, onPossibleLoginRedirect: onPossibleLoginRedirect)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        onWebViewReady(webView)
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var isLoading: Bool
        let onPossibleLoginRedirect: @MainActor () -> Void
        private var hasTriggeredRedirectCheck = false

        init(isLoading: Binding<Bool>, onPossibleLoginRedirect: @escaping @MainActor () -> Void) {
            self._isLoading = isLoading
            self.onPossibleLoginRedirect = onPossibleLoginRedirect
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
            guard let host = webView.url?.host?.lowercased() else { return }
            if !hasTriggeredRedirectCheck && (host == "www.pixiv.net" || host == "pixiv.net") {
                hasTriggeredRedirectCheck = true
                onPossibleLoginRedirect()
            } else if host == "www.pixiv.net" || host == "pixiv.net" {
                onPossibleLoginRedirect()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }
}
