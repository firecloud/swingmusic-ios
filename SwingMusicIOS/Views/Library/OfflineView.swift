import SwiftUI

/// 离线下载曲目与边听边存缓存管理视图（完全断网也可正常浏览与播放）
struct OfflineView: View {
    @ObservedObject var playlistVM: PlaylistViewModel
    var embedded: Bool = false

    @ObservedObject private var cache = AudioCacheManager.shared
    @ObservedObject private var playback = PlaybackManager.shared
    @State private var showClearAllOfflineConfirm: Bool = false

    var body: some View {
        List {
            // 存储空间概览
            Section(header: Text("本地存储概览")) {
                HStack {
                    Label("已离线歌曲", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    Text("\(cache.cacheStats.offlineCount) 首 · \(CacheStats.formatBytes(cache.cacheStats.offlineBytes))")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                HStack {
                    Label("边听边存缓存", systemImage: "bolt.circle.fill")
                    Spacer()
                    Text("\(cache.cacheStats.streamCacheCount) 首 · \(CacheStats.formatBytes(cache.cacheStats.streamCacheBytes))")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                if cache.cacheStats.streamCacheCount > 0 {
                    Button(role: .destructive) {
                        cache.clearStreamCache()
                    } label: {
                        Label("清空边听边存缓存", systemImage: "trash")
                    }
                }
            }

            // 已离线歌曲列表
            Section(header: HStack {
                Text("离线歌曲 (\(cache.offlineRecords.count))")
                Spacer()
                if !cache.offlineRecords.isEmpty {
                    Button("全部播放") {
                        let tracks = cache.offlineRecords.map { $0.track }
                        playback.playTracks(tracks, startingAt: 0, source: "offline")
                    }
                    .font(.caption)
                }
            }) {
                if cache.offlineRecords.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("暂无离线下载的歌曲")
                            .foregroundColor(.secondary)
                        Text("点击任意歌曲右侧“···”菜单，或在专辑、歌单、文件夹页面点击“离线下载”即可离线收听。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                } else {
                    ForEach(Array(cache.offlineRecords.enumerated()), id: \.element.id) { idx, record in
                        TrackRowView(
                            track: record.track,
                            onTap: {
                                let tracks = cache.offlineRecords.map { $0.track }
                                playback.playTracks(tracks, startingAt: idx, source: "offline")
                            }
                        )
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                cache.removeOfflineTrack(trackhash: record.track.trackhash)
                            } label: {
                                Label("删除离线", systemImage: "trash")
                            }
                        }
                    }

                    Button(role: .destructive) {
                        showClearAllOfflineConfirm = true
                    } label: {
                        Label("删除全部离线歌曲", systemImage: "trash.fill")
                    }
                }
            }

            Section {
                Color.clear.frame(height: 60).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(embedded ? "音乐库" : "离线下载")
        .onAppear {
            cache.refreshStats()
        }
        .confirmationDialog("确定删除所有已下载的离线歌曲吗？", isPresented: $showClearAllOfflineConfirm, titleVisibility: .visible) {
            Button("全部删除", role: .destructive) {
                cache.removeAllOfflineTracks()
            }
            Button("取消", role: .cancel) {}
        }
    }
}
