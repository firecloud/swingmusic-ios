import SwiftUI

/// 专辑详情页（含批量多选、其他版本展示与相似专辑推荐）
struct AlbumDetailView: View {
    let albumhash: String
    let initialTitle: String
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var cache = AudioCacheManager.shared

    @State private var detail: AlbumDetailResponse?
    @State private var similarAlbums: [Album] = []
    @State private var isLoading: Bool = false
    @State private var isFavorite: Bool = false
    @State private var showAddAlbumToPlaylist: Bool = false
    @State private var trackForPlaylist: Track?

    // 批量多选状态
    @State private var isSelecting: Bool = false
    @State private var selectedTrackHashes: Set<String> = []
    @State private var batchPayload: BatchPlaylistPayload?

    var body: some View {
        VStack(spacing: 0) {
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
                                .font(.title2.bold())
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

                        if !isSelecting {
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
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                if let tracks = detail?.tracks, !tracks.isEmpty {
                    Section(header: HStack {
                        Text(isSelecting ? "已选 \(selectedTrackHashes.count) / \(tracks.count) 首" : "曲目")
                        Spacer()
                        if isSelecting {
                            Button(selectedTrackHashes.count == tracks.count ? "取消全选" : "全选") {
                                if selectedTrackHashes.count == tracks.count {
                                    selectedTrackHashes.removeAll()
                                } else {
                                    selectedTrackHashes = Set(tracks.map(\.trackhash))
                                }
                            }
                            .font(.caption)
                        }
                    }) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                            if isSelecting {
                                SelectableTrackRowView(
                                    track: track,
                                    isSelected: selectedTrackHashes.contains(track.trackhash),
                                    showArtwork: false,
                                    trackNumber: track.track ?? (idx + 1)
                                ) {
                                    toggleSelection(track.trackhash)
                                }
                            } else {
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
                    }
                } else if isLoading {
                    Section {
                        ProgressView("正在加载专辑...")
                    }
                }

                if let otherVersions = detail?.otherVersions, !otherVersions.isEmpty {
                    relatedAlbumsSection(title: "其他版本", albums: otherVersions)
                }

                if !similarAlbums.isEmpty {
                    relatedAlbumsSection(title: "相似专辑推荐", albums: similarAlbums)
                }

                if let copyright = detail?.copyright, !copyright.isEmpty {
                    Section {
                        Text(copyright)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Section {
                    Color.clear.frame(height: 68).listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)

            if isSelecting {
                BatchActionToolbar(
                    selectedCount: selectedTrackHashes.count,
                    onAddToPlaylist: {
                        let hashes = selectedTracks.map(\.trackhash).joined(separator: ",")
                        if !hashes.isEmpty {
                            batchPayload = BatchPlaylistPayload(hashes: hashes, title: "已选 \(selectedTracks.count) 首歌曲")
                        }
                    },
                    onAppendToQueue: {
                        playback.appendToQueue(selectedTracks)
                        exitSelection()
                    },
                    onDownload: {
                        cache.downloadTracks(selectedTracks)
                        exitSelection()
                    }
                )
            }
        }
        .navigationTitle(detail?.info.title ?? initialTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if isSelecting {
                    Button("完成") {
                        exitSelection()
                    }
                } else {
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
                            isSelecting = true
                            selectedTrackHashes.removeAll()
                        } label: {
                            Label("批量多选歌曲", systemImage: "checkmark.circle")
                        }
                        .disabled(detail?.tracks.isEmpty ?? true)

                        Divider()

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
        .sheet(item: $batchPayload) { payload in
            AddToPlaylistSheet(
                itemType: "tracks",
                itemHash: payload.hashes,
                itemTitle: payload.title,
                playlistVM: playlistVM
            )
        }
    }

    private func relatedAlbumsSection(title: String, albums: [Album]) -> some View {
        Section(header: Text(title)) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(albums) { album in
                        NavigationLink {
                            AlbumDetailView(albumhash: album.albumhash, initialTitle: album.title, playlistVM: playlistVM)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                ArtworkView(
                                    source: .album(image: album.image, albumhash: album.albumhash, size: "medium"),
                                    cornerRadius: 9
                                )
                                .frame(width: 112, height: 112)
                                Text(album.title)
                                    .font(.caption.bold())
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text(album.artistNames)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 112)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var selectedTracks: [Track] {
        (detail?.tracks ?? []).filter { selectedTrackHashes.contains($0.trackhash) }
    }

    private func toggleSelection(_ hash: String) {
        if selectedTrackHashes.contains(hash) {
            selectedTrackHashes.remove(hash)
        } else {
            selectedTrackHashes.insert(hash)
        }
    }

    private func exitSelection() {
        isSelecting = false
        selectedTrackHashes.removeAll()
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await APIClient.shared.fetchAlbumDetail(albumhash: albumhash) {
            detail = res
            isFavorite = res.info.isFavorite
            if let artistHash = res.info.albumartists.first?.artisthash, !artistHash.isEmpty {
                if let sim = try? await APIClient.shared.fetchSimilarAlbums(artisthash: artistHash, limit: 12) {
                    similarAlbums = sim.filter { $0.albumhash != albumhash }
                }
            }
        }
    }
}
