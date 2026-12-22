import Foundation
import AVFoundation
import UniformTypeIdentifiers

/// 基于 AVAssetResourceLoaderDelegate 的流式代理与边听边存组件
/// 作用：
/// 1. 为 AVPlayer 的每一次分片 Range 请求自动注入 Swing Music JWT Bearer Token
/// 2. 精确返回音频 UTI（支持 MP3 / AAC / M4A / WAV / ALAC / FLAC）
/// 3. 在顺序播放过程中自动将完整音频写入本地临时文件，完成后落盘到 AudioCacheManager 实现真正的“边听边存”
final class CachingResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate {
    static let customHTTPScheme = "swingcache-http"
    static let customHTTPSScheme = "swingcache-https"

    private let track: Track
    private let originalURL: URL
    private let cacheEnabled: Bool
    private let session: URLSession
    private let queue = DispatchQueue(label: "com.swingmusic.resourceloader", qos: .userInitiated)

    /// 活跃的 loadingRequest -> 对应的数据任务
    private var activeTasks: [AVAssetResourceLoadingRequest: URLSessionDataTask] = [:]

    /// 后台完整下载落盘任务（确保即使拖拽了进度条，也能无损完整缓存整首歌曲）
    private var fullCacheTask: Task<Void, Never>?

    init(track: Track, originalURL: URL, cacheEnabled: Bool) {
        self.track = track
        self.originalURL = originalURL
        self.cacheEnabled = cacheEnabled

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: config)
        super.init()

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

    func cancelAll() {
        fullCacheTask?.cancel()
        fullCacheTask = nil
        queue.async { [weak self] in
            guard let self = self else { return }
            for (_, task) in self.activeTasks {
                task.cancel()
            }
            self.activeTasks.removeAll()
        }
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
        queue.async { [weak self] in
            self?.handleLoadingRequest(loadingRequest)
        }
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        queue.async { [weak self] in
            if let task = self?.activeTasks.removeValue(forKey: loadingRequest) {
                task.cancel()
            }
        }
    }

    private func handleLoadingRequest(_ loadingRequest: AVAssetResourceLoadingRequest) {
        // 如果后台已经缓存完毕，直接从本地文件响应分片请求，零网络延迟
        if let localURL = AudioCacheManager.shared.localPlayableURL(for: track) {
            fulfillFromLocalFile(localURL, loadingRequest: loadingRequest)
            return
        }

        var request = URLRequest(url: originalURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let token = APIClient.shared.accessToken
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let dataRequest = loadingRequest.dataRequest {
            let start = dataRequest.requestedOffset
            if dataRequest.requestsAllDataToEndOfResource {
                request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range")
            } else {
                let end = start + Int64(dataRequest.requestedLength) - 1
                request.setValue("bytes=\(start)-\(max(start, end))", forHTTPHeaderField: "Range")
            }
        }

        let task = session.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            self.queue.async {
                self.activeTasks.removeValue(forKey: loadingRequest)

                if let error = error {
                    if (error as NSError).code != NSURLErrorCancelled {
                        loadingRequest.finishLoading(with: error)
                    }
                    return
                }

                guard let http = response as? HTTPURLResponse else {
                    loadingRequest.finishLoading(with: APIError.serverError(statusCode: 0, message: "无效音频响应"))
                    return
                }

                guard (200...299).contains(http.statusCode) else {
                    loadingRequest.finishLoading(with: APIError.serverError(statusCode: http.statusCode, message: "音频流加载失败"))
                    return
                }

                if let contentInfo = loadingRequest.contentInformationRequest {
                    contentInfo.contentType = self.resolvedUTI(from: http.mimeType)
                    contentInfo.isByteRangeAccessSupported = true
                    contentInfo.contentLength = self.parseTotalContentLength(from: http, dataCount: data?.count ?? 0)
                }

                if let data = data, let dataRequest = loadingRequest.dataRequest {
                    dataRequest.respond(with: data)
                }

                loadingRequest.finishLoading()
            }
        }

        activeTasks[loadingRequest] = task
        task.resume()
    }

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
                let lengthToRead: Int
                if dataRequest.requestsAllDataToEndOfResource {
                    lengthToRead = Int(max(0, fileSize - offset))
                } else {
                    lengthToRead = min(dataRequest.requestedLength, Int(max(0, fileSize - offset)))
                }
                if lengthToRead > 0, let chunk = try handle.read(upToCount: lengthToRead) {
                    dataRequest.respond(with: chunk)
                }
            }

            loadingRequest.finishLoading()
        } catch {
            loadingRequest.finishLoading(with: error)
        }
    }

    /// 解析 HTTP Content-Range 中的总文件长度（格式：bytes 0-1/1234567）
    private func parseTotalContentLength(from response: HTTPURLResponse, dataCount: Int) -> Int64 {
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
        return Int64(dataCount)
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
