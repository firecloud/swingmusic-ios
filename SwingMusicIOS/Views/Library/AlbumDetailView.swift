import SwiftUI

/// 专辑详情页
struct AlbumDetailView: View {
    let albumhash: String
    let initialTitle: String
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var cache = AudioCacheManager.shared

    @State private var detail: AlbumDetailResponse?
    @State private var isLoading: Bool = false
    @State private var isFavorite: Bool = false
    @State private var showAddAlbumToPlaylist: Bool = false
    @State private var trackForPlaylist: Track?

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    ArtworkView(
                        source: .album(
                            image: detail?.info.image ?? "\(albumhash).webp",
                            albumhash: albumhash,
                            size: "large"
                        ),
                        cornerRadius: 14
                    )
                    .frame(width: 190, height: 190)
                    .shadow(color: Color.black.opacity(0.22), radius: 12, x: 0, y: 6)

                    VStack(spacing: 4) {
                        Text(detail?.info.title ?? initialTitle)
                            .font(.title2)
                            .bold()
                            .multilineTextAlignment(.center)

                        if let artists = detail?.info.albumartists, let first = artists.first {
                            NavigationLink {
                                ArtistDetailView(artisthash: first.artisthash, initialName: first.name, playlistVM: playlistVM)
                            } label: {
                                Text(detail?.info.artistNames ?? "")
                                    .font(.subheadline)
                                    .foregroundColor(.accentColor)
                            }
                            .buttonStyle(.plain)
                        }

                        if let info = detail?.info {
                            HStack(spacing: 8) {
                                if let year = info.releaseYearText { Text(year) }
                                Text("\(detail?.tracks.count ?? 0) 首")
                                if let dur = info.duration, dur > 0 {
                                    Text(Track.formatTime(Double(dur)))
                                }
                            }
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            if let tracks = detail?.tracks {
                                playback.playTracks(tracks, startingAt: 0, source: "al:\(albumhash)")
                            }
                        } label: {
                            Label("播放", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(detail?.tracks.isEmpty ?? true)

                        Button {
                            if let tracks = detail?.tracks {
                                playback.shuffleAndPlay(tracks, source: "al:\(albumhash)")
                            }
                        } label: {
                            Label("随机", systemImage: "shuffle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(detail?.tracks.isEmpty ?? true)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            if let tracks = detail?.tracks, !tracks.isEmpty {
                Section(header: Text("曲目")) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(
                            track: track,
                            showArtwork: false,
                            trackNumber: track.track ?? (idx + 1),
                            onTap: {
                                playback.playTracks(tracks, startingAt: idx, source: "al:\(albumhash)")
                            },
                            onAddToPlaylist: { t in trackForPlaylist = t }
                        )
                    }
                }
            } else if isLoading {
                Section {
                    ProgressView("正在加载专辑...")
                }
            }

            if let copyright = detail?.copyright, !copyright.isEmpty {
                Section {
                    Text(copyright)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            Section {
                Color.clear.frame(height: 60).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(detail?.info.title ?? initialTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    Task {
                        let next = !isFavorite
                        try? await APIClient.shared.setFavorite(hash: albumhash, type: "album", isFavorite: next)
                        isFavorite = next
                    }
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .foregroundColor(isFavorite ? .red : .primary)
                }

                Menu {
                    Button {
                        if let tracks = detail?.tracks {
                            cache.downloadTracks(tracks)
                        }
                    } label: {
                        Label("离线下载整张专辑", systemImage: "arrow.down.circle")
                    }

                    Button {
                        showAddAlbumToPlaylist = true
                    } label: {
                        Label("整张专辑添加到歌单", systemImage: "plus.rectangle.on.folder")
                    }

                    Button {
                        if let tracks = detail?.tracks {
                            playback.appendToQueue(tracks)
                        }
                    } label: {
                        Label("加入播放队列", systemImage: "text.append")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task {
            await load()
        }
        .sheet(isPresented: $showAddAlbumToPlaylist) {
            AddToPlaylistSheet(
                itemType: "album",
                itemHash: albumhash,
                itemTitle: detail?.info.title ?? initialTitle,
                playlistVM: playlistVM
            )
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

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await APIClient.shared.fetchAlbumDetail(albumhash: albumhash) {
            detail = res
            isFavorite = res.info.isFavorite
        }
    }
}
