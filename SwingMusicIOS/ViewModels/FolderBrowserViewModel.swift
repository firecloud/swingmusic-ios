import Foundation

/// 文件夹内存缓存（退回上一级目录时秒开无白屏，下拉刷新或切换排序时自动失效）
@MainActor
final class FolderMemoryCache {
    static let shared = FolderMemoryCache()

    struct Entry {
        let resolvedPath: String
        let folders: [FolderItem]
        let tracks: [Track]
        let cachedAt: Date
    }

    private var entries: [String: Entry] = [:]

    private init() {}

    func key(path: String, sortTracksBy: String, trackReverse: Bool, sortFoldersBy: String, folderReverse: Bool) -> String {
        "\(path)|\(sortTracksBy)|\(trackReverse)|\(sortFoldersBy)|\(folderReverse)"
    }

    func get(for key: String) -> Entry? {
        guard let entry = entries[key] else { return nil }
        // 缓存有效 5 分钟
        if Date().timeIntervalSince(entry.cachedAt) > 300 {
            entries.removeValue(forKey: key)
            return nil
        }
        return entry
    }

    func set(_ entry: Entry, for key: String) {
        if entries.count > 80 {
            entries.removeAll()
        }
        entries[key] = entry
    }

    func invalidateAll() {
        entries.removeAll()
    }
}

/// 单个文件夹页面的 ViewModel（配合原生 NavigationLink 每层独立实例，完美保留滚动位置与返回手势）
@MainActor
final class FolderBrowserViewModel: ObservableObject {
    @Published var currentPath: String
    @Published var folders: [FolderItem] = []
    @Published var tracks: [Track] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var filterText: String = ""

    @Published var sortTracksBy: String {
        didSet { UserDefaults.standard.set(sortTracksBy, forKey: "pref_folder_sort_tracks_by") }
    }
    @Published var trackSortReverse: Bool {
        didSet { UserDefaults.standard.set(trackSortReverse, forKey: "pref_folder_sort_tracks_rev") }
    }
    @Published var sortFoldersBy: String {
        didSet { UserDefaults.standard.set(sortFoldersBy, forKey: "pref_folder_sort_folders_by") }
    }
    @Published var folderSortReverse: Bool {
        didSet { UserDefaults.standard.set(folderSortReverse, forKey: "pref_folder_sort_folders_rev") }
    }

    static let trackSortOptions: [(key: String, title: String)] = [
        ("default", "默认顺序"),
        ("title", "歌曲名"),
        ("album", "专辑"),
        ("artists", "艺人"),
        ("last_mod", "修改时间"),
        ("duration", "时长"),
        ("bitrate", "码率"),
        ("playcount", "播放次数")
    ]

    static let folderSortOptions: [(key: String, title: String)] = [
        ("name", "名称"),
        ("lastmod", "修改时间"),
        ("trackcount", "歌曲数")
    ]

    init(initialPath: String = "$home") {
        self.currentPath = initialPath
        self.sortTracksBy = UserDefaults.standard.string(forKey: "pref_folder_sort_tracks_by") ?? "default"
        self.trackSortReverse = UserDefaults.standard.bool(forKey: "pref_folder_sort_tracks_rev")
        self.sortFoldersBy = UserDefaults.standard.string(forKey: "pref_folder_sort_folders_by") ?? "name"
        self.folderSortReverse = UserDefaults.standard.bool(forKey: "pref_folder_sort_folders_rev")
    }

    var displayTitle: String {
        Self.title(for: currentPath)
    }

    static func title(for path: String) -> String {
        if path == "$home" { return "文件夹" }
        if path == "$playlists" { return "歌单" }
        if path == "$favorites" { return "收藏" }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        let last = URL(fileURLWithPath: trimmed).lastPathComponent
        return last.isEmpty ? path : last
    }

