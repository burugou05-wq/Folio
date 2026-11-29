import SwiftUI

public struct SidebarView: View {
    @Bindable var store: LibraryStore

    @AppStorage("Folio.Sidebar.LibraryExpanded") private var isLibraryExpanded = true
    @AppStorage("Folio.Sidebar.KindExpanded") private var isKindExpanded = true
    @AppStorage("Folio.Sidebar.SeriesExpanded") private var isSeriesExpanded = true
    @AppStorage("Folio.Sidebar.CharactersExpanded") private var isCharactersExpanded = true
    @AppStorage("Folio.Sidebar.ArtistsExpanded") private var isArtistsExpanded = true
    @AppStorage("Folio.Sidebar.TagsExpanded") private var isTagsExpanded = true

    public init(store: LibraryStore) {
        self.store = store
    }

    private var selectionBinding: Binding<SidebarFilter?> {
        Binding(
            get: { store.selectedFilter },
            set: { newValue in
                if let newValue {
                    store.navigateToFilter(newValue)
                }
            }
        )
    }

    public var body: some View {
        List(selection: selectionBinding) {
            Section("ライブラリ", isExpanded: $isLibraryExpanded) {
                sidebarRow(title: "すべての作品", systemImage: "square.grid.2x2", count: store.artworks.count)
                    .tag(SidebarFilter.all)

                sidebarRow(title: "お気に入り", systemImage: "star", count: store.favoritesCount)
                    .tag(SidebarFilter.favorites)

                sidebarRow(title: "複数ページ作品", systemImage: "square.stack", count: store.multiPageCount)
                    .tag(SidebarFilter.multiPage)
            }

            Section("区分", isExpanded: $isKindExpanded) {
                sidebarRow(title: "オリジナル", systemImage: "pencil.and.outline", count: store.originalCount)
                    .tag(SidebarFilter.original)

                sidebarRow(title: "二次創作", systemImage: "book.closed", count: store.derivativeCount)
                    .tag(SidebarFilter.derivative)
            }

            if !store.allSeries.isEmpty {
                Section("元作品", isExpanded: $isSeriesExpanded) {
                    ForEach(store.allSeries, id: \.name) { item in
                        sidebarRow(title: item.name, systemImage: "books.vertical", count: item.count)
                            .tag(SidebarFilter.series(item.name))
                    }
                }
            }

            if !store.allCharacters.isEmpty {
                Section("キャラクター", isExpanded: $isCharactersExpanded) {
                    ForEach(store.allCharacters, id: \.name) { item in
                        sidebarRow(title: item.name, systemImage: "person.crop.square", count: item.count)
                            .tag(SidebarFilter.character(item.name))
                    }
                }
            }

            if !store.allArtists.isEmpty {
                Section("作者", isExpanded: $isArtistsExpanded) {
                    ForEach(store.allArtists, id: \.name) { item in
                        sidebarRow(title: item.name, systemImage: "person", count: item.count)
                            .tag(SidebarFilter.artist(item.name))
                    }
                }
            }

            if !store.allTags.isEmpty {
                Section("タグ", isExpanded: $isTagsExpanded) {
                    ForEach(store.allTags, id: \.name) { item in
                        sidebarRow(title: item.name, systemImage: "tag", count: item.count)
                            .tag(SidebarFilter.tag(item.name))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 4) {
                    Button {
                        store.presentSyncSettings()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: store.authService.isSignedIn ? "checkmark.icloud" : "externaldrive.badge.icloud")
                                .foregroundStyle(store.authService.isSignedIn ? .green : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Google Drive 同期")
                                    .font(.caption.weight(.medium))
                                Text(store.authService.signedInEmail ?? (store.authService.isSignedIn ? "連携中" : "未連携・クリックで設定"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.presentHelp()
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Folio ヘルプ・ショートカット (Cmd+?)")
                }
            }
            .background(.bar)
        }
    }

    private func sidebarRow(title: String, systemImage: String, count: Int) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}
