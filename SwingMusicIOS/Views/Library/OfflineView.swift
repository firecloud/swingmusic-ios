import SwiftUI

/// 离线曲库与下载管理中心
/// - 支持本地实时搜索（歌名 / 歌手 / 专辑）
/// - 支持按 全部歌曲 / 专辑 / 艺人 分组浏览（断网时也可畅快找歌）
/// - 内置下载任务队列可视化管理（实时进度条、失败一键重试、单曲取消 / 全部取消）
struct OfflineView: View {
    @ObservedObject var playlistVM: PlaylistViewModel
    var embedded: Bool = false

    @ObservedObject private var cache = AudioCacheManager.shared
    @ObservedObject private var playback = PlaybackManager.shared

    enum GroupMode: Int {
        case allTracks = 0
        case byAlbum = 1
        case byArtist = 2
    }

    @State private var searchText: String = ""
    @State private var groupMode: GroupMode = .allTracks
    @State private var showClearAllOfflineConfirm: Bool = false

    private var filteredRecords: [OfflineTrackRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return cache.offlineRecords }
        return cache.offlineRecords.filter { rec in
            rec.track.title.lowercased().contains(q)
                || rec.track.artistNames.lowercased().contains(q)
                || rec.track.album.lowercased().contains(q)
        }
    }

    private var albumGroups: [(key: String, title: String, subtitle: String, sampleTrack: Track, tracks: [Track])] {
        let grouped = Dictionary(grouping: filteredRecords) { rec in
            rec.track.albumhash.isEmpty ? rec.track.album : rec.track.albumhash
        }
        return grouped.compactMap { key, list in
            guard let first = list.first?.track else { return nil }
            let sortedTracks = list.map(\.track).sorted { ($0.track ?? 0) < ($1.track ?? 0) }
            return (
                key: key,
                title: first.album,
                subtitle: first.artistNames,
                sampleTrack: first,
                tracks: sortedTracks
            )
        }
        .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    private var artistGroups: [(name: String, sampleTrack: Track, tracks: [Track])] {
        let grouped = Dictionary(grouping: filteredRecords) { rec in
            rec.track.artists.first?.name ?? rec.track.artistNames
        }
        return grouped.compactMap { name, list in
            guard let first = list.first?.track else { return nil }
            let sortedTracks = list.map(\.track).sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
            return (name: name, sampleTrack: first, tracks: sortedTracks)
        }
        .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            // MARK: - 下载任务管理中心（有进行中或失败任务时自动显示）
            let pending = cache.pendingDownloadItems
            if !pending.isEmpty {
                Section(header: HStack {
                    Text("下载任务管理 (\(pending.count))")
                    Spacer()
                    if pending.contains(where: { if case .failed = $0.state { return true }; return false }) {
                        Button("重试失败") {
                            cache.retryFailedDownloads()
                        }
                        .font(.caption)
                    }
                    Button("全部取消") {
                        cache.cancelAllDownloads()
                    }
                    .font(.caption)
                    .foregroundColor(.red)
                }) {
                    ForEach(pending, id: \.track.trackhash) { item in
                        HStack(spacing: 12) {
                            ArtworkView(
                                source: .track(
                                    image: item.track.image,
                                    albumhash: item.track.albumhash,
                                    trackhash: item.track.trackhash,
                                    size: "xsmall"
                                ),
                                cornerRadius: 6
                            )
                            .frame(width: 40, height: 40)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.track.title)
                                    .font(.subheadline)
                                    .lineLimit(1)

                                switch item.state {
                                case .downloading(let pct):
                                    HStack(spacing: 6) {
                                        ProgressView(value: pct, total: 1.0)
                                        Text("\(Int(pct * 100))%")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(.accentColor)
                                            .frame(width: 34, alignment: .trailing)
                                    }
                                case .failed(let msg):
                                    Text("失败：\(msg)")
                                        .font(.caption2)
                                        .foregroundColor(.red)
                                        .lineLimit(1)
                                default:
                                    EmptyView()
                                }
                            }

                            if case .failed = item.state {
                                Button {
                                    cache.downloadTrack(item.track)
                                } label: {
                                    Image(systemName: "arrow.clockwise.circle.fill")
                                        .foregroundColor(.accentColor)
                                }
                                .buttonStyle(.plain)
                            }

                            Button {
                                cache.cancelDownload(trackhash: item.track.trackhash)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // MARK: - 本地搜索与分组筛选
            if !cache.offlineRecords.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                        TextField("搜索已离线歌曲、专辑或艺人", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    Picker("浏览分组", selection: $groupMode) {
                        Text("全部歌曲").tag(GroupMode.allTracks)
                        Text("按专辑").tag(GroupMode.byAlbum)
                        Text("按艺人").tag(GroupMode.byArtist)
                    }
                    .pickerStyle(.segmented)
                }
            }

            // MARK: - 存储空间概览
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

            // MARK: - 离线曲库主体
            if cache.offlineRecords.isEmpty {
                Section(header: Text("离线歌曲")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("暂无离线下载的歌曲")
                            .foregroundColor(.secondary)
                        Text("点击任意歌曲右侧“···”菜单，或在专辑、歌单、文件夹页面点击“离线下载”即可离线收听。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                switch groupMode {
                case .allTracks:
                    Section(header: HStack {
                        Text("离线歌曲 (\(filteredRecords.count))")
                        Spacer()
                        if !filteredRecords.isEmpty {
                            Button("全部播放") {
                                let tracks = filteredRecords.map(\.track)
                                playback.playTracks(tracks, startingAt: 0, source: "offline")
                            }
                            .font(.caption)
                        }
                    }) {
                        if filteredRecords.isEmpty {
                            Text("未找到匹配的离线歌曲")
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(Array(filteredRecords.enumerated()), id: \.element.id) { idx, record in
                                TrackRowView(
                                    track: record.track,
                                    onTap: {
                                        let tracks = filteredRecords.map(\.track)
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
                        }

                        Button(role: .destructive) {
                            showClearAllOfflineConfirm = true
                        } label: {
                            Label("删除全部离线歌曲", systemImage: "trash.fill")
                        }
                    }

                case .byAlbum:
                    Section(header: Text("离线专辑 (\(albumGroups.count))")) {
                        ForEach(albumGroups, id: \.key) { group in
                            NavigationLink {
                                OfflineGroupTracksView(title: group.title, subtitle: group.subtitle, tracks: group.tracks)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(
                                        source: .track(
                                            image: group.sampleTrack.image,
                                            albumhash: group.sampleTrack.albumhash,
                                            trackhash: group.sampleTrack.trackhash,
                                            size: "small"
                                        ),
                                        cornerRadius: 7
                                    )
                                    .frame(width: 48, height: 48)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.title)
                                            .font(.body)
                                            .lineLimit(1)
                                        Text("\(group.subtitle) · \(group.tracks.count) 首")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }

                case .byArtist:
                    Section(header: Text("离线艺人 (\(artistGroups.count))")) {
                        ForEach(artistGroups, id: \.name) { group in
                            NavigationLink {
                                OfflineGroupTracksView(title: group.name, subtitle: "\(group.tracks.count) 首离线歌曲", tracks: group.tracks)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(
                                        source: .track(
                                            image: group.sampleTrack.image,
                                            albumhash: group.sampleTrack.albumhash,
                                            trackhash: group.sampleTrack.trackhash,
                                            size: "small"
                                        ),
                                        isCircular: true
                                    )
                                    .frame(width: 46, height: 46)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.name)
                                            .font(.body)
                                            .lineLimit(1)
                                        Text("\(group.tracks.count) 首已离线")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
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
        .navigationTitle(embedded ? "音乐库" : "离线与下载")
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

/// 离线专辑 / 离线艺人分组子页面（纯本地读取，无网秒开）
private struct OfflineGroupTracksView: View {
    let title: String
    let subtitle: String
    let tracks: [Track]
    @ObservedObject private var playback = PlaybackManager.shared

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Button {
                        playback.playTracks(tracks, startingAt: 0, source: "offline")
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        playback.shuffleAndPlay(tracks, source: "offline")
                    } label: {
                        Label("随机播放", systemImage: "shuffle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            }

            Section(header: Text("\(subtitle)")) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                    TrackRowView(
                        track: track,
                        onTap: {
                            playback.playTracks(tracks, startingAt: idx, source: "offline")
                        }
                    )
                }
            }

            Section {
                Color.clear.frame(height: 68).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
