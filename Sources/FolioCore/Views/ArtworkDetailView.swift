import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class ViewerSessionState {
    private static let layoutDefaultsKey = "Folio.Viewer.LayoutMode"

    public var layoutMode: ViewerLayoutMode {
        didSet {
            UserDefaults.standard.set(layoutMode.rawValue, forKey: Self.layoutDefaultsKey)
            if layoutMode == .verticalScroll {
                scrollTargetIndex = currentPageIndex
                scrollRequestNonce &+= 1
            }
        }
    }
    public var currentPageIndex: Int = 0
    public var zoomScale: CGFloat = 1.0
    public var isInspectorVisible: Bool = true
    public var scrollRequestNonce: Int = 0
    public var scrollTargetIndex: Int?

    public init() {
        if let raw = UserDefaults.standard.string(forKey: Self.layoutDefaultsKey),
           let saved = ViewerLayoutMode(rawValue: raw) {
            self.layoutMode = saved
        } else {
            self.layoutMode = .singlePage
        }
    }

    public func resetForNewArtwork() {
        currentPageIndex = 0
        zoomScale = 1.0
        scrollTargetIndex = nil
        if layoutMode == .verticalScroll {
            scrollTargetIndex = 0
            scrollRequestNonce &+= 1
        }
    }

    public func jumpToPage(_ index: Int) {
        currentPageIndex = index
        if layoutMode == .singlePage {
            zoomScale = 1.0
        } else {
            scrollTargetIndex = index
            scrollRequestNonce &+= 1
        }
    }

    public func zoomIn() {
        zoomScale = min(ViewerGestureHelper.maxZoomScale, zoomScale + 0.25)
    }

    public func zoomOut() {
        zoomScale = max(ViewerGestureHelper.minZoomScale, zoomScale - 0.25)
    }

    public func resetZoom() {
        zoomScale = 1.0
    }

    public func toggleDoubleClickZoom() {
        zoomScale = zoomScale > 1.15 ? 1.0 : 2.0
    }
}

public struct ArtworkDetailView: View {
    @Bindable var store: LibraryStore
    let artwork: Artwork
    @Bindable var session: ViewerSessionState
    @Binding var isFullScreenPresentation: Bool

    @State private var gestureMagnification: CGFloat = 1.0
    @State private var isHUDHovered: Bool = false
    @State private var isDropTargeted: Bool = false

    @State private var isArtistQueryActive: Bool = false
    @State private var isSeriesQueryActive: Bool = false
    @State private var newLinkURL: String = ""
    @State private var newLinkLabel: String = ""
    @State private var showDeleteConfirmation: Bool = false

    public init(
        store: LibraryStore,
        artwork: Artwork,
        session: ViewerSessionState,
        isFullScreenPresentation: Binding<Bool>
    ) {
        self.store = store
        self.artwork = artwork
        self.session = session
        self._isFullScreenPresentation = isFullScreenPresentation
    }

    private var effectiveZoom: CGFloat {
        min(max(session.zoomScale * gestureMagnification, 0.5), 4.0)
    }

