import Foundation

/// 歌单管理 ViewModel（新建、重命名、置顶、删除、加歌、删歌）
@MainActor
final class PlaylistViewModel: ObservableObject {
    @Published var playlists: [Playlist] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?

    func loadPlaylists() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let list = try await APIClient.shared.fetchPlaylists()
            // 置顶歌单优先显示
            playlists = list.sorted { lhs, rhs in
                if lhs.pinned != rhs.pinned { return lhs.pinned }
                return false
            }
        } catch is CancellationError {
            return
        } catch {
            if (error as? URLError)?.code == .cancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    func createPlaylist(name: String) async -> Playlist? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        errorMessage = nil
        do {
            let created = try await APIClient.shared.createPlaylist(name: trimmed)
            await loadPlaylists()
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func renamePlaylist(_ playlist: Playlist, newName: String) async -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !playlist.isSystemPlaylist else { return false }
        do {
            try await APIClient.shared.updatePlaylist(playlistID: playlist.id, name: trimmed, settings: playlist.settings)
            await loadPlaylists()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func deletePlaylist(_ playlist: Playlist) async {
        guard !playlist.isSystemPlaylist else { return }
        do {
            try await APIClient.shared.deletePlaylist(playlistID: playlist.id)
            playlists.removeAll { $0.id == playlist.id }
        } catch is CancellationError {
            return
        } catch {
            if (error as? URLError)?.code == .cancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    func togglePin(_ playlist: Playlist) async {
        guard !playlist.isSystemPlaylist else { return }
        do {
            try await APIClient.shared.togglePinPlaylist(playlistID: playlist.id)
            await loadPlaylists()
        } catch is CancellationError {
            return
        } catch {
            if (error as? URLError)?.code == .cancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    func addTrack(_ track: Track, to playlist: Playlist) async -> Bool {
        do {
            try await APIClient.shared.addToPlaylist(playlistID: playlist.id, itemType: "tracks", itemHash: track.trackhash)
            await loadPlaylists()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func addAlbum(_ albumhash: String, to playlist: Playlist) async -> Bool {
        do {
            try await APIClient.shared.addToPlaylist(playlistID: playlist.id, itemType: "album", itemHash: albumhash)
            await loadPlaylists()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func saveFolderAsPlaylist(folderPath: String, playlistName: String) async -> Bool {
        let trimmed = playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do {
            _ = try await APIClient.shared.saveItemAsPlaylist(playlistName: trimmed, itemType: "folder", itemHash: folderPath)
            await loadPlaylists()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
