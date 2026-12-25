import Foundation

/// 离线下载与边听边存缓存管理器（线程安全加固版）
/// - Documents/OfflineTracks: 永久离线下载曲目及元数据索引（断网可直接浏览与播放）
/// - Caches/AudioCache: 自动边听边存的音频缓存（支持容量上限与 LRU 淘汰）
/// - Caches/LyricsCache: 歌词本地缓存
final class AudioCacheManager: ObservableObject {
    static let shared = AudioCacheManager()

    @Published private(set) var offlineRecords: [OfflineTrackRecord] = []
    @Published private(set) var downloadStates: [String: DownloadTaskState] = [:]
    /// 记录下载队列中曲目的元数据（用于下载管理中心展示进行中与失败任务）
    @Published private(set) var downloadQueueTracks: [String: Track] = [:]
    @Published private(set) var cacheStats = CacheStats(streamCacheBytes: 0, streamCacheCount: 0, offlineBytes: 0, offlineCount: 0)

    /// 正在下载或失败的任务列表（供下载管理中心展示）
    var pendingDownloadItems: [(track: Track, state: DownloadTaskState)] {
        downloadQueueTracks.compactMap { hash, track in
            guard let state = downloadStates[hash] else { return nil }
            switch state {
            case .downloading, .failed:
                return (track: track, state: state)
            default:
                return nil
            }
        }
        .sorted { lhs, rhs in
            // 下载中排在失败前面
            if case .downloading = lhs.state, case .failed = rhs.state { return true }
            if case .failed = lhs.state, case .downloading = rhs.state { return false }
            return lhs.track.title < rhs.track.title
        }
    }

    /// 边听边存开关（默认开启）
    @Published var cacheWhileStreaming: Bool {
        didSet { UserDefaults.standard.set(cacheWhileStreaming, forKey: "pref_cache_while_streaming") }
    }

    /// 后台预缓存下一首开关（默认开启）
    @Published var preloadNextTrack: Bool {
        didSet { UserDefaults.standard.set(preloadNextTrack, forKey: "pref_preload_next_track") }
    }

    /// 仅在 Wi-Fi 下执行自动边听边存与预缓存（默认开启，避免出门 4G/5G 听无损 FLAC 消耗大量流量）
    @Published var cacheOnWiFiOnly: Bool {
        didSet { UserDefaults.standard.set(cacheOnWiFiOnly, forKey: "pref_cache_wifi_only") }
    }

    /// 边听边存缓存上限（单位 MB，默认 1024 MB = 1 GB）
    @Published var maxStreamCacheMB: Int {
        didSet {
            UserDefaults.standard.set(maxStreamCacheMB, forKey: "pref_max_stream_cache_mb")
            Task { await enforceStreamCacheLimit() }
        }
    }

    private let fm = FileManager.default
    private let offlineDir: URL
    private let offlineIndexURL: URL
    private let streamCacheDir: URL
    private let lyricsCacheDir: URL

    private let session: URLSession
    private var activeDownloads: [String: Task<Void, Never>] = [:]
    /// 并发去重表：同一首歌同时只允许一个边听边存下载任务，杜绝多任务互相删除/覆盖目标文件
    private var inFlightStreamCaches: [String: Task<URL, Error>] = [:]
    /// 线程安全的离线文件名映射（trackhash -> localFileName），供后台线程安全读取，避免跨线程访问 @Published 数组崩溃
    private var offlineFileMap: [String: String] = [:]
    /// 内存缓存已存在边听边存文件的 trackhash 集合，避免列表滚动时主线程频繁调用 fileExists 磁盘 I/O
    private var streamCachedTrackHashes: Set<String> = []
    private let lock = NSLock()

    private init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first!

        offlineDir = docs.appendingPathComponent("OfflineTracks", isDirectory: true)
        offlineIndexURL = offlineDir.appendingPathComponent("index.json")
        streamCacheDir = caches.appendingPathComponent("AudioCache", isDirectory: true)
        lyricsCacheDir = caches.appendingPathComponent("LyricsCache", isDirectory: true)

        try? fm.createDirectory(at: offlineDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: streamCacheDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: lyricsCacheDir, withIntermediateDirectories: true)