    private var showTwoPane: Bool {
        !isFullScreenPresentation && session.isInspectorVisible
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
            isArtistQueryActive = false
            isSeriesQueryActive = false
        }
        .onChange(of: artwork.pages.count) { _, newCount in
            if session.currentPageIndex >= newCount {
                session.currentPageIndex = max(0, newCount - 1)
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
            if session.layoutMode == .singlePage && session.currentPageIndex > 0 {
                session.jumpToPage(session.currentPageIndex - 1)
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.rightArrow) {
            if session.layoutMode == .singlePage && session.currentPageIndex < artwork.pages.count - 1 {
                session.jumpToPage(session.currentPageIndex + 1)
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
                        } else if session.layoutMode == .verticalScroll {
                            verticalScrollCanvas(viewportSize: proxy.size)
                        } else {
                            singlePageCanvas(viewportSize: proxy.size)
                        }
                    }
                    .onChange(of: session.scrollRequestNonce) { _, _ in
                        if session.layoutMode == .verticalScroll,
                           let idx = session.scrollTargetIndex,
                           idx >= 0,
                           idx < artwork.pages.count {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                scrollProxy.scrollTo(artwork.pages[idx].id, anchor: .top)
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
                        session.zoomScale = min(max(session.zoomScale * value.magnification, ViewerGestureHelper.minZoomScale), ViewerGestureHelper.maxZoomScale)
                        gestureMagnification = 1.0
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    session.toggleDoubleClickZoom()
                }
            }
            .overlay {
                if session.layoutMode == .singlePage && artwork.pages.count > 1 {
                    singlePageSideButtons
                }
            }

            // Floating Liquid Glass viewer controls HUD
            VStack(spacing: 8) {
                if session.layoutMode == .singlePage && artwork.pages.count >= 2 && artwork.pages.count <= 12 {
                    HStack(spacing: 6) {
                        ForEach(0..<artwork.pages.count, id: \.self) { idx in
                            let isActive = idx == session.currentPageIndex
                            Button {
                                session.jumpToPage(idx)
                            } label: {
                                Circle()
                                    .fill(isActive ? Color.accentColor : Color.secondary.opacity(0.45))
                                    .frame(width: isActive ? 8 : 6, height: isActive ? 8 : 6)
                            }
                            .buttonStyle(.plain)
                            .help("\(idx + 1)ページ目へ")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular, in: Capsule())
                }

                floatingControlHUD
            }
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
                        .frame(width: verticalPageWidth(for: page, targetWidth: targetWidth))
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
                        // Passive indicator sync while scrolling (does not trigger scrollTo)
                        if effectiveZoom <= 1.05 {
                            session.currentPageIndex = index
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, isFullScreenPresentation ? 54 : 20)
            .padding(.bottom, 86)
            .frame(minWidth: viewportSize.width, minHeight: viewportSize.height)
            .background(viewerInteractionBridge)
        }
    }

    private func singlePageCanvas(viewportSize: CGSize) -> some View {
        let safeIndex = min(max(0, session.currentPageIndex), max(0, artwork.pages.count - 1))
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
            .background(viewerInteractionBridge)
        }
    }

    private var viewerInteractionBridge: some View {
        ViewerInteractionBridge(
            isSinglePageMode: session.layoutMode == .singlePage,
            zoomScale: effectiveZoom,
            onWheelZoom: { delta in
                session.zoomScale = ViewerGestureHelper.computeWheelZoomScale(
                    currentScale: session.zoomScale,
                    wheelDelta: delta
                )
            },
            onTurnPage: { direction in
                let target = session.currentPageIndex + direction
                if target >= 0 && target < artwork.pages.count {
                    session.jumpToPage(target)
                }
            }
        )
        .frame(width: 0, height: 0)
    }

