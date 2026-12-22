import SwiftUI

/// 全局模糊搜索页（支持歌曲、专辑、艺人实时搜索，iOS 15 .searchable 原生体验）
struct SearchView: View {
    @ObservedObject var libraryVM: LibraryViewModel
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var playback = PlaybackManager.shared

    @State private var trackForPlaylist: Track?

    var body: some View {
        NavigationView {
            List {
                if libraryVM.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                            Text("搜索你的 Swing Music 音乐库")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            Text("支持歌曲名、专辑名、艺人名模糊匹配")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    }
                } else if libraryVM.isSearching && libraryVM.searchResult == nil {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView("正在搜索...")
                            Spacer()
                        }
                        .padding(.vertical, 20)
                    }
                } else if let result = libraryVM.searchResult {
                    if result.tracks.isEmpty && result.albums.isEmpty && result.artists.isEmpty {
                        Section {
                            Text("未找到与“\(libraryVM.searchQuery)”相关的结果")
                                .foregroundColor(.secondary)
                        }
                    }

                    if !result.tracks.isEmpty {
                        Section(header: Text("歌曲 (\(result.tracks.count))")) {
                            ForEach(Array(result.tracks.enumerated()), id: \.element.id) { idx, track in
                                TrackRowView(
                                    track: track,
                                    onTap: {
                                        playback.playTracks(result.tracks, startingAt: idx, source: "search")
                                    },
                                    onAddToPlaylist: { t in trackForPlaylist = t }
                                )
                            }
                        }
                    }

                    if !result.albums.isEmpty {
                        Section(header: Text("专辑 (\(result.albums.count))")) {
                            ForEach(result.albums) { album in
                                NavigationLink {
                                    AlbumDetailView(albumhash: album.albumhash, initialTitle: album.title, playlistVM: playlistVM)
                                } label: {
                                    HStack(spacing: 12) {
                                        ArtworkView(source: .album(image: album.image, albumhash: album.albumhash, size: "small"), cornerRadius: 6)
                                            .frame(width: 46, height: 46)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(album.title).lineLimit(1)
                                            Text(album.artistNames).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !result.artists.isEmpty {
                        Section(header: Text("艺人 (\(result.artists.count))")) {
                            ForEach(result.artists) { artist in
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
                } else if let err = libraryVM.searchError {
                    Section {
                        Text(err)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }

                Section {
                    Color.clear.frame(height: 60).listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("搜索")
            .searchable(text: $libraryVM.searchQuery, prompt: "搜索歌曲、专辑或艺人")
            .onChange(of: libraryVM.searchQuery) { newVal in
                libraryVM.scheduleSearch(query: newVal)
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
}
