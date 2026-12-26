import Foundation

/// 首页、专辑、艺人、收藏与搜索 ViewModel
@MainActor
final class LibraryViewModel: ObservableObject {
    // 首页
    @Published var homeSections: [HomeSection] = []
    @Published var isLoadingHome: Bool = false
    @Published var homeError: String?

    // 专辑列表
    @Published var albums: [Album] = []
    @Published var albumsTotal: Int = 0
    @Published var albumSortBy: String = "created_date"
    @Published var albumSortReverse: Bool = true
    @Published var isLoadingAlbums: Bool = false

    // 艺人列表
    @Published var artists: [Artist] = []
    @Published var artistsTotal: Int = 0
    @Published var artistSortBy: String = "name"
    @Published var artistSortReverse: Bool = false
    @Published var isLoadingArtists: Bool = false

    // 收藏
    @Published var favoriteTracks: [Track] = []
    @Published var favoriteAlbums: [Album] = []
    @Published var favoriteArtists: [Artist] = []
    @Published var isLoadingFavorites: Bool = false

    // 搜索
    @Published var searchQuery: String = ""
    @Published var searchResult: SearchTopResponse?
    @Published var isSearching: Bool = false
    @Published var searchError: String?

    private var searchTask: Task<Void, Never>?

    // MARK: - 首页

    func loadHome() async {
        isLoadingHome = true
        homeError = nil
        defer { isLoadingHome = false }

        do {
            homeSections = try await APIClient.shared.fetchHomeSections(limit: 12)
        } catch is CancellationError {
            return
        } catch {
            if (error as? URLError)?.code == .cancelled { return }
            homeError = error.localizedDescription
        }
    }

    // MARK: - 专辑分页

    func loadAlbums(reset: Bool = false) async {
        guard !isLoadingAlbums else { return }
        if !reset && !albums.isEmpty && albums.count >= albumsTotal { return }

        isLoadingAlbums = true
        defer { isLoadingAlbums = false }

        let start = reset ? 0 : albums.count
        do {
            let res = try await APIClient.shared.fetchAlbums(
                start: start,
                limit: 60,
                sortBy: albumSortBy,
                reverse: albumSortReverse
            )
            albumsTotal = res.total
            if reset {
                albums = res.items
            } else {
                albums.append(contentsOf: res.items)
            }
        } catch {
            print("[LibraryVM] 加载专辑失败: \(error)")
        }
    }

    // MARK: - 艺人分页

    func loadArtists(reset: Bool = false) async {
        guard !isLoadingArtists else { return }
        if !reset && !artists.isEmpty && artists.count >= artistsTotal { return }

        isLoadingArtists = true
        defer { isLoadingArtists = false }

        let start = reset ? 0 : artists.count
        do {
            let res = try await APIClient.shared.fetchArtists(
                start: start,
                limit: 60,
                sortBy: artistSortBy,
                reverse: artistSortReverse
            )
            artistsTotal = res.total
            if reset {
                artists = res.items
            } else {
                artists.append(contentsOf: res.items)
            }
        } catch {
            print("[LibraryVM] 加载艺人失败: \(error)")
        }
    }

    // MARK: - 收藏

    func loadFavorites() async {
        isLoadingFavorites = true
        defer { isLoadingFavorites = false }

        do {
            let res = try await APIClient.shared.fetchFavorites()
            favoriteTracks = res.tracks
            favoriteAlbums = res.albums
            favoriteArtists = res.artists
        } catch {
            print("[LibraryVM] 加载收藏失败: \(error)")
        }
    }

    // MARK: - 搜索（带防抖）

    func scheduleSearch(query: String) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            searchResult = nil
            searchError = nil
            isSearching = false
            return
        }

        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await performSearch(query: trimmed)
        }
    }

    func performSearch(query: String) async {
        isSearching = true
        searchError = nil
        defer { isSearching = false }

        do {
            searchResult = try await APIClient.shared.searchTop(query: query, limit: 20)
        } catch {
            searchError = error.localizedDescription
        }
    }
}
