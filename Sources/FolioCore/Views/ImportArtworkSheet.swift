import AppKit
import SwiftUI

public struct ImportArtworkSheet: View {
    @Bindable var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var urls: [URL] = []
    @State private var importAsSingleArtwork = true
    @State private var title = ""
    @State private var artist = ""
    @State private var workKind: WorkKind = .original
    @State private var sourceSeries = ""
    @State private var tags: [String] = []
    @State private var newTagText = ""
    @State private var sourceURLText = ""
    @State private var sourceLabelText = ""
    @State private var note = ""
    @State private var errorMessage: String?

    public init(store: LibraryStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()

            Form {
                Section("選択された画像 (\(urls.count) 枚)") {
                    pageStrip

                    if urls.count > 1 {
                        Picker("登録方法", selection: $importAsSingleArtwork) {
                            Text("1つの作品としてまとめる（複数枚）").tag(true)
                            Text("1枚ずつ別の作品として登録").tag(false)
                        }
                        .pickerStyle(.radioGroup)
                    }
                }

                Section("作品情報") {
                    if importAsSingleArtwork || urls.count <= 1 {
                        TextField("タイトル", text: $title, prompt: Text("空欄の場合はファイル名を使用"))
                    }

                    TextField("作者", text: $artist, prompt: Text("作者名を入力"))

                    if !store.allArtists.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(store.allArtists.prefix(8), id: \.name) { item in
                                    Button(item.name) {
                                        artist = item.name
                                    }
                                    .buttonStyle(.glass)
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }

                    Picker("区分", selection: $workKind) {
                        ForEach(WorkKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    if workKind == .derivative {
                        TextField("元作品", text: $sourceSeries, prompt: Text("作品名・シリーズ名を入力"))
                        if !store.allSeries.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(store.allSeries.prefix(8), id: \.name) { item in
                                        Button(item.name) {
                                            sourceSeries = item.name
                                        }
                                        .buttonStyle(.glass)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("タグ") {
                    HStack {
                        TextField("タグを追加", text: $newTagText, prompt: Text("カンマ区切りまたはEnterで追加"))
                            .onSubmit(addTagFromInput)
                        Button("追加") {
                            addTagFromInput()
                        }
                        .disabled(newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !tags.isEmpty {
                        FlowLayout(spacing: 6) {
                            ForEach(tags, id: \.self) { tag in
                                HStack(spacing: 4) {
                                    Text(tag)
                                        .font(.caption)
                                    Button {
                                        tags.removeAll { $0 == tag }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                            }
                        }
                    }

                    if !store.allTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(store.allTags.prefix(10), id: \.name) { item in
                                    if !tags.contains(item.name) {
                                        Button(item.name) {
                                            tags.append(item.name)
                                        }
                                        .buttonStyle(.glass)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("元リンク（pixiv / X など）") {
                    HStack {
                        TextField("URL", text: $sourceURLText, prompt: Text("https://www.pixiv.net/artworks/..."))
                        Button("ペースト") {
                            if let pasted = NSPasteboard.general.string(forType: .string) {
                                sourceURLText = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                        .controlSize(.small)
                    }
                    TextField("表示名（任意）", text: $sourceLabelText, prompt: Text("空欄時はURLから自動判定"))
                }

                if importAsSingleArtwork || urls.count <= 1 {
                    Section("メモ") {
                        TextField("メモ", text: $note, prompt: Text("任意のメモ"), axis: .vertical)
                            .lineLimit(2...4)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }
            .formStyle(.grouped)

            Divider()

            footerBar
        }
        .frame(width: 560, height: 640)
        .onAppear {
            urls = store.pendingImportURLs
            if !store.pendingImportTitle.isEmpty {
                title = store.pendingImportTitle
            } else if title.isEmpty, let first = urls.first {
                title = first.deletingPathExtension().lastPathComponent
            }
            if artist.isEmpty {
                artist = store.pendingImportArtist
            }
            if sourceURLText.isEmpty {
                sourceURLText = store.pendingImportSourceURL
            }
            if sourceLabelText.isEmpty {
                sourceLabelText = store.pendingImportSourceLabel
            }
            if note.isEmpty {
                note = store.pendingImportNote
            }
        }
    }

    private var headerBar: some View {
        HStack {
            Text("作品の追加")
                .font(.headline)
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var pageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(urls.enumerated()), id: \.element) { index, url in
                    VStack(spacing: 4) {
                        AsyncArtworkThumbnail(url: url, maxPixelSize: 220, contentMode: .fill)
                            .frame(width: 78, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(alignment: .topLeading) {
                                Text("\(index + 1)")
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .glassEffect(.regular, in: Capsule())
                                    .padding(4)
                            }

                        HStack(spacing: 6) {
                            Button {
                                moveURL(at: index, direction: -1)
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .disabled(index == 0)

                            Button {
                                urls.remove(at: index)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .disabled(urls.count <= 1)

                            Button {
                                moveURL(at: index, direction: 1)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .disabled(index == urls.count - 1)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var footerBar: some View {
        HStack {
            Button("キャンセル") {
                store.clearPendingImport()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button(importAsSingleArtwork || urls.count <= 1 ? "作品を追加" : "\(urls.count) 件を追加") {
                performImport()
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(urls.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func moveURL(at index: Int, direction: Int) {
        let target = index + direction
        guard target >= 0, target < urls.count else { return }
        let item = urls.remove(at: index)
        urls.insert(item, at: target)
    }

    private func addTagFromInput() {
        let parts = newTagText
            .split(whereSeparator: { $0 == "," || $0 == "、" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for part in parts where !tags.contains(part) {
            tags.append(part)
        }
        newTagText = ""
    }

    private func performImport() {
        addTagFromInput()
        let cleanedURL = sourceURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        let links: [SourceLink] = cleanedURL.isEmpty
            ? []
            : [SourceLink(urlString: cleanedURL, label: sourceLabelText.isEmpty ? nil : sourceLabelText)]

        do {
            if importAsSingleArtwork || urls.count <= 1 {
                let created = try store.createArtwork(
                    imageURLs: urls,
                    title: title,
                    artist: artist,
                    workKind: workKind,
                    sourceSeries: sourceSeries,
                    tags: tags,
                    sourceLinks: links,
                    note: note
                )
                store.selectedArtworkID = created.id
            } else {
                _ = try store.createIndividualArtworks(
                    imageURLs: urls,
                    artist: artist,
                    workKind: workKind,
                    sourceSeries: sourceSeries,
                    tags: tags,
                    sourceLinks: links
                )
            }
            store.clearPendingImport()
            dismiss()
        } catch {
            errorMessage = "登録に失敗しました: \(error.localizedDescription)"
        }
    }
}
