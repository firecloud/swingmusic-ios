import SwiftUI

/// 通用曲目行组件：展示封面、正在播放动效、格式码率标签、离线/缓存状态及快捷操作菜单
struct TrackRowView: View {
    let track: Track
    var showArtwork: Bool = true
    var trackNumber: Int? = nil
    var onTap: () -> Void
    var onAddToPlaylist: ((Track) -> Void)? = nil

    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var cache = AudioCacheManager.shared

    private var isCurrent: Bool {
        playback.currentTrack?.trackhash == track.trackhash
    }

    private var downloadState: DownloadTaskState {
        cache.downloadState(for: track.trackhash)
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if showArtwork {
                    ZStack {
                        ArtworkView(
                            source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "small"),
                            cornerRadius: 6
                        )
                        .frame(width: 48, height: 48)

                        if isCurrent {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.black.opacity(0.45))
                                .frame(width: 48, height: 48)
                            Image(systemName: playback.isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                } else if let num = trackNumber {
                    Text("\(num)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundColor(isCurrent ? .accentColor : .secondary)
                        .frame(width: 26, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.body)
                        .foregroundColor(isCurrent ? .accentColor : .primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        statusBadge
                        Text(track.artistNames)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 3) {
                    Text(track.formattedDuration)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)

                    Text(track.fileExtension.uppercased())
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color(UIColor.tertiarySystemFill))
                        .foregroundColor(.secondary)
                        .cornerRadius(4)
                }

                Menu {
                    Button {
                        playback.playNextInQueue(track)
                    } label: {
                        Label("下一首播放", systemImage: "text.insert")
                    }

                    Button {
                        playback.appendToQueue([track])
                    } label: {
                        Label("加入播放队列", systemImage: "text.append")
                    }

                    if let onAdd = onAddToPlaylist {
                        Button {
                            onAdd(track)
                        } label: {
                            Label("添加到歌单", systemImage: "plus.rectangle.on.folder")
                        }
                    }

                    Button {
                        Task {
                            let newFav = !track.isFavorite
                            try? await APIClient.shared.setFavorite(hash: track.trackhash, type: "track", isFavorite: newFav)
                            playback.updateTrackFavoriteLocally(trackhash: track.trackhash, isFavorite: newFav)
                        }
                    } label: {
                        Label(track.isFavorite ? "取消收藏" : "收藏歌曲", systemImage: track.isFavorite ? "heart.slash" : "heart")
                    }

                    Divider()

                    if case .downloaded = downloadState {
                        Button(role: .destructive) {
                            cache.removeOfflineTrack(trackhash: track.trackhash)
                        } label: {
                            Label("删除离线下载", systemImage: "trash")
                        }
                    } else {
                        Button {
                            cache.downloadTrack(track)
                        } label: {
                            Label("离线下载", systemImage: "arrow.down.circle")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .frame(width: 28, height: 32)
                        .contentShape(Rectangle())
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch downloadState {
        case .downloaded:
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption2)
                .foregroundColor(.green)
        case .downloading(let progress):
            Text("\(Int(progress * 100))%")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundColor(.accentColor)
        default:
            if cache.isCachedInStream(track: track) {
                Image(systemName: "bolt.circle.fill")
                    .font(.caption2)
                    .foregroundColor(.orange)
            }
        }
    }
}