    /// 展示用面包屑片段（仅保留最后 3 级避免路径过长）
    var breadcrumbSegments: [String] {
        if currentPath == "$home" { return ["根目录"] }
        if currentPath == "$favorites" { return ["根目录", "收藏"] }
        if currentPath.hasPrefix("$playlist") {
            let comps = currentPath.split(separator: "/").map(String.init)
            return comps.count > 1 ? ["歌单", comps[1]] : ["歌单"]
        }
        let comps = currentPath
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty }
        if comps.count <= 3 {
            return comps
        }
        return ["…"] + Array(comps.suffix(3))
    }

    var filteredFolders: [FolderItem] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return folders }
        return folders.filter { $0.name.lowercased().contains(q) }
    }

    var filteredTracks: [Track] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return tracks }
        return tracks.filter {
            $0.title.lowercased().contains(q)
                || $0.artistNames.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
        }
    }

    func load(forceRefresh: Bool = false) async {
        if !forceRefresh && isLoading {
            return
        }

        let cacheKey = FolderMemoryCache.shared.key(
            path: currentPath,
            sortTracksBy: sortTracksBy,
            trackReverse: trackSortReverse,
            sortFoldersBy: sortFoldersBy,
            folderReverse: folderSortReverse
        )

        if !forceRefresh, let cached = FolderMemoryCache.shared.get(for: cacheKey) {
            currentPath = cached.resolvedPath
            folders = cached.folders
            tracks = cached.tracks
            errorMessage = nil
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        // 刚启动时若端点尚未就绪，先等待最优线路解析
        if APIClient.shared.baseURL.isEmpty {
            _ = await EndpointRouter.shared.resolveBestEndpoint()
        }

        do {
            let res = try await APIClient.shared.fetchFolder(
                path: currentPath,
                sortTracksBy: sortTracksBy,
                trackSortReverse: trackSortReverse,
                sortFoldersBy: sortFoldersBy,
                folderSortReverse: folderSortReverse,
                start: 0,
                limit: -1
            )
            let resolved = (res.path?.isEmpty == false) ? res.path! : currentPath
            currentPath = resolved
            folders = res.folders
            tracks = res.tracks

            FolderMemoryCache.shared.set(
                FolderMemoryCache.Entry(
                    resolvedPath: resolved,
                    folders: res.folders,
                    tracks: res.tracks,
                    cachedAt: Date()
                ),
                for: cacheKey
            )
        } catch is CancellationError {
            return
        } catch {
            if (error as? URLError)?.code == .cancelled {
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    /// 获取当前目录及所有子目录下的曲目并开始播放
    func playAllInCurrentFolder(shuffle: Bool = false) async {
        let activeTracks = filteredTracks
        if !filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !activeTracks.isEmpty {
            if shuffle {
                PlaybackManager.shared.shuffleAndPlay(activeTracks, source: "fo:\(currentPath)")
            } else {
                PlaybackManager.shared.playTracks(activeTracks, startingAt: 0, source: "fo:\(currentPath)")
            }
            return
        }

        await Self.playFolder(path: currentPath, fallbackTracks: tracks, shuffle: shuffle)
    }

    static func playFolder(path: String, fallbackTracks: [Track] = [], shuffle: Bool = false) async {
        if path == "$home" || path.hasPrefix("$") {
            guard !fallbackTracks.isEmpty else { return }
            if shuffle {
                PlaybackManager.shared.shuffleAndPlay(fallbackTracks, source: "fo:\(path)")
            } else {
                PlaybackManager.shared.playTracks(fallbackTracks, startingAt: 0, source: "fo:\(path)")
            }
            return
        }

        do {
            let allTracks = try await APIClient.shared.fetchAllTracksInFolder(path: path)
            let list = allTracks.isEmpty ? fallbackTracks : allTracks
            guard !list.isEmpty else { return }
            if shuffle {
                PlaybackManager.shared.shuffleAndPlay(list, source: "fo:\(path)")
            } else {
                PlaybackManager.shared.playTracks(list, startingAt: 0, source: "fo:\(path)")
            }
        } catch {
            guard !fallbackTracks.isEmpty else { return }
            if shuffle {
                PlaybackManager.shared.shuffleAndPlay(fallbackTracks, source: "fo:\(path)")
            } else {
                PlaybackManager.shared.playTracks(fallbackTracks, startingAt: 0, source: "fo:\(path)")
            }
        }
    }

    /// 离线下载当前目录（含子目录）全部曲目
    func downloadAllInCurrentFolder() async {
        await Self.downloadFolder(path: currentPath, fallbackTracks: tracks)
    }

    static func downloadFolder(path: String, fallbackTracks: [Track] = []) async {
        if !path.hasPrefix("$"),
           let all = try? await APIClient.shared.fetchAllTracksInFolder(path: path),
           !all.isEmpty {
            AudioCacheManager.shared.downloadTracks(all)
        } else if !fallbackTracks.isEmpty {
            AudioCacheManager.shared.downloadTracks(fallbackTracks)
        }
    }
}
