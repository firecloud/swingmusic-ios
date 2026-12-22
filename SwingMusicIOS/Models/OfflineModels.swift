import Foundation

/// 离线下载的曲目元数据记录（持久化在 Documents/OfflineTracks/index.json）
struct OfflineTrackRecord: Codable, Identifiable, Hashable {
    var id: String { track.trackhash }
    let track: Track
    let localFileName: String
    let fileSize: Int64
    let downloadedAt: Date
}

/// 单个曲目的下载进度状态
enum DownloadTaskState: Equatable {
    case idle
    case downloading(progress: Double)
    case downloaded
    case failed(String)
}

/// 音频缓存统计
struct CacheStats {
    let streamCacheBytes: Int64
    let streamCacheCount: Int
    let offlineBytes: Int64
    let offlineCount: Int

    static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
