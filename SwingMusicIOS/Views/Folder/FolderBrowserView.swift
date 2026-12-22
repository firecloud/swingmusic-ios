import SwiftUI

/// Swing Music 特色文件夹层级浏览页面
/// 支持：目录钻取、返回上级/根目录、歌曲排序、整目录播放/随机/离线下载/保存为歌单
struct FolderBrowserView: View {
    var initialPath: String = "$home"
    @ObservedObject var playlistVM: PlaylistViewModel
    @StateObject private var vm = FolderBrowserViewModel()
    @ObservedObject private var playback = PlaybackManager.shared

    @State private var trackForPlaylist: Track?
    @State private var showSaveFolderSheet: Bool = false
    @State private var didInitialLoad: Bool = false

    var body: some View {
        Group {
            if initialPath == "$home" {
                NavigationView {
                    folderListContent
                }
                .navigationViewStyle(.stack)
            } else {
                folderListContent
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
        .sheet(isPresented: $showSaveFolderSheet) {
            SaveFolderAsPlaylistSheet(
                folderPath: vm.currentPath,
                defaultName: vm.displayTitle,
                playlistVM: playlistVM
            )
        }
    }

    private var folderListContent: some View {
        List {
            // 路径栏与返回上级
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(vm.currentPath)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(2)

                    HStack(spacing: 10) {
                        if vm.canGoUp {
                            Button {
                                Task { await vm.goUp() }
                            } label: {
                                Label("返回上级", systemImage: "arrow.up.left")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)
                        }

                        if vm.currentPath != "$home" {
                            Button {
                                Task { await vm.navigateToRoot() }
                            } label: {
                                Label("根目录", systemImage: "house")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                        }

                        Spacer()

                        if !vm.tracks.isEmpty || !vm.currentPath.hasPrefix("$") {
                            Button {
                                Task { await vm.playAllInCurrentFolder(shuffle: false) }
                            } label: {
                                Label("播放全部", systemImage: "play.fill")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            if let err = vm.errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(err)
                            .font(.footnote)
                            .foregroundColor(.red)
                        Button("重试") {
                            Task { await vm.loadCurrentFolder() }
                        }
                    }
                }
            }

            if !vm.folders.isEmpty {
                Section(header: Text("子文件夹 (\(vm.folders.count))")) {
                    ForEach(vm.folders) { folder in
                        Button {
                            Task { await vm.openFolder(folder) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: folderIcon(for: folder))
                                    .font(.title2)
                                    .foregroundColor(.accentColor)
                                    .frame(width: 34)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(folder.name)
                                        .font(.body)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    if folder.trackcount > 0 {
                                        Text("\(folder.trackcount) 首歌曲")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !vm.tracks.isEmpty {
                Section(header: Text("歌曲 (\(vm.tracks.count))")) {
                    ForEach(Array(vm.tracks.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(
                            track: track,
                            onTap: {
                                playback.playTracks(vm.tracks, startingAt: idx, source: "fo:\(vm.currentPath)")
                            },
                            onAddToPlaylist: { t in
                                trackForPlaylist = t
                            }
                        )
                    }
                }
            } else if !vm.isLoading && vm.folders.isEmpty && vm.errorMessage == nil {
                Section {
                    Text("当前文件夹下没有音频文件")
                        .foregroundColor(.secondary)
                }
            }

            // 为底部迷你播放器预留空间
            Section {
                Color.clear.frame(height: 60).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(vm.displayTitle)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Menu("歌曲排序") {
                        ForEach(FolderBrowserViewModel.trackSortOptions, id: \.key) { opt in
                            Button {
                                vm.sortTracksBy = opt.key
                                Task { await vm.loadCurrentFolder() }
                            } label: {
                                HStack {
                                    Text(opt.title)
                                    if vm.sortTracksBy == opt.key {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                        Divider()
                        Button {
                            vm.trackSortReverse.toggle()
                            Task { await vm.loadCurrentFolder() }
                        } label: {
                            Label(vm.trackSortReverse ? "切换为正序" : "切换为倒序", systemImage: "arrow.up.arrow.down")
                        }
                    }

                    Divider()

                    Button {
                        Task { await vm.playAllInCurrentFolder(shuffle: true) }
                    } label: {
                        Label("随机播放当前目录", systemImage: "shuffle")
                    }

                    Button {
                        Task { await vm.downloadAllInCurrentFolder() }
                    } label: {
                        Label("离线下载当前目录", systemImage: "arrow.down.circle")
                    }

                    if !vm.currentPath.hasPrefix("$") {
                        Button {
                            showSaveFolderSheet = true
                        } label: {
                            Label("将目录保存为歌单", systemImage: "plus.rectangle.on.folder")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .overlay {
            if vm.isLoading && vm.folders.isEmpty && vm.tracks.isEmpty {
                ProgressView("正在读取目录...")
            }
        }
        .refreshable {
            await vm.loadCurrentFolder()
        }
        .task {
            if !didInitialLoad {
                didInitialLoad = true
                await vm.loadFolder(path: initialPath, pushHistory: false)
            }
        }
    }

    private func folderIcon(for folder: FolderItem) -> String {
        if folder.path == "$favorites" { return "heart.fill" }
        if folder.path.hasPrefix("$playlist") { return "music.note.list" }
        return "folder.fill"
    }
}

/// 将文件夹保存为新歌单弹窗（iOS 15 兼容）
private struct SaveFolderAsPlaylistSheet: View {
    let folderPath: String
    let defaultName: String
    @ObservedObject var playlistVM: PlaylistViewModel
    @Environment(\.presentationMode) private var presentationMode

    @State private var name: String = ""
    @State private var isSaving: Bool = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("新歌单名称")) {
                    TextField("输入歌单名称", text: $name)
                }
                Section(header: Text("来源目录")) {
                    Text(folderPath)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("保存目录为歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            isSaving = true
                            let ok = await playlistVM.saveFolderAsPlaylist(folderPath: folderPath, playlistName: name)
                            isSaving = false
                            if ok {
                                presentationMode.wrappedValue.dismiss()
                            }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
            .onAppear {
                if name.isEmpty { name = defaultName }
            }
        }
    }
}
