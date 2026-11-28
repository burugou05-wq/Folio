import AppKit
import FolioCore
import SwiftUI

@main
struct FolioApp: App {
    @State private var store = LibraryStore()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup {
            MainContentView(store: store)
                .frame(minWidth: 880, minHeight: 580)
        }
        .windowStyle(.automatic)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("作品を追加...") {
                    store.presentImportPanel()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("Xのリンクから追加...") {
                    store.presentXLinkImport()
                }
                .keyboardShortcut("l", modifiers: [.command])
            }
            CommandGroup(after: .sidebar) {
                Button("AI検索インデックスを再構築") {
                    store.reindexAllArtworks()
                }
            }
        }
    }
}
