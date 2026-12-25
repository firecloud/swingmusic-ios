import Foundation
import AVFAudio
import SFBAudioEngine

/// SFBAudioEngine 播放器封装（线程安全 + 代际号隔离加固版）
/// 负责原生解码播放 OGG Vorbis / OGG Opus / FLAC / Monkey's Audio (APE) / WavPack / Musepack / TTA / Speex 等格式
final class SFBAudioEngineAdapter: NSObject, AudioPlayer.Delegate {
    private let player = AudioPlayer()
    private let timePitchNode = AVAudioUnitTimePitch()
    private let stateLock = NSLock()

    /// 每次 play/stop 递增的代际号，彻底隔离 SFBAudioPlayer 后台事件线程的迟到回调，杜绝切歌时误触 onEndOfAudio
    private var generation: Int = 0
    private var isStoppedIntentionally: Bool = true

    var onStateChanged: ((AudioPlayer.PlaybackState) -> Void)?
    var onEndOfAudio: (() -> Void)?
    var onError: ((Error) -> Void)?

    override init() {
        super.init()
        player.delegate = self
        player.endOfAudioAction = .stop
        timePitchNode.rate = 1.0
        timePitchNode.pitch = 0.0
        player.modifyProcessingGraph { [timePitchNode] engine in
            engine.attach(timePitchNode)
            engine.connect(timePitchNode, to: engine.mainMixerNode, format: nil)
        }
    }

    /// 设置播放倍速（0.5x ~ 2.0x，变速不变调）
    func setPlaybackRate(_ rate: Float) {
        let clamped = max(0.5, min(rate, 2.0))
        timePitchNode.rate = clamped
    }

    var isPlaying: Bool {
        player.playbackState == .playing
    }

    var currentTime: TimeInterval {
        player.currentTime ?? 0
    }

    var totalTime: TimeInterval {
        player.totalTime ?? 0
    }

    /// 播放本地音频文件（直接通过 player.play(_:) 切换，避免 stop() 后异步竞态）
    func play(fileURL: URL) throws {
        stateLock.lock()
        generation &+= 1
        isStoppedIntentionally = false
        stateLock.unlock()

        try player.play(fileURL)
    }

    func resume() throws {
        stateLock.lock()
        isStoppedIntentionally = false
        stateLock.unlock()
        try player.play()
    }

    func pause() {
        player.pause()
    }

    func stop() {
        stateLock.lock()
        generation &+= 1
        isStoppedIntentionally = true
        stateLock.unlock()

        if !player.isStopped {
            player.stop()
        }
    }

    func seek(to seconds: TimeInterval) {
        let clamped = max(0, seconds)
        _ = player.seek(time: clamped)
    }

    // MARK: - AudioPlayer.Delegate

    func audioPlayer(_ audioPlayer: AudioPlayer, playbackStateChanged playbackState: AudioPlayer.PlaybackState) {
        stateLock.lock()
        let capturedGen = generation
        stateLock.unlock()

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let valid = (self.generation == capturedGen)
            self.stateLock.unlock()
            guard valid else { return }
            self.onStateChanged?(playbackState)
        }
    }

    func audioPlayerEndOfAudio(_ audioPlayer: AudioPlayer) {
        stateLock.lock()
        let capturedGen = generation
        let stopped = isStoppedIntentionally
        stateLock.unlock()

        guard !stopped else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let valid = (self.generation == capturedGen && !self.isStoppedIntentionally)
            self.stateLock.unlock()
            guard valid else { return }
            self.onEndOfAudio?()
        }
    }

    func audioPlayer(_ audioPlayer: AudioPlayer, encounteredError error: Error) {
        stateLock.lock()
        let capturedGen = generation
        let stopped = isStoppedIntentionally
        stateLock.unlock()

        guard !stopped else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let valid = (self.generation == capturedGen && !self.isStoppedIntentionally)
            self.stateLock.unlock()
            guard valid else { return }
            self.onError?(error)
        }
    }

    func audioPlayer(_ audioPlayer: AudioPlayer, decodingAborted decoder: PCMDecoding, error: Error, framesRendered: AVAudioFramePosition) {
        stateLock.lock()
        let capturedGen = generation
        let stopped = isStoppedIntentionally
        stateLock.unlock()

        guard !stopped else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let valid = (self.generation == capturedGen && !self.isStoppedIntentionally)
            self.stateLock.unlock()
            guard valid else { return }
            self.onError?(error)
        }
    }

    func audioPlayer(_ audioPlayer: AudioPlayer, reconfigureProcessingGraph engine: AVAudioEngine, with format: AVAudioFormat) -> AVAudioNode {
        engine.connect(timePitchNode, to: engine.mainMixerNode, format: format)
        return timePitchNode
    }

    func audioPlayer(_ audioPlayer: AudioPlayer, audioSessionInterruption userInfo: [AnyHashable: Any]?) {
        guard let info = userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }
        if type == .ended {
            try? AVAudioSession.sharedInstance().setActive(true)
        }
    }
}
