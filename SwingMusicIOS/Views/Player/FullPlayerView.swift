import SwiftUI

/// 全屏播放器（大封面、进度拖拽、音频格式/解码引擎标识、同步滚动歌词、收藏/下载/加歌单/队列）
struct FullPlayerView: View {
    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var progress = PlaybackProgressStore.shared
    @ObservedObject private var cache = AudioCacheManager.shared
    @ObservedObject var playlistVM: PlaylistViewModel

    @Environment(\.presentationMode) private var presentationMode

    @State private var showLyrics: Bool = false
    @State private var showQueue: Bool = false
    @State private var showAddToPlaylist: Bool = false
    @State private var isDraggingSlider: Bool = false
    @State private var dragValue: Double = 0

    var body: some View {
        NavigationView {
            ZStack {
                Color(UIColor.systemBackground).ignoresSafeArea()

                if let track = playback.currentTrack {
                    VStack(spacing: 18) {
                        // 顶部拖拽条与操作栏
                        HStack {
                            Button {
                                presentationMode.wrappedValue.dismiss()
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.title3)
                                    .foregroundColor(.primary)
                                    .padding(8)
                            }

                            Spacer()

                            VStack(spacing: 2) {
                                Text(track.album)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(track.qualityBadge)
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15))
                                        .foregroundColor(.accentColor)
                                        .cornerRadius(4)

                                    Text(playback.activeEngine.rawValue)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(.secondary)
                                }
                            }

                            Spacer()

                            Button {
                                showLyrics.toggle()
                            } label: {
                                Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                                    .font(.title3)
                                    .foregroundColor(showLyrics ? .accentColor : .primary)
                                    .padding(8)
                            }
                        }
                        .padding(.horizontal, 12)

                        // 中间主区域：封面或同步歌词
                        if showLyrics {
                            lyricsSection
                        } else {
                            ArtworkView(
                                source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "large"),
                                cornerRadius: 16
                            )
                            .aspectRatio(1, contentMode: .fit)
                            .shadow(color: Color.black.opacity(0.25), radius: 18, x: 0, y: 10)
                            .padding(.horizontal, 28)
                            .frame(maxHeight: 340)
                        }

