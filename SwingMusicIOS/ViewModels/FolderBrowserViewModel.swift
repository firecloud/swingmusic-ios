import Foundation

/// 文件夹层级浏览 ViewModel（Swing Music 核心特色）
@MainActor
final class FolderBrowserViewModel: ObservableObject {
    @Published var currentPath: String = "$home"
    @Published var pathHistory: [String] = []
    @Published var folders: [FolderItem] = []
    @Published var tracks: [Track] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?

    @Published var sortTracksBy: String = "default"
    @Published var trackSortReverse: Bool = false
    @Published var sortFoldersBy: String = "name"
    @Published var folderSortReverse: Bool = false

    static let trackSortOptions: [(key: String, title: String)] = [
        ("default", "默认"),
        ("title", "歌曲名"),
        ("album", "专辑"),
        ("artists", "艺人"),
        ("last_mod", "修改时间"),
        ("duration", "时长"),
        ("bitrate", "码率"),
        ("playcount", "播放次数")
    ]

    var displayTitle: String {
        if currentPath == "$home" { return "文件夹" }
        if currentPath == "$playlists" { return "歌单" }
        if currentPath == "$favorites" { return "收藏" }
        let trimmed = currentPath.hasSuffix("/") ? String(currentPath.dropLast()) : currentPath
        let last = URL(fileURLWithPath: trimmed).lastPathComponent
        return last.isEmpty ? currentPath : last
    }

    var canGoUp: Bool {
        !pathHistory.isEmpty
    }

    func loadCurrentFolder() async {
        await loadFolder(path: currentPath, pushHistory: false)
    }

    func openFolder(_ folder: FolderItem) async {
        await loadFolder(path: folder.path, pushHistory: true)
    }

    func navigateToRoot() async {
        pathHistory.removeAll()
        await loadFolder(path: "$home", pushHistory: false)
    }

    func goUp() async {
        guard let previous = pathHistory.popLast() else { return }
        await loadFolder(path: previous, pushHistory: false)
    }

    func loadFolder(path: String, pushHistory: Bool) async {
        if pushHistory && currentPath != path {
            pathHistory.append(currentPath)
        }
        currentPath = path
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let res = try await APIClient.shared.fetchFolder(
                path: path,
                sortTracksBy: sortTracksBy,
                trackSortReverse: trackSortReverse,
                sortFoldersBy: sortFoldersBy,
                folderSortReverse: folderSortReverse
            )
            if let resolvedPath = res.path, !resolvedPath.isEmpty {
                currentPath = resolvedPath
            }
            folders = res.folders
            tracks = res.tracks
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 获取当前目录及所有子目录下的曲目并开始播放
    func playAllInCurrentFolder(shuffle: Bool = false) async {
        if currentPath == "$home" || currentPath.hasPrefix("$") {
            if !tracks.isEmpty {
                if shuffle {
                    PlaybackManager.shared.shuffleAndPlay(tracks, source: "fo:\(currentPath)")
                } else {
                    PlaybackManager.shared.playTracks(tracks, startingAt: 0, source: "fo:\(currentPath)")
                }
            }
            return
        }

        do {
            let allTracks = try await APIClient.shared.fetchAllTracksInFolder(path: currentPath)
            let list = allTracks.isEmpty ? tracks : allTracks
            guard !list.isEmpty else { return }
            if shuffle {
                PlaybackManager.shared.shuffleAndPlay(list, source: "fo:\(currentPath)")
            } else {
                PlaybackManager.shared.playTracks(list, startingAt: 0, source: "fo:\(currentPath)")
            }
        } catch {
            if !tracks.isEmpty {
                PlaybackManager.shared.playTracks(tracks, startingAt: 0, source: "fo:\(currentPath)")
            }
        }
    }

    /// 离线下载当前目录下所有曲目（含子目录）
    func downloadAllInCurrentFolder() async {
        if !currentPath.hasPrefix("$"),
           let all = try? await APIClient.shared.fetchAllTracksInFolder(path: currentPath),
           !all.isEmpty {
            AudioCacheManager.shared.downloadTracks(all)
        } else {
            AudioCacheManager.shared.downloadTracks(tracks)
        }
    }
}
