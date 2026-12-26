import SwiftUI
import UIKit

/// 歌单详情页（播放、随机、重命名、相册更换封面、批量多选、批量下载、左滑移除歌曲）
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
    @State private var isUploadingCover: Bool = false
    @State private var errorMessage: String?
    @State private var showRenameSheet: Bool = false
    @State private var showPhotoPicker: Bool = false
    @State private var trackForPlaylist: Track?
    @State private var coverReloadToken = UUID()

    // 批量多选状态 & 拖拽排序状态
    @State private var isSelecting: Bool = false
    @State private var isReordering: Bool = false
    @State private var selectedTrackHashes: Set<String> = []
    @State private var batchPayload: BatchPlaylistPayload?

    var body: some View {
        VStack(spacing: 0) {
            List {
                // 顶部封面与操作区
                Section {
                    VStack(spacing: 14) {
                        if let p = info {
                            ZStack(alignment: .bottomTrailing) {
                                ArtworkView(source: .playlist(playlist: p), cornerRadius: 14)
                                    .id(coverReloadToken)
                                    .frame(width: 176, height: 176)
                                    .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)

                                if !isSystem {
                                    Button {
                                        showPhotoPicker = true
                                    } label: {
                                        ZStack {
                                            Circle()
                                                .fill(Color.black.opacity(0.62))
                                                .frame(width: 34, height: 34)
                                            if isUploadingCover {
                                                ProgressView()
                                                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                                    .scaleEffect(0.75)
                                            } else {
                                                Image(systemName: "photo.on.rectangle.angled")
                                                    .font(.caption.bold())
                                                    .foregroundColor(.white)
                                            }
                                        }
                                    }
                                    .padding(8)
                                    .disabled(isUploadingCover)
                                }
                            }
                        }

                        VStack(spacing: 4) {
                            Text(info?.name ?? initialTitle)
                                .font(.title2.bold())
                                .multilineTextAlignment(.center)
                            Text("\(tracks.count) 首歌曲 · \(Track.formatTime(Double(totalDuration)))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        if !isSelecting && !isReordering {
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

                Section(header: HStack {
                    if isSelecting {
                        Text("已选 \(selectedTrackHashes.count) / \(tracks.count) 首")
                    } else if isReordering {
                        Text("拖动右侧手柄调整顺序")
                    } else {
                        Text("歌曲列表")
                    }
                    Spacer()
                    if isSelecting && !tracks.isEmpty {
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
                    if isLoading && tracks.isEmpty {
                        ProgressView("正在加载歌曲...")
                    } else if tracks.isEmpty {
                        Text("歌单暂无歌曲")
                            .foregroundColor(.secondary)
                    } else if isReordering {
                        ForEach(tracks) { track in
                            HStack(spacing: 12) {
                                ArtworkView(
                                    source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "small"),
                                    cornerRadius: 6
                                )
                                .frame(width: 42, height: 42)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.body)
                                        .lineLimit(1)
                                    Text(track.artistNames)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 2)
                        }
                        .onMove(perform: handleMoveTracks)
                    } else {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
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
                }

                Section {
                    Color.clear.frame(height: 68).listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(isReordering ? .active : .inactive))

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
        .navigationTitle(info?.name ?? initialTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if isSelecting {
                    Button("完成") {
                        exitSelection()
                    }
                } else if isReordering {
                    Button("完成") {
                        isReordering = false
                    }
                } else {
                    Menu {
                        Button {
                            isSelecting = true
                            selectedTrackHashes.removeAll()
                        } label: {
                            Label("批量多选歌曲", systemImage: "checkmark.circle")
                        }
                        .disabled(tracks.isEmpty)

                        if !isSystem && tracks.count > 1 {
                            Button {
                                isReordering = true
                            } label: {
                                Label("拖拽调整歌曲顺序", systemImage: "arrow.up.arrow.down")
                            }
                        }

                        Button {
                            cache.downloadTracks(tracks)
                        } label: {
                            Label("离线下载全部歌曲", systemImage: "arrow.down.circle")
                        }
                        .disabled(tracks.isEmpty)

                        if !isSystem, let p = info {
                            Divider()
                            Button {
                                showRenameSheet = true
                            } label: {
                                Label("重命名歌单", systemImage: "pencil")
                            }

                            Button {
                                showPhotoPicker = true
                            } label: {
                                Label("从相册更换歌单封面", systemImage: "photo")
                            }

                            if p.validCustomImage != nil {
                                Button(role: .destructive) {
                                    Task { await removeCoverImage() }
                                } label: {
                                    Label("恢复默认拼接封面", systemImage: "trash")
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .refreshable {
            await loadDetail()
        }
        .task {
            await loadDetail()
        }
        .sheet(isPresented: $showPhotoPicker) {
            PhotoPickerSheet { pickedImage in
                Task { await uploadCoverImage(pickedImage) }
            }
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
        .sheet(item: $batchPayload) { payload in
            AddToPlaylistSheet(
                itemType: "tracks",
                itemHash: payload.hashes,
                itemTitle: payload.title,
                playlistVM: playlistVM
            )
        }
    }

    private var totalDuration: Int {
        tracks.reduce(0) { $0 + $1.duration }
    }

    private var selectedTracks: [Track] {
        tracks.filter { selectedTrackHashes.contains($0.trackhash) }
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

    private func uploadCoverImage(_ image: UIImage) async {
        guard let p = info else { return }
        isUploadingCover = true
        errorMessage = nil
        defer { isUploadingCover = false }

        // 将图片缩放到最长边不超过 1000px 再 JPEG 压缩，上传极快且画质清晰
        let resized = resizeImage(image, maxDimension: 1000)
        guard let jpegData = resized.jpegData(compressionQuality: 0.85) else {
            errorMessage = "图片压缩失败"
            return
        }

        do {
            var updatedSettings = p.settings
            updatedSettings.squareImg = true
            try await APIClient.shared.updatePlaylist(
                playlistID: playlistID,
                name: p.name,
                settings: updatedSettings,
                imageData: jpegData,
                imageFilename: "cover.jpg",
                imageMimeType: "image/jpeg"
            )
            ImageCacheManager.shared.clearCache()
            await playlistVM.loadPlaylists()
            await loadDetail()
            coverReloadToken = UUID()
        } catch {
            errorMessage = "上传封面失败：\(error.localizedDescription)"
        }
    }

    private func removeCoverImage() async {
        isUploadingCover = true
        errorMessage = nil
        defer { isUploadingCover = false }

        do {
            try await APIClient.shared.removePlaylistImage(playlistID: playlistID)
            ImageCacheManager.shared.clearCache()
            await playlistVM.loadPlaylists()
            await loadDetail()
            coverReloadToken = UUID()
        } catch {
            errorMessage = "清除封面失败：\(error.localizedDescription)"
        }
    }

    private func resizeImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension else { return image }
        let scale = maxDimension / longest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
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

    private func handleMoveTracks(from source: IndexSet, to destination: Int) {
        guard let firstIndex = source.first, firstIndex < tracks.count else { return }
        let previousTracks = tracks
        let movedTrack = tracks[firstIndex]

        tracks.move(fromOffsets: source, toOffset: destination)

        let newIndex = destination > firstIndex ? destination - 1 : destination
        let beforeHash: String? = (newIndex + 1 < tracks.count) ? tracks[newIndex + 1].trackhash : nil

        Task {
            do {
                try await APIClient.shared.moveTrackInPlaylist(
                    playlistID: playlistID,
                    trackhash: movedTrack.trackhash,
                    beforeTrackhash: beforeHash
                )
                errorMessage = nil
            } catch {
                tracks = previousTracks
                errorMessage = "调整顺序失败：\(error.localizedDescription)"
            }
        }
    }
}
