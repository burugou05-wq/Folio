import AppKit
import Foundation
import Observation

public struct NavigationSnapshot: Equatable, Sendable {
    public var selectedFilter: SidebarFilter
    public var selectedMediaKindFilter: MediaKindFilter
    public var selectedArtworkID: UUID?
    public var similarityAnchorID: UUID?
    public var searchText: String
    public var searchMode: SearchMode
}

@MainActor
@Observable
public final class LibraryStore {
    public private(set) var artworks: [Artwork] = []
    public var selectedFilter: SidebarFilter = .all
    public var selectedMediaKindFilter: MediaKindFilter = .all
    public var searchText: String = ""
    public var searchMode: SearchMode = .text
    public var sortOrder: SortOrder = .newest
    public var selectedArtworkID: UUID?
    public var similarityAnchorID: UUID?

    private var backStack: [NavigationSnapshot] = []
    private var forwardStack: [NavigationSnapshot] = []

    public var canGoBack: Bool { !backStack.isEmpty }
    public var canGoForward: Bool { !forwardStack.isEmpty }

    public var pendingImportURLs: [URL] = []
    public var pendingImportTitle: String = ""
    public var pendingImportArtist: String = ""
    public var pendingImportWorkKind: WorkKind?
    public var pendingImportMediaKind: ArtworkMediaKind?
    public var pendingImportTags: [String] = []
    public var pendingImportSourceURL: String = ""
    public var pendingImportSourceLabel: String = ""
    public var pendingImportNote: String = ""
    public var pendingStagingDirectory: URL?
    public var isImportSheetPresented: Bool = false
    public var isXLinkSheetPresented: Bool = false
    public var isSyncSheetPresented: Bool = false
    public var isHelpSheetPresented: Bool = false
    public var isFullScreenPresentation: Bool = false
    public var savedGridOffsets: [String: CGFloat] = [:]
    public let viewerSession = ViewerSessionState()
    private var hasQueuedImportAfterXLinkDismiss: Bool = false
    public var isIndexingInBackground: Bool = false
    public private(set) var indexingCompleted: Int = 0
    public private(set) var indexingTotal: Int = 0
    public var lastErrorMessage: String?

    public let storage: LibraryStorage
    public let authService: GoogleAuthService
    public let pixivAuthService: PixivAuthService
    public private(set) var syncState: SyncState
    public private(set) var syncStatus: SyncStatus = .idle

    private let customDriveTransport: (any GoogleDriveTransport)?
    private let indexer = VisualIndexer()
    private let searchEngine = SemanticSearchEngine()
    private var indexingTask: Task<Void, Never>?
    private var autoSyncTask: Task<Void, Never>?
    private var hasPerformedLaunchSync: Bool = false

    public init(
        storage: LibraryStorage = LibraryStorage(),
        driveTransport: (any GoogleDriveTransport)? = nil
    ) {
        self.storage = storage
        self.customDriveTransport = driveTransport
        self.authService = GoogleAuthService(storage: storage)
        self.pixivAuthService = PixivAuthService(storage: storage)
        self.syncState = storage.loadSyncState()
        load()
    }

    public func load() {
        do {
            artworks = try storage.loadArtworks()
            scheduleMissingVisualAnalysis()
        } catch {
            lastErrorMessage = "ライブラリの読み込みに失敗しました: \(error.localizedDescription)"
        }
    }

    public func save(triggerAutoSync: Bool = true) {
        do {
            try storage.saveArtworks(artworks)
            if triggerAutoSync {
                scheduleAutoSyncIfNeeded()
            }
        } catch {
            lastErrorMessage = "ライブラリの保存に失敗しました: \(error.localizedDescription)"
        }
    }

    // MARK: - Google Drive Sync

    public var isSyncing: Bool {
        switch syncStatus {
        case .authenticating, .syncing:
            return true
        case .idle, .succeeded, .error:
            return false
        }
    }

    public var lastSyncedAt: Date? {
        syncState.lastSyncedAt
    }

    public var driveRootFolderURL: URL? {
        guard let rootFolderId = syncState.rootFolderId, !rootFolderId.isEmpty else {
            return nil
        }
        return URL(string: "https://drive.google.com/drive/folders/\(rootFolderId)")
    }

