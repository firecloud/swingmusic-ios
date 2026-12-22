import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// 循环播放模式
enum RepeatMode: Int, CaseIterable {
    case off = 0
    case all = 1
    case one = 2

    var iconName: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    var next: RepeatMode {
        RepeatMode(rawValue: (rawValue + 1) % 3) ?? .off
    }
}

/// 当前正在使用的播放引擎标识（便于在播放器界面清晰展示）
enum ActiveEngineKind: String {
    case avPlayer = "AVPlayer"
    case sfbAudioEngine = "SFBAudioEngine"
}

/// 全局双引擎播放控制器
/// - 苹果原生流式格式（MP3/AAC/M4A/WAV/ALAC/FLAC）：走 AVPlayer + CachingResourceLoader（边听边存）
/// - 非原生格式（OGG/Opus/APE/WV/MPC/TTA/SPX 等，或 AVPlayer 兜底）：走 SFBAudioEngine 本地全格式高精度解码
/// - 完整支持后台播放、锁屏封面与进度控制、线控/蓝牙耳机、同步歌词、播放记录上报
@MainActor
final class PlaybackManager: ObservableObject {
    static let shared = PlaybackManager()

    // MARK: - Published UI 状态

    @Published private(set) var queue: [Track] = []
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var bufferingProgress: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var repeatMode: RepeatMode = .off
    @Published var isShuffleEnabled: Bool = false
    @Published private(set) var activeEngine: ActiveEngineKind = .avPlayer
    @Published private(set) var playbackError: String?

    @Published private(set) var lyrics: LyricsResponse?
    @Published private(set) var isLoadingLyrics: Bool = false
    @Published private(set) var currentLyricIndex: Int?

    @Published var showFullPlayer: Bool = false

