import SwiftUI
import UIKit

/// 歌曲文件信息与元数据详情弹窗（100% 兼容 iOS 15）
struct TrackInfoSheet: View {
    let track: Track

    @ObservedObject private var cache = AudioCacheManager.shared
    @Environment(\.presentationMode) private var presentationMode
    @State private var copiedHint: String?

    private var downloadState: DownloadTaskState {
        cache.downloadState(for: track.trackhash)
    }

    private var localFileSizeText: String? {
        guard let url = cache.localPlayableURL(for: track),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64,
              size > 0 else {
            return nil
        }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    private var cacheStatusText: String {
        switch downloadState {
        case .downloaded:
            return "已永久离线保存"
        case .downloading(let pct):
            return "正在下载 (\(Int(pct * 100))%)"
        case .queued:
            return "等待离线下载"
        case .failed:
            return "离线下载失败"
        case .idle:
            return cache.isCachedInStream(track: track) ? "已边听边存缓存" : "在线流式（未缓存）"
        }
    }

    private var cacheStatusColor: Color {
        switch downloadState {
        case .downloaded: return .green
        case .downloading, .queued: return .accentColor
        case .failed: return .red
        case .idle: return cache.isCachedInStream(track: track) ? .orange : .secondary
        }
    }

    private var recommendedEngineText: String {
        let ext = track.fileExtension
        if ["ogg", "oga", "opus", "ape", "wv", "mpc", "tta", "spx", "dsf", "dff"].contains(ext) {
            return "SFBAudioEngine 扩展解码"
        }
        return "AVPlayer 原生流式"
    }

    private var fileName: String {
        guard !track.filepath.isEmpty else { return "未知" }
        return URL(fileURLWithPath: track.filepath).lastPathComponent
    }

    var body: some View {
        NavigationView {
            List {
                // 顶部曲目概览卡片
                Section {
                    HStack(spacing: 14) {
                        ArtworkView(
                            source: .track(image: track.image, albumhash: track.albumhash, trackhash: track.trackhash, size: "medium"),
                            cornerRadius: 10
                        )
                        .frame(width: 68, height: 68)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(track.title)
                                .font(.headline)
                                .lineLimit(2)
                            Text(track.artistNames)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Text(track.album)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 4)
                }

                // 音频规格与标签信息
                Section(header: Text("音频规格")) {
                    infoRow(label: "编码格式", value: track.fileExtension.uppercased())
                    infoRow(label: "比特率", value: track.bitrate > 0 ? "\(track.bitrate) kbps" : "未知")
                    infoRow(label: "时长", value: track.formattedDuration)
                    if let disc = track.disc, disc > 0 {
                        infoRow(label: "碟号", value: "Disc \(disc)")
                    }
                    if let num = track.track, num > 0 {
                        infoRow(label: "曲目号", value: "#\(num)")
                    }
                    infoRow(label: "解码引擎", value: recommendedEngineText)
                }

                // 本地离线与缓存状态
                Section(header: Text("本地缓存状态")) {
                    HStack {
                        Text("状态")
                        Spacer()
                        Text(cacheStatusText)
                            .font(.subheadline.bold())
                            .foregroundColor(cacheStatusColor)
                    }

                    if let sizeText = localFileSizeText {
                        infoRow(label: "本地文件大小", value: sizeText)
                    }

                    if case .downloaded = downloadState {
                        Button(role: .destructive) {
                            cache.removeOfflineTrack(trackhash: track.trackhash)
                        } label: {
                            Label("删除本地离线文件", systemImage: "trash")
                        }
                    } else {
                        Button {
                            cache.downloadTrack(track)
                        } label: {
                            Label("立即离线下载", systemImage: "arrow.down.circle")
                        }
                    }
                }

                // 文件路径与服务端标识（点击可复制）
                Section(
                    header: Text("文件与服务端信息"),
                    footer: copiedHint.map { Text($0).foregroundColor(.accentColor) }
                ) {
                    copyableRow(label: "文件名", value: fileName)
                    if !track.folder.isEmpty {
                        copyableRow(label: "所在目录", value: track.folder)
                    }
                    if !track.filepath.isEmpty {
                        copyableRow(label: "完整路径", value: track.filepath)
                    }
                    copyableRow(label: "Track Hash", value: track.trackhash)
                    if !track.albumhash.isEmpty {
                        copyableRow(label: "Album Hash", value: track.albumhash)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("歌曲信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func copyableRow(label: String, value: String) -> some View {
        Button {
            UIPasteboard.general.string = value
            copiedHint = "已复制 \(label)"
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(label)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                        .foregroundColor(.secondary.opacity(0.75))
                }
                Text(value)
                    .font(.caption.monospaced())
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }
}
