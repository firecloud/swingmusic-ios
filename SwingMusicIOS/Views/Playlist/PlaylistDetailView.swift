import SwiftUI

/// 歌单详情页（播放、随机、重命名、批量离线下载、左滑移除歌曲）
struct PlaylistDetailView: View {
    let playlistID: String
    let initialTitle: String
    let isSystem: Bool
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var cache = AudioCacheManager.shared

    @State private var info: Playlist?
    @State private var tracks: [Track] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var showRenameSheet: Bool = false
    @State private var trackForPlaylist: Track?

    var body: some View {
        List {
            // 顶部封面与操作区
            Section {
                VStack(spacing: 14) {
                    if let p = info {
                        ArtworkView(source: .playlist(playlist: p), cornerRadius: 14)
                            .frame(width: 170, height: 170)
                            .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
                    }

                    VStack(spacing: 4) {
                        Text(info?.name ?? initialTitle)
                            .font(.title2)
                            .bold()
                            .multilineTextAlignment(.center)
                        Text("\(tracks.count) 首歌曲 · \(Track.formatTime(Double(totalDuration)))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    HStack(spacing: 12) {
                        Button {
                            playback.playTracks(tracks, startingAt: 0, source: "pl:\(playlistID)")
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(tracks.isEmpty)

                        Button {
                            playback.shuffleAndPlay(tracks, source: "pl:\(playlistID)")
                        } label: {
                            Label("随机播放", systemImage: "shuffle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(tracks.isEmpty)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            if let err = errorMessage {
                Section {
                    Text(err)
                        .font(.footnote)
                        .foregroundColor(.red)
                }
            }

            Section(header: Text("歌曲列表")) {
                if isLoading && tracks.isEmpty {
                    ProgressView("正在加载歌曲...")
                } else if tracks.isEmpty {
                    Text("歌单暂无歌曲")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(
                            track: track,
                            onTap: {
                                playback.playTracks(tracks, startingAt: idx, source: "pl:\(playlistID)")
                            },
                            onAddToPlaylist: { t in
                                trackForPlaylist = t
                            }
                        )
                        .swipeActions(edge: .trailing) {
                            if !isSystem {
                                Button(role: .destructive) {
                                    Task { await removeTrack(track, at: idx) }
                                } label: {
                                    Label("移出歌单", systemImage: "minus.circle")
                                }
                            }
                        }
                    }
                }
            }

            Section {
                Color.clear.frame(height: 60).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(info?.name ?? initialTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        cache.downloadTracks(tracks)
                    } label: {
                        Label("离线下载全部歌曲", systemImage: "arrow.down.circle")
                    }
                    .disabled(tracks.isEmpty)

                    if !isSystem, info != nil {
                        Button {
                            showRenameSheet = true
                        } label: {
                            Label("重命名歌单", systemImage: "pencil")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .refreshable {
            await loadDetail()
        }
        .task {
            await loadDetail()
        }
        .sheet(isPresented: $showRenameSheet) {
            if let p = info {
                PlaylistNameEditorSheet(
                    title: "重命名歌单",
                    initialName: p.name,
                    confirmTitle: "保存"
                ) { newName in
                    let ok = await playlistVM.renamePlaylist(p, newName: newName)
                    if ok {
                        await loadDetail()
                    }
                }
            }
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(
                itemType: "tracks",
                itemHash: track.trackhash,
                itemTitle: track.title,
                playlistVM: playlistVM
            )
        }
    }

    private var totalDuration: Int {
        tracks.reduce(0) { $0 + $1.duration }
    }

    private func loadDetail() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let res = try await APIClient.shared.fetchPlaylistDetail(playlistID: playlistID)
            info = res.info
            tracks = res.tracks
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func removeTrack(_ track: Track, at index: Int) async {
        do {
            try await APIClient.shared.removeTrackFromPlaylist(playlistID: playlistID, trackhash: track.trackhash, index: index)
            if index < tracks.count {
                tracks.remove(at: index)
            }
            await playlistVM.loadPlaylists()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