    public func presentSyncSettings() {
        isSyncSheetPresented = true
    }

    public func presentHelp() {
        isHelpSheetPresented = true
    }

    public func performLaunchSyncIfNeeded() {
        guard !hasPerformedLaunchSync else { return }
        hasPerformedLaunchSync = true
        guard authService.isSignedIn, authService.config.autoSyncEnabled else { return }
        Task {
            await syncWithGoogleDrive(userInitiated: false)
        }
    }

    public func signInToGoogleDrive() async {
        guard !isSyncing else { return }
        syncStatus = .authenticating
        do {
            try await authService.signIn()
            syncStatus = .idle
            await syncWithGoogleDrive(userInitiated: true)
        } catch {
            syncStatus = .error(SyncErrorFormatter.format(error))
        }
    }

    public func signOutFromGoogleDrive() {
        autoSyncTask?.cancel()
        authService.signOut()
        syncState = SyncState()
        try? storage.saveSyncState(syncState)
        syncStatus = .idle
    }

    public func syncWithGoogleDrive(userInitiated: Bool = true) async {
        guard !isSyncing else { return }

        if customDriveTransport == nil && !authService.isSignedIn {
            if userInitiated {
                isSyncSheetPresented = true
            }
            return
        }

        autoSyncTask?.cancel()
        syncStatus = .syncing("同期の準備をしています...")

        let transport: any GoogleDriveTransport
        if let customDriveTransport {
            transport = customDriveTransport
        } else {
            let auth = self.authService
            transport = GoogleDriveClient {
                try await auth.validAccessToken()
            }
        }

        let engine = LibrarySyncEngine(transport: transport)
        let snapshotArtworks = artworks
        let snapshotState = syncState

        do {
            let result = try await engine.sync(
                localArtworks: snapshotArtworks,
                syncState: snapshotState,
                storage: storage
            ) { [weak self] message in
                await MainActor.run {
                    self?.syncStatus = .syncing(message)
                }
            }

            // Preserve any local mutations made while network requests were in flight
            let snapshotByID = Dictionary(uniqueKeysWithValues: snapshotArtworks.map { ($0.id, $0) })
            var merged = result.artworks
            var mergedIDs = Set(merged.map(\.id))
            for currentArtwork in artworks {
                if let before = snapshotByID[currentArtwork.id] {
                    if currentArtwork.updatedAt > before.updatedAt,
                       let idx = merged.firstIndex(where: { $0.id == currentArtwork.id }),
                       currentArtwork.updatedAt >= merged[idx].updatedAt {
                        merged[idx] = currentArtwork
                    }
                } else if result.syncState.pendingDeletionDate(for: currentArtwork.id) == nil,
                          !mergedIDs.contains(currentArtwork.id) {
                    merged.insert(currentArtwork, at: 0)
                    mergedIDs.insert(currentArtwork.id)
                }
            }

            artworks = merged
            syncState = result.syncState

            if let selectedID = selectedArtworkID, !artworks.contains(where: { $0.id == selectedID }) {
                selectedArtworkID = nil
            }
            if let anchorID = similarityAnchorID, !artworks.contains(where: { $0.id == anchorID }) {
                similarityAnchorID = nil
            }
            let validIDs = Set(artworks.map(\.id))
            backStack.removeAll { snapshot in
                (snapshot.selectedArtworkID.map { !validIDs.contains($0) } ?? false) ||
                (snapshot.similarityAnchorID.map { !validIDs.contains($0) } ?? false)
            }
            forwardStack.removeAll { snapshot in
                (snapshot.selectedArtworkID.map { !validIDs.contains($0) } ?? false) ||
                (snapshot.similarityAnchorID.map { !validIDs.contains($0) } ?? false)
            }

            save(triggerAutoSync: false)
            try? storage.saveSyncState(syncState)
            syncStatus = .succeeded(result.summary)

            if !result.artworkIDsNeedingVisualIndex.isEmpty {
                scheduleMissingVisualAnalysis()
            }
        } catch {
            let formatted = SyncErrorFormatter.format(error)
            syncStatus = .error(formatted)
            if userInitiated && !isSyncSheetPresented {
                lastErrorMessage = "Google Drive 同期エラー: \(formatted)"
            }
        }
    }

