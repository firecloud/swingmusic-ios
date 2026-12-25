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

/// 当前正在使用的播放引擎标识
enum ActiveEngineKind: String {
    case avPlayer = "AVPlayer"
    case sfbAudioEngine = "SFBAudioEngine"
}

/// 睡眠定时关闭选项
enum SleepTimerOption: Equatable {
    case off
    case afterCurrentTrack
    case minutes(Int)

    var displayLabel: String {
        switch self {
        case .off: return "关闭"
        case .afterCurrentTrack: return "播完当前歌曲"
        case .minutes(let m): return "\(m) 分钟后"
        }
    }
}

/// 断点续播快照模型（持久化到 Application Support，重启 App 自动恢复队列与进度）
private struct PlaybackSnapshot: Codable {
    let queue: [Track]
    let currentIndex: Int
    let currentTime: Double
    let duration: Double
    let repeatModeRaw: Int
    let isShuffleEnabled: Bool
    let playSourceTag: String
}

/// 高频播放进度与歌词状态（与 PlaybackManager 彻底分离）
/// 仅由 MiniPlayerBar 进度条和 FullPlayerView 订阅，避免每秒 4 次的进度跳动触发全 App 列表重绘卡顿！
@MainActor
final class PlaybackProgressStore: ObservableObject {
    static let shared = PlaybackProgressStore()

    @Published var currentTime: Double = 0
    @Published var duration: Double = 1
    @Published var bufferingProgress: Double = 0
    @Published var currentLyricIndex: Int?

    private init() {}

    func reset(duration: Double) {
        self.currentTime = 0
        self.duration = max(duration, 1)
        self.bufferingProgress = 0
        self.currentLyricIndex = nil
    }
}

/// 全局双引擎播放控制器（高稳定防闪退 + 列表零重绘优化版）
/// - 复用单个 AVPlayer 实例（replaceCurrentItem），切歌前先断开旧 AVPlayerItem/AVURLAsset 再释放 ResourceLoader
/// - 懒加载 SFBAudioEngineAdapter，仅播放 OGG/Opus/APE/WV 等格式或 AVPlayer 兜底时才启用
/// - 引入 trackLoadID 代际号严格隔离切歌后的所有异步回调，彻底消除切歌竞态崩溃
/// - 高频 currentTime/bufferingProgress 写入独立的 PlaybackProgressStore，保障列表 60/120fps 滑动丝滑
@MainActor
final class PlaybackManager: ObservableObject {
    static let shared = PlaybackManager()

    let progress = PlaybackProgressStore.shared

    // MARK: - Published UI 低频状态（仅在切歌/播放暂停/队列变更时触发）

    @Published private(set) var queue: [Track] = []
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isBuffering: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var isShuffleEnabled: Bool = false
    @Published private(set) var playbackRate: Float = 1.0
    @Published private(set) var activeEngine: ActiveEngineKind = .avPlayer

    static let supportedPlaybackRates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    @Published private(set) var playbackError: String?

    @Published private(set) var lyrics: LyricsResponse?
    @Published private(set) var isLoadingLyrics: Bool = false
    @Published private(set) var isSearchingOnlineLyrics: Bool = false
    @Published var lyricsSearchFeedback: String?

    /// 睡眠定时器状态
    @Published private(set) var sleepTimerOption: SleepTimerOption = .off
    @Published private(set) var sleepTimerRemainingSeconds: Int?

    @Published var showFullPlayer: Bool = false

    /// 缓存当前高亮封面，供全屏沉浸式模糊背景与锁屏共用
    @Published private(set) var currentArtworkImage: UIImage?

    /// 便捷访问当前进度与时长（透传自独立的 PlaybackProgressStore）
    var currentTime: Double {
        get { progress.currentTime }
        set { progress.currentTime = newValue }
    }

    var duration: Double {
        get { progress.duration }
        set { progress.duration = newValue }
    }

    var bufferingProgress: Double {
        get { progress.bufferingProgress }
        set { progress.bufferingProgress = newValue }
    }

