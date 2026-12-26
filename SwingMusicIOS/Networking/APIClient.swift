import Foundation

/// API 错误定义
enum APIError: LocalizedError {
    case invalidURL
    case notAuthenticated
    case unauthorized
    case serverError(statusCode: Int, message: String)
    case decodingError(Error)
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "无效的服务器地址"
        case .notAuthenticated:
            return "请先登录 Swing Music 服务器"
        case .unauthorized:
            return "登录状态已过期，请重新登录"
        case .serverError(let code, let message):
            return message.isEmpty ? "服务器返回错误 (\(code))" : message
        case .decodingError(let error):
            return "数据解析失败：\(error.localizedDescription)"
        case .networkError(let error):
            return "网络连接失败：\(error.localizedDescription)"
        }
    }
}

/// Swing Music v3.0.0 全功能 REST API 客户端
/// 负责自动注入 JWT Bearer Token、401 自动通过 RefreshToken 续期并重试请求
final class APIClient {
    static let shared = APIClient()

    private let session: URLSession
    private let lock = NSLock()
    private var refreshTask: Task<Bool, Never>?

    private var _baseURL: String = ""
    private var _accessToken: String = ""
    private var _refreshToken: String = ""

    /// 当刷新 Token 也失效时通知上层回到登录页
    var onSessionExpired: (() -> Void)?

    var baseURL: String {
        lock.synchronized { _baseURL }
    }

    var accessToken: String {
        lock.synchronized { _accessToken }
    }

