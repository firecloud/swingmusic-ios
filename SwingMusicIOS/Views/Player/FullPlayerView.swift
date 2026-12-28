import SwiftUI
import AVKit
import UIKit

/// 原生 AirPlay / 蓝牙音频输出选择器封装（支持 iOS 15+）
struct AirPlayRoutePickerView: UIViewRepresentable {
    var tintColor: UIColor = .white
    var activeTintColor: UIColor = .systemBlue

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}

/// 全屏沉浸式播放器
/// - 动态封面高斯模糊渐变背景（Apple Music 质感）
/// - 封面左右滑动切歌（含阻尼跟手与触觉反馈）
/// - AirPlay 音频输出切换、睡眠定时关闭、同步滚动歌词、在线歌词插件搜索、字号切换、下载/收藏/加歌单/队列
struct FullPlayerView: View {
    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var progress = PlaybackProgressStore.shared
    @ObservedObject private var cache = AudioCacheManager.shared
    @ObservedObject var playlistVM: PlaylistViewModel

    @Environment(\.presentationMode) private var presentationMode

    @State private var showLyrics: Bool = false
    @State private var showQueue: Bool = false
    @State private var showAddToPlaylist: Bool = false
    @State private var showTrackInfo: Bool = false
    @State private var navigateToAlbum: Bool = false
    @State private var navigateToArtist: Bool = false
    @State private var navigateToFolder: Bool = false
    @State private var isDraggingSlider: Bool = false
    @State private var dragValue: Double = 0
    @State private var artworkDragOffset: CGFloat = 0
    @State private var dismissDragOffset: CGFloat = 0
    @AppStorage("pref_lyrics_font_scale") private var lyricsFontScale: Int = 1 // 0: 小 1: 中 2: 大

