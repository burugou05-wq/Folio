import AppKit
import SwiftUI

public struct GoogleSyncSheet: View {
    @Bindable var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var clientIDInput: String = ""
    @State private var clientSecretInput: String = ""
    @State private var isClientSetupExpanded: Bool = false

    public init(store: LibraryStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    accountSection
                    syncStatusSection
                    autoSyncToggle
                    oauthConfigSection
                }
                .padding(20)
            }

            Divider()
            footer
        }
        .frame(width: 520, height: 470)
        .onAppear {
            clientIDInput = store.authService.config.clientID
            clientSecretInput = store.authService.config.clientSecret
            isClientSetupExpanded = !store.authService.config.isConfigured
        }
    }

    private var header: some View {
        HStack {
            Label("Google Drive 同期", systemImage: "externaldrive.badge.icloud")
                .font(.headline)
            Spacer()
            if store.authService.isSignedIn {
                Label("連携中", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                Text("未連携")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Google アカウント")
                .font(.subheadline.weight(.semibold))

            if store.authService.isSignedIn {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.tint)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.authService.signedInName ?? "Google アカウント")
                            .font(.callout.weight(.medium))
                        Text(store.authService.signedInEmail ?? "サインイン済み")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("サインアウト") {
                        store.signOutFromGoogleDrive()
                    }
                    .buttonStyle(.glass)
                    .disabled(store.isSyncing)
                }
                .padding(12)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Google ドライブのマイドライブに「Folio」フォルダを作成し、Mac・Android・Windows 間で作品データを双方向同期します。")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    Button {
                        applyConfigInputs()
                        Task {
                            await store.signInToGoogleDrive()
                        }
                    } label: {
                        Label("Google でサインイン", systemImage: "person.badge.key")
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(store.isSyncing || clientIDInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    @ViewBuilder
    private var syncStatusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("同期ステータス")
                .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: 8) {
                switch store.syncStatus {
                case .idle:
                    Text(store.authService.isSignedIn ? "「今すぐ同期」またはツールバーの同期ボタンで最新化できます。" : "サインインすると同期を開始できます。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                case .authenticating:
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("ブラウザで Google 認証を完了してください...")
                            .font(.callout)
                    }
                case .syncing(let message):
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(message)
                            .font(.callout)
                    }
                case .succeeded(let summary):
                    Label(summary.summaryText, systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                case .error(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }

                if let lastSyncedAt = store.lastSyncedAt {
                    Text("最終同期: \(lastSyncedAt.formatted(date: .abbreviated, time: .shortened))（同期済み作品 \(store.syncState.syncedArtworks.count)件）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var autoSyncToggle: some View {
        Toggle(
            "起動時や作品の追加・変更後に自動で同期する",
            isOn: Binding(
                get: { store.authService.config.autoSyncEnabled },
                set: { newValue in
                    store.authService.config.autoSyncEnabled = newValue
                }
            )
        )
        .font(.callout)
    }

    private var oauthConfigSection: some View {
        DisclosureGroup("高度な設定（OAuth Client ID を変更する場合）", isExpanded: $isClientSetupExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text("通常は設定不要です（組み込み済みのクライアント設定を使用します）。独自の Google Cloud プロジェクトを使いたい場合のみ変更してください。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("OAuth Client ID")
                        .font(.caption.weight(.medium))
                    TextField("xxxx.apps.googleusercontent.com", text: $clientIDInput)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: clientIDInput) { _, _ in
                            applyConfigInputs()
                        }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Client Secret")
                        .font(.caption.weight(.medium))
                    SecureField("GOCSPX-...", text: $clientSecretInput)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: clientSecretInput) { _, _ in
                            applyConfigInputs()
                        }
                }

                let defaults = LibraryStorage.bundledDefaultSyncConfig()
                if defaults.isConfigured,
                   (clientIDInput != defaults.clientID || clientSecretInput != defaults.clientSecret) {
                    Button("初期設定（公式クライアント）に戻す") {
                        clientIDInput = defaults.clientID
                        clientSecretInput = defaults.clientSecret
                        applyConfigInputs()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
            .padding(.top, 8)
        }
        .font(.callout.weight(.medium))
    }

    private var footer: some View {
        HStack {
            if let folderURL = store.driveRootFolderURL {
                Button {
                    NSWorkspace.shared.open(folderURL)
                } label: {
                    Label("Drive で Folio フォルダを開く", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.glass)
            }

            Spacer()

            Button("閉じる") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            if store.authService.isSignedIn {
                Button {
                    Task {
                        await store.syncWithGoogleDrive(userInitiated: true)
                    }
                } label: {
                    Label("今すぐ同期", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(store.isSyncing)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func applyConfigInputs() {
        var updated = store.authService.config
        updated.clientID = clientIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.clientSecret = clientSecretInput.trimmingCharacters(in: .whitespacesAndNewlines)
        store.authService.config = updated
    }
}
