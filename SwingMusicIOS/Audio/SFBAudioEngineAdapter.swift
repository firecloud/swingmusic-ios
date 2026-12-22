import Foundation
import AVFAudio
import SFBAudioEngine

/// SFBAudioEngine 播放器封装
/// 负责原生解码播放 OGG Vorbis / OGG Opus / FLAC / Monkey's Audio (APE) / WavPack / Musepack / TTA / Speex 等格式
final class SFBAudioEngineAdapter: NSObject, AudioPlayer.Delegate {
    private let player = AudioPlayer()

    var onStateChanged: ((AudioPlayer.PlaybackState) -> Void)?
    var onEndOfAudio: (() -> Void)?
    var onError: ((Error) -> Void)?

    /// 用于忽略主动切歌 / stop 触发的结束事件
    private var suppressEndEvent = false

    override init() {
        super.init()
        player.delegate = self
        player.endOfAudioAction = .stop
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

    /// 播放本地音频文件（支持 OGG / Opus / FLAC / APE / WV / MP3 / M4A 等全部格式）
    func play(fileURL: URL) throws {
        suppressEndEvent = true
        player.stop()
        suppressEndEvent = false
        try player.play(fileURL)
    }

    func resume() throws {
        try player.play()
    }

    func pause() {
        player.pause()
    }

    func stop() {
        suppressEndEvent = true
        player.stop()
        suppressEndEvent = false
    }

    func seek(to seconds: TimeInterval) {
        let clamped = max(0, seconds)
        _ = player.seek(time: clamped)
    }

    // MARK: - AudioPlayer.Delegate

    func audioPlayer(_ audioPlayer: AudioPlayer, playbackStateChanged playbackState: AudioPlayer.PlaybackState) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChanged?(playbackState)
        }
    }

    func audioPlayerEndOfAudio(_ audioPlayer: AudioPlayer) {
        guard !suppressEndEvent else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onEndOfAudio?()
        }
    }

    func audioPlayer(_ audioPlayer: AudioPlayer, encounteredError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.onError?(error)
        }
    }

    func audioPlayer(_ audioPlayer: AudioPlayer, decodingAborted decoder: PCMDecoding, error: Error, framesRendered: AVAudioFramePosition) {
        DispatchQueue.main.async { [weak self] in
            self?.onError?(error)
        }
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
