import Foundation
import AVFoundation
import UniformTypeIdentifiers

/// 基于 AVAssetResourceLoaderDelegate + 流式 URLSessionDataDelegate 的零堆积流式代理
/// 核心特性：
/// 1. 收到多少字节就实时 respond 给 AVPlayer（不把整首 FLAC 堆在内存里，秒开且绝不 OOM）
/// 2. 自动为每次 Range 请求注入 Swing Music JWT Bearer Token
/// 3. 支持同步安全 cancelAll()：立刻结束所有挂起的 loadingRequest 并 invalidateAndCancel URLSession，彻底杜绝切歌闪退
final class CachingResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {
    static let customHTTPScheme = "swingcache-http"
    static let customHTTPSScheme = "swingcache-https"

    private let track: Track
    private let originalURL: URL
    private let cacheEnabled: Bool
    private let stateLock = NSLock()

    private var urlSession: URLSession?
    private let delegateQueue: OperationQueue
    private var isCancelled = false

    /// URLSessionTask.taskIdentifier -> 对应的 AVAssetResourceLoadingRequest 与 Task
    private var taskMap: [Int: (task: URLSessionDataTask, request: AVAssetResourceLoadingRequest)] = [:]

    /// 后台完整边听边存任务（走 AudioCacheManager 去重表，不与流式播放互相抢写文件）
    private var fullCacheTask: Task<Void, Never>?

    init(track: Track, originalURL: URL, cacheEnabled: Bool) {
        self.track = track
        self.originalURL = originalURL
        self.cacheEnabled = cacheEnabled

        let opQueue = OperationQueue()
        opQueue.name = "com.swingmusic.resourceloader.session"
        opQueue.maxConcurrentOperationCount = 1
        self.delegateQueue = opQueue

        super.init()

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 300
        self.urlSession = URLSession(configuration: config, delegate: self, delegateQueue: opQueue)

        if cacheEnabled {
            startBackgroundCacheDownload()
        }
    }

    deinit {
        cancelAll()
    }

    /// 将 HTTP(S) URL 转换为自定义 scheme 供 AVURLAsset 触发代理回调
    static func customURL(from url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        if components.scheme == "https" {
            components.scheme = customHTTPSScheme
        } else if components.scheme == "http" {
            components.scheme = customHTTPScheme
        } else {
            return nil
        }
        return components.url
    }

