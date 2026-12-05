import SwiftUI

// MARK: - Model (MainViewModel's search pipeline)

/// The search tab's state, run as the Android view model runs it: typing asks
/// for completions (180 ms) and live cards (350 ms) and leaves the results
/// alone; only a deliberate act (the search key, a suggestion, a recent, a
/// filter) runs a search, signed in, with a cache and the closest earlier
/// answer shown while it loads.
@MainActor
final class SearchModel: ObservableObject {
    enum Results {
        case loading
        case failure(String)
        case success([SearchResult])
    }

    @Published private(set) var query = ""
    @Published private(set) var filter: SearchFilter = .all
    @Published private(set) var results: Results?
    @Published private(set) var loadingMore = false
    @Published private(set) var suggestions: [String] = []
    @Published private(set) var typeahead: [SearchResult] = []
    @Published private(set) var history: [SearchHistoryEntry]
    /// Bumped whenever the list should go back to its top.
    @Published private(set) var scrollReset = 0

    static let noResults = "Aucun résultat"
    static let suggestDebounce: Duration = .milliseconds(180)
    static let typeaheadDebounce: Duration = .milliseconds(350)
    static let typeaheadMax = 15
    static let cacheEntries = 100
    private static let historyKey = "search.history"

    private struct Session: Equatable {
        let key: String
        let requestId: Int
        let filter: SearchFilter
        var continuation: String?
    }

    private var submitted = false
    private var newestRequestId = 0
    private var session: Session?
    private var cache: [String: SearchPage] = [:]
    private var cacheOrder: [String] = []
    private var searchTask: Task<Void, Never>?
    private var suggestTask: Task<Void, Never>?
    private var typeaheadTask: Task<Void, Never>?

    init() {
        history = SearchHistoryList.decode(UserDefaults.standard.data(forKey: Self.historyKey))
        UserDefaults.standard.removeObject(forKey: "search.recent")
    }

    /// Whether the field is mid-edit: nothing below the suggestions is worth showing then.
    var suggesting: Bool { !suggestions.isEmpty }

    // MARK: Typing

    func onQueryChange(_ value: String) {
        guard value != query else { return }
        query = value
        if value.trimmingCharacters(in: .whitespaces).isEmpty {
            submitted = false
            suggestions = []
            typeahead = []
            results = nil
            suggestTask?.cancel()
            typeaheadTask?.cancel()
            scrollReset += 1
            return
        }
        submitted = false
        requestSuggestions(value)
    }

    private func stillWanted(_ input: String) -> Bool { query == input && !submitted }

    private func requestSuggestions(_ input: String) {
        suggestTask?.cancel()
        suggestTask = Task { [weak self] in
            try? await Task.sleep(for: Self.suggestDebounce)
            guard !Task.isCancelled, let self, self.stillWanted(input) else { return }
            // A failure is left on the floor: the typed text is a working row regardless.
            guard let fetched = try? await InnerTube.shared.searchSuggestions(input),
                  !Task.isCancelled, self.stillWanted(input) else { return }
            self.suggestions = [input] + fetched.filter { $0.caseInsensitiveCompare(input) != .orderedSame }
        }
        typeaheadTask?.cancel()
        typeaheadTask = Task { [weak self] in
            try? await Task.sleep(for: Self.typeaheadDebounce)
            guard !Task.isCancelled, let self else { return }
            if self.submitted { self.typeahead = []; return }
            let page = try? await InnerTube.shared.searchTypeahead(input)
            guard !Task.isCancelled else { return }
            guard self.query == input else { self.typeahead = []; return }
            self.typeahead = Array((page?.rows ?? []).prefix(Self.typeaheadMax))
        }
    }

    // MARK: Searching

    /// Runs what is in the field, asking the server even if it is cached.
    func submit() {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        submitted = true
        suggestions = []
        typeahead = []
        runSearch(refresh: true)
    }

    /// Runs a term picked out of a list: a suggestion, or a recent query.
    func searchFor(_ term: String) {
        query = term
        submitted = true
        suggestions = []
        typeahead = []
        runSearch()
    }