                        // 曲目信息 + 收藏按钮
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title)
                                    .font(.title3)
                                    .bold()
                                    .lineLimit(1)
                                Text(track.artistNames)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Button {
                                Task { await playback.toggleFavoriteForCurrentTrack() }
                            } label: {
                                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                    .font(.title2)
                                    .foregroundColor(track.isFavorite ? .red : .secondary)
                            }
                        }
                        .padding(.horizontal, 24)

                        if let err = playback.playbackError {
                            Text(err)
                                .font(.caption)
                                .foregroundColor(.red)
                                .lineLimit(2)
                                .padding(.horizontal, 24)
                        }

                        // 进度条
                        VStack(spacing: 4) {
                            let safeDuration = max(progress.duration.isFinite ? progress.duration : 1, 1)
                            let safeCurrent = min(max(progress.currentTime.isFinite ? progress.currentTime : 0, 0), safeDuration)
                            Slider(
                                value: Binding(
                                    get: {
                                        let raw = isDraggingSlider ? dragValue : safeCurrent
                                        return min(max(raw.isFinite ? raw : 0, 0), safeDuration)
                                    },
                                    set: { newValue in
                                        isDraggingSlider = true
                                        dragValue = min(max(newValue, 0), safeDuration)
                                    }
                                ),
                                in: 0...safeDuration,
                                onEditingChanged: { editing in
                                    if !editing {
                                        playback.seek(to: dragValue)
                                        isDraggingSlider = false
                                    }
                                }
                            )
                            .accentColor(.accentColor)

                            HStack {
                                Text(Track.formatTime(isDraggingSlider ? dragValue : safeCurrent))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                                Spacer()
                                if playback.isBuffering {
                                    Text(progress.bufferingProgress > 0 ? "解码缓冲 \(Int(progress.bufferingProgress * 100))%" : "缓冲中...")
                                        .font(.caption2)
                                        .foregroundColor(.accentColor)
                                    Spacer()
                                }
                                Text(Track.formatTime(safeDuration))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.horizontal, 24)

                        // 主播放控制
                        HStack(spacing: 28) {
                            Button {
                                playback.isShuffleEnabled.toggle()
                            } label: {
                                Image(systemName: "shuffle")
                                    .font(.title3)
                                    .foregroundColor(playback.isShuffleEnabled ? .accentColor : .secondary)
                            }

                            Button {
                                playback.playPrevious()
                            } label: {
                                Image(systemName: "backward.fill")
                                    .font(.title)
                                    .foregroundColor(.primary)
                            }

                            Button {
                                playback.togglePlayPause()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color.accentColor)
                                        .frame(width: 66, height: 66)
                                    if playback.isBuffering {
                                        ProgressView()
                                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                    } else {
                                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                                            .font(.title)
                                            .foregroundColor(.white)
                                    }
                                }
                            }

                            Button {
                                playback.playNext(userInitiated: true)
                            } label: {
                                Image(systemName: "forward.fill")
                                    .font(.title)
                                    .foregroundColor(.primary)
                            }

                            Button {
                                playback.repeatMode = playback.repeatMode.next
                            } label: {
                                Image(systemName: playback.repeatMode.iconName)
                                    .font(.title3)
                                    .foregroundColor(playback.repeatMode == .off ? .secondary : .accentColor)
                            }
                        }
                        .padding(.vertical, 4)

                        // 底部辅助按钮（下载、加歌单、队列）
                        HStack(spacing: 42) {
                            downloadButton(for: track)

                            Button {
                                showAddToPlaylist = true
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: "plus.rectangle.on.folder")
                                        .font(.title3)
                                    Text("歌单")
                                        .font(.caption2)
                                }
                                .foregroundColor(.secondary)
                            }

                            Button {
                                showQueue = true
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: "list.bullet")
                                        .font(.title3)
                                    Text("队列 (\(playback.queue.count))")
                                        .font(.caption2)
                                }
                                .foregroundColor(.secondary)
                            }
                        }
                        .padding(.bottom, 16)
                    }
                    .onChange(of: track.id) { _ in
                        isDraggingSlider = false
                        dragValue = 0
                    }
                    .sheet(isPresented: $showQueue) {
                        QueueSheetView()
                    }
                    .sheet(isPresented: $showAddToPlaylist) {
                        AddToPlaylistSheet(
                            itemType: "tracks",
                            itemHash: track.trackhash,
                            itemTitle: track.title,
                            playlistVM: playlistVM
                        )
                    }
                } else {
                    Text("当前无正在播放的歌曲")
                        .foregroundColor(.secondary)
                }
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func downloadButton(for track: Track) -> some View {
        let state = cache.downloadState(for: track.trackhash)
        Button {
            if case .downloaded = state {
                cache.removeOfflineTrack(trackhash: track.trackhash)
            } else {
                cache.downloadTrack(track)
            }
        } label: {
            VStack(spacing: 4) {
                switch state {
                case .downloaded:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(.green)
                    Text("已离线")
                        .font(.caption2)
                        .foregroundColor(.green)
                case .downloading(let pct):
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                        .foregroundColor(.accentColor)
                    Text("\(Int(pct * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.accentColor)
                default:
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                        .foregroundColor(.secondary)
                    Text(cache.isCachedInStream(track: track) ? "已缓存" : "下载")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var lyricsSection: some View {
        Group {
            if playback.isLoadingLyrics {
                VStack {
                    Spacer()
                    ProgressView("正在加载歌词...")
                    Spacer()
                }
            } else if let lyrics = playback.lyrics, !lyrics.lines.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .center, spacing: 14) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { idx, line in
                                let isActive = progress.currentLyricIndex == idx
                                Text(line.text.isEmpty ? "···" : line.text)
                                    .font(isActive ? .title3.bold() : .body)
                                    .foregroundColor(isActive ? .accentColor : .secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 20)
                                    .id(idx)
                                    .onTapGesture {
                                        if let t = line.timeSeconds {
                                            playback.seek(to: t)
                                        }
                                    }
                            }
                        }
                        .padding(.vertical, 40)
                    }
                    .onChange(of: progress.currentLyricIndex) { newIdx in
                        if let idx = newIdx {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(idx, anchor: .center)
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "text.quote")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("暂无歌词")
                        .foregroundColor(.secondary)
                    Spacer()
                }
            }
        }
        .frame(maxHeight: 340)
    }
}
