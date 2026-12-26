import SwiftUI

/// 高性能美化曲目行组件：
/// - 仅订阅低频 PlaybackManager（不订阅 4Hz 进度计时器），播放音乐时滑动列表 0 重绘卡顿
/// - 缓存状态直接 O(1) 内存集合查询，主线程 0 磁盘 I/O
/// - 分级音质徽章（无损暖金 / OGG·Opus 蓝紫 / 常规高级灰）+ 正在播放柔和强调
struct TrackRowView: View {
    let track: Track
    var showArtwork: Bool = true
    var trackNumber: Int? = nil
    var onTap: () -> Void
    var onAddToPlaylist: ((Track) -> Void)? = nil

    @ObservedObject private var playback = PlaybackManager.shared
    @ObservedObject private var cache = AudioCacheManager.shared
    @State private var showTrackInfo: Bool = false

    private var isCurrent: Bool {
        playback.currentTrack?.trackhash == track.trackhash
    }

    private var downloadState: DownloadTaskState {
        cache.downloadState(for: track.trackhash)
    }

    private var badgeStyle: (fg: Color, bg: Color) {
        let ext = track.fileExtension
        if ["flac", "alac", "wav", "aiff", "wv", "ape", "dsf", "dff"].contains(ext) {
            return (.orange, Color.orange.opacity(0.14))
        }
        if ["opus", "ogg", "oga"].contains(ext) {
            return (.indigo, Color.indigo.opacity(0.14))
        }
        return (.secondary, Color(UIColor.tertiarySystemFill))
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    if showArtwork {
                        ZStack {
                            ArtworkView(
                                source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "small"),
                                cornerRadius: 8
                            )
                            .frame(width: 48, height: 48)

                            if isCurrent {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.black.opacity(0.42))
                                    .frame(width: 48, height: 48)
                                Image(systemName: playback.isPlaying ? "waveform" : "pause.fill")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                    } else if let num = trackNumber {
                        ZStack {
                            if isCurrent {
                                Image(systemName: playback.isPlaying ? "waveform" : "pause.fill")
                                    .font(.caption.bold())
                                    .foregroundColor(.accentColor)
                            } else {
                                Text("\(num)")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                        }
                        .frame(width: 26, alignment: .trailing)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(isCurrent ? .body.bold() : .body)
                            .foregroundColor(isCurrent ? .accentColor : .primary)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            statusBadge
                            Text(track.artistNames)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 6)

                    VStack(alignment: .trailing, spacing: 4) {
                        Text(track.formattedDuration)
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)

                        let style = badgeStyle
                        Text(track.fileExtension.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(style.bg)
                            .foregroundColor(style.fg)
                            .cornerRadius(4)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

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

                Divider()

                Button {
                    showTrackInfo = true
                } label: {
                    Label("歌曲信息", systemImage: "info.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .frame(width: 28, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .padding(.vertical, 2)
        .sheet(isPresented: $showTrackInfo) {
            TrackInfoSheet(track: track)
        }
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
