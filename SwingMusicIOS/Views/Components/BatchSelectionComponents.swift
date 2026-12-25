import SwiftUI

/// 多选模式下的可勾选曲目行（点击整行即可切换选中状态）
struct SelectableTrackRowView: View {
    let track: Track
    let isSelected: Bool
    var showArtwork: Bool = true
    var trackNumber: Int? = nil
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(isSelected ? .accentColor : .secondary)

                if showArtwork {
                    ArtworkView(
                        source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "small"),
                        cornerRadius: 7
                    )
                    .frame(width: 44, height: 44)
                } else if let num = trackNumber {
                    Text("\(num)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundColor(.secondary)
                        .frame(width: 24, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.body)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(track.artistNames)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Text(track.formattedDuration)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 底部批量操作工具栏（多选模式下悬浮在底栏，支持批量加歌单 / 加入播放队列 / 离线下载）
struct BatchActionToolbar: View {
    let selectedCount: Int
    let onAddToPlaylist: () -> Void
    let onAppendToQueue: () -> Void
    let onDownload: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Button(action: onAddToPlaylist) {
                    VStack(spacing: 3) {
                        Image(systemName: "plus.rectangle.on.folder")
                            .font(.body.bold())
                        Text("加歌单")
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(selectedCount == 0)

                Button(action: onAppendToQueue) {
                    VStack(spacing: 3) {
                        Image(systemName: "text.append")
                            .font(.body.bold())
                        Text("加队列")
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(selectedCount == 0)

                Button(action: onDownload) {
                    VStack(spacing: 3) {
                        Image(systemName: "arrow.down.circle")
                            .font(.body.bold())
                        Text("离线下载")
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(selectedCount == 0)
            }
            .foregroundColor(selectedCount > 0 ? .accentColor : .secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
    }
}

/// 用于 .sheet(item:) 承载批量多首曲目加入歌单的模型
struct BatchPlaylistPayload: Identifiable {
    let id = UUID()
    let hashes: String
    let title: String
}
