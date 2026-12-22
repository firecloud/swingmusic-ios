import SwiftUI

/// 底部悬浮迷你播放器（带实时细进度条与播放/下一首快捷按钮）
struct MiniPlayerBar: View {
    @ObservedObject private var playback = PlaybackManager.shared

    var body: some View {
        if let track = playback.currentTrack {
            VStack(spacing: 0) {
                // 顶部细进度条
                GeometryReader { geo in
                    let ratio = playback.duration > 0 ? min(1, max(0, playback.currentTime / playback.duration)) : 0
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.2))
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(width: geo.size.width * ratio)
                    }
                }
                .frame(height: 2.5)

                HStack(spacing: 12) {
                    ArtworkView(
                        source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "small"),
                        cornerRadius: 6
                    )
                    .frame(width: 42, height: 42)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline)
                            .bold()
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if playback.isBuffering {
                                Text(playback.bufferingProgress > 0 ? "缓冲 \(Int(playback.bufferingProgress * 100))%" : "缓冲中...")
                                    .font(.caption2)
                                    .foregroundColor(.accentColor)
                            } else {
                                Text(track.artistNames)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer()

                    Button {
                        playback.togglePlayPause()
                    } label: {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .foregroundColor(.primary)
                            .frame(width: 36, height: 36)
                    }

                    Button {
                        playback.playNext(userInitiated: true)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .foregroundColor(.primary)
                            .frame(width: 32, height: 36)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .contentShape(Rectangle())
                .onTapGesture {
                    playback.showFullPlayer = true
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: Color.black.opacity(0.15), radius: 8, x: 0, y: 2)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
    }
}