    var currentLyricIndex: Int? {
        get { progress.currentLyricIndex }
        set { progress.currentLyricIndex = newValue }
    }

    var currentTrack: Track? {
        guard currentIndex >= 0, currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    /// 需交由 SFBAudioEngine 解码的非苹果原生扩展名集合
    private static let sfbPreferredExtensions: Set<String> = [
        "ogg", "oga", "opus", "wv", "ape", "mpc", "tta", "spx", "dsf", "dff", "mod", "it", "s3m", "xm"
    ]

    // MARK: - 内部引擎对象

    /// 复用同一个 AVPlayer 实例，彻底规避切歌时频繁销毁 AVPlayer 导致的 TimeObserver/KVO 崩溃
    private let avPlayer: AVPlayer = {
        let p = AVPlayer()
        p.automaticallyWaitsToMinimizeStalling = true
        return p
    }()
    private var avPlayerTimeObserver: Any?
    private var avItemEndObserver: NSObjectProtocol?
    private var avItemStatusObservation: NSKeyValueObservation?
    private var currentAsset: AVURLAsset?
    private var resourceLoaderDelegate: CachingResourceLoaderDelegate?
    private let resourceLoaderCallbackQueue = DispatchQueue(label: "com.swingmusic.avloader.callback")

    /// 懒加载 SFBAudioEngine，普通 MP3/M4A/FLAC 播放时不触碰其 C++ 线程与 AVAudioEngine
    private var sfbAdapter: SFBAudioEngineAdapter?
    private var sfbProgressTimer: Timer?

    /// 每次切歌生成唯一 ID，过滤一切来自上一首歌的迟到异步回调
    private var currentLoadID = UUID()
    private var currentLoadTask: Task<Void, Never>?
    private var artworkLyricsTask: Task<Void, Never>?

    private var playSourceTag: String = "tr:ios"
    private var hasReportedScrobbleForCurrent = false

    /// 断点续播待机恢复状态：重启后仅恢复队列与进度，用户点播放时无缝跳转至上次秒数
    private var hasLoadedMediaForCurrentTrack = false
    private var pendingSeekTimeAfterLoad: Double?
    private var lastSnapshotSaveDate: Date = .distantPast
    private var sleepCountdownTimer: Timer?

    private var snapshotFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        return appSupport.appendingPathComponent("playback_snapshot.json")
    }

    private init() {
        configureAudioSession()
        configureRemoteCommands()
        installAVPlayerPeriodicObserver()
        observeAudioSessionNotifications()
        observeAppLifecycleForSnapshot()
        restorePlaybackSnapshot()
    }

    private func getOrCreateSFBAdapter() -> SFBAudioEngineAdapter {
        if let existing = sfbAdapter {
            return existing
        }
        let adapter = SFBAudioEngineAdapter()
        adapter.onStateChanged = { [weak self] state in
            guard let self = self, self.activeEngine == .sfbAudioEngine else { return }
            self.isPlaying = (state == .playing)
            self.updateNowPlayingPlaybackState()
        }
        adapter.onEndOfAudio = { [weak self] in
            guard let self = self, self.activeEngine == .sfbAudioEngine else { return }
            self.handleTrackDidFinish()
        }
        adapter.onError = { [weak self] error in
            guard let self = self, self.activeEngine == .sfbAudioEngine else { return }
            self.isBuffering = false
            self.isPlaying = false
            self.playbackError = "SFBAudioEngine 解码失败：\(error.localizedDescription)"
        }
        sfbAdapter = adapter
        adapter.setPlaybackRate(playbackRate)
        return adapter
    }