    private var singlePageSideButtons: some View {
        HStack {
            if session.currentPageIndex > 0 {
                Button {
                    session.jumpToPage(session.currentPageIndex - 1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline)
                        .frame(width: 30, height: 42)
                }
                .buttonStyle(.glass)
                .help("前のページ (←)")
            }

            Spacer()

            if session.currentPageIndex < artwork.pages.count - 1 {
                Button {
                    session.jumpToPage(session.currentPageIndex + 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.headline)
                        .frame(width: 30, height: 42)
                }
                .buttonStyle(.glass)
                .help("次のページ (→)")
            }
        }
        .padding(.horizontal, 14)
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
                        store.closeArtwork()
                    } label: {
                        Image(systemName: "chevron.left")
                        Text("一覧")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                // Layout Switch
                Picker("表示形式", selection: $session.layoutMode) {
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
                            session.jumpToPage(max(0, session.currentPageIndex - 1))
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(session.currentPageIndex <= 0)

                        Text("\(session.currentPageIndex + 1) / \(artwork.pages.count)")
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .frame(minWidth: 44)

                        Button {
                            session.jumpToPage(min(artwork.pages.count - 1, session.currentPageIndex + 1))
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(session.currentPageIndex >= artwork.pages.count - 1)
                    }
                }

                // Zoom Controls
                HStack(spacing: 4) {
                    Button {
                        session.zoomScale = max(0.5, session.zoomScale - 0.25)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button {
                        session.zoomScale = 1.0
                    } label: {
                        Text("\(Int((effectiveZoom * 100).rounded()))%")
                            .font(.caption)
                            .monospacedDigit()
                            .frame(minWidth: 40)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button {
                        session.zoomScale = min(4.0, session.zoomScale + 0.25)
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
                            session.isInspectorVisible.toggle()
                        }
                    } label: {
                        Image(systemName: "sidebar.right")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .help(session.isInspectorVisible ? "情報ペインを隠す" : "情報ペインを表示")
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
                charactersSection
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
                Text(artwork.mediaKind.displayName)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        artwork.mediaKind == .manga
                        ? Color.orange.opacity(0.16)
                        : Color.secondary.opacity(0.14),
                        in: Capsule()
                    )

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
                        store.navigateToFilter(.series(artwork.sourceSeries))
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
                            store.navigateToFilter(.artist(artwork.artist))
                        }
                        .font(.caption2)
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                    }
                }
                TextField("作者", text: binding(for: \.artist), prompt: Text("作者名"))
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: artwork.artist) { _, _ in
                        isArtistQueryActive = true
                    }

                SingleValueSuggestionsRow(
                    candidates: store.allArtists.map(\.name),
                    query: isArtistQueryActive ? artwork.artist : "",
                    currentValue: artwork.artist
                ) { selected in
                    var copy = artwork
                    copy.artist = selected
                    store.updateArtwork(copy)
                    isArtistQueryActive = false
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("種別")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("種別", selection: Binding(
                    get: { artwork.mediaKind },
                    set: { store.setMediaKind($0, for: artwork.id) }
                )) {
                    ForEach(ArtworkMediaKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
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
                                store.navigateToFilter(.series(artwork.sourceSeries))
                            }
                            .font(.caption2)
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                    TextField("元作品", text: binding(for: \.sourceSeries), prompt: Text("元の作品・シリーズ名"))
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: artwork.sourceSeries) { _, _ in
                            isSeriesQueryActive = true
                        }

                    SingleValueSuggestionsRow(
                        candidates: store.allSeries.map(\.name),
                        query: isSeriesQueryActive ? artwork.sourceSeries : "",
                        currentValue: artwork.sourceSeries
                    ) { selected in
                        var copy = artwork
                        copy.sourceSeries = selected
                        store.updateArtwork(copy)
                        isSeriesQueryActive = false
                    }
                }
            }
        }
    }

    private var charactersSection: some View {
        ChipTokenEditor(
            title: "キャラクター",
            placeholder: "キャラクター名を入力",
            items: artwork.characters,
            suggestions: store.allCharacters.map(\.name),
            onAdd: { store.addCharacter($0, to: artwork.id) },
            onRemove: { store.removeCharacter($0, from: artwork.id) },
            onSelect: { character in
                store.navigateToFilter(.character(character))
            }
        )
    }

    private var tagsSection: some View {
        ChipTokenEditor(
            title: "タグ",
            placeholder: "タグ名を入力",
            items: artwork.userVisibleTags,
            suggestions: store.allTags.map(\.name),
            onAdd: { store.addTag($0, to: artwork.id) },
            onRemove: { store.removeTag($0, from: artwork.id) },
            onSelect: { tag in
                store.navigateToFilter(.tag(tag))
            }
        )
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
                                    .font(.caption.weight(index == session.currentPageIndex ? .semibold : .regular))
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
                            .fill(index == session.currentPageIndex ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        session.jumpToPage(index)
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

    private func verticalPageWidth(for page: ArtworkPage, targetWidth: CGFloat) -> CGFloat {
        guard page.pixelWidth > 0, page.pixelHeight > 0 else { return targetWidth }
        let naturalScaled = max(CGFloat(page.pixelWidth) * effectiveZoom, 760 * effectiveZoom)
        return min(targetWidth, naturalScaled)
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
