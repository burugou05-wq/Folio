import AppKit
import SwiftUI

public struct ImportArtworkSheet: View {
    @Bindable var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var urls: [URL] = []
    @State private var importAsSingleArtwork = true
    @State private var title = ""
    @State private var artist = ""
    @State private var isArtistQueryActive = false
    @State private var mediaKind: ArtworkMediaKind = .illustration
    @State private var userEditedMediaKind = false
    @State private var workKind: WorkKind = .original
    @State private var sourceSeries = ""
    @State private var isSeriesQueryActive = false
    @State private var characters: [String] = []
    @State private var tags: [String] = []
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
                        .onChange(of: importAsSingleArtwork) { _, isSingle in
                            if !userEditedMediaKind {
                                mediaKind = store.pendingImportMediaKind ?? (isSingle && urls.count > 1 ? .manga : .illustration)
                            }
                        }
                    }
                }

                Section("作品情報") {
                    if importAsSingleArtwork || urls.count <= 1 {
                        TextField("タイトル", text: $title, prompt: Text("空欄の場合はファイル名を使用"))
                    }

                    TextField("作者", text: $artist, prompt: Text("作者名を入力"))
                        .onChange(of: artist) { _, _ in
                            isArtistQueryActive = true
                        }

                    SingleValueSuggestionsRow(
                        candidates: store.allArtists.map(\.name),
                        query: isArtistQueryActive ? artist : "",
                        currentValue: artist
                    ) { selected in
                        artist = selected
                        isArtistQueryActive = false
                    }

                    Picker("種別", selection: Binding(
                        get: { mediaKind },
                        set: { newValue in
                            mediaKind = newValue
                            userEditedMediaKind = true
                        }
                    )) {
                        ForEach(ArtworkMediaKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("区分", selection: $workKind) {
                        ForEach(WorkKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    if workKind == .derivative {
                        TextField("元作品", text: $sourceSeries, prompt: Text("作品名・シリーズ名を入力"))
                            .onChange(of: sourceSeries) { _, _ in
                                isSeriesQueryActive = true
                            }
                        SingleValueSuggestionsRow(
                            candidates: store.allSeries.map(\.name),
                            query: isSeriesQueryActive ? sourceSeries : "",
                            currentValue: sourceSeries
                        ) { selected in
                            sourceSeries = selected
                            isSeriesQueryActive = false
                        }
                    }
                }

                Section("キャラクター") {
                    ChipTokenEditor(
                        title: "",
                        placeholder: "カンマ区切りまたはEnterで追加",
                        items: characters,
                        suggestions: store.allCharacters.map(\.name),
                        onAdd: { item in
                            if !characters.contains(item) { characters.append(item) }
                        },
                        onRemove: { item in
                            characters.removeAll { $0 == item }
                        }
                    )
                }

                Section("タグ") {
                    ChipTokenEditor(
                        title: "",
                        placeholder: "カンマ区切りまたはEnterで追加",
                        items: tags,
                        suggestions: store.allTags.map(\.name),
                        onAdd: { item in
                            if item == ArtworkMediaKind.manga.rawValue {
                                mediaKind = .manga
                                userEditedMediaKind = true
                            } else if item == ArtworkMediaKind.illustration.rawValue {
                                mediaKind = .illustration
                                userEditedMediaKind = true
                            } else if !tags.contains(item) {
                                tags.append(item)
                            }
                        },
                        onRemove: { item in
                            tags.removeAll { $0 == item }
                        }
                    )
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
                isArtistQueryActive = false
            }
            if tags.isEmpty && !store.pendingImportTags.isEmpty {
                tags = store.pendingImportTags.filter { !ArtworkMediaKind.reservedTagNames.contains($0) }
            }
            if !userEditedMediaKind {
                mediaKind = store.pendingImportMediaKind ?? (importAsSingleArtwork && urls.count > 1 ? .manga : .illustration)
            }
            if workKind == .original, let suggestedKind = store.pendingImportWorkKind {
                workKind = suggestedKind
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

    private func performImport() {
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
                    mediaKind: mediaKind,
                    sourceSeries: sourceSeries,
                    characters: characters,
                    tags: tags,
                    sourceLinks: links,
                    note: note
                )
                store.openArtwork(created.id)
            } else {
                _ = try store.createIndividualArtworks(
                    imageURLs: urls,
                    artist: artist,
                    workKind: workKind,
                    mediaKind: mediaKind,
                    sourceSeries: sourceSeries,
                    characters: characters,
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
