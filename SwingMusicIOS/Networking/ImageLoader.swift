import Foundation
import UIKit
import CryptoKit

/// 轻量级异步封面图片缓存加载器（内存 NSCache + 磁盘缓存 + 自动携带 JWT 鉴权头）
/// 专为 iOS 15 优化，支持离线读取已缓存封面
final class ImageCacheManager {
    static let shared = ImageCacheManager()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let diskDirectory: URL
    private let session: URLSession

    private init() {
        memoryCache.countLimit = 250
        memoryCache.totalCostLimit = 64 * 1024 * 1024

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDirectory = caches.appendingPathComponent("ArtworkCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config)
    }

    /// 使用路径与查询参数作为缓存键（剥离内外网 Host），保证内网与外网域名共享同一份封面缓存
    private func cacheKey(for url: URL) -> String {
        var keySource = url.path
        if let query = url.query, !query.isEmpty {
            keySource += "?\(query)"
        }
        if keySource.isEmpty {
            keySource = url.absoluteString
        }
        let digest = SHA256.hash(data: Data(keySource.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func diskURL(for key: String) -> URL {
        diskDirectory.appendingPathComponent(key)
    }

    /// 优先从内存/磁盘读取图片；未命中则从网络下载并写入缓存
    func loadImage(from url: URL?) async -> UIImage? {
        guard let url = url else { return nil }
        let key = cacheKey(for: url)

        if let mem = memoryCache.object(forKey: key as NSString) {
            return mem
        }

        let fileURL = diskURL(for: key)
        if let diskData = try? Data(contentsOf: fileURL), let img = UIImage(data: diskData) {
            memoryCache.setObject(img, forKey: key as NSString)
            return img
        }

        var request = URLRequest(url: url)
        let token = APIClient.shared.accessToken
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let image = UIImage(data: data) else {
                return nil
            }
            memoryCache.setObject(image, forKey: key as NSString)
            try? data.write(to: fileURL, options: .atomic)
            return image
        } catch {
            return nil
        }
    }

    /// 针对离线曲目，把封面以 trackhash 持久保存到离线封面目录，确保断网也能显示封面
    func saveOfflineArtwork(for track: Track) async {
        guard let url = APIClient.shared.thumbnailURL(image: track.image, size: "medium"),
              let img = await loadImage(from: url),
              let jpeg = img.jpegData(compressionQuality: 0.85) else {
            return
        }
        let offlineDir = offlineArtworkDirectory()
        try? FileManager.default.createDirectory(at: offlineDir, withIntermediateDirectories: true)
        let target = offlineDir.appendingPathComponent("\(track.albumhash.isEmpty ? track.trackhash : track.albumhash).jpg")
        try? jpeg.write(to: target, options: .atomic)
    }

    func loadOfflineArtwork(albumhash: String, trackhash: String) -> UIImage? {
        let dir = offlineArtworkDirectory()
        let key = albumhash.isEmpty ? trackhash : albumhash
        let file = dir.appendingPathComponent("\(key).jpg")
        guard let data = try? Data(contentsOf: file) else { return nil }
        return UIImage(data: data)
    }

    private func offlineArtworkDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("OfflineArtwork", isDirectory: true)
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: diskDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }
}
