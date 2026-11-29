import AppKit
import SwiftUI

public struct MainContentView: View {
    @Bindable var store: LibraryStore
    @Bindable var updater: AppUpdater
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var previousColumnVisibility: NavigationSplitViewVisibility = .all

    public init(store: LibraryStore, updater: AppUpdater) {
        self.store = store
        self.updater = updater
    }

    public var body: some View {
        Group {
            if store.isFullScreenPresentation, let artwork = store.selectedArtwork {
                ArtworkDetailView(
                    store: store,
                    artwork: artwork,
                    session: store.viewerSession,
                    isFullScreenPresentation: $store.isFullScreenPresentation
                )
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    SidebarView(store: store)
                        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
                } detail: {
                    ZStack {
                        GalleryGridView(store: store)
                            .opacity(store.selectedArtwork == nil ? 1 : 0)
                            .allowsHitTesting(store.selectedArtwork == nil)
                            .accessibilityHidden(store.selectedArtwork != nil)

                        if let artwork = store.selectedArtwork {
                            ArtworkDetailView(
                                store: store,
                                artwork: artwork,
                                session: store.viewerSession,
                                isFullScreenPresentation: $store.isFullScreenPresentation
                            )
                        }
                    }
                    .navigationTitle(navigationTitle)
                    .navigationSubtitle(navigationSubtitle)
                }
                .searchable(
                    text: $store.searchText,
                    placement: .toolbar,
                    prompt: store.searchMode == .ai
                        ? "AI検索（例: 夜空、青い髪、猫、モノクロ、落ち着き）"
                        : "タイトル・作者・元作品・タグ・URLで検索"
                )
                .toolbar {
                    toolbarContent
                }
            }
        }
        .onChange(of: store.selectedArtworkID) { _, newID in
            if newID == nil && store.isFullScreenPresentation {
                store.isFullScreenPresentation = false
            }
            store.viewerSession.resetForNewArtwork()
        }
        .onChange(of: store.isFullScreenPresentation) { _, isFull in
            if isFull {
                previousColumnVisibility = columnVisibility
                columnVisibility = .detailOnly
            } else {
                columnVisibility = previousColumnVisibility
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in
            if store.isFullScreenPresentation {
                store.isFullScreenPresentation = false
            }
        }
        .sheet(
            isPresented: $store.isImportSheetPresented,
            onDismiss: {
                store.clearPendingImport()
            }
        ) {
            ImportArtworkSheet(store: store)
        }
        .sheet(
            isPresented: $store.isXLinkSheetPresented,
            onDismiss: {
                store.presentQueuedImportIfNeeded()
            }
        ) {
            XLinkImportSheet(store: store)
        }
        .sheet(isPresented: $updater.isUpdateSheetPresented) {
            UpdateSheet(updater: updater)
        }
        .sheet(isPresented: $store.isSyncSheetPresented) {
            GoogleSyncSheet(store: store)
        }
        .sheet(isPresented: $store.isHelpSheetPresented) {
            HelpSheet(store: store, updater: updater)
        }
        .task {
            updater.performLaunchCheckIfNeeded()
            store.performLaunchSyncIfNeeded()
        }
        .alert(
            "エラー",
            isPresented: Binding(
                get: { store.lastErrorMessage != nil },
                set: { if !$0 { store.lastErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                store.lastErrorMessage = nil
            }
        } message: {
            Text(store.lastErrorMessage ?? "")
        }
    }

    private var navigationTitle: String {
        if let artwork = store.selectedArtwork {
            return artwork.displayTitle
        }
        switch store.selectedFilter {
        case .all: return "すべての作品"
        case .favorites: return "お気に入り"
        case .original: return "オリジナル"
        case .derivative: return "二次創作"
        case .multiPage: return "複数ページ作品"
        case .tag(let name): return "タグ: \(name)"
        case .character(let name): return "キャラクター: \(name)"
        case .artist(let name): return "作者: \(name)"
        case .series(let name): return "元作品: \(name)"
        }
    }

    private var navigationSubtitle: String {
        if let artwork = store.selectedArtwork {
            if artwork.workKind == .derivative, !artwork.sourceSeries.isEmpty {
                return "\(artwork.displayArtist) / \(artwork.sourceSeries)"
            }
            return artwork.displayArtist
        }
        return ""
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                store.goBack()
            } label: {
                Label("戻る", systemImage: "arrow.left")
            }
            .disabled(!store.canGoBack)
            .help("前の画面に戻る (Cmd+[)")

            Button {
                store.goForward()
            } label: {
                Label("進む", systemImage: "arrow.right")
            }
            .disabled(!store.canGoForward)
            .help("次の画面に進む (Cmd+])")
        }

        ToolbarItemGroup(placement: .automatic) {
            if store.selectedArtwork == nil {
                Picker("検索モード", selection: $store.searchMode) {
                    ForEach(SearchMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 156)
                .help("通常の文字検索と軽量AI検索を切り替えます")

                Menu {
                    Picker("並び順", selection: $store.sortOrder) {
                        ForEach(SortOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                    Divider()
                    Button("AI検索インデックスを再構築") {
                        store.reindexAllArtworks()
                    }
                    Button("Google Drive 同期設定...") {
                        store.presentSyncSettings()
                    }
                    Button("アップデートを確認...") {
                        Task {
                            await updater.checkForUpdates(userInitiated: true)
                        }
                    }
                    Divider()
                    Button("ヘルプ・ショートカット...") {
                        store.presentHelp()
                    }
                } label: {
                    Label("表示設定", systemImage: "arrow.up.arrow.down")
                }
                .help("並び替え・同期設定・インデックス・アップデート")
            }

            Button {
                if store.authService.isSignedIn {
                    Task {
                        await store.syncWithGoogleDrive(userInitiated: true)
                    }
                } else {
                    store.presentSyncSettings()
                }
            } label: {
                if store.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                        .help("Google Drive と同期中...")
                } else {
                    Label(
                        store.authService.isSignedIn ? "同期" : "Google Drive 同期",
                        systemImage: store.authService.isSignedIn ? "arrow.triangle.2.circlepath" : "externaldrive.badge.icloud"
                    )
                }
            }
            .disabled(store.isSyncing)
            .help(syncButtonHelpText)

            Button {
                if updater.availableRelease != nil {
                    updater.isUpdateSheetPresented = true
                } else {
                    Task {
                        await updater.checkForUpdates(userInitiated: true)
                    }
                }
            } label: {
                if let release = updater.availableRelease {
                    Label("v\(release.version) が利用可能", systemImage: "arrow.down.circle.fill")
                } else {
                    Label("アップデート確認", systemImage: "arrow.down.circle")
                }
            }
            .help(updater.availableRelease != nil ? "新しいバージョンの詳細を表示" : "GitHub Releases でアップデートを確認")

            Button {
                store.presentXLinkImport()
            } label: {
                Label("Webリンクから追加", systemImage: "link.badge.plus")
            }
            .help("X / pixiv のリンクから追加 (Cmd+L)")

            Button {
                store.presentImportPanel()
            } label: {
                Label("作品を追加", systemImage: "plus")
            }
            .help("画像を追加 (Cmd+N)")
        }
    }

    private var syncButtonHelpText: String {
        guard store.authService.isSignedIn else {
            return "Google Drive 同期を設定する"
        }
        if let lastSyncedAt = store.lastSyncedAt {
            return "Google Drive と同期 (最終同期: \(lastSyncedAt.formatted(date: .omitted, time: .shortened)))"
        }
        return "Google Drive と同期 (Cmd+Shift+S)"
    }
}