    var currentTrack: Track? {
        guard currentIndex >= 0, currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    /// 需交由 SFBAudioEngine 解码的非苹果原生扩展名集合
    private static let sfbPreferredExtensions: Set<String> = [
        "ogg", "oga", "opus", "wv", "ape", "mpc", "tta", "spx", "dsf", "dff", "mod", "it", "s3m", "xm"
    ]

    // MARK: - 内部引擎对象

    private var avPlayer: AVPlayer?
    private var avPlayerTimeObserver: Any?
    private var avItemEndObserver: NSObjectProtocol?
    private var avItemStatusObservation: NSKeyValueObservation?
    private var resourceLoaderDelegate: CachingResourceLoaderDelegate?

    private let sfbAdapter = SFBAudioEngineAdapter()
    private var sfbProgressTimer: Timer?

    private var currentLoadTask: Task<Void, Never>?
    private var playSessionStartDate: Date?
    private var playSourceTag: String = "tr:ios"
    private var hasReportedScrobbleForCurrent = false
    private var currentArtworkImage: UIImage?

    private init() {
        configureAudioSession()
        configureRemoteCommands()
        bindSFBAdapter()
        observeAudioSessionNotifications()
    }

    // MARK: - 音频会话与系统锁屏控制配置

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("[AudioSession] 配置失败: \(error)")
        }
    }

    private func observeAudioSessionNotifications() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let info = notification.userInfo,
                  let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }

            Task { @MainActor in
                switch type {
                case .began:
                    self.pause()
                case .ended:
                    if let optVal = info[AVAudioSessionInterruptionOptionKey] as? UInt {
                        let options = AVAudioSession.InterruptionOptions(rawValue: optVal)
                        if options.contains(.shouldResume) {
                            self.resume()
                        }
                    }
                @unknown default:
                    break
                }
            }
        }

        // 拔出耳机或蓝牙断开时自动暂停
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal),
                  reason == .oldDeviceUnavailable else { return }

            Task { @MainActor in
                self?.pause()
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNext(userInitiated: true) }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playPrevious() }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    private func bindSFBAdapter() {
        sfbAdapter.onStateChanged = { [weak self] state in
            guard let self = self, self.activeEngine == .sfbAudioEngine else { return }
            self.isPlaying = (state == .playing)
            self.updateNowPlayingPlaybackState()
        }

        sfbAdapter.onEndOfAudio = { [weak self] in
            guard let self = self, self.activeEngine == .sfbAudioEngine else { return }
            self.handleTrackDidFinish()
        }

        sfbAdapter.onError = { [weak self] error in
            guard let self = self, self.activeEngine == .sfbAudioEngine else { return }
            self.isBuffering = false
            self.isPlaying = false
            self.playbackError = "SFBAudioEngine 解码失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 公开队列与播放操作

    /// 播放指定曲目列表并从 startIndex 开始
    func playTracks(_ tracks: [Track], startingAt index: Int = 0, source: String = "tr:ios") {
        guard !tracks.isEmpty else { return }
        reportPendingScrobbleIfNeeded()

        let safeIndex = max(0, min(index, tracks.count - 1))
        playSourceTag = source
        queue = tracks
        currentIndex = safeIndex
        startPlayingCurrentTrack()
    }

    /// 随机播放指定列表
    func shuffleAndPlay(_ tracks: [Track], source: String = "tr:ios") {
        guard !tracks.isEmpty else { return }
        isShuffleEnabled = true
        let shuffled = tracks.shuffled()
        playTracks(shuffled, startingAt: 0, source: source)
    }

    /// 插入到下一首播放
    func playNextInQueue(_ track: Track) {
        if queue.isEmpty {
            playTracks([track], startingAt: 0)
            return
        }
        let insertIndex = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertIndex)
    }

    /// 追加到播放队列末尾
    func appendToQueue(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if queue.isEmpty {
            playTracks(tracks, startingAt: 0)
        } else {
            queue.append(contentsOf: tracks)
        }
    }

    func playTrackInQueue(at index: Int) {
        guard index >= 0, index < queue.count else { return }
        reportPendingScrobbleIfNeeded()
        currentIndex = index
        startPlayingCurrentTrack()
    }

    func removeFromQueue(at offsets: IndexSet) {
        for idx in offsets.sorted(by: >) {
            guard idx < queue.count else { continue }
            if idx == currentIndex {
                queue.remove(at: idx)
                if queue.isEmpty {
                    stopAll()
                    currentIndex = -1
                } else {
                    currentIndex = min(idx, queue.count - 1)
                    startPlayingCurrentTrack()
                }
            } else {
                queue.remove(at: idx)
                if idx < currentIndex {
                    currentIndex -= 1
                }
            }
        }
    }

    func moveInQueue(from source: IndexSet, to destination: Int) {
        let playingID = currentTrack?.id
        queue.move(fromOffsets: source, toOffset: destination)
        if let playingID = playingID, let newIdx = queue.firstIndex(where: { $0.id == playingID }) {
            currentIndex = newIdx
        }
    }

    func clearQueue() {
        reportPendingScrobbleIfNeeded()
        stopAll()
        queue.removeAll()
        currentIndex = -1
        lyrics = nil
        currentLyricIndex = nil
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        switch activeEngine {
        case .avPlayer:
            avPlayer?.pause()
        case .sfbAudioEngine:
            sfbAdapter.pause()
        }
        isPlaying = false
        updateNowPlayingPlaybackState()
    }

    func resume() {
        guard currentTrack != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        switch activeEngine {
        case .avPlayer:
            avPlayer?.play()
            isPlaying = true
        case .sfbAudioEngine:
            do {
                try sfbAdapter.resume()
                isPlaying = true
            } catch {
                playbackError = "恢复播放失败：\(error.localizedDescription)"
            }
        }
        updateNowPlayingPlaybackState()
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, 1)))
        currentTime = clamped
        switch activeEngine {
        case .avPlayer:
            let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
            avPlayer?.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        case .sfbAudioEngine:
            sfbAdapter.seek(to: clamped)
        }
        updateCurrentLyricIndex()
        updateNowPlayingPlaybackState()
    }

    func playNext(userInitiated: Bool = false) {
        guard !queue.isEmpty else { return }
        reportPendingScrobbleIfNeeded()

        if !userInitiated && repeatMode == .one {
            seek(to: 0)
            resume()
            return
        }

        if isShuffleEnabled && queue.count > 1 {
            var nextIdx = Int.random(in: 0..<queue.count)
            while nextIdx == currentIndex {
                nextIdx = Int.random(in: 0..<queue.count)
            }
            currentIndex = nextIdx
            startPlayingCurrentTrack()
            return
        }

        if currentIndex + 1 < queue.count {
            currentIndex += 1
            startPlayingCurrentTrack()
        } else if repeatMode == .all {
            currentIndex = 0
            startPlayingCurrentTrack()
        } else {
            pause()
            seek(to: 0)
        }
    }

    func playPrevious() {
        guard !queue.isEmpty else { return }
        if currentTime > 3.5 {
            seek(to: 0)
            return
        }
        reportPendingScrobbleIfNeeded()
        if currentIndex > 0 {
            currentIndex -= 1
            startPlayingCurrentTrack()
        } else if repeatMode == .all {
            currentIndex = queue.count - 1
            startPlayingCurrentTrack()
        } else {
            seek(to: 0)
        }
    }

    /// 切换当前歌曲收藏状态并同步队列中的副本
    func toggleFavoriteForCurrentTrack() async {
        guard let track = currentTrack else { return }
        let newValue = !track.isFavorite
        do {
            try await APIClient.shared.setFavorite(hash: track.trackhash, type: "track", isFavorite: newValue)
            updateTrackFavoriteLocally(trackhash: track.trackhash, isFavorite: newValue)
        } catch {
            playbackError = error.localizedDescription
        }
    }

    func updateTrackFavoriteLocally(trackhash: String, isFavorite: Bool) {
        for i in queue.indices where queue[i].trackhash == trackhash {
            queue[i].isFavorite = isFavorite
        }
    }

    // MARK: - 核心双引擎调度

    private func stopAll() {
        currentLoadTask?.cancel()
        currentLoadTask = nil

        if let obs = avPlayerTimeObserver {
            avPlayer?.removeTimeObserver(obs)
            avPlayerTimeObserver = nil
        }
        if let endObs = avItemEndObserver {
            NotificationCenter.default.removeObserver(endObs)
            avItemEndObserver = nil
        }
        avItemStatusObservation?.invalidate()
        avItemStatusObservation = nil

        resourceLoaderDelegate?.cancelAll()
        resourceLoaderDelegate = nil
        avPlayer?.pause()
        avPlayer = nil

        sfbProgressTimer?.invalidate()
        sfbProgressTimer = nil
        sfbAdapter.stop()

        isPlaying = false
        isBuffering = false
        bufferingProgress = 0
    }

    private func startPlayingCurrentTrack() {
        guard let track = currentTrack else { return }
        stopAll()

        playbackError = nil
        currentTime = 0
        duration = Double(max(track.duration, 1))
        isBuffering = true
        bufferingProgress = 0
        playSessionStartDate = Date()
        hasReportedScrobbleForCurrent = false
        currentArtworkImage = nil

        try? AVAudioSession.sharedInstance().setActive(true)
        updateNowPlayingMetadata(for: track, artwork: nil)
        loadArtworkAndLyrics(for: track)
        preloadUpcomingTrack()

        let ext = track.fileExtension
        let needsSFB = Self.sfbPreferredExtensions.contains(ext)

        if let localURL = AudioCacheManager.shared.localPlayableURL(for: track) {
            if needsSFB {
                playLocalWithSFB(fileURL: localURL, track: track)
            } else {
                playLocalWithAVPlayer(fileURL: localURL, track: track)
            }
            return
        }

        // 未命中本地缓存，需要网络加载
        if needsSFB {
            // 非苹果原生格式（OGG / Opus / APE / WV 等）：先高速缓冲落盘，再用 SFBAudioEngine 本地全格式解码
            activeEngine = .sfbAudioEngine
            currentLoadTask = Task { [weak self] in
                guard let self = self else { return }
                do {
                    let cachedFileURL = try await AudioCacheManager.shared.fetchIntoStreamCache(track: track) { pct in
                        Task { @MainActor in
                            self.bufferingProgress = pct
                        }
                    }
                    guard !Task.isCancelled else { return }
                    self.playLocalWithSFB(fileURL: cachedFileURL, track: track)
                } catch is CancellationError {
                    return
                } catch {
                    self.isBuffering = false
                    self.playbackError = "音频缓冲失败：\(error.localizedDescription)"
                }
            }
        } else {
            // 苹果原生流式格式（MP3 / AAC / M4A / WAV / ALAC / FLAC）：走 AVPlayer + 边听边存代理
            playRemoteWithAVPlayer(track: track)
        }
    }

    private func playLocalWithAVPlayer(fileURL: URL, track: Track) {
        activeEngine = .avPlayer
        let item = AVPlayerItem(url: fileURL)
        attachAVPlayer(item: item, track: track, allowFallbackToSFB: true)
    }

    private func playRemoteWithAVPlayer(track: Track) {
        guard let remoteURL = APIClient.shared.audioStreamURL(for: track),
              let customURL = CachingResourceLoaderDelegate.customURL(from: remoteURL) else {
            isBuffering = false
            playbackError = "无法构建音频流地址"
            return
        }

        activeEngine = .avPlayer
        let loader = CachingResourceLoaderDelegate(
            track: track,
            originalURL: remoteURL,
            cacheEnabled: AudioCacheManager.shared.cacheWhileStreaming
        )
        resourceLoaderDelegate = loader

        let asset = AVURLAsset(url: customURL)
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "com.swingmusic.avloader"))
        let item = AVPlayerItem(asset: asset)
        attachAVPlayer(item: item, track: track, allowFallbackToSFB: true)
    }

    private func attachAVPlayer(item: AVPlayerItem, track: Track, allowFallbackToSFB: Bool) {
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        self.avPlayer = player

        avItemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.avPlayer?.currentItem === observedItem else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isBuffering = false
                    let dur = observedItem.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self.duration = dur
                    }
                    self.updateNowPlayingPlaybackState()
                case .failed:
                    if allowFallbackToSFB {
                        // AVPlayer 不兼容该编码变体时自动降级到 SFBAudioEngine！
                        self.fallbackToSFBEngine(for: track)
                    } else {
                        self.isBuffering = false
                        self.isPlaying = false
                        self.playbackError = observedItem.error?.localizedDescription ?? "播放失败"
                    }
                default:
                    break
                }
            }
        }

        avItemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleTrackDidFinish()
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        avPlayerTimeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self = self, self.activeEngine == .avPlayer else { return }
                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                    self.updateCurrentLyricIndex()
                }
                if let dur = self.avPlayer?.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    self.duration = dur
                }
                self.isPlaying = (self.avPlayer?.rate ?? 0) > 0
                if self.isPlaying {
                    self.isBuffering = false
                }
            }
        }

        player.play()
        isPlaying = true
        updateNowPlayingPlaybackState()
    }

    /// 当 AVPlayer 遇到不兼容编码时自动切换到 SFBAudioEngine 兜底解码
    private func fallbackToSFBEngine(for track: Track) {
        stopAll()
        activeEngine = .sfbAudioEngine
        isBuffering = true
        currentLoadTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let localURL = try await AudioCacheManager.shared.fetchIntoStreamCache(track: track) { pct in
                    Task { @MainActor in
                        self.bufferingProgress = pct
                    }
                }
                guard !Task.isCancelled else { return }
                self.playLocalWithSFB(fileURL: localURL, track: track)
            } catch is CancellationError {
                return
            } catch {
                self.isBuffering = false
                self.playbackError = "降级解码失败：\(error.localizedDescription)"
            }
        }
    }

    private func playLocalWithSFB(fileURL: URL, track: Track) {
        activeEngine = .sfbAudioEngine
        do {
            try sfbAdapter.play(fileURL: fileURL)
            isBuffering = false
            isPlaying = true
            let total = sfbAdapter.totalTime
            if total.isFinite && total > 0 {
                duration = total
            }
            startSFBProgressTimer()
            updateNowPlayingPlaybackState()
        } catch {
            isBuffering = false
            isPlaying = false
            playbackError = "音频解码失败：\(error.localizedDescription)"
        }
    }

    private func startSFBProgressTimer() {
        sfbProgressTimer?.invalidate()
        sfbProgressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.activeEngine == .sfbAudioEngine else { return }
                let cur = self.sfbAdapter.currentTime
                if cur.isFinite && cur >= 0 {
                    self.currentTime = cur
                    self.updateCurrentLyricIndex()
                }
                let total = self.sfbAdapter.totalTime
                if total.isFinite && total > 0 {
                    self.duration = total
                }
                self.isPlaying = self.sfbAdapter.isPlaying
            }
        }
    }

    private func handleTrackDidFinish() {
        reportPendingScrobbleIfNeeded()
        playNext(userInitiated: false)
    }

    // MARK: - 封面、歌词、预缓存与锁屏更新

    private func loadArtworkAndLyrics(for track: Track) {
        let trackhash = track.trackhash
        lyrics = AudioCacheManager.shared.loadCachedLyrics(for: trackhash)
        currentLyricIndex = nil
        isLoadingLyrics = (lyrics == nil)

        Task { [weak self] in
            guard let self = self else { return }

            // 1. 加载高清封面给锁屏 NowPlaying 使用
            var img = ImageCacheManager.shared.loadOfflineArtwork(albumhash: track.albumhash, trackhash: track.trackhash)
            if img == nil, let url = APIClient.shared.thumbnailURL(image: track.image, size: "large") {
                img = await ImageCacheManager.shared.loadImage(from: url)
            }
            if self.currentTrack?.trackhash == trackhash {
                self.currentArtworkImage = img
                self.updateNowPlayingMetadata(for: track, artwork: img)
            }

            // 2. 拉取歌词（离线则保留本地缓存歌词）
            if let fetched = try? await APIClient.shared.fetchLyrics(trackhash: track.trackhash, filepath: track.filepath) {
                AudioCacheManager.shared.saveLyricsCache(fetched, for: trackhash)
                if self.currentTrack?.trackhash == trackhash {
                    self.lyrics = fetched
                    self.isLoadingLyrics = false
                    self.updateCurrentLyricIndex()
                }
            } else if self.currentTrack?.trackhash == trackhash {
                self.isLoadingLyrics = false
            }
        }
    }

    private func updateCurrentLyricIndex() {
        guard let lyrics = lyrics, lyrics.synced, !lyrics.lines.isEmpty else {
            currentLyricIndex = nil
            return
        }
        var active: Int?
        for (idx, line) in lyrics.lines.enumerated() {
            if let t = line.timeSeconds, t <= currentTime + 0.15 {
                active = idx
            } else {
                break
            }
        }
        if currentLyricIndex != active {
            currentLyricIndex = active
        }
    }

    private func preloadUpcomingTrack() {
        let nextIdx = currentIndex + 1
        guard nextIdx >= 0, nextIdx < queue.count else { return }
        AudioCacheManager.shared.preloadIfNeeded(track: queue[nextIdx])
    }

    private func updateNowPlayingMetadata(for track: Track, artwork: UIImage?) {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = track.title
        info[MPMediaItemPropertyArtist] = track.artistNames
        info[MPMediaItemPropertyAlbumTitle] = track.album
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0

        if let artwork = artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func updateNowPlayingPlaybackState() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        updateNowPlayingMetadata(for: track, artwork: currentArtworkImage)
    }

    /// 上报当前曲目的播放时长到 Swing Music 服务端（用于首页最近播放与听歌统计）
    private func reportPendingScrobbleIfNeeded() {
        guard !hasReportedScrobbleForCurrent, let track = currentTrack else { return }
        let listened = Int(currentTime)
        guard listened >= 10 else { return }
        hasReportedScrobbleForCurrent = true

        let source = playSourceTag
        Task.detached(priority: .background) {
            await APIClient.shared.logTrackPlay(trackhash: track.trackhash, duration: listened, source: source)
        }
    }
}
