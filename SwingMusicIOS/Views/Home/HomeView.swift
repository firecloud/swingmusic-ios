import SwiftUI

/// 首页视图（展示 Swing Music v3 服务端 /nothome/ 动态分组 + 离线快捷卡片）
struct HomeView: View {
    @ObservedObject var libraryVM: LibraryViewModel
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var cache = AudioCacheManager.shared
    @EnvironmentObject var session: SessionStore

    @State private var trackForPlaylist: Track?

    var body: some View {
        NavigationView {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    // 顶部快捷入口（离线下载 / 最近添加 / 听歌统计）
                    HStack(spacing: 10) {
                        NavigationLink {
                            OfflineView(playlistVM: playlistVM)
                        } label: {
                            quickCard(
                                title: "离线下载",
                                subtitle: "\(cache.offlineRecords.count) 首",
                                icon: "arrow.down.circle.fill",
                                color: .green
                            )
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            PlaylistDetailView(
                                playlistID: "recentlyadded",
                                initialTitle: "最近添加",
                                isSystem: true,
                                playlistVM: playlistVM
                            )
                        } label: {
                            quickCard(
                                title: "最近添加",
                                subtitle: "新入库",
                                icon: "sparkles",
                                color: .orange
                            )
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            StatsView(playlistVM: playlistVM)
                        } label: {
                            quickCard(
                                title: "听歌统计",
                                subtitle: "排行榜",
                                icon: "chart.bar.fill",
                                color: .indigo
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal)

                    if session.isOfflineOnlyMode {
                        VStack(spacing: 12) {
                            Image(systemName: "wifi.slash")
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                            Text("当前处于离线模式")
                                .font(.headline)
                            Text("你可以直接从上方“离线下载”中播放已保存的音乐，或在设置中登录服务器。")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else if libraryVM.isLoadingHome && libraryVM.homeSections.isEmpty {
                        ProgressView("正在加载首页...")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else if let error = libraryVM.homeError, libraryVM.homeSections.isEmpty {
                        VStack(spacing: 12) {
                            Text("加载失败")
                                .font(.headline)
                            Text(error)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button("重试") {
                                Task { await libraryVM.loadHome() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    } else {
                        ForEach(libraryVM.homeSections) { section in
                            sectionView(section)
                        }
                    }

                    Spacer(minLength: 80)
                }
                .padding(.top, 12)
            }
            .navigationTitle("首页")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .refreshable {
                if !session.isOfflineOnlyMode {
                    await libraryVM.loadHome()
                }
            }
            .task {
                if !session.isOfflineOnlyMode && libraryVM.homeSections.isEmpty {
                    await libraryVM.loadHome()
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
        .navigationViewStyle(.stack)
    }

    private func quickCard(title: String, subtitle: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.bold())
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(12)
    }

    private func sectionView(_ section: HomeSection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(section.title)
                    .font(.title3)
                    .bold()
                if !section.description.isEmpty {
                    Text(section.description)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(section.items) { item in
                        homeCard(item)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private func homeCard(_ item: HomeCardItem) -> some View {
        switch item {
        case .album(let album):
            NavigationLink {
                AlbumDetailView(albumhash: album.albumhash, initialTitle: album.title, playlistVM: playlistVM)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    ArtworkView(source: .album(image: album.image, albumhash: album.albumhash, size: "medium"), cornerRadius: 10)
                        .frame(width: 136, height: 136)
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
                .frame(width: 136)
            }
            .buttonStyle(.plain)

        case .artist(let artist):
            NavigationLink {
                ArtistDetailView(artisthash: artist.artisthash, initialName: artist.name, playlistVM: playlistVM)
            } label: {
                VStack(spacing: 6) {
                    ArtworkView(source: .artist(image: artist.image, size: "medium"), isCircular: true)
                        .frame(width: 120, height: 120)
                    Text(artist.name)
                        .font(.subheadline)
                        .bold()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                }
                .frame(width: 124)
            }
            .buttonStyle(.plain)

        case .track(let track):
            Button {
                playback.playTracks([track], startingAt: 0, source: "tr:\(track.trackhash)")
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    ZStack(alignment: .bottomTrailing) {
                        ArtworkView(source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "medium"), cornerRadius: 10)
                            .frame(width: 136, height: 136)
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                            .shadow(radius: 4)
                            .padding(8)
                    }
                    Text(track.title)
                        .font(.subheadline)
                        .bold()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(track.artistNames)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                .frame(width: 136)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    playback.playNextInQueue(track)
                } label: {
                    Label("下一首播放", systemImage: "text.insert")
                }
                Button {
                    trackForPlaylist = track
                } label: {
                    Label("添加到歌单", systemImage: "plus.rectangle.on.folder")
                }
                Button {
                    cache.downloadTrack(track)
                } label: {
                    Label("离线下载", systemImage: "arrow.down.circle")
                }
            }

        case .playlist(let playlist):
            NavigationLink {
                PlaylistDetailView(
                    playlistID: playlist.id,
                    initialTitle: playlist.name,
                    isSystem: playlist.isSystemPlaylist,
                    playlistVM: playlistVM
                )
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    ArtworkView(source: .playlist(playlist: playlist), cornerRadius: 10)
                        .frame(width: 136, height: 136)
                    Text(playlist.name)
                        .font(.subheadline)
                        .bold()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text("\(playlist.count) 首歌曲")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(width: 136)
            }
            .buttonStyle(.plain)

        case .folder(let path, let count):
            NavigationLink {
                FolderBrowserView(initialPath: path, playlistVM: playlistVM)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.15))
                            .frame(width: 136, height: 136)
                        Image(systemName: "folder.fill")
                            .font(.system(size: 46))
                            .foregroundColor(.accentColor)
                    }
                    Text(URL(fileURLWithPath: path).lastPathComponent)
                        .font(.subheadline)
                        .bold()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text("\(count) 首歌曲")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(width: 136)
            }
            .buttonStyle(.plain)

        case .favorite(let count, _):
            NavigationLink {
                FavoritesDetailView(libraryVM: libraryVM, playlistVM: playlistVM)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.red.opacity(0.15))
                            .frame(width: 136, height: 136)
                        Image(systemName: "heart.fill")
                            .font(.system(size: 46))
                            .foregroundColor(.red)
                    }
                    Text("我的收藏")
                        .font(.subheadline)
                        .bold()
                        .foregroundColor(.primary)
                    Text("\(count) 首歌曲")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(width: 136)
            }
            .buttonStyle(.plain)
        }
    }
}
