import SwiftUI

/// 艺人详情页（热门曲目、专辑、单曲/EP、收藏）
struct ArtistDetailView: View {
    let artisthash: String
    let initialName: String
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var playback = PlaybackManager.shared

    @State private var detail: ArtistDetailResponse?
    @State private var similarArtists: [Artist] = []
    @State private var isLoading: Bool = false
    @State private var isFavorite: Bool = false
    @State private var trackForPlaylist: Track?

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    ArtworkView(
                        source: .artist(image: detail?.artist.image ?? "\(artisthash).webp", size: "large"),
                        isCircular: true
                    )
                    .frame(width: 140, height: 140)
                    .shadow(color: Color.black.opacity(0.2), radius: 10, x: 0, y: 4)

                    Text(detail?.artist.name ?? initialName)
                        .font(.title2)
                        .bold()

                    if let a = detail?.artist {
                        Text("\(a.albumcount ?? 0) 张专辑 · \(a.trackcount ?? 0) 首歌曲")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    HStack(spacing: 12) {
                        Button {
                            if let tracks = detail?.tracks {
                                playback.playTracks(tracks, startingAt: 0, source: "ar:\(artisthash)")
                            }
                        } label: {
                            Label("播放热门", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(detail?.tracks.isEmpty ?? true)

                        Button {
                            Task {
                                if let all = try? await APIClient.shared.fetchArtistAllTracks(artisthash: artisthash), !all.isEmpty {
                                    playback.shuffleAndPlay(all, source: "ar:\(artisthash)")
                                } else if let tracks = detail?.tracks {
                                    playback.shuffleAndPlay(tracks, source: "ar:\(artisthash)")
                                }
                            }
                        } label: {
                            Label("随机全部", systemImage: "shuffle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            if let tracks = detail?.tracks, !tracks.isEmpty {
                Section(header: Text("热门歌曲")) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(
                            track: track,
                            onTap: {
                                playback.playTracks(tracks, startingAt: idx, source: "ar:\(artisthash)")
                            },
                            onAddToPlaylist: { t in trackForPlaylist = t }
                        )
                    }
                }
            }

            if let albums = detail?.albums.albums, !albums.isEmpty {
                albumSection(title: "专辑", albums: albums)
            }

            if let singles = detail?.albums.singlesAndEPs, !singles.isEmpty {
                albumSection(title: "单曲与 EP", albums: singles)
            }

            if let comps = detail?.albums.compilations, !comps.isEmpty {
                albumSection(title: "精选与合辑", albums: comps)
            }

            if !similarArtists.isEmpty {
                Section(header: Text("相似艺人推荐")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(similarArtists) { simArtist in
                                NavigationLink {
                                    ArtistDetailView(artisthash: simArtist.artisthash, initialName: simArtist.name, playlistVM: playlistVM)
                                } label: {
                                    VStack(spacing: 6) {
                                        ArtworkView(source: .artist(image: simArtist.image, size: "medium"), isCircular: true)
                                            .frame(width: 84, height: 84)
                                        Text(simArtist.name)
                                            .font(.caption.bold())
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                    }
                                    .frame(width: 88)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if isLoading && detail == nil {
                Section {
                    ProgressView("正在加载艺人信息...")
                }
            }

            Section {
                Color.clear.frame(height: 60).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(detail?.artist.name ?? initialName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task {
                        let next = !isFavorite
                        try? await APIClient.shared.setFavorite(hash: artisthash, type: "artist", isFavorite: next)
                        isFavorite = next
                    }
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .foregroundColor(isFavorite ? .red : .primary)
                }
            }
        }
        .task {
            await load()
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

    private func albumSection(title: String, albums: [Album]) -> some View {
        Section(header: Text(title)) {
            ForEach(albums) { album in
                NavigationLink {
                    AlbumDetailView(albumhash: album.albumhash, initialTitle: album.title, playlistVM: playlistVM)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(source: .album(image: album.image, albumhash: album.albumhash, size: "small"), cornerRadius: 6)
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(album.title).lineLimit(1)
                            if let year = album.releaseYearText {
                                Text(year).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await APIClient.shared.fetchArtistDetail(artisthash: artisthash) {
            detail = res
            isFavorite = res.artist.isFavorite
        }
        if let sim = try? await APIClient.shared.fetchSimilarArtists(artisthash: artisthash, limit: 12) {
            similarArtists = sim.filter { $0.artisthash != artisthash }
        }
    }
}
