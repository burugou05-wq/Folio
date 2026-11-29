import AppKit
import FolioCore
import SwiftUI

@main
struct FolioApp: App {
    @State private var store = LibraryStore()
    @State private var updater = AppUpdater()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup {
            MainContentView(store: store, updater: updater)
                .frame(minWidth: 880, minHeight: 580)
        }
        .windowStyle(.automatic)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(after: .appInfo) {
                Button("アップデートを確認...") {
                    Task {
                        await updater.checkForUpdates(userInitiated: true)
                    }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("作品を追加...") {
                    store.presentImportPanel()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("X / pixiv リンクから追加...") {
                    store.presentXLinkImport()
                }
                .keyboardShortcut("l", modifiers: [.command])
            }
            CommandGroup(after: .sidebar) {
                Button("Google Drive と同期") {
                    Task {
                        await store.syncWithGoogleDrive(userInitiated: true)
                    }
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(store.isSyncing)

                Button("Google Drive 同期設定...") {
                    store.presentSyncSettings()
                }

                Divider()

                Button("AI検索インデックスを再構築") {
                    store.reindexAllArtworks()
                }
            }
            CommandMenu("移動") {
                Button("戻る") {
                    store.goBack()
                }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(!store.canGoBack)

                Button("進む") {
                    store.goForward()
                }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(!store.canGoForward)

                Divider()

                Button("一覧に戻る") {
                    store.closeArtwork()
                }
                .disabled(store.selectedArtworkID == nil)
            }
            CommandMenu("表示") {
                Button("拡大") {
                    store.viewerSession.zoomIn()
                }
                .keyboardShortcut("=", modifiers: [.command])
                .disabled(store.selectedArtworkID == nil)

                Button("縮小") {
                    store.viewerSession.zoomOut()
                }
                .keyboardShortcut("-", modifiers: [.command])
                .disabled(store.selectedArtworkID == nil)

                Button("100% にリセット") {
                    store.viewerSession.resetZoom()
                }
                .keyboardShortcut("0", modifiers: [.command])
                .disabled(store.selectedArtworkID == nil)
            }
            CommandGroup(replacing: .help) {
                Button("Folio ヘルプ・ショートカット...") {
                    store.presentHelp()
                }
                .keyboardShortcut("?", modifiers: [.command])
            }
        }
    }
}
