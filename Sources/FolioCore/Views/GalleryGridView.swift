import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct GalleryGridView: View {
    @Bindable var store: LibraryStore
    @State private var isDropTargeted = false
    @AppStorage("Folio.Gallery.ThumbnailSize") private var thumbnailSize: Double = 210
    @State private var scrollPosition = ScrollPosition(edge: .top)

    public init(store: LibraryStore) {
        self.store = store
    }

    private var contextKey: String {
        "\(store.selectedFilter)|\(store.searchText)|\(store.searchMode.rawValue)|\(store.sortOrder.rawValue)|\(store.similarityAnchorID?.uuidString ?? "")"
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: thumbnailSize, maximum: thumbnailSize + 60), spacing: 18)]
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let anchor = store.similarityAnchorArtwork {
                similarityBanner(anchor: anchor)
            }

            if store.artworks.isEmpty {
                emptyLibraryView
            } else if store.filteredResults.isEmpty {
                emptySearchView
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                        ForEach(store.filteredResults) { result in
                            ArtworkGridCard(
                                store: store,
                                result: result,
                                showMatchReason: !store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.similarityAnchorID != nil
                            )
                        }
                    }
                    .padding(20)
                }
                .scrollPosition($scrollPosition)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, newY in
                    if store.selectedArtworkID == nil {
                        store.savedGridOffsets[contextKey] = max(0, newY)
                    }
                }
                .onChange(of: contextKey) { _, newKey in
                    let targetY = store.savedGridOffsets[newKey] ?? 0
                    DispatchQueue.main.async {
                        scrollPosition.scrollTo(y: targetY)
                    }
                }
                .onAppear {
                    let targetY = store.savedGridOffsets[contextKey] ?? 0
                    if targetY > 0 {
                        DispatchQueue.main.async {
                            scrollPosition.scrollTo(y: targetY)
                        }
                    }
                }
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    .background(Color.accentColor.opacity(0.06))
                    .padding(12)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 32, weight: .regular))
                            Text("ドロップして作品を追加")
                                .font(.headline)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .safeAreaInset(edge: .bottom) {
            bottomStatusBar
        }
    }

    private func similarityBanner(anchor: Artwork) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "square.on.square")
                .foregroundStyle(.secondary)
            Text("「\(anchor.displayTitle)」に視覚的に似ている作品を表示中")
                .font(.callout)
            Spacer()
            Button("解除") {
                store.clearSimilaritySearch()
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var emptyLibraryView: some View {
        ContentUnavailableView {
            Label("作品がありません", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text("画像ファイルやフォルダをここにドラッグ＆ドロップするか、ツールバーの「追加」からイラストを登録できます。複数枚の画像を1つの作品としてまとめることも可能です。")
        } actions: {
            HStack(spacing: 10) {
                Button("画像を追加") {
                    store.presentImportPanel()
                }
                .buttonStyle(.glassProminent)

                Button("X / pixiv リンクから追加") {
                    store.presentXLinkImport()
                }
                .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptySearchView: some View {
        ContentUnavailableView {
            Label("一致する作品がありません", systemImage: "magnifyingglass")
        } description: {
            if store.searchMode == .ai {
                Text("AI検索のキーワードを変えるか、文字検索に切り替えてお試しください。")
            } else {
                Text("検索条件やフィルタを変更してお試しください。")
            }
        } actions: {
            if !store.searchText.isEmpty {
                Button("検索をクリア") {
                    store.searchText = ""
                }
                .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomStatusBar: some View {
        HStack(spacing: 14) {
            Text("\(store.filteredResults.count) 作品")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            if store.isIndexingInBackground {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    if store.indexingTotal > 0 {
                        Text("AI検索インデックスを作成中 (\(store.indexingCompleted)/\(store.indexingTotal))")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text("AI検索インデックスを作成中")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Image(systemName: "photo")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Slider(value: $thumbnailSize, in: 140...320)
                    .frame(width: 96)
                    .controlSize(.mini)
                Image(systemName: "photo")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.bar)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        DropURLHelper.loadFileURLs(from: providers) { urls in
            Task { @MainActor in
                store.handleDroppedURLs(urls)
            }
        }
    }
}

private struct ArtworkGridCard: View {
    @Bindable var store: LibraryStore
    let result: ArtworkSearchResult
    let showMatchReason: Bool

    @State private var isHovered = false

    private var artwork: Artwork { result.artwork }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                thumbnailFrame
                    .overlay(alignment: .topLeading) {
                        if artwork.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(.yellow)
                                .padding(6)
                                .glassEffect(.regular, in: Circle())
                                .padding(8)
                        }
                    }

                if artwork.pageCount > 1 {
                    HStack(spacing: 4) {
                        Image(systemName: "square.stack")
                            .font(.caption2)
                        Text("\(artwork.pageCount)")
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .glassEffect(.regular, in: Capsule())
                    .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(artwork.displayTitle)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(artwork.displayArtist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if artwork.workKind == .derivative, !artwork.sourceSeries.isEmpty {
                        Text("/")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(artwork.sourceSeries)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if showMatchReason, !result.matchReasons.isEmpty {
                    Text(result.matchReasons.prefix(2).joined(separator: "・"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            store.openArtwork(artwork.id)
        }
        .contextMenu {
            Button("作品を開く") {
                store.openArtwork(artwork.id)
            }
            Button(artwork.isFavorite ? "お気に入りから外す" : "お気に入りに追加") {
                store.toggleFavorite(artworkID: artwork.id)
            }
            Button("似たイラストを探す") {
                store.findSimilarArtworks(to: artwork.id)
            }
            if !artwork.sourceLinks.isEmpty {
                Menu("元リンクを開く") {
                    ForEach(artwork.sourceLinks) { link in
                        if let url = link.url {
                            Button("\(link.platformName) (\(link.urlString))") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("画像ページを追加...") {
                addPagesViaPanel(to: artwork.id)
            }
            Divider()
            Button("作品を削除", role: .destructive) {
                store.deleteArtwork(artworkID: artwork.id)
            }
        }
    }

    private var thumbnailFrame: some View {
        ZStack {
            if artwork.pageCount > 1 {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.secondary.opacity(0.14))
                    .offset(x: 4, y: -4)
                    .padding(2)
            }

            Group {
                if let cover = artwork.coverPage {
                    AsyncArtworkThumbnail(url: store.fileURL(for: cover), maxPixelSize: 520, contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.1))
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundStyle(.tertiary)
                        }
                }
            }
            .frame(minHeight: 160, maxHeight: 240)
            .aspectRatio(4.0 / 5.0, contentMode: .fill)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08),
                        lineWidth: isHovered ? 2 : 0.75
                    )
            }
        }
    }

    private func addPagesViaPanel(to artworkID: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = "追加"
        if panel.runModal() == .OK {
            try? store.appendPages(from: panel.urls, to: artworkID)
        }
    }
}
