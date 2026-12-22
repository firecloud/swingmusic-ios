import SwiftUI

/// 播放队列管理页（点击切歌、左滑移除、编辑排序、清空队列）
struct QueueSheetView: View {
    @ObservedObject private var playback = PlaybackManager.shared
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        NavigationView {
            List {
                ForEach(Array(playback.queue.enumerated()), id: \.element.id) { idx, track in
                    Button {
                        playback.playTrackInQueue(at: idx)
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkView(
                                source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "xsmall"),
                                cornerRadius: 5
                            )
                            .frame(width: 40, height: 40)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .foregroundColor(idx == playback.currentIndex ? .accentColor : .primary)
                                    .lineLimit(1)
                                Text(track.artistNames)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            if idx == playback.currentIndex {
                                Image(systemName: playback.isPlaying ? "waveform" : "pause.fill")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    playback.removeFromQueue(at: offsets)
                }
                .onMove { source, destination in
                    playback.moveInQueue(from: source, to: destination)
                }
            }
            .navigationTitle("播放队列 (\(playback.queue.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("清空") {
                        playback.clearQueue()
                    }
                    .disabled(playback.queue.isEmpty)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    EditButton()
                    Button("完成") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
        }
    }
}
