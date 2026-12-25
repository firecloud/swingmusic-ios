import SwiftUI

/// 播放队列管理页（点击切歌、左滑移除、编辑排序、一键将当前队列保存为新歌单、清空队列）
struct QueueSheetView: View {
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var playback = PlaybackManager.shared
    @Environment(\.presentationMode) private var presentationMode

    @State private var showSaveQueueSheet: Bool = false

    var body: some View {
        NavigationView {
            List {
                if !playback.queue.isEmpty {
                    Section {
                        Button {
                            showSaveQueueSheet = true
                        } label: {
                            Label("将当前队列保存为新歌单（\(playback.queue.count) 首）", systemImage: "plus.rectangle.on.folder")
                                .font(.subheadline.bold())
                                .foregroundColor(.accentColor)
                        }
                    }
                }

                Section(header: Text("待播列表")) {
                    ForEach(Array(playback.queue.enumerated()), id: \.element.id) { idx, track in
                        Button {
                            playback.playTrackInQueue(at: idx)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(
                                    source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "xsmall"),
                                    cornerRadius: 5
                                )
                                .frame(width: 40, height: 40)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .foregroundColor(idx == playback.currentIndex ? .accentColor : .primary)
                                        .lineLimit(1)
                                    Text(track.artistNames)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if idx == playback.currentIndex {
                                    Image(systemName: playback.isPlaying ? "waveform" : "pause.fill")
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        playback.removeFromQueue(at: offsets)
                    }
                    .onMove { source, destination in
                        playback.moveInQueue(from: source, to: destination)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("播放队列 (\(playback.queue.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("清空") {
                        playback.clearQueue()
                    }
                    .disabled(playback.queue.isEmpty)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    EditButton()
                    Button("完成") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
            .sheet(isPresented: $showSaveQueueSheet) {
                SaveQueueAsPlaylistSheet(tracks: playback.queue, playlistVM: playlistVM)
            }
        }
    }
}

/// 将当前播放队列保存为新歌单弹窗
private struct SaveQueueAsPlaylistSheet: View {
    let tracks: [Track]
    @ObservedObject var playlistVM: PlaylistViewModel
    @Environment(\.presentationMode) private var presentationMode

    @State private var name: String = ""
    @State private var isSaving: Bool = false
    @State private var errorMsg: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("歌单名称"), footer: Text("将把当前队列中的 \(tracks.count) 首歌曲保存到服务端新歌单。")) {
                    TextField("输入新歌单名称", text: $name)
                }
                if let err = errorMsg {
                    Section {
                        Text(err)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle("队列存为歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task { await save() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        errorMsg = nil
        defer { isSaving = false }

        let hashes = tracks.map(\.trackhash).joined(separator: ",")
        do {
            _ = try await APIClient.shared.saveItemAsPlaylist(
                playlistName: name.trimmingCharacters(in: .whitespacesAndNewlines),
                itemType: "tracks",
                itemHash: hashes
            )
            await playlistVM.loadPlaylists()
            presentationMode.wrappedValue.dismiss()
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}