    func setFilter(_ value: SearchFilter) {
        guard value != filter else { return }
        filter = value
        submitted = true
        runSearch()
    }

    private func cacheKey(_ query: String, _ filter: SearchFilter) -> String { "\(filter.rawValue):\(query)" }

    private func remember(_ page: SearchPage, for key: String) {
        cache[key] = page
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > Self.cacheEntries { cache[cacheOrder.removeFirst()] = nil }
    }

    /// The results of the longest earlier query this one starts with.
    private func prefixMatch(_ query: String, _ filter: SearchFilter) -> [SearchResult]? {
        let prefix = "\(filter.rawValue):"
        return cache
            .filter { key, _ in
                key.hasPrefix(prefix)
                    && query.lowercased().hasPrefix(String(key.dropFirst(prefix.count)).lowercased())
            }
            .max { $0.key.count < $1.key.count }?
            .value.rows
    }

    private func runSearch(refresh: Bool = false) {
        newestRequestId += 1
        session = nil
        loadingMore = false
        searchTask?.cancel()
        let query = self.query
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            results = nil
            return
        }
        scrollReset += 1
        let filter = self.filter
        let requestId = newestRequestId
        let key = cacheKey(query, filter)
        let exact = cache[key]
        if let cached = exact?.rows ?? prefixMatch(query, filter) {
            results = .success(cached)
        } else {
            results = .loading
        }
        if let exact, !refresh {
            session = Session(key: key, requestId: requestId, filter: filter, continuation: exact.continuation)
            return
        }
        if filter.requiresAuth && InnerTube.shared.session == nil {
            results = .failure("Connectez-vous à votre compte Google pour voir vos chansons aimées, vos playlists et votre historique YouTube Music.")
            return
        }
        searchTask = Task { [weak self] in
            do {
                let page = try await InnerTube.shared.searchPage(query, filter: filter)
                guard let self, requestId == self.newestRequestId else { return }
                if page.rows.isEmpty {
                    self.results = .failure(Self.noResults)
                    return
                }
                self.remember(page, for: key)
                self.session = Session(key: key, requestId: requestId, filter: filter, continuation: page.continuation)
                self.results = .success(page.rows)
            } catch {
                guard let self, requestId == self.newestRequestId, !Task.isCancelled else { return }
                self.results = .failure(error.localizedDescription)
            }
        }
    }

    /// The next page, asked only when the list nears its end.
    func loadMore() {
        guard let session, let token = session.continuation, !loadingMore else { return }
        loadingMore = true
        Task { [weak self] in
            let next = try? await InnerTube.shared.searchContinuation(token, filter: session.filter)
            guard let self, self.session == session, session.requestId == self.newestRequestId else { return }
            if let next, case .success(let current) = self.results {
                var seen = Set<String>()
                let merged = (current + next.rows).filter { seen.insert($0.key).inserted }
                self.remember(SearchPage(rows: merged, continuation: next.continuation), for: session.key)
                self.session?.continuation = next.continuation
                self.results = .success(merged)
            }
            self.loadingMore = false
        }
    }

    func retry() { runSearch(refresh: true) }

    // MARK: Recents (SearchHistory.kt)

    func record(_ entry: SearchHistoryEntry) {
        saveHistory(SearchHistoryList.recording(entry, in: history))
    }

    func removeHistory(_ id: String) {
        saveHistory(SearchHistoryList.removing(id, from: history))
    }

    func clearHistory() { saveHistory([]) }

    private func saveHistory(_ list: [SearchHistoryEntry]) {
        history = list
        UserDefaults.standard.set(SearchHistoryList.encode(list), forKey: Self.historyKey)
    }
}

// MARK: - Screen (SearchScreen.kt)

struct SearchView: View {
    @EnvironmentObject private var player: PlayerModel
    @StateObject private var model = SearchModel()
    @FocusState private var fieldFocused: Bool