    var refreshToken: String {
        lock.synchronized { _refreshToken }
    }

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config)
    }

    /// 配置连接与令牌
    func configure(baseURL: String, accessToken: String, refreshToken: String) {
        lock.synchronized {
            _baseURL = baseURL
            _accessToken = accessToken
            _refreshToken = refreshToken
        }
    }

    /// 动态切换当前生效的服务器地址（内外网自动切换时调用，不清除登录 Token）
    func updateBaseURL(_ newBaseURL: String) {
        lock.synchronized {
            _baseURL = newBaseURL
        }
    }

    func updateTokens(accessToken: String, refreshToken: String) {
        lock.synchronized {
            _accessToken = accessToken
            _refreshToken = refreshToken
        }
        KeychainHelper.shared.save(accessToken, forKey: "access_token")
        KeychainHelper.shared.save(refreshToken, forKey: "refresh_token")
    }

    func clearCredentials() {
        lock.synchronized {
            _accessToken = ""
            _refreshToken = ""
        }
        KeychainHelper.shared.clearAllTokens()
    }

    // MARK: - URL 构建工具

    /// 构造音频流 URL（对齐 Swing Music v3.0.0: GET /file/<trackhash>/legacy?filepath=...）
    func audioStreamURL(for track: Track) -> URL? {
        guard !baseURL.isEmpty else { return nil }
        var components = URLComponents(string: "\(baseURL)/file/\(track.trackhash)/legacy")
        components?.queryItems = [
            URLQueryItem(name: "filepath", value: track.filepath)
        ]
        return components?.url
    }

    /// 构造曲目 / 专辑封面 URL
    func thumbnailURL(image: String, size: String = "medium") -> URL? {
        guard !baseURL.isEmpty, !image.isEmpty, image != "None" else { return nil }
        // image 可能已包含 ?pathhash=...，直接拼接并做路径安全转义
        let raw = "\(baseURL)/img/thumbnail/\(size)/\(image)"
        return URL(string: raw) ?? raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init)
    }

    /// 构造艺人头像 URL
    func artistImageURL(image: String, size: String = "medium") -> URL? {
        guard !baseURL.isEmpty, !image.isEmpty, image != "None" else { return nil }
        let prefix = size == "large" ? "/img/artist/" : "/img/artist/\(size)/"
        let raw = "\(baseURL)\(prefix)\(image)"
        return URL(string: raw)
    }

    /// 构造歌单封面 URL
    func playlistImageURL(image: String) -> URL? {
        guard !baseURL.isEmpty, !image.isEmpty, image != "None" else { return nil }
        let raw = "\(baseURL)/img/playlist/\(image)"
        return URL(string: raw)
    }

    // MARK: - 核心请求调度

    private func makeURL(path: String, queryItems: [URLQueryItem]? = nil) throws -> URL {
        guard !baseURL.isEmpty else { throw APIError.invalidURL }
        guard var components = URLComponents(string: "\(baseURL)\(path)") else {
            throw APIError.invalidURL
        }
        if let queryItems = queryItems, !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else { throw APIError.invalidURL }
        return url
    }

    /// 通用 JSON 请求（支持 401 自动刷新 Token 重试一次）
    func request<T: Decodable>(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem]? = nil,
        jsonBody: [String: Any]? = nil,
        requiresAuth: Bool = true,
        allowRetry: Bool = true
    ) async throws -> T {
        let data = try await requestData(
            path: path,
            method: method,
            queryItems: queryItems,
            jsonBody: jsonBody,
            requiresAuth: requiresAuth,
            allowRetry: allowRetry
        )
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decodingError(error)
        }
    }

    @discardableResult
    func requestData(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem]? = nil,
        jsonBody: [String: Any]? = nil,
        requiresAuth: Bool = true,
        allowRetry: Bool = true
    ) async throws -> Data {
        let url = try makeURL(path: path, queryItems: queryItems)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        if let jsonBody = jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        }

        if requiresAuth {
            let token = accessToken
            guard !token.isEmpty else { throw APIError.notAuthenticated }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            // 网络不可达或超时时，若开启了双地址自动切换，尝试无缝切换另一条线路并重试一次
            if allowRetry {
                let switched = await EndpointRouter.shared.failoverIfPossible()
                if switched {
                    return try await requestData(
                        path: path,
                        method: method,
                        queryItems: queryItems,
                        jsonBody: jsonBody,
                        requiresAuth: requiresAuth,
                        allowRetry: false
                    )
                }
            }
            throw APIError.networkError(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.serverError(statusCode: 0, message: "无效响应")
        }

        if http.statusCode == 401 && requiresAuth && allowRetry {
            let refreshed = await performTokenRefresh()
            if refreshed {
                return try await requestData(
                    path: path,
                    method: method,
                    queryItems: queryItems,
                    jsonBody: jsonBody,
                    requiresAuth: requiresAuth,
                    allowRetry: false
                )
            } else {
                await MainActor.run { [weak self] in
                    self?.onSessionExpired?()
                }
                throw APIError.unauthorized
            }
        }

        guard (200...299).contains(http.statusCode) else {
            let msg = parseErrorMessage(from: data)
            throw APIError.serverError(statusCode: http.statusCode, message: msg)
        }

        return data
    }

    /// 合并并发的 Token 刷新请求，避免同时多次刷新
    func performTokenRefresh() async -> Bool {
        let existingTask: Task<Bool, Never>? = lock.synchronized { refreshTask }
        if let existing = existingTask {
            return await existing.value
        }

        let task = Task<Bool, Never> {
            defer {
                self.lock.synchronized { self.refreshTask = nil }
            }
            let rt = self.refreshToken
            guard !rt.isEmpty, let url = try? self.makeURL(path: "/auth/refresh") else {
                return false
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("Bearer \(rt)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")

            do {
                let (data, response) = try await self.session.data(for: req)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    return false
                }
                let decoded = try JSONDecoder().decode(AuthTokenResponse.self, from: data)
                self.updateTokens(accessToken: decoded.accesstoken, refreshToken: decoded.refreshtoken)
                return true
            } catch {
                return false
            }
        }

        lock.synchronized { refreshTask = task }
        return await task.value
    }

    private func parseErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let msg = json["msg"] as? String { return msg }
            if let err = json["error"] as? String { return err }
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - 1. 认证 Auth API

    func login(baseURL: String, username: String, password: String) async throws -> AuthTokenResponse {
        configure(baseURL: baseURL, accessToken: "", refreshToken: "")
        let res: AuthTokenResponse = try await request(
            path: "/auth/login",
            method: "POST",
            jsonBody: ["username": username, "password": password],
            requiresAuth: false
        )
        updateTokens(accessToken: res.accesstoken, refreshToken: res.refreshtoken)
        return res
    }

    /// 使用 Swing Music v3 网页端“Pair device”生成的 6 位配对码一键登录
    func pairWithCode(baseURL: String, code: String) async throws -> AuthTokenResponse {
        configure(baseURL: baseURL, accessToken: "", refreshToken: "")
        let res: AuthTokenResponse = try await request(
            path: "/auth/pair",
            method: "GET",
            queryItems: [URLQueryItem(name: "code", value: code.trimmingCharacters(in: .whitespacesAndNewlines))],
            requiresAuth: false
        )
        updateTokens(accessToken: res.accesstoken, refreshToken: res.refreshtoken)
        return res
    }

    func fetchCurrentUser() async throws -> SwingUser {
        try await request(path: "/auth/user", method: "GET")
    }

    // MARK: - 2. 首页 Home API

    func fetchHomeSections(limit: Int = 12) async throws -> [HomeSection] {
        let data = try await requestData(
            path: "/nothome/",
            method: "GET",
            queryItems: [URLQueryItem(name: "limit", value: "\(limit)")]
        )
        let rawList = try JSONDecoder().decode([[String: RawHomeSectionBody]].self, from: data)
        var sections: [HomeSection] = []
        for dict in rawList {
            for (key, body) in dict {
                let items = (body.items ?? []).compactMap { $0.toCardItem() }
                guard !items.isEmpty else { continue }
                let title = (body.title?.isEmpty == false) ? body.title! : key
                sections.append(
                    HomeSection(
                        id: key,
                        title: title,
                        description: body.description ?? "",
                        items: items
                    )
                )
            }
        }
        return sections
    }

    // MARK: - 3. 音乐库（专辑 / 艺人 / 收藏）

    func fetchAlbums(start: Int = 0, limit: Int = 60, sortBy: String = "created_date", reverse: Bool = true) async throws -> PaginatedAlbumsResponse {
        try await request(
            path: "/getall/albums",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "start", value: "\(start)"),
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "sortby", value: sortBy),
                URLQueryItem(name: "reverse", value: reverse ? "1" : "0")
            ]
        )
    }

    func fetchArtists(start: Int = 0, limit: Int = 60, sortBy: String = "name", reverse: Bool = false) async throws -> PaginatedArtistsResponse {
        try await request(
            path: "/getall/artists",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "start", value: "\(start)"),
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "sortby", value: sortBy),
                URLQueryItem(name: "reverse", value: reverse ? "1" : "0")
            ]
        )
    }

    func fetchAlbumDetail(albumhash: String) async throws -> AlbumDetailResponse {
        try await request(
            path: "/album",
            method: "POST",
            jsonBody: ["albumhash": albumhash, "albumlimit": 8]
        )
    }

    func fetchArtistDetail(artisthash: String) async throws -> ArtistDetailResponse {
        try await request(
            path: "/artist/\(artisthash)",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "tracklimit", value: "20"),
                URLQueryItem(name: "albumlimit", value: "20"),
                URLQueryItem(name: "all", value: "true")
            ]
        )
    }

    func fetchArtistAllTracks(artisthash: String) async throws -> [Track] {
        try await request(path: "/artist/\(artisthash)/tracks", method: "GET")
    }

    /// 获取相似艺人（GET /artist/<artisthash>/similar）
    func fetchSimilarArtists(artisthash: String, limit: Int = 12) async throws -> [Artist] {
        try await request(
            path: "/artist/\(artisthash)/similar",
            method: "GET",
            queryItems: [URLQueryItem(name: "limit", value: "\(limit)")]
        )
    }

    /// 获取相似专辑（GET /album/similar?artisthash=...）
    func fetchSimilarAlbums(artisthash: String, limit: Int = 12) async throws -> [Album] {
        try await request(
            path: "/album/similar",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "artisthash", value: artisthash),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    func fetchFavorites(trackLimit: Int = 200, albumLimit: Int = 50, artistLimit: Int = 50) async throws -> FavoritesOverviewResponse {
        try await request(
            path: "/favorites",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "track_limit", value: "\(trackLimit)"),
                URLQueryItem(name: "album_limit", value: "\(albumLimit)"),
                URLQueryItem(name: "artist_limit", value: "\(artistLimit)")
            ]
        )
    }

    func setFavorite(hash: String, type: String, isFavorite: Bool) async throws {
        let path = isFavorite ? "/favorites/add" : "/favorites/remove"
        _ = try await requestData(
            path: path,
            method: "POST",
            jsonBody: ["hash": hash, "type": type]
        )
    }

    // MARK: - 4. 文件夹 Folder API（Swing Music 特色功能）

    func fetchFolder(
        path: String,
        sortTracksBy: String = "default",
        trackSortReverse: Bool = false,
        sortFoldersBy: String = "name",
        folderSortReverse: Bool = false,
        start: Int = 0,
        limit: Int = 500
    ) async throws -> FolderContentResponse {
        try await request(
            path: "/folder",
            method: "POST",
            jsonBody: [
                "folder": path,
                "sorttracksby": sortTracksBy,
                "tracksort_reverse": trackSortReverse,
                "sortfoldersby": sortFoldersBy,
                "foldersort_reverse": folderSortReverse,
                "start": start,
                "limit": limit,
                "tracks_only": false
            ]
        )
    }

    /// 递归获取某个目录下的所有曲目（最多 300 首，用于整目录播放/入队）
    func fetchAllTracksInFolder(path: String) async throws -> [Track] {
        let res: FolderAllTracksResponse = try await request(
            path: "/folder/tracks/all",
            method: "GET",
            queryItems: [URLQueryItem(name: "path", value: path)]
        )
        return res.tracks
    }

    // MARK: - 5. 歌单 Playlist API（完整增删改查）

    func fetchPlaylists() async throws -> [Playlist] {
        let res: PlaylistsResponse = try await request(path: "/playlists", method: "GET")
        return res.data
    }

    func fetchPlaylistDetail(playlistID: String, start: Int = 0, limit: Int = 500) async throws -> PlaylistDetailResponse {
        try await request(
            path: "/playlists/\(playlistID)",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "start", value: "\(start)"),
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "no_tracks", value: "false")
            ]
        )
    }

    func createPlaylist(name: String) async throws -> Playlist {
        let res: CreatePlaylistResponse = try await request(
            path: "/playlists/new",
            method: "POST",
            jsonBody: ["name": name]
        )
        return res.playlist
    }

    /// 更新歌单名称、设置与可选自定义封面图片（对齐 PUT /playlists/<id>/update multipart/form-data）
    func updatePlaylist(
        playlistID: String,
        name: String,
        settings: PlaylistSettings,
        imageData: Data? = nil,
        imageFilename: String = "cover.jpg",
        imageMimeType: String = "image/jpeg"
    ) async throws {
        let url = try makeURL(path: "/playlists/\(playlistID)/update")
        let boundary = "Boundary-\(UUID().uuidString)"
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let settingsData = try JSONEncoder().encode(settings)
        let settingsStr = String(data: settingsData, encoding: .utf8) ?? "{\"has_gif\":false,\"banner_pos\":50,\"square_img\":false,\"pinned\":false}"

        var body = Data()
        func appendField(name: String, value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        appendField(name: "name", value: name)
        appendField(name: "settings", value: settingsStr)

        if let imgData = imageData, !imgData.isEmpty {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"image\"; filename=\"\(imageFilename)\"\r\n".utf8))
            body.append(Data("Content-Type: \(imageMimeType)\r\n\r\n".utf8))
            body.append(imgData)
            body.append(Data("\r\n".utf8))
        } else {
            // 未换图时发送空 image 字段以满足 flask-openapi3 FileStorage 表单校验
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"image\"; filename=\"\"\r\n".utf8))
            body.append(Data("Content-Type: application/octet-stream\r\n\r\n\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        req.httpBody = body

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw APIError.serverError(statusCode: code, message: parseErrorMessage(from: data))
        }
    }

    /// 清除歌单自定义封面（恢复默认拼图）
    func removePlaylistImage(playlistID: String) async throws {
        _ = try await requestData(path: "/playlists/\(playlistID)/remove-img", method: "DELETE")
    }

    func deletePlaylist(playlistID: String) async throws {
        _ = try await requestData(path: "/playlists/\(playlistID)/delete", method: "DELETE")
    }

    func togglePinPlaylist(playlistID: String) async throws {
        _ = try await requestData(path: "/playlists/\(playlistID)/pin_unpin", method: "POST")
    }

    /// 添加曲目 / 专辑 / 艺人 / 文件夹到歌单
    func addToPlaylist(playlistID: String, itemType: String, itemHash: String) async throws {
        _ = try await requestData(
            path: "/playlists/\(playlistID)/add",
            method: "POST",
            jsonBody: [
                "itemtype": itemType,
                "itemhash": itemHash,
                "sortoptions": [:]
            ]
        )
    }

    /// 从歌单中移除曲目（需传 trackhash + index）
    func removeTrackFromPlaylist(playlistID: String, trackhash: String, index: Int) async throws {
        _ = try await requestData(
            path: "/playlists/\(playlistID)/remove-tracks",
            method: "POST",
            jsonBody: [
                "tracks": [
                    ["trackhash": trackhash, "index": index]
                ]
            ]
        )
    }

    /// 调整歌单内曲目顺序（对齐 Swing Music POST /playlists/<id>/move）
    /// - Parameters:
    ///   - trackhash: 被移动的曲目 trackhash
    ///   - beforeTrackhash: 目标位置的下一首曲目 trackhash；nil 表示移至歌单末尾
    func moveTrackInPlaylist(playlistID: String, trackhash: String, beforeTrackhash: String?) async throws {
        var body: [String: Any] = ["trackhash": trackhash]
        body["before"] = beforeTrackhash ?? NSNull()
        _ = try await requestData(
            path: "/playlists/\(playlistID)/move",
            method: "POST",
            jsonBody: body
        )
    }

    /// 将文件夹 / 专辑 / 曲目直接保存为新歌单
    func saveItemAsPlaylist(playlistName: String, itemType: String, itemHash: String) async throws -> Playlist {
        let res: CreatePlaylistResponse = try await request(
            path: "/playlists/save-item",
            method: "POST",
            jsonBody: [
                "playlist_name": playlistName,
                "itemtype": itemType,
                "itemhash": itemHash,
                "sortoptions": [:]
            ]
        )
        return res.playlist
    }

    // MARK: - 6. 搜索 Search API

    func searchTop(query: String, limit: Int = 15) async throws -> SearchTopResponse {
        try await request(
            path: "/search/top",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    func searchTracks(query: String, start: Int = 0, limit: Int = 50) async throws -> SearchMoreResponse<Track> {
        try await request(
            path: "/search/",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "itemtype", value: "tracks"),
                URLQueryItem(name: "start", value: "\(start)"),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    // MARK: - 7. 歌词、在线搜词插件 & 听歌统计排行榜

    func fetchLyrics(trackhash: String, filepath: String) async throws -> LyricsResponse {
        try await request(
            path: "/lyrics",
            method: "POST",
            jsonBody: ["trackhash": trackhash, "filepath": filepath]
        )
    }

    /// 调用 Swing Music v3 内置歌词插件在线搜索同步歌词（成功后服务端会自动落盘 .lrc）
    func searchOnlineLyrics(track: Track) async throws -> LyricsResponse {
        try await request(
            path: "/plugins/lyrics/search",
            method: "POST",
            jsonBody: [
                "trackhash": track.trackhash,
                "title": track.title,
                "artist": track.artists.first?.name ?? track.artistNames,
                "album": track.album,
                "filepath": track.filepath
            ]
        )
    }

    /// 获取听歌概览统计（本周热歌、播放次数、听歌时长、收藏数、总曲库）
    func fetchStats() async throws -> StatsOverviewResponse {
        try await request(path: "/logger/stats", method: "GET")
    }

    /// 获取热门歌曲排行榜（duration: week | month | year | alltime, orderBy: playduration | playcount）
    func fetchTopTracks(duration: String = "month", limit: Int = 30, orderBy: String = "playduration") async throws -> TopTracksResponse {
        try await request(
            path: "/logger/top-tracks",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "duration", value: duration),
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "order_by", value: orderBy)
            ]
        )
    }

    func fetchTopArtists(duration: String = "month", limit: Int = 20, orderBy: String = "playduration") async throws -> TopArtistsResponse {
        try await request(
            path: "/logger/top-artists",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "duration", value: duration),
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "order_by", value: orderBy)
            ]
        )
    }

    func fetchTopAlbums(duration: String = "month", limit: Int = 20, orderBy: String = "playduration") async throws -> TopAlbumsResponse {
        try await request(
            path: "/logger/top-albums",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "duration", value: duration),
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "order_by", value: orderBy)
            ]
        )
    }

    /// 上报播放记录（支持 Swing Music 统计与 Last.fm Scrobble）
    func logTrackPlay(trackhash: String, duration: Int, source: String) async {
        guard duration >= 5 else { return }
        let timestamp = Int(Date().timeIntervalSince1970)
        _ = try? await requestData(
            path: "/logger/track/log",
            method: "POST",
            jsonBody: [
                "trackhash": trackhash,
                "timestamp": timestamp,
                "duration": duration,
                "source": source
            ]
        )
    }
}

private extension NSLock {
    func synchronized<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