    private func scheduleAutoSyncIfNeeded() {
        guard customDriveTransport != nil || (authService.isSignedIn && authService.config.autoSyncEnabled) else {
            return
        }
        autoSyncTask?.cancel()
        autoSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self else { return }
            await self.syncWithGoogleDrive(userInitiated: false)
        }
    }

    // MARK: - Derived Collections

    public var allTags: [(name: String, count: Int)] {
        countedStrings(from: artworks.map(\.userVisibleTags))
    }

    public var allCharacters: [(name: String, count: Int)] {
        countedStrings(from: artworks.map(\.characters))
    }

    private func countedStrings(from groups: [[String]]) -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for group in groups {
            for item in Set(group) where !item.isEmpty {
                counts[item, default: 0] += 1
            }
        }
        return counts
            .map { (name: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    public var allArtists: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for artwork in artworks {
            let name = artwork.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                counts[name, default: 0] += 1
            }
        }
        return counts
            .map { (name: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    public var allSeries: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for artwork in artworks where artwork.workKind == .derivative {
            let name = artwork.sourceSeries.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                counts[name, default: 0] += 1
            }
        }
        return counts
            .map { (name: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    public var filteredResults: [ArtworkSearchResult] {
        // If visual similarity mode is active, rank by visual similarity to anchor
        if let anchorID = similarityAnchorID,
           let anchor = artworks.first(where: { $0.id == anchorID }) {
            let similar = searchEngine.findVisuallySimilar(to: anchor, in: artworks)
                .filter { matchesMediaKind($0.artwork) }
            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return similar
            }
            let matchingIDs = Set(searchEngine.unifiedSearch(query: trimmed, in: similar.map(\.artwork)).map(\.id))
            return similar.filter { matchingIDs.contains($0.id) }
        }

        let base = artworks.filter { artwork in
            guard matchesMediaKind(artwork) else { return false }
            switch selectedFilter {
            case .all:
                return true
            case .favorites:
                return artwork.isFavorite
            case .original:
                return artwork.workKind == .original
            case .derivative:
                return artwork.workKind == .derivative
            case .multiPage:
                return artwork.pages.count > 1
            case .tag(let tag):
                return artwork.tags.contains(tag)
            case .character(let character):
                return artwork.characters.contains(character)
            case .artist(let artist):
                return artwork.artist == artist
            case .series(let series):
                return artwork.workKind == .derivative && artwork.sourceSeries == series
            }
        }

        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            return searchEngine.unifiedSearch(query: trimmedQuery, in: base)
        }

        let sorted = sortArtworks(base)
        return sorted.map { ArtworkSearchResult(artwork: $0, score: 1.0, matchReasons: []) }
    }

    private func matchesMediaKind(_ artwork: Artwork) -> Bool {
        switch selectedMediaKindFilter {
        case .all:
            return true
        case .illustration:
            return artwork.mediaKind == .illustration
        case .manga:
            return artwork.mediaKind == .manga
        }
    }

    public var similarityAnchorArtwork: Artwork? {
        guard let similarityAnchorID else { return nil }
        return artworks.first(where: { $0.id == similarityAnchorID })
    }

    public var selectedArtwork: Artwork? {
        guard let selectedArtworkID else { return nil }
        return artworks.first(where: { $0.id == selectedArtworkID })
    }

    public func fileURL(for page: ArtworkPage) -> URL {
        storage.fileURL(for: page)
    }

    // MARK: - Counts

    public var favoritesCount: Int { artworks.filter(\.isFavorite).count }
    public var originalCount: Int { artworks.filter { $0.workKind == .original }.count }
    public var derivativeCount: Int { artworks.filter { $0.workKind == .derivative }.count }
    public var multiPageCount: Int { artworks.filter { $0.pages.count > 1 }.count }

    // MARK: - Mutations

    public func artwork(withID id: UUID) -> Artwork? {
        artworks.first(where: { $0.id == id })
    }

    @discardableResult
    public func createArtwork(
        imageURLs: [URL],
        title: String,
        artist: String,
        workKind: WorkKind,
        mediaKind: ArtworkMediaKind = .illustration,
        sourceSeries: String,
        characters: [String] = [],
        tags: [String],
        sourceLinks: [SourceLink],
        note: String = ""
    ) throws -> Artwork {
        let validURLs = imageURLs.filter { LibraryStorage.isSupportedImageURL($0) }
        let artworkID = UUID()
        var pages: [ArtworkPage] = []
        for url in validURLs {
            let page = try storage.importImageFile(from: url, artworkID: artworkID)
            pages.append(page)
        }

        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = validURLs.first?.deletingPathExtension().lastPathComponent ?? "無題"

        let now = Date()
        var artwork = Artwork(
            id: artworkID,
            title: cleanedTitle.isEmpty ? fallbackTitle : cleanedTitle,
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            workKind: workKind,
            sourceSeries: workKind == .derivative ? sourceSeries.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            characters: normalizeStringList(characters),
            tags: normalizeStringList(tags.filter { !ArtworkMediaKind.reservedTagNames.contains($0) }),
            sourceLinks: sourceLinks.filter { !$0.urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
            pages: pages,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            isFavorite: false,
            createdAt: now,
            updatedAt: now
        )
        artwork.setMediaKind(mediaKind)

        artworks.insert(artwork, at: 0)
        save()
        indexArtworkInBackground(artworkID: artwork.id)
        return artwork
    }

    public func createIndividualArtworks(
        imageURLs: [URL],
        artist: String,
        workKind: WorkKind,
        mediaKind: ArtworkMediaKind = .illustration,
        sourceSeries: String,
        characters: [String] = [],
        tags: [String],
        sourceLinks: [SourceLink]
    ) throws -> [Artwork] {
        var created: [Artwork] = []
        for url in imageURLs where LibraryStorage.isSupportedImageURL(url) {
            let title = url.deletingPathExtension().lastPathComponent
            let item = try createArtwork(
                imageURLs: [url],
                title: title,
                artist: artist,
                workKind: workKind,
                mediaKind: mediaKind,
                sourceSeries: sourceSeries,
                characters: characters,
                tags: tags,
                sourceLinks: sourceLinks
            )
            created.append(item)
        }
        return created
    }

    public func setMediaKind(_ mediaKind: ArtworkMediaKind, for artworkID: UUID) {
        guard let index = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        artworks[index].setMediaKind(mediaKind)
        artworks[index].updatedAt = Date()
        save()
    }

    public func updateArtwork(_ updated: Artwork) {
        guard let index = artworks.firstIndex(where: { $0.id == updated.id }) else { return }
        var copy = updated
        copy.characters = normalizeStringList(copy.characters)
        copy.tags = normalizeStringList(copy.tags)
        if copy.workKind == .original {
            copy.sourceSeries = ""
        }
        copy.updatedAt = Date()
        artworks[index] = copy
        save()
    }

    public func toggleFavorite(artworkID: UUID) {
        guard let index = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        artworks[index].isFavorite.toggle()
        artworks[index].updatedAt = Date()
        save()
    }

    public func addTag(_ tag: String, to artworkID: UUID) {
        let cleaned = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned == ArtworkMediaKind.manga.tagName {
            setMediaKind(.manga, for: artworkID)
            return
        }
        if cleaned == ArtworkMediaKind.illustration.tagName {
            setMediaKind(.illustration, for: artworkID)
            return
        }
        appendString(cleaned, to: artworkID, keyPath: \.tags)
    }

    public func removeTag(_ tag: String, from artworkID: UUID) {
        removeString(tag, from: artworkID, keyPath: \.tags)
    }

    public func addCharacter(_ character: String, to artworkID: UUID) {
        appendString(character, to: artworkID, keyPath: \.characters)
    }

    public func removeCharacter(_ character: String, from artworkID: UUID) {
        removeString(character, from: artworkID, keyPath: \.characters)
    }

    private func appendString(_ value: String, to artworkID: UUID, keyPath: WritableKeyPath<Artwork, [String]>) {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let index = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        if !artworks[index][keyPath: keyPath].contains(cleaned) {
            artworks[index][keyPath: keyPath].append(cleaned)
            artworks[index].updatedAt = Date()
            save()
        }
    }

    private func removeString(_ value: String, from artworkID: UUID, keyPath: WritableKeyPath<Artwork, [String]>) {
        guard let index = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        artworks[index][keyPath: keyPath].removeAll { $0 == value }
        artworks[index].updatedAt = Date()
        save()
    }

    public func addSourceLink(_ link: SourceLink, to artworkID: UUID) {
        let trimmed = link.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        artworks[index].sourceLinks.append(link)
        artworks[index].updatedAt = Date()
        save()
    }

    public func removeSourceLink(linkID: UUID, from artworkID: UUID) {
        guard let index = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        artworks[index].sourceLinks.removeAll { $0.id == linkID }
        artworks[index].updatedAt = Date()
        save()
    }

    public func appendPages(from urls: [URL], to artworkID: UUID) throws {
        guard let index = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        let validURLs = urls.filter { LibraryStorage.isSupportedImageURL($0) }
        guard !validURLs.isEmpty else { return }

        let wasEmpty = artworks[index].pages.isEmpty
        for url in validURLs {
            let page = try storage.importImageFile(from: url, artworkID: artworkID)
            artworks[index].pages.append(page)
        }
        artworks[index].updatedAt = Date()
        save()

        if wasEmpty || artworks[index].visualAnalysis == nil {
            indexArtworkInBackground(artworkID: artworkID)
        }
    }

    public func movePage(artworkID: UUID, from sourceIndex: Int, to destinationIndex: Int) {
        guard let artworkIndex = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        var pages = artworks[artworkIndex].pages
        guard sourceIndex >= 0, sourceIndex < pages.count,
              destinationIndex >= 0, destinationIndex < pages.count,
              sourceIndex != destinationIndex else { return }

        let moved = pages.remove(at: sourceIndex)
        pages.insert(moved, at: destinationIndex)
        artworks[artworkIndex].pages = pages
        artworks[artworkIndex].updatedAt = Date()
        save()

        if sourceIndex == 0 || destinationIndex == 0 {
            indexArtworkInBackground(artworkID: artworkID)
        }
    }

    public func setCoverPage(artworkID: UUID, pageID: UUID) {
        guard let artworkIndex = artworks.firstIndex(where: { $0.id == artworkID }),
              let pageIndex = artworks[artworkIndex].pages.firstIndex(where: { $0.id == pageID }),
              pageIndex != 0 else { return }
        movePage(artworkID: artworkID, from: pageIndex, to: 0)
    }

    public func removePage(artworkID: UUID, pageID: UUID) {
        guard let artworkIndex = artworks.firstIndex(where: { $0.id == artworkID }),
              let pageIndex = artworks[artworkIndex].pages.firstIndex(where: { $0.id == pageID }) else { return }
        // Keep at least 1 page unless artwork itself is deleted
        guard artworks[artworkIndex].pages.count > 1 else { return }

        let removed = artworks[artworkIndex].pages.remove(at: pageIndex)
        storage.removePageFile(removed)
        artworks[artworkIndex].updatedAt = Date()
        save()

        if pageIndex == 0 {
            indexArtworkInBackground(artworkID: artworkID)
        }
    }

    public func deleteArtwork(artworkID: UUID) {
        guard let index = artworks.firstIndex(where: { $0.id == artworkID }) else { return }
        artworks.remove(at: index)
        storage.removeArtworkDirectory(artworkID: artworkID)
        storage.removeVisualAnalysis(for: artworkID)
        if syncState.record(for: artworkID) != nil {
            syncState.markPendingDeletion(artworkID: artworkID, at: Date())
            try? storage.saveSyncState(syncState)
        }
        if selectedArtworkID == artworkID {
            selectedArtworkID = nil
        }
        if similarityAnchorID == artworkID {
            similarityAnchorID = nil
        }
        backStack.removeAll { $0.selectedArtworkID == artworkID || $0.similarityAnchorID == artworkID }
        forwardStack.removeAll { $0.selectedArtworkID == artworkID || $0.similarityAnchorID == artworkID }
        save()
    }

    // MARK: - Import Helpers

    public func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.message = "作品として追加する画像ファイルを選択してください（複数選択で1作品にまとめられます）"
        panel.prompt = "選択"

        if panel.runModal() == .OK {
            let expanded = expandImageURLs(from: panel.urls)
            if !expanded.isEmpty {
                clearPendingImport()
                pendingImportURLs = expanded
                isImportSheetPresented = true
            }
        }
    }

    public func presentXLinkImport() {
        isXLinkSheetPresented = true
    }

    public func queueImportAfterXLinkDismiss(from downloadResult: XDownloadResult) {
        clearPendingImport()
        pendingImportURLs = downloadResult.imageURLs
        pendingImportTitle = downloadResult.suggestedTitle
        pendingImportArtist = downloadResult.suggestedArtist
        pendingImportWorkKind = downloadResult.suggestedWorkKind
        pendingImportMediaKind = downloadResult.suggestedMediaKind
        pendingImportTags = downloadResult.suggestedTags
        pendingImportSourceURL = downloadResult.sourceLink?.urlString ?? ""
        pendingImportSourceLabel = downloadResult.sourceLink?.label ?? ""
        pendingImportNote = downloadResult.note
        pendingStagingDirectory = downloadResult.stagingDirectory
        hasQueuedImportAfterXLinkDismiss = true
    }

    public func presentQueuedImportIfNeeded() {
        guard hasQueuedImportAfterXLinkDismiss, !pendingImportURLs.isEmpty else { return }
        hasQueuedImportAfterXLinkDismiss = false
        isImportSheetPresented = true
    }

    public func openArtwork(_ artworkID: UUID) {
        performNavigation {
            selectedArtworkID = artworkID
        }
    }

    public func closeArtwork() {
        guard selectedArtworkID != nil else { return }
        performNavigation {
            selectedArtworkID = nil
        }
    }

    public func navigateToFilter(_ filter: SidebarFilter) {
        performNavigation {
            similarityAnchorID = nil
            selectedArtworkID = nil
            selectedFilter = filter
        }
    }

    public func goBack() {
        while let previous = backStack.popLast() {
            guard isSnapshotValid(previous) else { continue }
            forwardStack.append(currentSnapshot)
            applySnapshot(previous)
            return
        }
    }

    public func goForward() {
        while let next = forwardStack.popLast() {
            guard isSnapshotValid(next) else { continue }
            backStack.append(currentSnapshot)
            applySnapshot(next)
            return
        }
    }

    private var currentSnapshot: NavigationSnapshot {
        NavigationSnapshot(
            selectedFilter: selectedFilter,
            selectedMediaKindFilter: selectedMediaKindFilter,
            selectedArtworkID: selectedArtworkID,
            similarityAnchorID: similarityAnchorID,
            searchText: searchText,
            searchMode: searchMode
        )
    }

    private func performNavigation(_ mutate: () -> Void) {
        let before = currentSnapshot
        mutate()
        let after = currentSnapshot
        guard before != after else { return }
        if backStack.last != before {
            backStack.append(before)
            if backStack.count > 50 {
                backStack.removeFirst(backStack.count - 50)
            }
        }
        forwardStack.removeAll()
    }

    private func applySnapshot(_ snapshot: NavigationSnapshot) {
        selectedFilter = snapshot.selectedFilter
        selectedMediaKindFilter = snapshot.selectedMediaKindFilter
        selectedArtworkID = snapshot.selectedArtworkID
        similarityAnchorID = snapshot.similarityAnchorID
        searchText = snapshot.searchText
        searchMode = snapshot.searchMode
    }

    private func isSnapshotValid(_ snapshot: NavigationSnapshot) -> Bool {
        if let artworkID = snapshot.selectedArtworkID,
           !artworks.contains(where: { $0.id == artworkID }) {
            return false
        }
        if let anchorID = snapshot.similarityAnchorID,
           !artworks.contains(where: { $0.id == anchorID }) {
            return false
        }
        return true
    }

    public func clearPendingImport() {
        hasQueuedImportAfterXLinkDismiss = false
        if let dir = pendingStagingDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
        pendingStagingDirectory = nil
        pendingImportURLs = []
        pendingImportTitle = ""
        pendingImportArtist = ""
        pendingImportWorkKind = nil
        pendingImportMediaKind = nil
        pendingImportTags = []
        pendingImportSourceURL = ""
        pendingImportSourceLabel = ""
        pendingImportNote = ""
    }

    public func handleDroppedURLs(_ urls: [URL]) {
        let expanded = expandImageURLs(from: urls)
        guard !expanded.isEmpty else { return }
        clearPendingImport()
        pendingImportURLs = expanded
        isImportSheetPresented = true
    }

    public func expandImageURLs(from urls: [URL]) -> [URL] {
        var result: [URL] = []
        let fm = FileManager.default
        for url in urls {
            if url.hasDirectoryPath {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey, .contentTypeKey],
                    options: [.skipsHiddenFiles]
                ) {
                    var folderFiles: [URL] = []
                    for case let fileURL as URL in enumerator {
                        if LibraryStorage.isSupportedImageURL(fileURL) {
                            folderFiles.append(fileURL)
                        }
                    }
                    folderFiles.sort {
                        $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                    }
                    result.append(contentsOf: folderFiles)
                }
            } else if LibraryStorage.isSupportedImageURL(url) {
                result.append(url)
            }
        }
        return result
    }

    // MARK: - Background Visual Indexing

    public func findSimilarArtworks(to artworkID: UUID) {
        performNavigation {
            similarityAnchorID = artworkID
            selectedArtworkID = nil
        }
    }

    public func clearSimilaritySearch() {
        guard similarityAnchorID != nil else { return }
        performNavigation {
            similarityAnchorID = nil
        }
    }

    public func reindexAllArtworks() {
        let ids = artworks.map(\.id)
        runBatchIndexing(ids: ids)
    }

    private func scheduleMissingVisualAnalysis() {
        let missing = artworks
            .filter { $0.visualAnalysis == nil && $0.coverPage != nil }
            .map(\.id)
        guard !missing.isEmpty else { return }
        runBatchIndexing(ids: missing)
    }

    private func indexArtworkInBackground(artworkID: UUID) {
        Task { [weak self] in
            guard let self else { return }
            guard let artwork = self.artworks.first(where: { $0.id == artworkID }),
                  let cover = artwork.coverPage else { return }
            let url = self.storage.fileURL(for: cover)
            if let analysis = await self.indexer.analyzeImage(at: url),
               let idx = self.artworks.firstIndex(where: { $0.id == artworkID }) {
                self.artworks[idx].visualAnalysis = analysis
                try? self.storage.saveVisualAnalysis(analysis, for: artworkID)
            }
        }
    }

    private func runBatchIndexing(ids: [UUID]) {
        indexingTask?.cancel()
        indexingTask = Task { [weak self] in
            guard let self else { return }
            self.indexingTotal = ids.count
            self.indexingCompleted = 0
            self.isIndexingInBackground = !ids.isEmpty
            defer {
                self.isIndexingInBackground = false
            }

            for id in ids {
                if Task.isCancelled { break }
                if let artwork = self.artworks.first(where: { $0.id == id }),
                   let cover = artwork.coverPage {
                    let url = self.storage.fileURL(for: cover)
                    if let analysis = await self.indexer.analyzeImage(at: url),
                       let idx = self.artworks.firstIndex(where: { $0.id == id }) {
                        self.artworks[idx].visualAnalysis = analysis
                        try? self.storage.saveVisualAnalysis(analysis, for: id)
                    }
                }
                self.indexingCompleted += 1
            }
        }
    }

    // MARK: - Private Utilities

    private func normalizeStringList(_ items: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in items {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            result.append(trimmed)
        }
        return result
    }

    private func sortArtworks(_ list: [Artwork]) -> [Artwork] {
        switch sortOrder {
        case .newest:
            return list.sorted { $0.createdAt > $1.createdAt }
        case .oldest:
            return list.sorted { $0.createdAt < $1.createdAt }
        case .titleAscending:
            return list.sorted {
                $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending
            }
        case .artistAscending:
            return list.sorted {
                $0.displayArtist.localizedStandardCompare($1.displayArtist) == .orderedAscending
            }
        }
    }
}
