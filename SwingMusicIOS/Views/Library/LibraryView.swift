import SwiftUI

/// 音乐库主页：切换 专辑 / 艺人 / 收藏 / 离线下载
struct LibraryView: View {
    @ObservedObject var libraryVM: LibraryViewModel
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var cache = AudioCacheManager.shared

    enum Segment: Int {
        case albums = 0
        case artists = 1
        case favorites = 2
        case offline = 3
    }

    @State private var selectedSegment: Segment = .albums

    private let gridColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("分类", selection: $selectedSegment) {
                    Text("专辑").tag(Segment.albums)
                    Text("艺人").tag(Segment.artists)
                    Text("收藏").tag(Segment.favorites)
                    Text("离线 (\(cache.offlineRecords.count))").tag(Segment.offline)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                switch selectedSegment {
                case .albums:
                    albumsGrid
                case .artists:
                    artistsList
                case .favorites:
                    FavoritesDetailView(libraryVM: libraryVM, playlistVM: playlistVM, embedded: true)
                case .offline:
                    OfflineView(playlistVM: playlistVM, embedded: true)
                }
            }
            .navigationTitle("音乐库")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    sortMenu
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var albumsGrid: some View {
        ScrollView {
            LazyVGrid(columns: gridColumns, spacing: 16) {
                ForEach(libraryVM.albums) { album in
                    NavigationLink {
                        AlbumDetailView(albumhash: album.albumhash, initialTitle: album.title, playlistVM: playlistVM)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ArtworkView(source: .album(image: album.image, albumhash: album.albumhash, size: "medium"), cornerRadius: 10)
                                .aspectRatio(1, contentMode: .fit)
                            Text(album.title)
                                .font(.subheadline)
                                .bold()
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text(album.artistNames)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if album.id == libraryVM.albums.last?.id {
                            Task { await libraryVM.loadAlbums(reset: false) }
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)

            if libraryVM.isLoadingAlbums {
                ProgressView()
                    .padding()
            }

            Spacer(minLength: 80)
        }
        .refreshable {
            await libraryVM.loadAlbums(reset: true)
        }
        .task {
            if libraryVM.albums.isEmpty {
                await libraryVM.loadAlbums(reset: true)
            }
        }
    }

    private var artistsList: some View {
        List {
            ForEach(libraryVM.artists) { artist in
                NavigationLink {
                    ArtistDetailView(artisthash: artist.artisthash, initialName: artist.name, playlistVM: playlistVM)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(source: .artist(image: artist.image, size: "small"), isCircular: true)
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(artist.name)
                                .font(.body)
                                .bold()
                            if let help = artist.helpText, !help.isEmpty {
                                Text(help)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                .onAppear {
                    if artist.id == libraryVM.artists.last?.id {
                        Task { await libraryVM.loadArtists(reset: false) }
                    }
                }
            }

            if libraryVM.isLoadingArtists {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            }

            Color.clear.frame(height: 60).listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .refreshable {
            await libraryVM.loadArtists(reset: true)
        }
        .task {
            if libraryVM.artists.isEmpty {
                await libraryVM.loadArtists(reset: true)
            }
        }
    }

    @ViewBuilder
    private var sortMenu: some View {
        if selectedSegment == .albums {
            Menu {
                albumSortButton("最近添加", key: "created_date")
                albumSortButton("专辑名称", key: "title")
                albumSortButton("发行年份", key: "date")
                albumSortButton("播放次数", key: "playcount")
                Divider()
                Button {
                    libraryVM.albumSortReverse.toggle()
                    Task { await libraryVM.loadAlbums(reset: true) }
                } label: {
                    Label(libraryVM.albumSortReverse ? "切换正序" : "切换倒序", systemImage: "arrow.up.arrow.down")
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down.circle")
            }
        } else if selectedSegment == .artists {
            Menu {
                artistSortButton("艺人名称", key: "name")
                artistSortButton("专辑数", key: "albumcount")
                artistSortButton("歌曲数", key: "trackcount")
                artistSortButton("播放次数", key: "playcount")
                Divider()
                Button {
                    libraryVM.artistSortReverse.toggle()
                    Task { await libraryVM.loadArtists(reset: true) }
                } label: {
                    Label(libraryVM.artistSortReverse ? "切换正序" : "切换倒序", systemImage: "arrow.up.arrow.down")
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down.circle")
            }
        }
    }

    private func albumSortButton(_ title: String, key: String) -> some View {
        Button {
            libraryVM.albumSortBy = key
            Task { await libraryVM.loadAlbums(reset: true) }
        } label: {
            HStack {
                Text(title)
                if libraryVM.albumSortBy == key { Image(systemName: "checkmark") }
            }
        }
    }

    private func artistSortButton(_ title: String, key: String) -> some View {
        Button {
            libraryVM.artistSortBy = key
            Task { await libraryVM.loadArtists(reset: true) }
        } label: {
            HStack {
                Text(title)
                if libraryVM.artistSortBy == key { Image(systemName: "checkmark") }
            }
        }
    }
}

/// 收藏列表子视图（可独立跳转，也可嵌入音乐库）
struct FavoritesDetailView: View {
    @ObservedObject var libraryVM: LibraryViewModel
    @ObservedObject var playlistVM: PlaylistViewModel
    var embedded: Bool = false

    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var cache = AudioCacheManager.shared
    @State private var trackForPlaylist: Track?
    @State private var offlineSyncTip: String?

    private var offlineFavoriteCount: Int {
        libraryVM.favoriteTracks.filter { cache.isDownloaded(trackhash: $0.trackhash) }.count
    }

    private var missingOfflineFavorites: [Track] {
        libraryVM.favoriteTracks.filter { !cache.isDownloaded(trackhash: $0.trackhash) }
    }

    var body: some View {
        List {
            if !libraryVM.favoriteTracks.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                playback.playTracks(libraryVM.favoriteTracks, startingAt: 0, source: "fav:tracks")
                            } label: {
                                Label("全部播放", systemImage: "play.fill")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                playback.shuffleAndPlay(libraryVM.favoriteTracks, source: "fav:tracks")
                            } label: {
                                Label("随机", systemImage: "shuffle")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }

                        // 一键离线同步所有收藏歌曲
                        Button {
                            let pending = missingOfflineFavorites
                            if !pending.isEmpty {
                                cache.downloadTracks(pending)
                                offlineSyncTip = "已将 \(pending.count) 首未离线收藏加入下载队列"
                            } else {
                                offlineSyncTip = "所有收藏歌曲均已离线保存"
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: missingOfflineFavorites.isEmpty ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                                    .foregroundColor(missingOfflineFavorites.isEmpty ? .green : .accentColor)
                                Text(missingOfflineFavorites.isEmpty ? "已全部离线保存" : "一键离线全部收藏（待下载 \(missingOfflineFavorites.count) 首）")
                                    .font(.subheadline)
                                    .foregroundColor(.primary)
                                Spacer()
                                Text("\(offlineFavoriteCount)/\(libraryVM.favoriteTracks.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)

                        if let tip = offlineSyncTip {
                            Text(tip)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section(header: Text("收藏歌曲 (\(libraryVM.favoriteTracks.count))")) {
                    ForEach(Array(libraryVM.favoriteTracks.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(
                            track: track,
                            onTap: {
                                playback.playTracks(libraryVM.favoriteTracks, startingAt: idx, source: "fav:tracks")
                            },
                            onAddToPlaylist: { t in trackForPlaylist = t }
                        )
                    }
                }
            }

            if !libraryVM.favoriteAlbums.isEmpty {
                Section(header: Text("收藏专辑 (\(libraryVM.favoriteAlbums.count))")) {
                    ForEach(libraryVM.favoriteAlbums) { album in
                        NavigationLink {
                            AlbumDetailView(albumhash: album.albumhash, initialTitle: album.title, playlistVM: playlistVM)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(source: .album(image: album.image, albumhash: album.albumhash, size: "small"), cornerRadius: 6)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading) {
                                    Text(album.title).lineLimit(1)
                                    Text(album.artistNames).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }

            if !libraryVM.favoriteArtists.isEmpty {
                Section(header: Text("收藏艺人 (\(libraryVM.favoriteArtists.count))")) {
                    ForEach(libraryVM.favoriteArtists) { artist in
                        NavigationLink {
                            ArtistDetailView(artisthash: artist.artisthash, initialName: artist.name, playlistVM: playlistVM)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(source: .artist(image: artist.image, size: "small"), isCircular: true)
                                    .frame(width: 44, height: 44)
                                Text(artist.name)
                            }
                        }
                    }
                }
            }

            if !libraryVM.isLoadingFavorites && libraryVM.favoriteTracks.isEmpty && libraryVM.favoriteAlbums.isEmpty && libraryVM.favoriteArtists.isEmpty {
                Text("还没有收藏内容")
                    .foregroundColor(.secondary)
            }

            Section {
                Color.clear.frame(height: 60).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(embedded ? "音乐库" : "我的收藏")
        .refreshable {
            await libraryVM.loadFavorites()
        }
        .task {
            await libraryVM.loadFavorites()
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
}
