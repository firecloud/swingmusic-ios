import SwiftUI

/// Swing Music 文件夹浏览入口
/// - 根目录作为 Tab 时自带 NavigationView
/// - 每一级子目录通过原生 NavigationLink 压栈，实现：
///   1. 点进下一级自带平滑转场且自动从顶部开始显示
///   2. 随时从屏幕左边缘右滑或点击左上角返回上一级，无需滑回顶部
///   3. 返回上一级时自动保留原滚动位置并命中内存缓存秒显
struct FolderBrowserView: View {
    var initialPath: String = "$home"
    @ObservedObject var playlistVM: PlaylistViewModel

    var body: some View {
        if initialPath == "$home" {
            NavigationView {
                FolderPageView(
                    folderPath: initialPath,
                    initialTitle: "文件夹",
                    isRoot: true,
                    playlistVM: playlistVM
                )
            }
            .navigationViewStyle(.stack)
        } else {
            FolderPageView(
                folderPath: initialPath,
                initialTitle: FolderBrowserViewModel.title(for: initialPath),
                isRoot: false,
                playlistVM: playlistVM
            )
        }
    }
}

/// 单层文件夹内容页（每层目录独立实例，高性能流畅滚动 + 顶部吸顶操作栏）
struct FolderPageView: View {
    let folderPath: String
    let initialTitle: String
    let isRoot: Bool
    @ObservedObject var playlistVM: PlaylistViewModel

    @StateObject private var vm: FolderBrowserViewModel
    @State private var trackForPlaylist: Track?
    @State private var showSaveFolderSheet: Bool = false
    @State private var showFilterBar: Bool = false
    @State private var didInitialLoad: Bool = false

    // 批量多选状态
    @State private var isSelecting: Bool = false
    @State private var selectedTrackHashes: Set<String> = []
    @State private var batchPayload: BatchPlaylistPayload?

