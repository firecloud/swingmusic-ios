import SwiftUI
import UIKit

/// 底部悬浮迷你播放器（独立订阅进度条 + 支持左右滑动直接切歌）
struct MiniPlayerBar: View {
    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var progress = PlaybackProgressStore.shared

    @State private var swipeOffset: CGFloat = 0

    var body: some View {
        if let track = playback.currentTrack {
            VStack(spacing: 0) {
                // 顶部细进度条
                GeometryReader { geo in
                    let dur = max(progress.duration, 1)
                    let ratio = min(1, max(0, progress.currentTime / dur))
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
                        cornerRadius: 7
                    )
                    .frame(width: 42, height: 42)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if playback.isBuffering {
                                Text(progress.bufferingProgress > 0 ? "缓冲 \(Int(progress.bufferingProgress * 100))%" : "缓冲中...")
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
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .shadow(color: Color.black.opacity(0.16), radius: 10, x: 0, y: 3)
            .offset(x: swipeOffset)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { val in
                        if abs(val.translation.width) > abs(val.translation.height) {
                            swipeOffset = val.translation.width * 0.35
                        }
                    }
                    .onEnded { val in
                        let dx = val.translation.width
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            swipeOffset = 0
                        }
                        if dx < -55 {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            playback.playNext(userInitiated: true)
                        } else if dx > 55 {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            playback.playPrevious()
                        }
                    }
            )
        }
    }
}