    var body: some View {
        NavigationView {
            GeometryReader { screenGeo in
                let artSize = min(max(screenGeo.size.width - 56, 200), 320)

                Group {
                    if let track = playback.currentTrack {
                        VStack(spacing: 14) {
                            // 顶部拖拽指示条与导航栏（支持下滑关闭）
                            VStack(spacing: 6) {
                                Capsule()
                                    .fill(Color.white.opacity(0.4))
                                    .frame(width: 40, height: 4.5)
                                    .padding(.top, 8)

                                HStack {
                                    Button {
                                        dismissPlayer()
                                    } label: {
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 17, weight: .bold))
                                            .foregroundColor(.white)
                                            .frame(width: 36, height: 36)
                                            .background(Color.white.opacity(0.14))
                                            .clipShape(Circle())
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }

                                    Spacer(minLength: 8)

                                VStack(spacing: 3) {
                                    // 点击专辑名直接跳转专辑详情
                                    Button {
                                        if !track.albumhash.isEmpty {
                                            navigateToAlbum = true
                                        }
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(track.album)
                                                .font(.caption)
                                                .lineLimit(1)
                                            if !track.albumhash.isEmpty {
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 8, weight: .bold))
                                            }
                                        }
                                        .foregroundColor(.white.opacity(0.78))
                                    }

                                    HStack(spacing: 6) {
                                        Text(track.qualityBadge)
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.white.opacity(0.18))
                                            .foregroundColor(.white)
                                            .cornerRadius(5)

                                        // 快捷倍速切换菜单（0.5x ~ 2.0x 全格式变速不变调）
                                        Menu {
                                            ForEach(PlaybackManager.supportedPlaybackRates, id: \.self) { rate in
                                                Button {
                                                    playback.setPlaybackRate(rate)
                                                } label: {
                                                    HStack {
                                                        Text(rate == 1.0 ? "1.0x（正常速度）" : String(format: "%.2gx", rate))
                                                        if abs(playback.playbackRate - rate) < 0.01 {
                                                            Image(systemName: "checkmark")
                                                        }
                                                    }
                                                }
                                            }
                                        } label: {
                                            Text(playback.formattedPlaybackRate)
                                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(playback.playbackRate == 1.0 ? Color.white.opacity(0.14) : Color.yellow.opacity(0.32))
                                                .foregroundColor(playback.playbackRate == 1.0 ? .white.opacity(0.85) : .yellow)
                                                .cornerRadius(5)
                                        }

                                        if let timerLabel = playback.formattedSleepTimerRemaining {
                                            Label(timerLabel, systemImage: "moon.zzz.fill")
                                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.orange.opacity(0.35))
                                                .foregroundColor(.yellow)
                                                .cornerRadius(5)
                                        }
                                    }
                                }

                                Spacer()

                                Button {
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        showLyrics.toggle()
                                    }
                                } label: {
                                    Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                                        .font(.title3)
                                        .foregroundColor(showLyrics ? .yellow : .white)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                            }
                            .padding(.horizontal, 10)
                        }
                        .contentShape(Rectangle())
                        .gesture(verticalDismissGesture)

                        // 中间主区域：大封面（支持左右滑切歌 & 下滑关闭）或 同步歌词
                        if showLyrics {
                            lyricsSection(for: track)
                                .frame(height: artSize)
                        } else {
                            ArtworkView(
                                source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "large"),
                                cornerRadius: 18
                            )
                            .frame(width: artSize, height: artSize)
                            .scaleEffect(playback.isPlaying ? 1.0 : 0.94)
                            .offset(x: artworkDragOffset)
                            .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 12)
                            .animation(.spring(response: 0.35, dampingFraction: 0.78), value: playback.isPlaying)
                            .gesture(
                                DragGesture(minimumDistance: 16)
                                    .onChanged { value in
                                        if abs(value.translation.width) > abs(value.translation.height) {
                                            artworkDragOffset = value.translation.width * 0.45
                                            dismissDragOffset = 0
                                        } else if value.translation.height > 0 {
                                            dismissDragOffset = value.translation.height * 0.75
                                            artworkDragOffset = 0
                                        }
                                    }
                                    .onEnded { value in
                                        let dx = value.translation.width
                                        let dy = value.translation.height
                                        let predictedDy = value.predictedEndTranslation.height
                                        if abs(dy) > abs(dx) && (dy > 65 || predictedDy > 140) {
                                            triggerLightHaptic()
                                            dismissPlayer()
                                            return
                                        }
                                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                            artworkDragOffset = 0
                                            dismissDragOffset = 0
                                        }
                                        if abs(dx) > abs(dy) {
                                            if dx < -55 {
                                                triggerLightHaptic()
                                                playback.playNext(userInitiated: true)
                                            } else if dx > 55 {
                                                triggerLightHaptic()
                                                playback.playPrevious()
                                            }
                                        }
                                    }
                            )
                        }

                        // 曲目信息 + 一键直达菜单 + 收藏按钮
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title)
                                    .font(.title3.bold())
                                    .foregroundColor(.white)
                                    .lineLimit(1)

                                Button {
                                    if let firstArtist = track.artists.first, !firstArtist.artisthash.isEmpty {
                                        navigateToArtist = true
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(track.artistNames)
                                            .font(.subheadline)
                                            .lineLimit(1)
                                        if let firstArtist = track.artists.first, !firstArtist.artisthash.isEmpty {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                        }
                                    }
                                    .foregroundColor(.white.opacity(0.82))
                                }
                            }

                            Spacer()

                            Menu {
                                if let firstArtist = track.artists.first, !firstArtist.artisthash.isEmpty {
                                    Button {
                                        navigateToArtist = true
                                    } label: {
                                        Label("前往艺人：\(firstArtist.name)", systemImage: "person.circle")
                                    }
                                }
                                if !track.albumhash.isEmpty {
                                    Button {
                                        navigateToAlbum = true
                                    } label: {
                                        Label("前往专辑：\(track.album)", systemImage: "opticaldisc")
                                    }
                                }
                                if !track.folder.isEmpty {
                                    Button {
                                        navigateToFolder = true
                                    } label: {
                                        Label("定位所在文件夹", systemImage: "folder")
                                    }
                                }
                                Divider()
                                Button {
                                    showTrackInfo = true
                                } label: {
                                    Label("歌曲文件信息", systemImage: "info.circle")
                                }
                                Text("解码引擎：\(playback.activeEngine.rawValue)")
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .foregroundColor(.white.opacity(0.82))
                                    .frame(width: 36, height: 36)
                            }

                            Button {
                                triggerLightHaptic()
                                Task { await playback.toggleFavoriteForCurrentTrack() }
                            } label: {
                                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                    .font(.title2)
                                    .foregroundColor(track.isFavorite ? .pink : .white.opacity(0.82))
                                    .frame(width: 36, height: 36)
                            }
                        }
                        .padding(.horizontal, 24)

                        if let err = playback.playbackError {
                            Text(err)
                                .font(.caption)
                                .foregroundColor(.orange)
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
                            .accentColor(.white)

                            HStack {
                                Text(Track.formatTime(isDraggingSlider ? dragValue : safeCurrent))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.white.opacity(0.75))
                                Spacer()
                                if playback.isBuffering {
                                    Text(progress.bufferingProgress > 0 ? "解码缓冲 \(Int(progress.bufferingProgress * 100))%" : "缓冲中...")
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.9))
                                    Spacer()
                                }
                                Text(Track.formatTime(safeDuration))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.white.opacity(0.75))
                            }
                        }
                        .padding(.horizontal, 24)

                        // 主播放控制
                        HStack(spacing: 28) {
                            Button {
                                triggerLightHaptic()
                                playback.isShuffleEnabled.toggle()
                            } label: {
                                Image(systemName: "shuffle")
                                    .font(.title3)
                                    .foregroundColor(playback.isShuffleEnabled ? .yellow : .white.opacity(0.72))
                            }

                            Button {
                                triggerLightHaptic()
                                playback.playPrevious()
                            } label: {
                                Image(systemName: "backward.fill")
                                    .font(.title)
                                    .foregroundColor(.white)
                            }

                            Button {
                                triggerLightHaptic()
                                playback.togglePlayPause()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 66, height: 66)
                                        .shadow(color: Color.black.opacity(0.25), radius: 10, x: 0, y: 4)
                                    if playback.isBuffering {
                                        ProgressView()
                                            .progressViewStyle(CircularProgressViewStyle(tint: .black))
                                    } else {
                                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                                            .font(.title)
                                            .foregroundColor(.black)
                                    }
                                }
                            }

                            Button {
                                triggerLightHaptic()
                                playback.playNext(userInitiated: true)
                            } label: {
                                Image(systemName: "forward.fill")
                                    .font(.title)
                                    .foregroundColor(.white)
                            }

                            Button {
                                triggerLightHaptic()
                                playback.repeatMode = playback.repeatMode.next
                            } label: {
                                Image(systemName: playback.repeatMode.iconName)
                                    .font(.title3)
                                    .foregroundColor(playback.repeatMode == .off ? .white.opacity(0.72) : .yellow)
                            }
                        }
                        .padding(.vertical, 2)

                        // 底部辅助工具栏（AirPlay、下载、睡眠定时、加歌单、队列）
                        HStack {
                            VStack(spacing: 3) {
                                AirPlayRoutePickerView(tintColor: UIColor.white.withAlphaComponent(0.85), activeTintColor: .systemYellow)
                                    .frame(width: 28, height: 26)
                                Text("输出")
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.75))
                            }
                            .frame(maxWidth: .infinity)

                            downloadButton(for: track)
                                .frame(maxWidth: .infinity)

                            sleepTimerMenu
                                .frame(maxWidth: .infinity)

                            Button {
                                showAddToPlaylist = true
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: "plus.rectangle.on.folder")
                                        .font(.title3)
                                    Text("歌单")
                                        .font(.caption2)
                                }
                                .foregroundColor(.white.opacity(0.82))
                            }
                            .frame(maxWidth: .infinity)

                            Button {
                                showQueue = true
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: "list.bullet")
                                        .font(.title3)
                                    Text("队列(\(playback.queue.count))")
                                        .font(.caption2)
                                }
                                .foregroundColor(.white.opacity(0.82))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 16)
                    }
                    .frame(width: screenGeo.size.width, height: screenGeo.size.height)
                    .onChange(of: track.id) { _ in
                        isDraggingSlider = false
                        dragValue = 0
                    }
                    .background(
                        // iOS 15 兼容的隐式导航链接，用于从播放器直达艺人/专辑/所在文件夹
                        Group {
                            NavigationLink(
                                destination: AlbumDetailView(
                                    albumhash: track.albumhash,
                                    initialTitle: track.album,
                                    playlistVM: playlistVM
                                )
                                .navigationBarHidden(false),
                                isActive: $navigateToAlbum
                            ) { EmptyView() }

                            NavigationLink(
                                destination: ArtistDetailView(
                                    artisthash: track.artists.first?.artisthash ?? "",
                                    initialName: track.artists.first?.name ?? track.artistNames,
                                    playlistVM: playlistVM
                                )
                                .navigationBarHidden(false),
                                isActive: $navigateToArtist
                            ) { EmptyView() }

                            NavigationLink(
                                destination: FolderPageView(
                                    folderPath: track.folder.isEmpty ? "$home" : track.folder,
                                    initialTitle: FolderBrowserViewModel.title(for: track.folder),
                                    isRoot: false,
                                    playlistVM: playlistVM
                                )
                                .navigationBarHidden(false),
                                isActive: $navigateToFolder
                            ) { EmptyView() }
                        }
                        .hidden()
                    )
                    .sheet(isPresented: $showQueue) {
                        QueueSheetView(playlistVM: playlistVM)
                    }
                    .sheet(isPresented: $showAddToPlaylist) {
                        AddToPlaylistSheet(
                            itemType: "tracks",
                            itemHash: track.trackhash,
                            itemTitle: track.title,
                            playlistVM: playlistVM
                        )
                    }
                    .sheet(isPresented: $showTrackInfo) {
                        TrackInfoSheet(track: track)
                    }
                } else {
                    VStack(spacing: 16) {
                        HStack {
                            Button {
                                dismissPlayer()
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.title3.bold())
                                    .foregroundColor(.white)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 8)

                        Spacer()

                        Text("当前无正在播放的歌曲")
                            .foregroundColor(.white.opacity(0.75))

                        Button("返回") {
                            dismissPlayer()
                        }
                        .buttonStyle(.borderedProminent)

                        Spacer()
                    }
                    .frame(width: screenGeo.size.width, height: screenGeo.size.height)
                }
            }
            .frame(width: screenGeo.size.width, height: screenGeo.size.height)
            .offset(y: dismissDragOffset)
            .background(immersiveBackground)
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
    }

    private func dismissPlayer() {
        dismissDragOffset = 0
        playback.showFullPlayer = false
        presentationMode.wrappedValue.dismiss()
    }

    private var verticalDismissGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                if value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) {
                    dismissDragOffset = value.translation.height * 0.75
                }
            }
            .onEnded { value in
                if value.translation.height > 60 || value.predictedEndTranslation.height > 140 {
                    triggerLightHaptic()
                    dismissPlayer()
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        dismissDragOffset = 0
                    }
                }
            }
    }

    // MARK: - 动态沉浸式封面模糊背景（GeometryReader 严格约束尺寸，防止 scaledToFill 撑破屏幕宽度）

    private var immersiveBackground: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.09, green: 0.10, blue: 0.18),
                        Color(red: 0.04, green: 0.04, blue: 0.08)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let art = playback.currentArtworkImage {
                    Image(uiImage: art)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 58, opaque: true)
                        .scaleEffect(1.25)
                        .opacity(0.62)
                        .clipped()
                        .animation(.easeInOut(duration: 0.6), value: playback.currentTrack?.trackhash)
                }

                // 暗色层次渐变遮罩，保证高亮度封面下文字依然清晰锐利
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.32),
                        Color.black.opacity(0.45),
                        Color.black.opacity(0.78)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }

    // MARK: - 睡眠定时器菜单

    private var sleepTimerMenu: some View {
        Menu {
            Button {
                playback.setSleepTimer(.minutes(15))
            } label: {
                Label("15 分钟后停止", systemImage: playback.sleepTimerOption == .minutes(15) ? "checkmark" : "timer")
            }
            Button {
                playback.setSleepTimer(.minutes(30))
            } label: {
                Label("30 分钟后停止", systemImage: playback.sleepTimerOption == .minutes(30) ? "checkmark" : "timer")
            }
            Button {
                playback.setSleepTimer(.minutes(45))
            } label: {
                Label("45 分钟后停止", systemImage: playback.sleepTimerOption == .minutes(45) ? "checkmark" : "timer")
            }
            Button {
                playback.setSleepTimer(.minutes(60))
            } label: {
                Label("60 分钟后停止", systemImage: playback.sleepTimerOption == .minutes(60) ? "checkmark" : "timer")
            }
            Button {
                playback.setSleepTimer(.afterCurrentTrack)
            } label: {
                Label("播完当前歌曲后停止", systemImage: playback.sleepTimerOption == .afterCurrentTrack ? "checkmark" : "music.note")
            }
            if playback.sleepTimerOption != .off {
                Divider()
                Button(role: .destructive) {
                    playback.setSleepTimer(.off)
                } label: {
                    Label("取消定时关闭", systemImage: "xmark.circle")
                }
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: playback.sleepTimerOption == .off ? "moon.zzz" : "moon.zzz.fill")
                    .font(.title3)
                Text(playback.formattedSleepTimerRemaining ?? "定时")
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundColor(playback.sleepTimerOption == .off ? .white.opacity(0.82) : .yellow)
        }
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
                        .foregroundColor(.yellow)
                    Text("\(Int(pct * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.yellow)
                default:
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                        .foregroundColor(.white.opacity(0.82))
                    Text(cache.isCachedInStream(track: track) ? "已缓存" : "下载")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.82))
                }
            }
        }
    }

    // MARK: - 歌词区（支持在线插件搜词 + 字号切换 + 点击跳进度）

    private var activeLyricFont: Font {
        switch lyricsFontScale {
        case 0: return .headline.bold()
        case 2: return .title2.bold()
        default: return .title3.bold()
        }
    }

    private var normalLyricFont: Font {
        switch lyricsFontScale {
        case 0: return .subheadline
        case 2: return .title3
        default: return .body
        }
    }

    private func lyricsSection(for track: Track) -> some View {
        VStack(spacing: 8) {
            // 歌词顶部小工具栏：在线搜词 & 字号切换
            HStack(spacing: 12) {
                Button {
                    Task { await playback.searchOnlineLyricsForCurrentTrack() }
                } label: {
                    HStack(spacing: 5) {
                        if playback.isSearchingOnlineLyrics {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.caption)
                        }
                        Text(playback.isSearchingOnlineLyrics ? "搜词中..." : "在线搜词")
                            .font(.caption.bold())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.16))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
                .disabled(playback.isSearchingOnlineLyrics)

                Spacer()

                if let tip = playback.lyricsSearchFeedback {
                    Text(tip)
                        .font(.caption2)
                        .foregroundColor(.yellow)
                        .lineLimit(1)
                }

                Button {
                    lyricsFontScale = (lyricsFontScale + 1) % 3
                } label: {
                    Text(lyricsFontScale == 0 ? "A-" : (lyricsFontScale == 2 ? "A+" : "A"))
                        .font(.caption.bold())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.16))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 24)

            if playback.isLoadingLyrics {
                VStack {
                    Spacer()
                    ProgressView("正在加载歌词...")
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .foregroundColor(.white.opacity(0.8))
                    Spacer()
                }
            } else if let lyrics = playback.lyrics, !lyrics.lines.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .center, spacing: 15) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { idx, line in
                                let isActive = progress.currentLyricIndex == idx
                                Text(line.text.isEmpty ? "···" : line.text)
                                    .font(isActive ? activeLyricFont : normalLyricFont)
                                    .foregroundColor(isActive ? .white : .white.opacity(0.45))
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 22)
                                    .id(idx)
                                    .onTapGesture {
                                        if let t = line.timeSeconds {
                                            playback.seek(to: t)
                                        }
                                    }
                            }
                        }
                        .padding(.vertical, 36)
                    }
                    .onChange(of: progress.currentLyricIndex) { newIdx in
                        if let idx = newIdx {
                            withAnimation(.easeInOut(duration: 0.28)) {
                                proxy.scrollTo(idx, anchor: .center)
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "text.quote")
                        .font(.largeTitle)
                        .foregroundColor(.white.opacity(0.5))
                    Text("本地暂无歌词")
                        .foregroundColor(.white.opacity(0.75))
                    Button {
                        Task { await playback.searchOnlineLyricsForCurrentTrack() }
                    } label: {
                        Label("通过 Swing Music 插件在线搜索歌词", systemImage: "magnifyingglass")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.2))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }
                    .disabled(playback.isSearchingOnlineLyrics)
                    Spacer()
                }
            }
        }
        .frame(maxHeight: 330)
    }

    private func triggerLightHaptic() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }
}