        if UserDefaults.standard.object(forKey: "pref_cache_while_streaming") == nil {
            UserDefaults.standard.set(true, forKey: "pref_cache_while_streaming")
        }
        if UserDefaults.standard.object(forKey: "pref_preload_next_track") == nil {
            UserDefaults.standard.set(true, forKey: "pref_preload_next_track")
        }
        if UserDefaults.standard.object(forKey: "pref_cache_wifi_only") == nil {
            UserDefaults.standard.set(true, forKey: "pref_cache_wifi_only")
        }
        if UserDefaults.standard.object(forKey: "pref_max_stream_cache_mb") == nil {
            UserDefaults.standard.set(1024, forKey: "pref_max_stream_cache_mb")
        }

        cacheWhileStreaming = UserDefaults.standard.bool(forKey: "pref_cache_while_streaming")
        preloadNextTrack = UserDefaults.standard.bool(forKey: "pref_preload_next_track")
        cacheOnWiFiOnly = UserDefaults.standard.bool(forKey: "pref_cache_wifi_only")
        maxStreamCacheMB = max(256, UserDefaults.standard.integer(forKey: "pref_max_stream_cache_mb"))

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        session = URLSession(configuration: config)

        loadOfflineIndex()
        refreshStats()
    }

    // MARK: - 路径查找与状态查询（线程安全）

    /// 优先查找永久离线文件，其次查找边听边存缓存文件（可安全在任意线程调用）
    func localPlayableURL(for track: Track) -> URL? {
        lock.lock()
        let offlineName = offlineFileMap[track.trackhash]
        lock.unlock()

        if let name = offlineName {
            let fileURL = offlineDir.appendingPathComponent(name)
            if fm.fileExists(atPath: fileURL.path) {
                return fileURL
            }
        }

        let cached = streamCacheURL(for: track)
        if fm.fileExists(atPath: cached.path) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: cached.path)
            return cached
        }
        return nil
    }

    func isDownloaded(trackhash: String) -> Bool {
        lock.lock()
        let exists = offlineFileMap[trackhash] != nil
        lock.unlock()
        return exists
    }

    func isCachedInStream(track: Track) -> Bool {
        lock.lock()
        let hit = streamCachedTrackHashes.contains(track.trackhash)
        lock.unlock()
        return hit
    }

    func offlineRecord(for trackhash: String) -> OfflineTrackRecord? {
        offlineRecords.first { $0.track.trackhash == trackhash }
    }

    func streamCacheURL(for track: Track) -> URL {
        let ext = track.fileExtension
        return streamCacheDir.appendingPathComponent("\(track.trackhash).\(ext)")
    }

    func downloadState(for trackhash: String) -> DownloadTaskState {
        if isDownloaded(trackhash: trackhash) {
            return .downloaded
        }
        return downloadStates[trackhash] ?? .idle
    }

    // MARK: - 边听边存：流式下载到缓存（带同曲目并发去重）

    /// 下载曲目到边听边存目录；若同一首曲目已在下载中则直接复用同一个 Task
    func fetchIntoStreamCache(
        track: Track,
        progress: ((Double) -> Void)? = nil
    ) async throws -> URL {
        if let local = localPlayableURL(for: track) {
            progress?(1.0)
            return local
        }

        let key = track.trackhash
        lock.lock()
        if let existing = inFlightStreamCaches[key] {
            lock.unlock()
            let url = try await existing.value
            progress?(1.0)
            return url
        }

        let task = Task<URL, Error> { [weak self] in
            guard let self = self else { throw CancellationError() }
            defer {
                self.lock.lock()
                self.inFlightStreamCaches.removeValue(forKey: key)
                self.lock.unlock()
            }

            if let local = self.localPlayableURL(for: track) {
                progress?(1.0)
                return local
            }

            guard let remoteURL = APIClient.shared.audioStreamURL(for: track) else {
                throw APIError.invalidURL
            }

            let tempFile = try await self.downloadAudioWithAuth(from: remoteURL, progress: progress)
            let dest = self.streamCacheURL(for: track)

            do {
                if self.fm.fileExists(atPath: dest.path) {
                    _ = try self.fm.replaceItemAt(dest, withItemAt: tempFile)
                } else {
                    try self.fm.moveItem(at: tempFile, to: dest)
                }
            } catch {
                try? self.fm.removeItem(at: tempFile)
                if self.fm.fileExists(atPath: dest.path) {
                    return dest
                }
                throw error
            }

            Task {
                await self.enforceStreamCacheLimit()
                self.refreshStats()
            }
            self.lock.lock()
            self.streamCachedTrackHashes.insert(track.trackhash)
            self.lock.unlock()
            return dest
        }

        inFlightStreamCaches[key] = task
        lock.unlock()

        return try await task.value
    }

    /// 当前网络条件下是否允许自动边听边存
    func shouldAutoCache(isOnWiFi: Bool) -> Bool {
        guard cacheWhileStreaming else { return false }
        if cacheOnWiFiOnly && !isOnWiFi { return false }
        return true
    }

    /// 静默预缓存下一首（避免重复下载与主线程阻塞，遵守仅 Wi-Fi 策略）
    func preloadIfNeeded(track: Track, isOnWiFi: Bool) {
        guard preloadNextTrack, shouldAutoCache(isOnWiFi: isOnWiFi) else { return }
        guard localPlayableURL(for: track) == nil else { return }

        Task.detached(priority: .utility) { [weak self] in
            _ = try? await self?.fetchIntoStreamCache(track: track, progress: nil)
        }
    }

    // MARK: - 永久离线下载管理

    func downloadTrack(_ track: Track) {
        if isDownloaded(trackhash: track.trackhash) { return }
        if case .downloading = downloadStates[track.trackhash] { return }

        let task = Task { [weak self] in
            guard let self = self else { return }
            await MainActor.run {
                self.downloadQueueTracks[track.trackhash] = track
                self.downloadStates[track.trackhash] = .downloading(progress: 0.01)
            }

            do {
                let fileName = "\(track.trackhash).\(track.fileExtension)"
                let destURL = self.offlineDir.appendingPathComponent(fileName)

                let cachedURL = self.streamCacheURL(for: track)
                if self.fm.fileExists(atPath: cachedURL.path) {
                    if self.fm.fileExists(atPath: destURL.path) {
                        try? self.fm.removeItem(at: destURL)
                    }
                    try self.fm.copyItem(at: cachedURL, to: destURL)
                } else {
                    guard let remoteURL = APIClient.shared.audioStreamURL(for: track) else {
                        throw APIError.invalidURL
                    }
                    let tempURL = try await self.downloadAudioWithAuth(from: remoteURL) { pct in
                        Task { @MainActor in
                            self.downloadStates[track.trackhash] = .downloading(progress: pct)
                        }
                    }
                    if self.fm.fileExists(atPath: destURL.path) {
                        _ = try self.fm.replaceItemAt(destURL, withItemAt: tempURL)
                    } else {
                        try self.fm.moveItem(at: tempURL, to: destURL)
                    }
                }

                await ImageCacheManager.shared.saveOfflineArtwork(for: track)
                if let lyrics = try? await APIClient.shared.fetchLyrics(trackhash: track.trackhash, filepath: track.filepath) {
                    self.saveLyricsCache(lyrics, for: track.trackhash)
                }

                let fileSize = (try? self.fm.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
                let record = OfflineTrackRecord(
                    track: track,
                    localFileName: fileName,
                    fileSize: fileSize,
                    downloadedAt: Date()
                )

                self.lock.lock()
                self.offlineFileMap[track.trackhash] = fileName
                self.lock.unlock()

                await MainActor.run {
                    self.offlineRecords.removeAll { $0.track.trackhash == track.trackhash }
                    self.offlineRecords.insert(record, at: 0)
                    self.saveOfflineIndex()
                    self.downloadStates[track.trackhash] = .downloaded
                    self.downloadQueueTracks.removeValue(forKey: track.trackhash)
                    self.refreshStats()
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.downloadStates[track.trackhash] = .idle
                    self.downloadQueueTracks.removeValue(forKey: track.trackhash)
                }
            } catch {
                await MainActor.run {
                    self.downloadStates[track.trackhash] = .failed(error.localizedDescription)
                }
            }

            self.lock.lock()
            self.activeDownloads.removeValue(forKey: track.trackhash)
            self.lock.unlock()
        }

        lock.lock()
        activeDownloads[track.trackhash] = task
        lock.unlock()
    }

    func downloadTracks(_ tracks: [Track]) {
        for track in tracks {
            downloadTrack(track)
        }
    }

    func cancelDownload(trackhash: String) {
        lock.lock()
        activeDownloads[trackhash]?.cancel()
        activeDownloads.removeValue(forKey: trackhash)
        lock.unlock()

        DispatchQueue.main.async {
            self.downloadStates[trackhash] = .idle
            self.downloadQueueTracks.removeValue(forKey: trackhash)
        }
    }

    func cancelAllDownloads() {
        lock.lock()
        let tasks = Array(activeDownloads.values)
        activeDownloads.removeAll()
        lock.unlock()

        for task in tasks {
            task.cancel()
        }

        DispatchQueue.main.async {
            for hash in self.downloadQueueTracks.keys {
                if !self.isDownloaded(trackhash: hash) {
                    self.downloadStates[hash] = .idle
                }
            }
            self.downloadQueueTracks.removeAll()
        }
    }

    func retryFailedDownloads() {
        let failedTracks: [Track] = downloadQueueTracks.compactMap { hash, track in
            if case .failed = downloadStates[hash] {
                return track
            }
            return nil
        }
        for track in failedTracks {
            downloadStates[track.trackhash] = .idle
            downloadTrack(track)
        }
    }

    func removeOfflineTrack(trackhash: String) {
        lock.lock()
        activeDownloads[trackhash]?.cancel()
        activeDownloads.removeValue(forKey: trackhash)
        let fileName = offlineFileMap.removeValue(forKey: trackhash)
        lock.unlock()

        if let name = fileName {
            let fileURL = offlineDir.appendingPathComponent(name)
            try? fm.removeItem(at: fileURL)
        }

        DispatchQueue.main.async {
            self.offlineRecords.removeAll { $0.track.trackhash == trackhash }
            self.downloadStates[trackhash] = .idle
            self.saveOfflineIndex()
            self.refreshStats()
        }
    }

    func removeAllOfflineTracks() {
        lock.lock()
        let fileNames = Array(offlineFileMap.values)
        offlineFileMap.removeAll()
        lock.unlock()

        for name in fileNames {
            let fileURL = offlineDir.appendingPathComponent(name)
            try? fm.removeItem(at: fileURL)
        }

        DispatchQueue.main.async {
            self.offlineRecords.removeAll()
            self.downloadStates.removeAll()
            self.saveOfflineIndex()
            self.refreshStats()
        }
    }

    func clearStreamCache() {
        try? fm.removeItem(at: streamCacheDir)
        try? fm.createDirectory(at: streamCacheDir, withIntermediateDirectories: true)
        lock.lock()
        streamCachedTrackHashes.removeAll()
        lock.unlock()
        refreshStats()
    }

    // MARK: - 歌词本地缓存

    func saveLyricsCache(_ lyrics: LyricsResponse, for trackhash: String) {
        let dto = CachedLyricsDTO(
            synced: lyrics.synced,
            copyright: lyrics.copyright,
            lines: lyrics.lines.map { CachedLyricsDTO.Line(time: $0.timeSeconds, text: $0.text) }
        )
        if let data = try? JSONEncoder().encode(dto) {
            let file = lyricsCacheDir.appendingPathComponent("\(trackhash).json")
            try? data.write(to: file, options: .atomic)
        }
    }

    func loadCachedLyrics(for trackhash: String) -> LyricsResponse? {
        let file = lyricsCacheDir.appendingPathComponent("\(trackhash).json")
        guard let data = try? Data(contentsOf: file),
              let dto = try? JSONDecoder().decode(CachedLyricsDTO.self, from: data) else {
            return nil
        }
        return LyricsResponse(
            synced: dto.synced,
            lines: dto.lines.map { LyricLine(timeSeconds: $0.time, text: $0.text) },
            copyright: dto.copyright
        )
    }

    private struct CachedLyricsDTO: Codable {
        let synced: Bool
        let copyright: String?
        let lines: [Line]
        struct Line: Codable {
            let time: Double?
            let text: String
        }
    }

    // MARK: - 内部网络下载（带 JWT 鉴权与 401 自动刷新 + 进度回调）

    private func downloadAudioWithAuth(
        from url: URL,
        progress: ((Double) -> Void)?,
        allowRetry: Bool = true
    ) async throws -> URL {
        var request = URLRequest(url: url)
        let token = APIClient.shared.accessToken
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (asyncBytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.serverError(statusCode: 0, message: "音频响应无效")
        }

        if http.statusCode == 401 && allowRetry {
            let refreshed = await APIClient.shared.performTokenRefresh()
            if refreshed {
                return try await downloadAudioWithAuth(from: url, progress: progress, allowRetry: false)
            }
            throw APIError.unauthorized
        }

        guard (200...299).contains(http.statusCode) else {
            throw APIError.serverError(statusCode: http.statusCode, message: "下载音频失败 (\(http.statusCode))")
        }

        let expectedLength = http.expectedContentLength
        let tempURL = fm.temporaryDirectory.appendingPathComponent("swing_dl_\(UUID().uuidString)")
        fm.createFile(atPath: tempURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tempURL)

        var received: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        var lastReportedProgress: Double = 0

        do {
            for try await byte in asyncBytes {
                if Task.isCancelled {
                    try? handle.close()
                    try? fm.removeItem(at: tempURL)
                    throw CancellationError()
                }
                buffer.append(byte)
                received += 1

                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                    if expectedLength > 0 {
                        let pct = min(0.99, Double(received) / Double(expectedLength))
                        if pct - lastReportedProgress >= 0.03 {
                            lastReportedProgress = pct
                            progress?(pct)
                        }
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
            }
            try handle.close()
            progress?(1.0)
            return tempURL
        } catch {
            try? handle.close()
            try? fm.removeItem(at: tempURL)
            throw error
        }
    }

    // MARK: - 索引与 LRU 缓存清理

    private func loadOfflineIndex() {
        guard let data = try? Data(contentsOf: offlineIndexURL),
              let records = try? JSONDecoder().decode([OfflineTrackRecord].self, from: data) else {
            offlineRecords = []
            return
        }
        let valid = records.filter { fm.fileExists(atPath: offlineDir.appendingPathComponent($0.localFileName).path) }
        offlineRecords = valid
        lock.lock()
        offlineFileMap = Dictionary(uniqueKeysWithValues: valid.map { ($0.track.trackhash, $0.localFileName) })
        lock.unlock()
    }

    private func saveOfflineIndex() {
        if let data = try? JSONEncoder().encode(offlineRecords) {
            try? data.write(to: offlineIndexURL, options: .atomic)
        }
    }

    private func enforceStreamCacheLimit() async {
        let limitBytes = Int64(maxStreamCacheMB) * 1024 * 1024
        guard let urls = try? fm.contentsOfDirectory(
            at: streamCacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return }

        struct Entry {
            let url: URL
            let size: Int64
            let modified: Date
        }

        var entries: [Entry] = urls.compactMap { url in
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return Entry(
                url: url,
                size: Int64(vals?.fileSize ?? 0),
                modified: vals?.contentModificationDate ?? .distantPast
            )
        }

        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > limitBytes else { return }

        entries.sort { $0.modified < $1.modified }
        for entry in entries where total > limitBytes {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    func refreshStats() {
        let streamFiles = (try? fm.contentsOfDirectory(
            at: streamCacheDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: .skipsHiddenFiles
        )) ?? []

        var streamBytes: Int64 = 0
        var hashSet = Set<String>()
        for url in streamFiles {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            streamBytes += Int64(size)
            let stem = url.deletingPathExtension().lastPathComponent
            if !stem.isEmpty {
                hashSet.insert(stem)
            }
        }
        lock.lock()
        streamCachedTrackHashes = hashSet
        lock.unlock()

        let offlineFiles = (try? fm.contentsOfDirectory(
            at: offlineDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: .skipsHiddenFiles
        )) ?? []
        var offlineBytes: Int64 = 0
        var offlineCount = 0
        for url in offlineFiles where url.lastPathComponent != "index.json" {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            offlineBytes += Int64(size)
            offlineCount += 1
        }

        let stats = CacheStats(
            streamCacheBytes: streamBytes,
            streamCacheCount: streamFiles.count,
            offlineBytes: offlineBytes,
            offlineCount: offlineCount
        )

        DispatchQueue.main.async {
            self.cacheStats = stats
        }
    }
}
