import SwiftUI

/// 歌单列表与管理页面（支持新建、置顶、重命名、删除、查看系统智能歌单）
struct PlaylistsView: View {
    @ObservedObject var playlistVM: PlaylistViewModel
    @State private var showCreateSheet: Bool = false
    @State private var playlistToRename: Playlist?

    var body: some View {
        NavigationView {
            List {
                // 系统内置动态歌单
                Section(header: Text("智能歌单")) {
                    NavigationLink {
                        PlaylistDetailView(
                            playlistID: "recentlyplayed",
                            initialTitle: "最近播放",
                            isSystem: true,
                            playlistVM: playlistVM
                        )
                    } label: {
                        Label("最近播放", systemImage: "clock.arrow.circlepath")
                    }

                    NavigationLink {
                        PlaylistDetailView(
                            playlistID: "recentlyadded",
                            initialTitle: "最近添加",
                            isSystem: true,
                            playlistVM: playlistVM
                        )
                    } label: {
                        Label("最近添加", systemImage: "sparkles")
                    }
                }

                // 用户自建歌单
                Section(header: Text("我的歌单 (\(playlistVM.playlists.count))")) {
                    if playlistVM.isLoading && playlistVM.playlists.isEmpty {
                        ProgressView("正在加载歌单...")
                    } else if playlistVM.playlists.isEmpty {
                        Text("还没有歌单，点击右上角 + 创建一个吧")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(playlistVM.playlists) { playlist in
                            NavigationLink {
                                PlaylistDetailView(
                                    playlistID: playlist.id,
                                    initialTitle: playlist.name,
                                    isSystem: playlist.isSystemPlaylist,
                                    playlistVM: playlistVM
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(source: .playlist(playlist: playlist), cornerRadius: 8)
                                        .frame(width: 52, height: 52)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(playlist.name)
                                                .font(.body)
                                                .bold()
                                                .lineLimit(1)
                                            if playlist.pinned {
                                                Image(systemName: "pin.fill")
                                                    .font(.caption2)
                                                    .foregroundColor(.accentColor)
                                            }
                                        }
                                        Text("\(playlist.count) 首歌曲")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if !playlist.isSystemPlaylist {
                                    Button(role: .destructive) {
                                        Task { await playlistVM.deletePlaylist(playlist) }
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }

                                    Button {
                                        playlistToRename = playlist
                                    } label: {
                                        Label("重命名", systemImage: "pencil")
                                    }
                                    .tint(.orange)
                                }
                            }
                            .swipeActions(edge: .leading) {
                                if !playlist.isSystemPlaylist {
                                    Button {
                                        Task { await playlistVM.togglePin(playlist) }
                                    } label: {
                                        Label(playlist.pinned ? "取消置顶" : "置顶", systemImage: playlist.pinned ? "pin.slash" : "pin")
                                    }
                                    .tint(.accentColor)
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
            .navigationTitle("歌单")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showCreateSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .refreshable {
                await playlistVM.loadPlaylists()
            }
            .task {
                if playlistVM.playlists.isEmpty {
                    await playlistVM.loadPlaylists()
                }
            }
            .sheet(isPresented: $showCreateSheet) {
                PlaylistNameEditorSheet(
                    title: "新建歌单",
                    initialName: "",
                    confirmTitle: "创建"
                ) { newName in
                    _ = await playlistVM.createPlaylist(name: newName)
                }
            }
            .sheet(item: $playlistToRename) { target in
                PlaylistNameEditorSheet(
                    title: "重命名歌单",
                    initialName: target.name,
                    confirmTitle: "保存"
                ) { newName in
                    _ = await playlistVM.renamePlaylist(target, newName: newName)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// 歌单新建 / 重命名通用弹窗（100% 兼容 iOS 15）
struct PlaylistNameEditorSheet: View {
    let title: String
    let initialName: String
    let confirmTitle: String
    let onConfirm: (String) async -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var name: String = ""
    @State private var isSubmitting: Bool = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("歌单名称")) {
                    TextField("请输入歌单名称", text: $name)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) {
                        Task {
                            isSubmitting = true
                            await onConfirm(name)
                            isSubmitting = false
                            presentationMode.wrappedValue.dismiss()
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSubmitting)
                }
            }
            .onAppear {
                name = initialName
            }
        }
    }
}
