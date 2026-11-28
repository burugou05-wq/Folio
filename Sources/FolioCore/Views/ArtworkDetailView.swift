import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct ArtworkDetailView: View {
    @Bindable var store: LibraryStore
    let artwork: Artwork
    @Binding var isFullScreenPresentation: Bool

    @State private var layoutMode: ViewerLayoutMode = .verticalScroll
    @State private var currentPageIndex: Int = 0
    @State private var zoomScale: CGFloat = 1.0
    @State private var gestureMagnification: CGFloat = 1.0
    @State private var isInspectorVisible: Bool = true
    @State private var isHUDHovered: Bool = false
    @State private var isDropTargeted: Bool = false

    @State private var newTagText: String = ""
    @State private var newLinkURL: String = ""
    @State private var newLinkLabel: String = ""
    @State private var showDeleteConfirmation: Bool = false

    public init(
        store: LibraryStore,
        artwork: Artwork,
        isFullScreenPresentation: Binding<Bool>
    ) {
        self.store = store
        self.artwork = artwork
        self._isFullScreenPresentation = isFullScreenPresentation
    }

    private var effectiveZoom: CGFloat {
        min(max(zoomScale * gestureMagnification, 0.5), 4.0)
    }

    private var showTwoPane: Bool {
        !isFullScreenPresentation && isInspectorVisible
    }

    public var body: some View {
        HStack(spacing: 0) {
            artworkCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showTwoPane {
                Divider()
                inspectorPane
                    .frame(width: 324)
                    .background(.background)
            }
        }
        .background(isFullScreenPresentation ? Color.black : Color(nsColor: .windowBackgroundColor))
        .onChange(of: artwork.id) { _, _ in
            currentPageIndex = 0
            zoomScale = 1.0
        }
        .onChange(of: artwork.pages.count) { _, newCount in
            if currentPageIndex >= newCount {
                currentPageIndex = max(0, newCount - 1)
            }
        }
        .onKeyPress(.escape) {
            if isFullScreenPresentation {
                exitFullScreen()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.leftArrow) {
            if layoutMode == .singlePage && currentPageIndex > 0 {
                currentPageIndex -= 1
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.rightArrow) {
            if layoutMode == .singlePage && currentPageIndex < artwork.pages.count - 1 {
                currentPageIndex += 1
                return .handled
            }
            return .ignored
        }
        .confirmationDialog(
            "「\(artwork.displayTitle)」を削除しますか？",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("削除", role: .destructive) {
                if isFullScreenPresentation {
                    exitFullScreen()
                }
                store.deleteArtwork(artworkID: artwork.id)
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("ライブラリ内のコピー画像とメタデータが削除されます。")
        }
    }

    // MARK: - Artwork Canvas

    private var artworkCanvas: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { proxy in
                ScrollViewReader { scrollProxy in
                    Group {
                        if artwork.pages.isEmpty {
                            ContentUnavailableView("画像がありません", systemImage: "photo")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if layoutMode == .verticalScroll {
                            verticalScrollCanvas(viewportSize: proxy.size)
                        } else {
                            singlePageCanvas(viewportSize: proxy.size)
                        }
                    }
                    .onChange(of: currentPageIndex) { _, newIndex in
                        if layoutMode == .verticalScroll,
                           newIndex >= 0,
                           newIndex < artwork.pages.count {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                scrollProxy.scrollTo(artwork.pages[newIndex].id, anchor: .top)
                            }
                        }
                    }
                }
            }
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        gestureMagnification = value.magnification
                    }
                    .onEnded { value in
                        zoomScale = min(max(zoomScale * value.magnification, 0.5), 4.0)
                        gestureMagnification = 1.0
                    }
            )

            // Floating Liquid Glass viewer controls HUD
            floatingControlHUD
                .padding(.bottom, 18)
                .opacity(isFullScreenPresentation ? (isHUDHovered ? 1.0 : 0.72) : 1.0)
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isHUDHovered = hovering
                    }
                }
        }
        .overlay(alignment: .topLeading) {
            if isFullScreenPresentation {
                fullScreenHeaderOverlay
                    .padding(16)
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    .background(Color.accentColor.opacity(0.06))
                    .padding(10)
                    .overlay {
                        Text("ドロップしてこの作品にページを追加")
                            .font(.headline)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .glassEffect(.regular, in: Capsule())
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDropToAppendPages(providers: providers)
        }
    }

    private func verticalScrollCanvas(viewportSize: CGSize) -> some View {
        let baseWidth = max(240, viewportSize.width - (isFullScreenPresentation ? 64 : 48))
        let targetWidth = baseWidth * effectiveZoom

        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: 16) {
                ForEach(Array(artwork.pages.enumerated()), id: \.element.id) { index, page in
                    VStack(spacing: 6) {
                        AsyncFullPageImage(
                            url: store.fileURL(for: page),
                            pixelWidth: page.pixelWidth,
                            pixelHeight: page.pixelHeight
                        )
                        .frame(width: min(targetWidth, fittedWidth(for: page, maxWidth: targetWidth, maxHeight: viewportSize.height * 1.6 * effectiveZoom)))
                        .clipShape(RoundedRectangle(cornerRadius: isFullScreenPresentation ? 4 : 8))
                        .shadow(color: .black.opacity(isFullScreenPresentation ? 0.35 : 0.10), radius: 8, y: 2)

                        if artwork.pages.count > 1 {
                            Text("\(index + 1) / \(artwork.pages.count)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(isFullScreenPresentation ? Color.white.opacity(0.6) : Color.secondary)
                        }
                    }
                    .id(page.id)
                    .onAppear {
                        // Keep page indicator loosely synchronized while scrolling
                        if effectiveZoom <= 1.05 {
                            currentPageIndex = index
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, isFullScreenPresentation ? 54 : 20)
            .padding(.bottom, 86)
            .frame(minWidth: viewportSize.width, minHeight: viewportSize.height)
        }
    }

    private func singlePageCanvas(viewportSize: CGSize) -> some View {
        let safeIndex = min(max(0, currentPageIndex), max(0, artwork.pages.count - 1))
        let page = artwork.pages[safeIndex]
        let maxW = max(240, viewportSize.width - 48) * effectiveZoom
        let maxH = max(240, viewportSize.height - 96) * effectiveZoom

        return ScrollView([.horizontal, .vertical]) {
            VStack {
                AsyncFullPageImage(
                    url: store.fileURL(for: page),
                    pixelWidth: page.pixelWidth,
                    pixelHeight: page.pixelHeight
                )
                .frame(
                    width: fittedSize(for: page, maxWidth: maxW, maxHeight: maxH).width,
                    height: fittedSize(for: page, maxWidth: maxW, maxHeight: maxH).height
                )
                .clipShape(RoundedRectangle(cornerRadius: isFullScreenPresentation ? 4 : 8))
                .shadow(color: .black.opacity(isFullScreenPresentation ? 0.35 : 0.12), radius: 10, y: 3)
            }
            .padding(24)
            .padding(.bottom, 64)
            .frame(minWidth: viewportSize.width, minHeight: viewportSize.height)
        }
    }

    private var fullScreenHeaderOverlay: some View {
        HStack(spacing: 10) {
            Button {
                exitFullScreen()
            } label: {
                Label("二ペインに戻る", systemImage: "arrow.down.right.and.arrow.up.left")
            }
            .buttonStyle(.glass)
            .controlSize(.small)

            VStack(alignment: .leading, spacing: 1) {
                Text(artwork.displayTitle)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                HStack(spacing: 6) {
                    Text(artwork.displayArtist)
                    if artwork.workKind == .derivative, !artwork.sourceSeries.isEmpty {
                        Text("・")
                        Text(artwork.sourceSeries)
                    }
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: Capsule())

            Spacer()
        }
    }

    private var floatingControlHUD: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 8) {
                if !isFullScreenPresentation {
                    Button {
                        store.selectedArtworkID = nil
                    } label: {
                        Image(systemName: "chevron.left")
                        Text("一覧")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                // Layout Switch
                Picker("表示形式", selection: $layoutMode) {
                    Image(systemName: "arrow.up.arrow.down.square")
                        .tag(ViewerLayoutMode.verticalScroll)
                        .help("連続スクロール表示")
                    Image(systemName: "rectangle")
                        .tag(ViewerLayoutMode.singlePage)
                        .help("1ページ表示")
                }
                .pickerStyle(.segmented)
                .frame(width: 76)
                .labelsHidden()

                // Page Navigation
                if artwork.pages.count > 1 {
                    HStack(spacing: 4) {
                        Button {
                            currentPageIndex = max(0, currentPageIndex - 1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(currentPageIndex <= 0)

                        Text("\(currentPageIndex + 1) / \(artwork.pages.count)")
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .frame(minWidth: 44)

                        Button {
                            currentPageIndex = min(artwork.pages.count - 1, currentPageIndex + 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(currentPageIndex >= artwork.pages.count - 1)
                    }
                }

                // Zoom Controls
                HStack(spacing: 4) {
                    Button {
                        zoomScale = max(0.5, zoomScale - 0.25)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button {
                        zoomScale = 1.0
                    } label: {
                        Text("\(Int((effectiveZoom * 100).rounded()))%")
                            .font(.caption)
                            .monospacedDigit()
                            .frame(minWidth: 40)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button {
                        zoomScale = min(4.0, zoomScale + 0.25)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                // Two-pane / Fullscreen toggles
                if !isFullScreenPresentation {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isInspectorVisible.toggle()
                        }
                    } label: {
                        Image(systemName: "sidebar.right")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .help(isInspectorVisible ? "情報ペインを隠す" : "情報ペインを表示")
                }

                Button {
                    toggleFullScreen()
                } label: {
                    Image(systemName: isFullScreenPresentation
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .help(isFullScreenPresentation ? "全画面表示を終了" : "全画面表示")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
    }

    // MARK: - Right Inspector Pane (Two-Pane Info View)

    private var inspectorPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                inspectorHeaderSection
                Divider()
                metadataSection
                Divider()
                tagsSection
                Divider()
                sourceLinksSection
                Divider()
                pagesSection
                Divider()
                aiAnalysisSection
                Divider()
                noteSection
            }
            .padding(16)
        }
    }

    private var inspectorHeaderSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("作品情報")
                    .font(.headline)
                Spacer()
                Button {
                    store.toggleFavorite(artworkID: artwork.id)
                } label: {
                    Image(systemName: artwork.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(artwork.isFavorite ? .yellow : .secondary)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("お気に入り")

                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("作品を削除")
            }

            // Summary Pill Bar for immediate glanceability
            HStack(spacing: 6) {
                Text(artwork.workKind.displayName)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        artwork.workKind == .derivative
                        ? Color.accentColor.opacity(0.16)
                        : Color.secondary.opacity(0.14),
                        in: Capsule()
                    )

                if artwork.workKind == .derivative, !artwork.sourceSeries.isEmpty {
                    Button {
                        store.selectedFilter = .series(artwork.sourceSeries)
                        store.selectedArtworkID = nil
                    } label: {
                        Label(artwork.sourceSeries, systemImage: "books.vertical")
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("タイトル")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("タイトル", text: binding(for: \.title), prompt: Text("無題"))
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("作者")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !artwork.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("作者で絞り込む") {
                            store.selectedFilter = .artist(artwork.artist)
                            store.selectedArtworkID = nil
                        }
                        .font(.caption2)
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                    }
                }
                TextField("作者", text: binding(for: \.artist), prompt: Text("作者名"))
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("作品区分")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("作品区分", selection: binding(for: \.workKind)) {
                    ForEach(WorkKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if artwork.workKind == .derivative {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("元作品")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !artwork.sourceSeries.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("元作品で絞り込む") {
                                store.selectedFilter = .series(artwork.sourceSeries)
                                store.selectedArtworkID = nil
                            }
                            .font(.caption2)
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                    TextField("元作品", text: binding(for: \.sourceSeries), prompt: Text("元の作品・シリーズ名"))
                        .textFieldStyle(.roundedBorder)

                    if !store.allSeries.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(store.allSeries.prefix(6), id: \.name) { item in
                                    if item.name != artwork.sourceSeries {
                                        Button(item.name) {
                                            var copy = artwork
                                            copy.sourceSeries = item.name
                                            store.updateArtwork(copy)
                                        }
                                        .buttonStyle(.glass)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("タグ")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !artwork.tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(artwork.tags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Button {
                                store.selectedFilter = .tag(tag)
                                store.selectedArtworkID = nil
                            } label: {
                                Text(tag)
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.removeTag(tag, from: artwork.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                    }
                }
            }

            HStack(spacing: 6) {
                TextField("タグを追加", text: $newTagText, prompt: Text("タグ名を入力"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commitNewTag)
                Button("追加") {
                    commitNewTag()
                }
                .controlSize(.small)
                .disabled(newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            let suggestedTags = store.allTags.map(\.name).filter { !artwork.tags.contains($0) }.prefix(8)
            if !suggestedTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(suggestedTags), id: \.self) { tag in
                            Button("+ \(tag)") {
                                store.addTag(tag, to: artwork.id)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }

    private var sourceLinksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("元リンク（pixiv / X など）")
                .font(.caption)
                .foregroundStyle(.secondary)

            if artwork.sourceLinks.isEmpty {
                Text("リンクは登録されていません")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 6) {
                    ForEach(artwork.sourceLinks) { link in
                        HStack(spacing: 6) {
                            Button {
                                if let url = link.url {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.caption)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(link.platformName)
                                            .font(.caption.weight(.medium))
                                        Text(link.urlString)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)

                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(link.urlString, forType: .string)
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("URLをコピー")

                            Button {
                                store.removeSourceLink(linkID: link.id, from: artwork.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("リンクを削除")
                        }
                    }
                }
            }

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    TextField("URL", text: $newLinkURL, prompt: Text("https://www.pixiv.net/artworks/..."))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commitNewLink)
                    Button("貼付") {
                        if let pasted = NSPasteboard.general.string(forType: .string) {
                            newLinkURL = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 6) {
                    TextField("表示名（任意）", text: $newLinkLabel, prompt: Text("空欄時は自動判定"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commitNewLink)
                    Button("リンク追加") {
                        commitNewLink()
                    }
                    .controlSize(.small)
                    .disabled(newLinkURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var pagesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ページ (\(artwork.pages.count) 枚)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    addPagesViaPanel()
                } label: {
                    Label("ページを追加", systemImage: "plus")
                        .font(.caption)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }

            VStack(spacing: 6) {
                ForEach(Array(artwork.pages.enumerated()), id: \.element.id) { index, page in
                    HStack(spacing: 8) {
                        AsyncArtworkThumbnail(
                            url: store.fileURL(for: page),
                            maxPixelSize: 160,
                            contentMode: .fill
                        )
                        .frame(width: 42, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text("\(index + 1)ページ目")
                                    .font(.caption.weight(index == currentPageIndex ? .semibold : .regular))
                                if index == 0 {
                                    Text("表紙")
                                        .font(.caption2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                                }
                            }
                            if page.pixelWidth > 0 && page.pixelHeight > 0 {
                                Text("\(page.pixelWidth) x \(page.pixelHeight)")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        HStack(spacing: 4) {
                            Button {
                                store.movePage(artworkID: artwork.id, from: index, to: index - 1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .disabled(index == 0)

                            Button {
                                store.movePage(artworkID: artwork.id, from: index, to: index + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .disabled(index == artwork.pages.count - 1)

                            if artwork.pages.count > 1 {
                                Button {
                                    store.removePage(artworkID: artwork.id, pageID: page.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption2)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(index == currentPageIndex ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        currentPageIndex = index
                    }
                }
            }
        }
    }

    private var aiAnalysisSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AI画像解析・類似検索")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("似たイラストを探す") {
                    store.findSimilarArtworks(to: artwork.id)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .disabled(artwork.visualAnalysis?.featurePrintData == nil)
            }

            if let analysis = artwork.visualAnalysis {
                if !analysis.colorTags.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(analysis.colorTags, id: \.self) { colorTag in
                            Text(colorTag)
                                .font(.caption2)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                }

                if !analysis.labels.isEmpty {
                    Text("検出キーワード: " + analysis.labels.prefix(6).joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            } else {
                Text("解析インデックスを作成中です...")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("メモ")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("メモ", text: binding(for: \.note), prompt: Text("感想や出典メモなどを入力"), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
        }
    }

    // MARK: - Helpers

    private func binding<Value>(for keyPath: WritableKeyPath<Artwork, Value>) -> Binding<Value> {
        Binding(
            get: {
                store.artwork(withID: artwork.id)?[keyPath: keyPath] ?? artwork[keyPath: keyPath]
            },
            set: { newValue in
                guard var current = store.artwork(withID: artwork.id) else { return }
                current[keyPath: keyPath] = newValue
                store.updateArtwork(current)
            }
        )
    }

    private func commitNewTag() {
        let parts = newTagText
            .split(whereSeparator: { $0 == "," || $0 == "、" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        for part in parts where !part.isEmpty {
            store.addTag(part, to: artwork.id)
        }
        newTagText = ""
    }

    private func commitNewLink() {
        let cleaned = newLinkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let label = newLinkLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        store.addSourceLink(
            SourceLink(urlString: cleaned, label: label.isEmpty ? nil : label),
            to: artwork.id
        )
        newLinkURL = ""
        newLinkLabel = ""
    }

    private func addPagesViaPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = "追加"
        if panel.runModal() == .OK {
            try? store.appendPages(from: panel.urls, to: artwork.id)
        }
    }

    private func handleDropToAppendPages(providers: [NSItemProvider]) -> Bool {
        DropURLHelper.loadFileURLs(from: providers) { urls in
            Task { @MainActor in
                let expanded = store.expandImageURLs(from: urls)
                if !expanded.isEmpty {
                    try? store.appendPages(from: expanded, to: artwork.id)
                }
            }
        }
    }

    private func toggleFullScreen() {
        if isFullScreenPresentation {
            exitFullScreen()
        } else {
            withAnimation(.easeInOut(duration: 0.2)) {
                isFullScreenPresentation = true
            }
            if let window = NSApp.keyWindow, !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            }
        }
    }

    private func exitFullScreen() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isFullScreenPresentation = false
        }
        if let window = NSApp.keyWindow, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
    }

    private func fittedWidth(for page: ArtworkPage, maxWidth: CGFloat, maxHeight: CGFloat) -> CGFloat {
        guard page.pixelWidth > 0, page.pixelHeight > 0 else { return maxWidth }
        let ratio = CGFloat(page.pixelWidth) / CGFloat(page.pixelHeight)
        return min(maxWidth, maxHeight * ratio)
    }

    private func fittedSize(for page: ArtworkPage, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard page.pixelWidth > 0, page.pixelHeight > 0 else {
            return CGSize(width: maxWidth, height: maxHeight)
        }
        let w = CGFloat(page.pixelWidth)
        let h = CGFloat(page.pixelHeight)
        let scale = min(maxWidth / w, maxHeight / h)
        return CGSize(width: w * scale, height: h * scale)
    }
}
