import AppKit
import SwiftUI

public struct XLinkImportSheet: View {
    @Bindable var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var inputText = ""
    @State private var quickAddWithoutEditing = false
    @State private var isDownloading = false
    @State private var errorMessage: String?
    @State private var activeTask: Task<Void, Never>?

    private let downloader = XMediaDownloader()

    public init(store: LibraryStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("X / pixiv のリンクから作品を追加", systemImage: "link.badge.plus")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                Text("X（Twitter）の投稿・画像リンク、または pixiv の作品リンク（公開作品）を貼り付けると、オリジナル画質でダウンロードして作品に追加します。複数枚の画像・漫画は自動で1作品にまとまります。")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("URL")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("クリップボードから貼付") {
                            pasteFromClipboard()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }

                    TextEditor(text: $inputText)
                        .font(.body)
                        .frame(height: 82)
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color(nsColor: .textBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        )
                        .overlay(alignment: .topLeading) {
                            if inputText.isEmpty {
                                Text("https://x.com/username/status/...\nhttps://www.pixiv.net/artworks/...\n（pbs.twimg.com / i.pximg.net の画像URL複数貼付も可）")
                                    .font(.callout)
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .allowsHitTesting(false)
                            }
                        }
                }

                Toggle("取得後、詳細編集画面を開かずそのままライブラリに追加", isOn: $quickAddWithoutEditing)
                    .font(.callout)

                if isDownloading {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("画像を取得しています...")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(20)

            Divider()

            HStack {
                Button("キャンセル") {
                    activeTask?.cancel()
                    activeTask = nil
                    isDownloading = false
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(quickAddWithoutEditing ? "ダウンロードしてすぐ追加" : "取得して次へ") {
                    startDownload()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isDownloading || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 520)
        .onAppear {
            if inputText.isEmpty,
               let clip = NSPasteboard.general.string(forType: .string),
               XMediaDownloader.containsXURL(clip) {
                inputText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private func pasteFromClipboard() {
        if let clip = NSPasteboard.general.string(forType: .string) {
            inputText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
            errorMessage = nil
        }
    }

    private func startDownload() {
        let query = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        errorMessage = nil
        isDownloading = true

        activeTask?.cancel()
        activeTask = Task {
            do {
                let result = try await downloader.download(fromInput: query)
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: result.stagingDirectory)
                    return
                }
                await MainActor.run {
                    isDownloading = false
                    activeTask = nil
                    if quickAddWithoutEditing {
                        do {
                            let links = result.sourceLink.map { [$0] } ?? []
                            let created = try store.createArtwork(
                                imageURLs: result.imageURLs,
                                title: result.suggestedTitle,
                                artist: result.suggestedArtist,
                                workKind: result.suggestedWorkKind ?? .original,
                                sourceSeries: "",
                                tags: result.suggestedTags,
                                sourceLinks: links,
                                note: result.note
                            )
                            try? FileManager.default.removeItem(at: result.stagingDirectory)
                            store.openArtwork(created.id)
                            dismiss()
                        } catch {
                            try? FileManager.default.removeItem(at: result.stagingDirectory)
                            errorMessage = "作品の保存に失敗しました: \(error.localizedDescription)"
                        }
                    } else {
                        store.queueImportAfterXLinkDismiss(from: result)
                        dismiss()
                    }
                }
            } catch is CancellationError {
                await MainActor.run {
                    isDownloading = false
                    activeTask = nil
                }
            } catch {
                await MainActor.run {
                    isDownloading = false
                    activeTask = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