    // MARK: - 音频会话、持久时间观察器与锁屏控制

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("[AudioSession] 配置失败: \(error)")
        }
    }

    private func installAVPlayerPeriodicObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        avPlayerTimeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self = self,
                      self.activeEngine == .avPlayer,
                      let item = self.avPlayer.currentItem else { return }

                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    self.progress.currentTime = sec
                    self.updateCurrentLyricIndex()
                    self.savePlaybackSnapshotThrottled()
                }
                let dur = item.duration.seconds
                if dur.isFinite && dur > 0 && abs(self.progress.duration - dur) > 0.5 {
                    self.progress.duration = dur
                }
                let playingNow = self.avPlayer.rate > 0
                if self.isPlaying != playingNow {
                    self.isPlaying = playingNow
                }
                if playingNow && self.isBuffering {
                    self.isBuffering = false
                }
            }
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

    private func observeAppLifecycleForSnapshot() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.savePlaybackSnapshot(force: true)
            }
        }

        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.savePlaybackSnapshot(force: true)
            }
        }
    }

    // MARK: - 断点续播快照持久化

    private func savePlaybackSnapshotThrottled() {
        if Date().timeIntervalSince(lastSnapshotSaveDate) >= 12 {
            savePlaybackSnapshot(force: false)
        }
    }

    func savePlaybackSnapshot(force: Bool = false) {
        lastSnapshotSaveDate = Date()
        guard !queue.isEmpty, currentIndex >= 0, currentIndex < queue.count else {
            if force {
                try? FileManager.default.removeItem(at: snapshotFileURL)
            }
            return
        }

        // 限制持久化前 500 首（以当前索引附近截断），兼顾速度与体验
        let maxCount = 500
        let savedQueue: [Track]
        let savedIndex: Int
        if queue.count <= maxCount {
            savedQueue = queue
            savedIndex = currentIndex
        } else {
            let start = max(0, min(currentIndex - 100, queue.count - maxCount))
            savedQueue = Array(queue[start..<(start + maxCount)])
            savedIndex = currentIndex - start
        }

        let snapshot = PlaybackSnapshot(
            queue: savedQueue,
            currentIndex: savedIndex,
            currentTime: progress.currentTime,
            duration: progress.duration,
            repeatModeRaw: repeatMode.rawValue,
            isShuffleEnabled: isShuffleEnabled,
            playSourceTag: playSourceTag
        )
        let targetURL = snapshotFileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }

    private func restorePlaybackSnapshot() {
        guard let data = try? Data(contentsOf: snapshotFileURL),
              let snapshot = try? JSONDecoder().decode(PlaybackSnapshot.self, from: data),
              !snapshot.queue.isEmpty,
              snapshot.currentIndex >= 0,
              snapshot.currentIndex < snapshot.queue.count else {
            return
        }

        queue = snapshot.queue
        currentIndex = snapshot.currentIndex
        repeatMode = RepeatMode(rawValue: snapshot.repeatModeRaw) ?? .off
        isShuffleEnabled = snapshot.isShuffleEnabled
        playSourceTag = snapshot.playSourceTag

        let track = queue[currentIndex]
        progress.duration = max(snapshot.duration, Double(max(track.duration, 1)))
        progress.currentTime = min(max(0, snapshot.currentTime), progress.duration)
        hasLoadedMediaForCurrentTrack = false
        pendingSeekTimeAfterLoad = snapshot.currentTime > 1.0 ? snapshot.currentTime : nil
        isPlaying = false

        // 预加载封面与歌词，让迷你播放器启动即显示完整信息
        loadArtworkAndLyrics(for: track, loadID: currentLoadID)
        updateNowPlayingMetadata(for: track, artwork: nil)
    }

    // MARK: - 睡眠定时关闭（Sleep Timer）

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepCountdownTimer?.invalidate()
        sleepCountdownTimer = nil
        sleepTimerOption = option

        switch option {
        case .off:
            sleepTimerRemainingSeconds = nil
        case .afterCurrentTrack:
            sleepTimerRemainingSeconds = nil
        case .minutes(let mins):
            let totalSec = max(60, mins * 60)
            sleepTimerRemainingSeconds = totalSec
            sleepCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    guard let remain = self.sleepTimerRemainingSeconds else {
                        self.setSleepTimer(.off)
                        return
                    }
                    if remain <= 1 {
                        self.pause()
                        self.setSleepTimer(.off)
                    } else {
                        self.sleepTimerRemainingSeconds = remain - 1
                    }
                }
            }
        }
    }

    var formattedSleepTimerRemaining: String? {
        switch sleepTimerOption {
        case .off:
            return nil
        case .afterCurrentTrack:
            return "本曲后停"
        case .minutes:
            guard let sec = sleepTimerRemainingSeconds else { return nil }
            let m = sec / 60
            let s = sec % 60
            return String(format: "%02d:%02d", m, s)
        }
    }

    // MARK: - 在线歌词插件搜索

    func searchOnlineLyricsForCurrentTrack() async {
        guard let track = currentTrack else { return }
        let loadID = currentLoadID
        isSearchingOnlineLyrics = true
        lyricsSearchFeedback = nil
        defer { isSearchingOnlineLyrics = false }

        do {
            let fetched = try await APIClient.shared.searchOnlineLyrics(track: track)
            guard currentLoadID == loadID else { return }
            if !fetched.lines.isEmpty {
                AudioCacheManager.shared.saveLyricsCache(fetched, for: track.trackhash)
                lyrics = fetched
                updateCurrentLyricIndex()
                lyricsSearchFeedback = "已在线匹配歌词并同步保存"
            } else {
                lyricsSearchFeedback = "未找到匹配歌词"
            }
        } catch {
            guard currentLoadID == loadID else { return }
            lyricsSearchFeedback = "在线搜词失败：\(error.localizedDescription)"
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

    // MARK: - 公开队列与播放操作

    func playTracks(_ tracks: [Track], startingAt index: Int = 0, source: String = "tr:ios") {
        guard !tracks.isEmpty else { return }
        reportPendingScrobbleIfNeeded()

        let safeIndex = max(0, min(index, tracks.count - 1))
        playSourceTag = source
        queue = tracks
        currentIndex = safeIndex
        startPlayingCurrentTrack()
    }

    func shuffleAndPlay(_ tracks: [Track], source: String = "tr:ios") {
        guard !tracks.isEmpty else { return }
        isShuffleEnabled = true
        let shuffled = tracks.shuffled()
        playTracks(shuffled, startingAt: 0, source: source)
    }

    func playNextInQueue(_ track: Track) {
        if queue.isEmpty {
            playTracks([track], startingAt: 0)
            return
        }
        let insertIndex = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertIndex)
    }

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
        hasLoadedMediaForCurrentTrack = false
        pendingSeekTimeAfterLoad = nil
        lyrics = nil
        currentLyricIndex = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        savePlaybackSnapshot(force: true)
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
            avPlayer.pause()
        case .sfbAudioEngine:
            sfbAdapter?.pause()
        }
        isPlaying = false
        updateNowPlayingPlaybackState()
        savePlaybackSnapshot(force: false)
    }

    func setPlaybackRate(_ rate: Float) {
        let clamped = max(0.5, min(rate, 2.0))
        playbackRate = clamped
        switch activeEngine {
        case .avPlayer:
            if isPlaying {
                avPlayer.rate = clamped
            }
        case .sfbAudioEngine:
            sfbAdapter?.setPlaybackRate(clamped)
        }
        updateNowPlayingPlaybackState()
    }

    var formattedPlaybackRate: String {
        if playbackRate == 1.0 { return "1x" }
        if playbackRate.truncatingRemainder(dividingBy: 1.0) == 0 {
            return "\(Int(playbackRate))x"
        }
        return String(format: "%.2gx", playbackRate)
    }

    func resume() {
        guard currentTrack != nil else { return }
        // 若是刚从断点续播快照恢复但尚未加载媒体，点击播放时无缝载入并跳转到上次秒数
        if !hasLoadedMediaForCurrentTrack {
            let seekTarget = pendingSeekTimeAfterLoad ?? (progress.currentTime > 1.0 ? progress.currentTime : nil)
            startPlayingCurrentTrack(initialSeekTime: seekTarget)
            return
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        switch activeEngine {
        case .avPlayer:
            avPlayer.rate = playbackRate
            isPlaying = true
        case .sfbAudioEngine:
            do {
                sfbAdapter?.setPlaybackRate(playbackRate)
                try sfbAdapter?.resume()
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
            guard avPlayer.currentItem != nil else { return }
            let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
            avPlayer.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        case .sfbAudioEngine:
            sfbAdapter?.seek(to: clamped)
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

    // MARK: - 核心双引擎调度（严格按序清理，杜绝切歌闪退）

    private func stopAll() {
        // 1. 立即切换代际号并取消异步任务，屏蔽所有旧歌迟到回调
        currentLoadID = UUID()
        currentLoadTask?.cancel()
        currentLoadTask = nil
        artworkLyricsTask?.cancel()
        artworkLyricsTask = nil

        // 2. 先解除旧 AVPlayerItem 的观察者，再暂停并卸下 currentItem，再取消 Asset 与 ResourceLoader
        if let endObs = avItemEndObserver {
            NotificationCenter.default.removeObserver(endObs)
            avItemEndObserver = nil
        }
        avItemStatusObservation?.invalidate()
        avItemStatusObservation = nil

        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)

        currentAsset?.cancelLoading()
        currentAsset?.resourceLoader.setDelegate(nil, queue: nil)
        currentAsset = nil

        resourceLoaderDelegate?.cancelAll()
        resourceLoaderDelegate = nil

        // 3. 仅当 SFBAudioEngine 已创建且活跃时才停止它
        sfbProgressTimer?.invalidate()
        sfbProgressTimer = nil
        if let adapter = sfbAdapter, activeEngine == .sfbAudioEngine || adapter.isPlaying {
            adapter.stop()
        }

        isPlaying = false
        isBuffering = false
        bufferingProgress = 0
    }

    private func startPlayingCurrentTrack(initialSeekTime: Double? = nil) {
        guard let track = currentTrack else { return }
        stopAll()

        let loadID = currentLoadID
        hasLoadedMediaForCurrentTrack = true
        pendingSeekTimeAfterLoad = initialSeekTime
        playbackError = nil
        lyricsSearchFeedback = nil
        currentTime = initialSeekTime ?? 0
        duration = Double(max(track.duration, 1))
        isBuffering = true
        bufferingProgress = 0
        hasReportedScrobbleForCurrent = false
        currentArtworkImage = nil

        try? AVAudioSession.sharedInstance().setActive(true)
        updateNowPlayingMetadata(for: track, artwork: nil)
        loadArtworkAndLyrics(for: track, loadID: loadID)
        preloadUpcomingTrack()
        savePlaybackSnapshot(force: false)

        let ext = track.fileExtension
        let needsSFB = Self.sfbPreferredExtensions.contains(ext)

        if let localURL = AudioCacheManager.shared.localPlayableURL(for: track) {
            if needsSFB {
                playLocalWithSFB(fileURL: localURL, track: track, loadID: loadID)
            } else {
                playLocalWithAVPlayer(fileURL: localURL, track: track, loadID: loadID)
            }
            return
        }

        if needsSFB {
            activeEngine = .sfbAudioEngine
            currentLoadTask = Task { [weak self] in
                guard let self = self else { return }
                do {
                    let cachedFileURL = try await AudioCacheManager.shared.fetchIntoStreamCache(track: track) { pct in
                        Task { @MainActor [weak self] in
                            guard let self = self, self.currentLoadID == loadID else { return }
                            self.bufferingProgress = pct
                        }
                    }
                    guard !Task.isCancelled, self.currentLoadID == loadID else { return }
                    self.playLocalWithSFB(fileURL: cachedFileURL, track: track, loadID: loadID)
                } catch is CancellationError {
                    return
                } catch {
                    guard self.currentLoadID == loadID else { return }
                    self.isBuffering = false
                    self.playbackError = "音频缓冲失败：\(error.localizedDescription)"
                }
            }
        } else {
            playRemoteWithAVPlayer(track: track, loadID: loadID)
        }
    }

    private func playLocalWithAVPlayer(fileURL: URL, track: Track, loadID: UUID) {
        activeEngine = .avPlayer
        let asset = AVURLAsset(url: fileURL)
        currentAsset = asset
        let item = AVPlayerItem(asset: asset)
        attachAVPlayerItem(item, track: track, loadID: loadID, allowFallbackToSFB: true)
    }

    private func playRemoteWithAVPlayer(track: Track, loadID: UUID) {
        guard let remoteURL = APIClient.shared.audioStreamURL(for: track),
              let customURL = CachingResourceLoaderDelegate.customURL(from: remoteURL) else {
            isBuffering = false
            playbackError = "无法构建音频流地址"
            return
        }

        activeEngine = .avPlayer
        let allowCache = AudioCacheManager.shared.shouldAutoCache(isOnWiFi: EndpointRouter.shared.isOnWiFi)
        let loader = CachingResourceLoaderDelegate(
            track: track,
            originalURL: remoteURL,
            cacheEnabled: allowCache
        )
        resourceLoaderDelegate = loader

        let asset = AVURLAsset(url: customURL)
        asset.resourceLoader.setDelegate(loader, queue: resourceLoaderCallbackQueue)
        currentAsset = asset
        let item = AVPlayerItem(asset: asset)
        attachAVPlayerItem(item, track: track, loadID: loadID, allowFallbackToSFB: true)
    }

    private func attachAVPlayerItem(_ item: AVPlayerItem, track: Track, loadID: UUID, allowFallbackToSFB: Bool) {
        avItemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self = self,
                      self.currentLoadID == loadID,
                      self.avPlayer.currentItem === observedItem else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isBuffering = false
                    let dur = observedItem.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self.duration = dur
                    }
                    if let pendingSeek = self.pendingSeekTimeAfterLoad, pendingSeek > 0.5 {
                        self.pendingSeekTimeAfterLoad = nil
                        self.seek(to: pendingSeek)
                    }
                    self.updateNowPlayingPlaybackState()
                case .failed:
                    if allowFallbackToSFB {
                        self.fallbackToSFBEngine(for: track, expectedLoadID: loadID)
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
            Task { @MainActor [weak self] in
                guard let self = self, self.currentLoadID == loadID else { return }
                self.handleTrackDidFinish()
            }
        }

        item.audioTimePitchAlgorithm = .timeDomain
        avPlayer.replaceCurrentItem(with: item)
        avPlayer.rate = playbackRate
        isPlaying = true
        updateNowPlayingPlaybackState()
    }

    /// 当 AVPlayer 遇到不兼容编码时自动切换到 SFBAudioEngine 兜底解码
    private func fallbackToSFBEngine(for track: Track, expectedLoadID: UUID) {
        guard currentLoadID == expectedLoadID else { return }
        stopAll()
        let fallbackLoadID = currentLoadID
        activeEngine = .sfbAudioEngine
        isBuffering = true

        currentLoadTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let localURL = try await AudioCacheManager.shared.fetchIntoStreamCache(track: track) { pct in
                    Task { @MainActor [weak self] in
                        guard let self = self, self.currentLoadID == fallbackLoadID else { return }
                        self.bufferingProgress = pct
                    }
                }
                guard !Task.isCancelled, self.currentLoadID == fallbackLoadID else { return }
                self.playLocalWithSFB(fileURL: localURL, track: track, loadID: fallbackLoadID)
            } catch is CancellationError {
                return
            } catch {
                guard self.currentLoadID == fallbackLoadID else { return }
                self.isBuffering = false
                self.playbackError = "降级解码失败：\(error.localizedDescription)"
            }
        }
    }

    private func playLocalWithSFB(fileURL: URL, track: Track, loadID: UUID) {
        guard currentLoadID == loadID else { return }
        activeEngine = .sfbAudioEngine
        let adapter = getOrCreateSFBAdapter()
        adapter.setPlaybackRate(playbackRate)
        do {
            try adapter.play(fileURL: fileURL)
            isBuffering = false
            isPlaying = true
            let total = adapter.totalTime
            if total.isFinite && total > 0 {
                duration = total
            }
            if let pendingSeek = pendingSeekTimeAfterLoad, pendingSeek > 0.5 {
                pendingSeekTimeAfterLoad = nil
                adapter.seek(to: pendingSeek)
                currentTime = pendingSeek
            }
            startSFBProgressTimer(loadID: loadID)
            updateNowPlayingPlaybackState()
        } catch {
            isBuffering = false
            isPlaying = false
            playbackError = "音频解码失败：\(error.localizedDescription)"
        }
    }

    private func startSFBProgressTimer(loadID: UUID) {
        sfbProgressTimer?.invalidate()
        sfbProgressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self,
                      self.currentLoadID == loadID,
                      self.activeEngine == .sfbAudioEngine,
                      let adapter = self.sfbAdapter else { return }

                let cur = adapter.currentTime
                if cur.isFinite && cur >= 0 {
                    self.currentTime = cur
                    self.updateCurrentLyricIndex()
                }
                let total = adapter.totalTime
                if total.isFinite && total > 0 {
                    self.duration = total
                }
                self.isPlaying = adapter.isPlaying
            }
        }
    }

    private func handleTrackDidFinish() {
        reportPendingScrobbleIfNeeded()
        // 睡眠定时器选择“播完当前歌曲后停止”
        if sleepTimerOption == .afterCurrentTrack {
            setSleepTimer(.off)
            pause()
            seek(to: 0)
            return
        }
        playNext(userInitiated: false)
    }

    // MARK: - 封面、歌词、预缓存与锁屏更新

    private func loadArtworkAndLyrics(for track: Track, loadID: UUID) {
        let trackhash = track.trackhash
        lyrics = AudioCacheManager.shared.loadCachedLyrics(for: trackhash)
        currentLyricIndex = nil
        isLoadingLyrics = (lyrics == nil)

        artworkLyricsTask = Task { [weak self] in
            guard let self = self else { return }

            var img = ImageCacheManager.shared.loadOfflineArtwork(albumhash: track.albumhash, trackhash: track.trackhash)
            if img == nil, let url = APIClient.shared.thumbnailURL(image: track.image, size: "large") {
                img = await ImageCacheManager.shared.loadImage(from: url)
            }
            guard !Task.isCancelled, self.currentLoadID == loadID else { return }
            self.currentArtworkImage = img
            self.updateNowPlayingMetadata(for: track, artwork: img)

            if let fetched = try? await APIClient.shared.fetchLyrics(trackhash: track.trackhash, filepath: track.filepath) {
                AudioCacheManager.shared.saveLyricsCache(fetched, for: trackhash)
                guard !Task.isCancelled, self.currentLoadID == loadID else { return }
                self.lyrics = fetched
                self.isLoadingLyrics = false
                self.updateCurrentLyricIndex()
            } else if self.currentLoadID == loadID {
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
        AudioCacheManager.shared.preloadIfNeeded(
            track: queue[nextIdx],
            isOnWiFi: EndpointRouter.shared.isOnWiFi
        )
    }

    private func updateNowPlayingMetadata(for track: Track, artwork: UIImage?) {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = track.title
        info[MPMediaItemPropertyArtist] = track.artistNames
        info[MPMediaItemPropertyAlbumTitle] = track.album
        info[MPMediaItemPropertyPlaybackDuration] = max(duration, 1)
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, currentTime)
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? Double(playbackRate) : 0.0

        if let artwork = artwork, artwork.size.width > 0, artwork.size.height > 0 {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        } else {
            info.removeValue(forKey: MPMediaItemPropertyArtwork)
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
