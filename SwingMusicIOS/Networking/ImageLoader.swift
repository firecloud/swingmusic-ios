import Foundation
import UIKit
import CryptoKit

/// 高性能异步封面缓存加载器（内存同步快路径 + 后台磁盘读写 + 后台图片预解码 + 请求去重）
/// 彻底消除列表滚动时的主线程卡顿与图片复用闪烁
final class ImageCacheManager {
    static let shared = ImageCacheManager()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let diskDirectory: URL
    private let offlineArtworkDir: URL
    private let session: URLSession

    /// 同 URL 并发下载去重表
    private var inFlightTasks: [String: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        memoryCache.countLimit = 400
        memoryCache.totalCostLimit = 96 * 1024 * 1024

        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!

        diskDirectory = caches.appendingPathComponent("ArtworkCache", isDirectory: true)
        offlineArtworkDir = docs.appendingPathComponent("OfflineArtwork", isDirectory: true)
        try? fm.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: offlineArtworkDir, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpMaximumConnectionsPerHost = 6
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

    private func offlineCacheKey(albumhash: String, trackhash: String) -> String {
        "offline_\(albumhash.isEmpty ? trackhash : albumhash)"
    }

    // MARK: - 零延迟内存快路径（主线程 O(1) 读取，不碰磁盘，避免列表滑动复用闪烁）

    func memoryImage(for url: URL?) -> UIImage? {
        guard let url = url else { return nil }
        let key = cacheKey(for: url)
        return memoryCache.object(forKey: key as NSString)
    }

    func memoryOfflineArtwork(albumhash: String, trackhash: String) -> UIImage? {
        let key = offlineCacheKey(albumhash: albumhash, trackhash: trackhash)
        return memoryCache.object(forKey: key as NSString)
    }

    // MARK: - 后台异步加载（磁盘读取、网络下载与图片解码均脱离主线程）

    func loadImage(from url: URL?) async -> UIImage? {
        guard let url = url else { return nil }
        let key = cacheKey(for: url)

        if let mem = memoryCache.object(forKey: key as NSString) {
            return mem
        }

        lock.lock()
        if let existing = inFlightTasks[key] {
            lock.unlock()
            return await existing.value
        }

        let fileURL = diskURL(for: key)
        let task = Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
            guard let self = self else { return nil }
            defer {
                self.lock.lock()
                self.inFlightTasks.removeValue(forKey: key)
                self.lock.unlock()
            }

            // 1. 后台线程检查磁盘缓存并预解码
            if let diskData = try? Data(contentsOf: fileURL),
               let rawImg = UIImage(data: diskData) {
                let decoded = rawImg.preparingForDisplay() ?? rawImg
                let cost = Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)
                self.memoryCache.setObject(decoded, forKey: key as NSString, cost: cost)
                return decoded
            }

            // 2. 网络拉取
            var request = URLRequest(url: url)
            let token = APIClient.shared.accessToken
            if !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            do {
                let (data, response) = try await self.session.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      let rawImg = UIImage(data: data) else {
                    return nil
                }
                let decoded = rawImg.preparingForDisplay() ?? rawImg
                let cost = Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)
                self.memoryCache.setObject(decoded, forKey: key as NSString, cost: cost)
                try? data.write(to: fileURL, options: .atomic)
                return decoded
            } catch {
                return nil
            }
        }

        inFlightTasks[key] = task
        lock.unlock()

        return await task.value
    }

    /// 离线封面异步加载（脱离主线程读盘并写入内存缓存）
    func loadOfflineArtworkAsync(albumhash: String, trackhash: String) async -> UIImage? {
        let memKey = offlineCacheKey(albumhash: albumhash, trackhash: trackhash)
        if let mem = memoryCache.object(forKey: memKey as NSString) {
            return mem
        }
        let fileKey = albumhash.isEmpty ? trackhash : albumhash
        let file = offlineArtworkDir.appendingPathComponent("\(fileKey).jpg")

        return await Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
            guard let data = try? Data(contentsOf: file),
                  let rawImg = UIImage(data: data) else { return nil }
            let decoded = rawImg.preparingForDisplay() ?? rawImg
            self?.memoryCache.setObject(decoded, forKey: memKey as NSString)
            return decoded
        }.value
    }

    /// 同步离线封面读取（仅用于后台 Task 或已有锁屏更新）
    func loadOfflineArtwork(albumhash: String, trackhash: String) -> UIImage? {
        let memKey = offlineCacheKey(albumhash: albumhash, trackhash: trackhash)
        if let mem = memoryCache.object(forKey: memKey as NSString) {
            return mem
        }
        let fileKey = albumhash.isEmpty ? trackhash : albumhash
        let file = offlineArtworkDir.appendingPathComponent("\(fileKey).jpg")
        guard let data = try? Data(contentsOf: file), let img = UIImage(data: data) else { return nil }
        memoryCache.setObject(img, forKey: memKey as NSString)
        return img
    }

    func saveOfflineArtwork(for track: Track) async {
        guard let url = APIClient.shared.thumbnailURL(image: track.image, size: "medium"),
              let img = await loadImage(from: url),
              let jpeg = img.jpegData(compressionQuality: 0.85) else {
            return
        }
        let target = offlineArtworkDir.appendingPathComponent("\(track.albumhash.isEmpty ? track.trackhash : track.albumhash).jpg")
        try? jpeg.write(to: target, options: .atomic)
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: diskDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }
}