    /// 切歌或释放前同步安全终止所有网络任务、挂起请求和 URLSession（打破 URLSession 对 delegate 的强引用循环）
    func cancelAll() {
        fullCacheTask?.cancel()
        fullCacheTask = nil

        let pendingEntries: [(task: URLSessionDataTask, request: AVAssetResourceLoadingRequest)]
        let sessionToInvalidate: URLSession?

        stateLock.lock()
        isCancelled = true
        pendingEntries = Array(taskMap.values)
        taskMap.removeAll()
        sessionToInvalidate = urlSession
        urlSession = nil
        stateLock.unlock()

        let cancelError = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled, userInfo: nil)
        for entry in pendingEntries {
            entry.task.cancel()
            if !entry.request.isFinished && !entry.request.isCancelled {
                entry.request.finishLoading(with: cancelError)
            }
        }
        sessionToInvalidate?.invalidateAndCancel()
    }

    // MARK: - 后台完整边听边存任务

    private func startBackgroundCacheDownload() {
        guard AudioCacheManager.shared.localPlayableURL(for: track) == nil else { return }
        let targetTrack = track
        fullCacheTask = Task.detached(priority: .utility) {
            _ = try? await AudioCacheManager.shared.fetchIntoStreamCache(track: targetTrack, progress: nil)
        }
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        stateLock.lock()
        let cancelled = isCancelled
        let session = urlSession
        stateLock.unlock()

        guard !cancelled, let session = session else {
            return false
        }

        // 如果后台已经完整缓存完毕，直接从本地文件响应分片请求
        if let localURL = AudioCacheManager.shared.localPlayableURL(for: track) {
            fulfillFromLocalFile(localURL, loadingRequest: loadingRequest)
            return true
        }

        var request = URLRequest(url: originalURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let token = APIClient.shared.accessToken
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let dataRequest = loadingRequest.dataRequest {
            let start = max(0, dataRequest.requestedOffset)
            if dataRequest.requestsAllDataToEndOfResource {
                request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range")
            } else {
                let end = start + Int64(max(1, dataRequest.requestedLength)) - 1
                request.setValue("bytes=\(start)-\(max(start, end))", forHTTPHeaderField: "Range")
            }
        }

        let task = session.dataTask(with: request)
        stateLock.lock()
        if isCancelled {
            stateLock.unlock()
            task.cancel()
            return false
        }
        taskMap[task.taskIdentifier] = (task: task, request: loadingRequest)
        stateLock.unlock()

        task.resume()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        var taskToCancel: URLSessionDataTask?

        stateLock.lock()
        if let matchKey = taskMap.first(where: { $0.value.request === loadingRequest })?.key {
            taskToCancel = taskMap.removeValue(forKey: matchKey)?.task
        }
        stateLock.unlock()

        taskToCancel?.cancel()
    }

    // MARK: - URLSessionDataDelegate（真正流式分块喂给 AVPlayer，低内存秒开）

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        stateLock.lock()
        let entry = taskMap[dataTask.taskIdentifier]
        let cancelled = isCancelled
        stateLock.unlock()

        guard !cancelled, let loadingRequest = entry?.request, !loadingRequest.isCancelled, !loadingRequest.isFinished else {
            completionHandler(.cancel)
            return
        }

        guard let http = response as? HTTPURLResponse else {
            finishLoading(taskID: dataTask.taskIdentifier, with: APIError.serverError(statusCode: 0, message: "无效音频响应"))
            completionHandler(.cancel)
            return
        }

        guard (200...299).contains(http.statusCode) else {
            finishLoading(taskID: dataTask.taskIdentifier, with: APIError.serverError(statusCode: http.statusCode, message: "音频流加载失败 (\(http.statusCode))"))
            completionHandler(.cancel)
            return
        }

        if let contentInfo = loadingRequest.contentInformationRequest {
            contentInfo.contentType = resolvedUTI(from: http.mimeType)
            contentInfo.isByteRangeAccessSupported = true
            let totalLen = parseTotalContentLength(from: http)
            if totalLen > 0 {
                contentInfo.contentLength = totalLen
            }
        }

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        stateLock.lock()
        let entry = taskMap[dataTask.taskIdentifier]
        let cancelled = isCancelled
        stateLock.unlock()

        guard !cancelled, let loadingRequest = entry?.request, !loadingRequest.isCancelled, !loadingRequest.isFinished else {
            dataTask.cancel()
            return
        }

        if let dataRequest = loadingRequest.dataRequest {
            dataRequest.respond(with: data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finishLoading(taskID: task.taskIdentifier, with: error)
    }

    private func finishLoading(taskID: Int, with error: Error?) {
        stateLock.lock()
        let entry = taskMap.removeValue(forKey: taskID)
        stateLock.unlock()

        guard let loadingRequest = entry?.request, !loadingRequest.isFinished, !loadingRequest.isCancelled else {
            return
        }

        if let error = error {
            if (error as NSError).code != NSURLErrorCancelled {
                loadingRequest.finishLoading(with: error)
            }
        } else {
            loadingRequest.finishLoading()
        }
    }

    // MARK: - 本地缓存分片响应

    private func fulfillFromLocalFile(_ localURL: URL, loadingRequest: AVAssetResourceLoadingRequest) {
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: localURL.path)
            let fileSize = (attrs[.size] as? Int64) ?? 0

            if let contentInfo = loadingRequest.contentInformationRequest {
                contentInfo.contentType = resolvedUTI(from: nil)
                contentInfo.isByteRangeAccessSupported = true
                contentInfo.contentLength = fileSize
            }

            if let dataRequest = loadingRequest.dataRequest {
                let handle = try FileHandle(forReadingFrom: localURL)
                defer { try? handle.close() }

                let offset = max(0, dataRequest.requestedOffset)
                try handle.seek(toOffset: UInt64(offset))
                var remaining: Int64
                if dataRequest.requestsAllDataToEndOfResource {
                    remaining = max(0, fileSize - offset)
                } else {
                    remaining = min(Int64(dataRequest.requestedLength), max(0, fileSize - offset))
                }

                // 分块读取响应，避免大 FLAC 一次全部载入内存
                let chunkSize = 256 * 1024
                while remaining > 0 {
                    if loadingRequest.isCancelled { return }
                    let toRead = Int(min(Int64(chunkSize), remaining))
                    guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else {
                        break
                    }
                    dataRequest.respond(with: chunk)
                    remaining -= Int64(chunk.count)
                }
            }

            if !loadingRequest.isCancelled && !loadingRequest.isFinished {
                loadingRequest.finishLoading()
            }
        } catch {
            if !loadingRequest.isCancelled && !loadingRequest.isFinished {
                loadingRequest.finishLoading(with: error)
            }
        }
    }

    /// 解析 HTTP Content-Range 中的总文件长度（格式：bytes 0-1/1234567）
    private func parseTotalContentLength(from response: HTTPURLResponse) -> Int64 {
        if let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
           let slashIndex = contentRange.lastIndex(of: "/") {
            let totalStr = String(contentRange[contentRange.index(after: slashIndex)...])
            if let total = Int64(totalStr) {
                return total
            }
        }
        if response.expectedContentLength > 0 {
            return response.expectedContentLength
        }
        return 0
    }

    /// 将 MIME Type / 扩展名转换为 iOS 15 AVPlayer 识别的 UTI
    private func resolvedUTI(from mimeType: String?) -> String {
        if let mime = mimeType, let uti = UTType(mimeType: mime)?.identifier {
            return uti
        }
        let ext = track.fileExtension
        if ext == "flac" {
            return "org.xiph.flac"
        }
        if let uti = UTType(filenameExtension: ext)?.identifier {
            return uti
        }
        return UTType.mp3.identifier
    }
}
