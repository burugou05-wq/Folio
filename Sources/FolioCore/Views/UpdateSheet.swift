import AppKit
import SwiftUI

public struct UpdateSheet: View {
    @Bindable var updater: AppUpdater
    @Environment(\.dismiss) private var dismiss

    public init(updater: AppUpdater) {
        self.updater = updater
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("ソフトウェアアップデート", systemImage: "arrow.down.circle")
                    .font(.headline)
                Spacer()
                Text("現在 v\(updater.currentVersion)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                contentBody

                Toggle("起動時に新しいリリースを自動で確認する", isOn: $updater.autoCheckOnLaunch)
                    .font(.callout)
            }
            .padding(20)

            Divider()

            footerButtons
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .frame(width: 480)
    }

    @ViewBuilder
    private var contentBody: some View {
        switch updater.status {
        case .idle, .checking:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("GitHub Releases で新しいバージョンを確認しています...")
                    .font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)

        case .upToDate(let version):
            VStack(alignment: .leading, spacing: 6) {
                Label("お使いの Folio は最新です", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Text("現在のバージョン（v\(version)）は最新のリリースです。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

        case .available(let release):
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Folio v\(release.version) が利用可能です")
                        .font(.headline)
                    Spacer()
                    if let size = release.dmgSizeBytes {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !release.releaseNotes.isEmpty {
                    ScrollView {
                        Text(release.releaseNotes)
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 150)
                    .padding(10)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }

        case .downloading:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("新しいバージョンの DMG をダウンロードしています...")
                        .font(.callout)
                    Spacer()
                    if updater.downloadProgress > 0 {
                        Text("\(Int((updater.downloadProgress * 100).rounded()))%")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if updater.downloadProgress > 0 {
                    ProgressView(value: updater.downloadProgress)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.vertical, 8)

        case .verifying:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("パッケージの整合性（SHA-256）を確認しています...")
                    .font(.callout)
            }
            .padding(.vertical, 8)

        case .installing:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("アプリを更新して再起動しています...")
                    .font(.callout)
            }
            .padding(.vertical, 8)

        case .error(let message):
            VStack(alignment: .leading, spacing: 6) {
                Label("アップデートを確認できませんでした", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footerButtons: some View {
        HStack {
            if let release = updater.availableRelease {
                Button("GitHub で開く") {
                    NSWorkspace.shared.open(release.releaseURL)
                }
                .buttonStyle(.glass)
            }

            Spacer()

            switch updater.status {
            case .available:
                Button("後で") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("アップデートして再起動") {
                    Task {
                        await updater.installAvailableUpdate()
                    }
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)

            case .downloading, .verifying, .installing, .checking:
                Button("閉じる") {
                    dismiss()
                }
                .disabled(updater.status == .downloading || updater.status == .verifying || updater.status == .installing)

            case .upToDate, .error, .idle:
                Button("再確認") {
                    Task {
                        await updater.checkForUpdates(userInitiated: true)
                    }
                }
                .buttonStyle(.glass)

                Button("閉じる") {
                    dismiss()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}