    init(folderPath: String, initialTitle: String, isRoot: Bool, playlistVM: PlaylistViewModel) {
        self.folderPath = folderPath
        self.initialTitle = initialTitle
        self.isRoot = isRoot
        self.playlistVM = playlistVM
        _vm = StateObject(wrappedValue: FolderBrowserViewModel(initialPath: folderPath))
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部吸顶路径面包屑与快捷播放操作栏（滚到最底部也随时可见）
            stickyHeaderBar

            Divider()

            if vm.isLoading && vm.folders.isEmpty && vm.tracks.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                        .scaleEffect(1.1)
                    Text("正在读取目录...")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(UIColor.systemGroupedBackground))
            } else {
                folderList
            }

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
                        PlaybackManager.shared.appendToQueue(selectedTracks)
                        exitSelection()
                    },
                    onDownload: {
                        AudioCacheManager.shared.downloadTracks(selectedTracks)
                        exitSelection()
                    }
                )
            }
        }
        .background(Color(UIColor.systemGroupedBackground))
        .navigationTitle(isRoot ? vm.displayTitle : initialTitle)
        .navigationBarTitleDisplayMode(isRoot ? .large : .inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if isSelecting {
                    Button("完成") {
                        exitSelection()
                    }
                } else {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showFilterBar.toggle()
                            if !showFilterBar { vm.filterText = "" }
                        }
                    } label: {
                        Image(systemName: showFilterBar ? "magnifyingglass.circle.fill" : "magnifyingglass")
                    }

                    folderMenu
                }
            }
        }
        .task {
            if !didInitialLoad {
                didInitialLoad = true
                await vm.load(forceRefresh: false)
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
        .sheet(item: $batchPayload) { payload in
            AddToPlaylistSheet(
                itemType: "tracks",
                itemHash: payload.hashes,
                itemTitle: payload.title,
                playlistVM: playlistVM
            )
        }
    }

    // MARK: - 吸顶路径与快捷操作栏

    private var stickyHeaderBar: some View {
        VStack(spacing: 8) {
            // 路径面包屑（横向可滑）+ 数量统计
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.fill")
                            .font(.caption2)
                            .foregroundColor(.accentColor)

                        ForEach(Array(vm.breadcrumbSegments.enumerated()), id: \.offset) { idx, seg in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(.secondary.opacity(0.6))
                            }
                            Text(seg)
                                .font(.caption)
                                .foregroundColor(idx == vm.breadcrumbSegments.count - 1 ? .primary : .secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 4)

                Text(summaryText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize()
            }

            // 快捷操作按钮行（有内容时展示）
            if !vm.tracks.isEmpty || (!vm.currentPath.hasPrefix("$") && !vm.folders.isEmpty) {
                HStack(spacing: 10) {
                    Button {
                        Task { await vm.playAllInCurrentFolder(shuffle: false) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.caption.bold())
                            Text("播放全部")
                                .font(.subheadline.bold())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.82)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .foregroundColor(.white)
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await vm.playAllInCurrentFolder(shuffle: true) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "shuffle")
                                .font(.caption.bold())
                            Text("随机播放")
                                .font(.subheadline.bold())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color(UIColor.secondarySystemFill))
                        .foregroundColor(.primary)
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
            }

            // 可展开的本目录即时筛选栏
            if showFilterBar {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    TextField("筛选当前目录的文件夹或歌曲", text: $vm.filterText)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .font(.subheadline)
                    if !vm.filterText.isEmpty {
                        Button {
                            vm.filterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(UIColor.secondarySystemBackground))
                .cornerRadius(9)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var summaryText: String {
        let f = vm.filteredFolders.count
        let t = vm.filteredTracks.count
        if f > 0 && t > 0 { return "\(f) 目录 · \(t) 首" }
        if f > 0 { return "\(f) 个目录" }
        if t > 0 { return "\(t) 首歌曲" }
        return "空目录"
    }

    // MARK: - 主列表（使用原生 NavigationLink 逐级压栈，流畅零掉帧）

    private var folderList: some View {
        let displayFolders = vm.filteredFolders
        let displayTracks = vm.filteredTracks

        return List {
            if let err = vm.errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("目录加载失败", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.bold())
                            .foregroundColor(.orange)
                        Text(err)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        Button("重新加载") {
                            Task { await vm.load(forceRefresh: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 4)
                }
            }

            if !displayFolders.isEmpty {
                Section(header: Text("子文件夹 (\(displayFolders.count))")) {
                    ForEach(displayFolders) { folder in
                        NavigationLink {
                            FolderPageView(
                                folderPath: folder.path,
                                initialTitle: folder.name,
                                isRoot: false,
                                playlistVM: playlistVM
                            )
                        } label: {
                            FolderRowItemView(folder: folder)
                        }
                        .contextMenu {
                            Button {
                                Task { await FolderBrowserViewModel.playFolder(path: folder.path, shuffle: false) }
                            } label: {
                                Label("播放此文件夹", systemImage: "play.fill")
                            }
                            Button {
                                Task { await FolderBrowserViewModel.playFolder(path: folder.path, shuffle: true) }
                            } label: {
                                Label("随机播放此文件夹", systemImage: "shuffle")
                            }
                            Button {
                                Task { await FolderBrowserViewModel.downloadFolder(path: folder.path) }
                            } label: {
                                Label("离线下载此文件夹", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                }
            }

            if !displayTracks.isEmpty {
                Section(header: HStack {
                    Text(isSelecting ? "已选 \(selectedTrackHashes.count) / \(displayTracks.count) 首" : "歌曲 (\(displayTracks.count))")
                    Spacer()
                    if isSelecting {
                        Button(selectedTrackHashes.count == displayTracks.count ? "取消全选" : "全选") {
                            if selectedTrackHashes.count == displayTracks.count {
                                selectedTrackHashes.removeAll()
                            } else {
                                selectedTrackHashes = Set(displayTracks.map(\.trackhash))
                            }
                        }
                        .font(.caption)
                    }
                }) {
                    ForEach(Array(displayTracks.enumerated()), id: \.element.id) { idx, track in
                        if isSelecting {
                            SelectableTrackRowView(
                                track: track,
                                isSelected: selectedTrackHashes.contains(track.trackhash)
                            ) {
                                toggleSelection(track.trackhash)
                            }
                        } else {
                            TrackRowView(
                                track: track,
                                onTap: {
                                    PlaybackManager.shared.playTracks(
                                        displayTracks,
                                        startingAt: idx,
                                        source: "fo:\(vm.currentPath)"
                                    )
                                },
                                onAddToPlaylist: { t in
                                    trackForPlaylist = t
                                }
                            )
                        }
                    }
                }
            } else if !vm.isLoading && displayFolders.isEmpty && vm.errorMessage == nil {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: vm.filterText.isEmpty ? "folder" : "magnifyingglass")
                            .font(.largeTitle)
                            .foregroundColor(.secondary.opacity(0.6))
                        Text(vm.filterText.isEmpty ? "当前文件夹下没有音频文件" : "没有匹配“\(vm.filterText)”的内容")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                }
            }

            // 为底部悬浮迷你播放器预留安全滚动空间
            Section {
                Color.clear
                    .frame(height: 68)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await vm.load(forceRefresh: true)
        }
    }

    // MARK: - 右上角更多菜单（排序 / 下载 / 保存歌单）

    private var folderMenu: some View {
        Menu {
            if !vm.filteredTracks.isEmpty {
                Button {
                    isSelecting = true
                    selectedTrackHashes.removeAll()
                } label: {
                    Label("批量多选歌曲", systemImage: "checkmark.circle")
                }

                Divider()
            }

            Menu("歌曲排序") {
                ForEach(FolderBrowserViewModel.trackSortOptions, id: \.key) { opt in
                    Button {
                        vm.sortTracksBy = opt.key
                        Task { await vm.load(forceRefresh: true) }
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
                    Task { await vm.load(forceRefresh: true) }
                } label: {
                    Label(vm.trackSortReverse ? "切换为正序" : "切换为倒序", systemImage: "arrow.up.arrow.down")
                }
            }

            Menu("文件夹排序") {
                ForEach(FolderBrowserViewModel.folderSortOptions, id: \.key) { opt in
                    Button {
                        vm.sortFoldersBy = opt.key
                        Task { await vm.load(forceRefresh: true) }
                    } label: {
                        HStack {
                            Text(opt.title)
                            if vm.sortFoldersBy == opt.key {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                Divider()
                Button {
                    vm.folderSortReverse.toggle()
                    Task { await vm.load(forceRefresh: true) }
                } label: {
                    Label(vm.folderSortReverse ? "切换为正序" : "切换为倒序", systemImage: "arrow.up.arrow.down")
                }
            }

            Divider()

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

            Divider()

            Button {
                FolderMemoryCache.shared.invalidateAll()
                Task { await vm.load(forceRefresh: true) }
            } label: {
                Label("强制刷新目录", systemImage: "arrow.clockwise")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    private var selectedTracks: [Track] {
        vm.filteredTracks.filter { selectedTrackHashes.contains($0.trackhash) }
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
}

/// 美化后的单行文件夹卡片项（纯静态无状态视图，滚动极致丝滑）
private struct FolderRowItemView: View {
    let folder: FolderItem

    private var iconName: String {
        if folder.path == "$favorites" { return "heart.fill" }
        if folder.path.hasPrefix("$playlist") { return "music.note.list" }
        return "folder.fill"
    }

    private var iconGradient: LinearGradient {
        if folder.path == "$favorites" {
            return LinearGradient(colors: [Color.pink, Color.red], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        if folder.path.hasPrefix("$playlist") {
            return LinearGradient(colors: [Color.orange, Color.yellow.opacity(0.9)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [Color.accentColor, Color.indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(iconGradient)
                    .frame(width: 42, height: 42)
                Image(systemName: iconName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(folder.name)
                    .font(.body)
                    .foregroundColor(.primary)
                    .lineLimit(1)

                if folder.isSym {
                    Text("快捷目录")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            Spacer(minLength: 8)

            if folder.trackcount > 0 {
                Text("\(folder.trackcount)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(UIColor.tertiarySystemFill))
                    .clipShape(Capsule())
            }
        }
        .padding(.vertical, 2)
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