    static let sourceLabel = "Rechercher"

    private var searchFailed: Bool {
        if case .failure(let message) = model.results { return message != SearchModel.noResults }
        return false
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("search:top")
                    content
                }
                .padding(.bottom, 16)
            }
            .onChange(of: model.scrollReset) { reader.scrollTo("search:top", anchor: .top) }
        }
        .scrollDismissesKeyboard(.immediately)
        // Nothing to pull when it all fits: the page has nothing to refresh.
        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .background(Theme.background)
        // The title is drawn in the pinned header: the bar's large title,
        // stretched and collapsed by the scroll under a pinned field, jumped
        // about and read as a pull to refresh.
        .navigationTitle("Rechercher")
        .toolbar(.hidden, for: .navigationBar)
        .reloadOnReconnect(when: searchFailed) { model.retry() }
        .browseDestinations()
        .miniPlayerInset()
    }

    // MARK: Field and filters

    private var header: some View {
        VStack(spacing: 0) {
            Text("Rechercher")
                .font(Typo.scaled(34, .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 6)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            SearchField(
                query: Binding(get: { model.query }, set: { text in
                    // A pasted YouTube link opens what it names, at once.
                    let wasLink = MusicLink.parse(model.query) != nil
                    model.onQueryChange(text)
                    if !wasLink, let link = MusicLink.parse(text) {
                        fieldFocused = false
                        openLink(link)
                    }
                }),
                focused: $fieldFocused,
                onSubmit: {
                    if let link = MusicLink.parse(model.query) { openLink(link) } else { model.submit() }
                    fieldFocused = false
                }
            )
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 4)
            // The filters only mean something once there is a result set to narrow.
            if model.results != nil && !model.suggesting {
                PillSegmentedControl(
                    options: SearchFilter.allCases.map(\.label),
                    selectedIndex: SearchFilter.allCases.firstIndex(of: model.filter)
                ) { model.setFilter(SearchFilter.allCases[$0]) }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 6)
            }
        }
        .background(Theme.background)
    }

    // MARK: List

    @ViewBuilder private var content: some View {
        if model.suggesting {
            suggestionRows
            if !model.typeahead.isEmpty { typeaheadRows }
        } else if let results = model.results {
            switch results {
            case .loading:
                SongListSkeleton(circular: model.filter == .artists)
            case .failure(let message) where message == SearchModel.noResults && model.filter != .youtube:
                MessageState(message: message, actionLabel: "Chercher sur YouTube") { model.setFilter(.youtube) }
            case .failure(let message):
                MessageState(message: message, actionLabel: "Réessayer") { model.retry() }
            case .success(let rows):
                resultRows(rows)
            }
        } else if model.history.isEmpty {
            MessageState(message: "Recherchez des millions de chansons sur YouTube Music.")
        } else {
            recentRows
        }
    }

    /// What YouTube would complete the text to. The first entry echoes the
    /// field itself, so it is skipped; three rows keep the cards in reach.
    @ViewBuilder private var suggestionRows: some View {
        Spacer().frame(height: 8)
        ForEach(Array(model.suggestions.dropFirst().prefix(3)), id: \.self) { term in
            SuggestionRow(term: term) {
                model.searchFor(term)
                fieldFocused = false
            } onFill: {
                model.onQueryChange(term)
            }
        }
    }

    /// Live cards under the completions while typing.
    @ViewBuilder private var typeaheadRows: some View {
        Rectangle()
            .fill(Theme.outline.opacity(0.4))
            .frame(height: 0.5)
            .padding(.horizontal, Theme.gutter)
        ForEach(model.typeahead, id: \.key) { row in
            switch row {
            case .topTrack(let song), .track(let song):
                Button { play(song) } label: { TypeaheadSongRow(song: song) }
                    .buttonStyle(.plain)
                    .contextMenu { SongMenuItems(song: song) }
            case .browse(let item):
                Button { open(item) } label: {
                BrowseRow(item: item).modifier(ZoomSource(route: BrowseRoute(browseId: item.browseId, title: item.title)))
            }
                    .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func resultRows(_ rows: [SearchResult]) -> some View {
        if model.filter == .all, let top = rows.lazy.compactMap({ row -> Song? in
            if case .topTrack(let song) = row { return song } else { return nil }
        }).first {
            TopResultCard(song: top) {
                play(top)
            } onPlaylist: {
                model.record(SearchHistoryEntry(song: top))
                Navigator.shared.playlistTarget = .init(songs: [top], fromPlayer: false)
            }
        }
        let sections = Self.sections(rows, filter: model.filter)
        ForEach(sections, id: \.id) { section in
            if let title = section.title {
                Text(title)
                    .font(Typo.titleSmall)
                    .foregroundStyle(Theme.onBackground)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 16)
                    .padding(.bottom, 6)
            }
            ForEach(Array(section.rows.enumerated()), id: \.element.key) { index, row in
                resultRow(row)
                    .onAppear { nearEnd(row, in: rows) }
                if index < section.rows.count - 1 {
                    Rectangle()
                        .fill(Theme.outline)
                        .frame(height: 0.5)
                        .padding(.leading, Theme.rowDividerInset)
                }
            }
        }
        if model.loadingMore {
            SongListSkeleton(count: 3, circular: model.filter == .artists)
        }
        if model.filter != .youtube && model.filter != .library {
            YouTubeFallbackRow { model.setFilter(.youtube) }
        }
    }

    @ViewBuilder private func resultRow(_ row: SearchResult) -> some View {
        switch row {
        case .topTrack:
            EmptyView()
        case .track(let song):
            Button { play(song) } label: { SongRow(song: song) }
                .buttonStyle(.plain)
                .contextMenu { SongMenuItems(song: song) }
        case .browse(let item):
            Button { open(item) } label: {
                BrowseRow(item: item).modifier(ZoomSource(route: BrowseRoute(browseId: item.browseId, title: item.title)))
            }
                .buttonStyle(.plain)
        }
    }

    /// Asks for the next page within four rows of the end.
    private func nearEnd(_ row: SearchResult, in rows: [SearchResult]) {
        guard let index = rows.firstIndex(where: { $0.key == row.key }) else { return }
        if index >= rows.count - 4 { model.loadMore() }
    }

    @ViewBuilder private var recentRows: some View {
        HStack {
            Text("Recherches récentes")
                .font(Typo.headlineMedium)
                .foregroundStyle(Theme.onBackground)
            Spacer(minLength: 0)
            Button { model.clearHistory() } label: {
                Text("Effacer")
                    .font(Typo.titleMedium)
                    .foregroundStyle(Theme.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 10)
        ForEach(model.history) { entry in
            RecentSearchRow(entry: entry) {
                openHistory(entry)
            } onRemove: {
                model.removeHistory(entry.id)
            }
            .contextMenu { if let song = entry.song { SongMenuItems(song: song) } }
        }
    }

    // MARK: Taps

    /// A hit is an alternative to the others, not a running order: play the
    /// one tapped and build a station from it.
    private func play(_ song: Song) {
        model.record(SearchHistoryEntry(song: song))
        player.playRadio(song, source: Self.sourceLabel)
    }

    /// A YouTube or YouTube Music link: a video plays with its radio after it,
    /// whether or not the YouTube Music catalogue lists it; a playlist, album
    /// or artist opens; a shared search runs.
    private func openLink(_ link: LinkRequest) {
        switch link {
        case .track(let id):
            Navigator.shared.show("Ouverture du lien…")
            Task { @MainActor in
                let station = (try? await InnerTube.shared.radio(videoId: id)) ?? []
                if let song = station.first(where: { $0.videoId == id }) {
                    play(song)
                } else {
                    player.play([Song(videoId: id, title: "Vidéo YouTube", artist: "YouTube")], source: Self.sourceLabel)
                }
            }
        case .page(let id):
            Navigator.shared.open(BrowseRoute(browseId: id, title: ""))
        case .search(let term):
            model.searchFor(term)
        }
    }

    private func open(_ item: BrowseItem) {
        model.record(SearchHistoryEntry(item: item))
        Navigator.shared.open(BrowseRoute(browseId: item.browseId, title: item.title))
    }

    /// A recent plays or opens without moving itself back to the top.
    private func openHistory(_ entry: SearchHistoryEntry) {
        if let term = entry.query {
            model.searchFor(term)
        } else if let song = entry.song {
            player.playRadio(song, source: entry.title)
        } else {
            Navigator.shared.open(BrowseRoute(browseId: entry.id, title: entry.title))
        }
    }

    // MARK: Sections

    struct ResultSection {
        let id: String
        let title: String?
        let rows: [SearchResult]
    }

    /// The All page split by kind so its mixed rows read at a glance.
    static func sections(_ rows: [SearchResult], filter: SearchFilter) -> [ResultSection] {
        guard filter == .all else { return [ResultSection(id: "rows", title: nil, rows: rows)] }
        func browse(_ type: BrowseType) -> [SearchResult] {
            rows.filter { if case .browse(let item) = $0 { return item.type == type } else { return false } }
        }
        return [
            ResultSection(id: "songs", title: "Titres", rows: rows.filter { row in
                if case .track = row { return true } else { return false }
            }),
            ResultSection(id: "artists", title: "Artistes", rows: browse(.artist)),
            ResultSection(id: "albums", title: "Albums", rows: browse(.album)),
            ResultSection(id: "playlists", title: "Playlists", rows: browse(.playlist)),
            ResultSection(id: "more", title: "Plus", rows: browse(.other)),
        ].filter { !$0.rows.isEmpty }
    }
}

// MARK: - Pieces

/// Under YouTube Music's results: the same search on plain YouTube, for
/// uploads its catalogue does not list (iOS only).
struct YouTubeFallbackRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .frame(width: 52, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Vous ne trouvez pas ?")
                        .font(Typo.bodyLarge)
                        .foregroundStyle(Theme.onBackground)
                    Text("Chercher sur YouTube")
                        .font(Typo.bodyMedium)
                        .foregroundStyle(Theme.primary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.onSurfaceVariant)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }
}

/// The pill search field (SearchField.kt): a magnifier that is also the
/// submit button, the hint, and a clear button once there is text.
struct SearchField: View {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    var placeholder = "Artistes, chansons, paroles et plus"
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onSubmit) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityLabel("Rechercher")
            Spacer().frame(width: 4)
            ZStack(alignment: .leading) {
                if query.isEmpty {
                    Text(placeholder)
                        .font(Typo.bodyLarge)
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .lineLimit(1)
                }
                TextField("", text: $query)
                    .font(Typo.bodyLarge)
                    .foregroundStyle(Theme.onBackground)
                    .tint(Theme.primary)
                    .focused(focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(onSubmit)
            }
            if !query.isEmpty {
                Button {
                    query = ""
                    // Clearing is an edit, not a dismissal.
                    focused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(height: 46)
        .background(Theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

/// A completion: tap the text to search it, the arrow to put it in the field.
private struct SuggestionRow: View {
    let term: String
    let onClick: () -> Void
    let onFill: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onClick) {
                HStack(spacing: 16) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .frame(width: 22, height: 22)
                    Text(term)
                        .font(Typo.titleMedium)
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: onFill) {
                Image(systemName: "arrow.up.left")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Modifier « \(term) »")
        }
        .padding(.leading, Theme.gutter)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }
}

/// A live card in the typeahead: 52pt art, title and artist.
private struct TypeaheadSongRow: View {
    let song: Song
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        HStack(spacing: 14) {
            Artwork(url: song.thumbnailURL, cornerRadius: 8)
                .frame(width: VideoThumbnails.width(song.isVideo, height: 52), height: 52)
                .thumbnailBorder(cornerRadius: 8)
                .overlay {
                    if player.current?.videoId == song.videoId && player.isPlaying { SearchPlayingBars() }
                }
            VStack(alignment: .leading, spacing: 2) {
                SongTitle(song: song)
                Text(song.artist)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// A row that opens a page: round art for an artist, 8pt corners otherwise.
struct BrowseRow: View {
    let item: BrowseItem

    private var radius: CGFloat { item.type == .artist ? 26 : 8 }

    static func typeLabel(_ type: BrowseType) -> String {
        switch type {
        case .album: "Album"
        case .artist: "Artiste"
        case .playlist: "Playlist"
        case .other: "Autre"
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Artwork(url: item.thumbnailURL, cornerRadius: radius)
                .frame(width: 52, height: 52)
                .thumbnailBorder(cornerRadius: radius)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .font(Typo.titleMedium)
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                Text(item.subtitle.isEmpty ? Self.typeLabel(item.type) : item.subtitle)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

/// The promoted hit of the All page: 72pt art, a two-line title, and Play / Playlist.
private struct TopResultCard: View {
    let song: Song
    let onPlay: () -> Void
    let onPlaylist: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Meilleur résultat")
                .font(Typo.labelLarge)
                .foregroundStyle(Theme.onBackground)
            Spacer().frame(height: 10)
            HStack(spacing: 0) {
                Artwork(url: song.thumbnailURL, cornerRadius: 10)
                    .frame(width: VideoThumbnails.width(song.isVideo, height: 72), height: 72)
                Spacer().frame(width: 14)
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.title)
                        .font(Typo.titleLarge)
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(2)
                    Text(song.artist)
                        .font(Typo.bodyMedium)
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Menu { SongMenuItems(song: song) } label: {
                    RowMoreGlyph(tint: Theme.onBackground)
                }
            }
            Spacer().frame(height: 12)
            HStack(spacing: 10) {
                OutlinedAction(title: "Lecture", systemImage: "play.fill", action: onPlay)
                OutlinedAction(title: "Playlist", systemImage: "text.badge.plus", action: onPlaylist)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 18)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlay)
        .contextMenu { SongMenuItems(song: song) }
    }
}

/// Material's OutlinedButton: a 40pt capsule with a hairline outline.
private struct OutlinedAction: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(.system(size: 16, weight: .semibold))
                Text(title).font(Typo.scaled(14, .medium))
            }
            .foregroundStyle(Theme.onBackground)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .frame(minHeight: 40)
            .overlay(Capsule().strokeBorder(Theme.onSurfaceVariant.opacity(0.6), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A recent search: 52pt art, title, subtitle (or the kind), and ✕.
private struct RecentSearchRow: View {
    let entry: SearchHistoryEntry
    let onClick: () -> Void
    let onRemove: () -> Void
    @EnvironmentObject private var player: PlayerModel

    private var subtitle: String {
        if !entry.subtitle.isEmpty { return entry.subtitle }
        switch entry.entityType {
        case .track: return "Titre"
        case .album: return "Album"
        case .artist: return "Artiste"
        case .playlist: return "Playlist"
        case .other: return "Autre"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onClick) {
                HStack(spacing: 14) {
                    Group {
                        if entry.query != nil {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 20))
                                .foregroundStyle(Theme.onSurfaceVariant)
                                .frame(width: 52, height: 52)
                                .background(Theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            Artwork(url: entry.artworkURL, cornerRadius: 8)
                                .frame(width: 52, height: 52)
                                .thumbnailBorder(cornerRadius: 8)
                        }
                    }
                    .overlay {
                        if entry.entityType == .track, player.current?.videoId == entry.id, player.isPlaying {
                            SearchPlayingBars()
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                            .font(Typo.titleMedium)
                            .foregroundStyle(Theme.onBackground)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(Typo.bodyMedium)
                            .foregroundStyle(Theme.onSurfaceVariant)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Retirer de l'historique")
            .buttonStyle(.plain)
            .accessibilityLabel("Retirer « \(entry.title) » des recherches récentes")
        }
        .padding(.leading, Theme.gutter)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }
}
