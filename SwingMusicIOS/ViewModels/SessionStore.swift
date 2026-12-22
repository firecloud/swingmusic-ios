import Foundation

/// 全局会话与认证状态管理器
/// 支持：
/// 1. 同时配置局域网 IP 与外网域名（共用同一套登录 Token，在家 Wi-Fi 自动走内网，外出自动走域名）
/// 2. 账号密码登录 & Swing Music v3 配对码（Pair device）一键登录
/// 3. 无网离线模式直入
@MainActor
final class SessionStore: ObservableObject {
    @Published var isAuthenticated: Bool = false
    @Published var isOfflineOnlyMode: Bool = false
    @Published var isRestoringSession: Bool = true
    @Published var currentUser: SwingUser?
    @Published var localServerURL: String = ""
    @Published var remoteServerURL: String = ""
    @Published var routeMode: ConnectionRouteMode = .auto
    @Published var errorMessage: String?

    private let legacyServerURLKey = "swing_server_url"
    private let localServerURLKey = "swing_local_server_url"
    private let remoteServerURLKey = "swing_remote_server_url"
    private let routeModeKey = "swing_route_mode"
    private let usernameKey = "swing_last_username"

    var lastUsername: String {
        get { UserDefaults.standard.string(forKey: usernameKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: usernameKey) }
    }

    /// 当前实际生效的服务器地址（动态跟随 EndpointRouter）
    var activeServerURL: String {
        let active = EndpointRouter.shared.activeEndpoint.url
        if !active.isEmpty { return active }
        if !localServerURL.isEmpty { return localServerURL }
        return remoteServerURL
    }

    init() {
        loadSavedEndpoints()

        APIClient.shared.onSessionExpired = { [weak self] in
            Task { @MainActor in
                self?.handleSessionExpired()
            }
        }

        Task {
            await restoreSession()
        }
    }

    private func loadSavedEndpoints() {
        let defaults = UserDefaults.standard
        localServerURL = defaults.string(forKey: localServerURLKey) ?? ""
        remoteServerURL = defaults.string(forKey: remoteServerURLKey) ?? ""
        if let rawMode = defaults.string(forKey: routeModeKey),
           let parsed = ConnectionRouteMode(rawValue: rawMode) {
            routeMode = parsed
        } else {
            routeMode = .auto
        }

        // 兼容 v1.0.0 老版本单地址自动迁移
        if localServerURL.isEmpty && remoteServerURL.isEmpty,
           let legacy = defaults.string(forKey: legacyServerURLKey), !legacy.isEmpty {
            if Self.looksLikeLocalAddress(legacy) {
                localServerURL = legacy
            } else {
                remoteServerURL = legacy
            }
        }
    }

    private func persistEndpoints(local: String, remote: String, mode: ConnectionRouteMode) {
        let defaults = UserDefaults.standard
        localServerURL = local
        remoteServerURL = remote
        routeMode = mode
        defaults.set(local, forKey: localServerURLKey)
        defaults.set(remote, forKey: remoteServerURLKey)
        defaults.set(mode.rawValue, forKey: routeModeKey)
    }

    /// 粗略判断一个地址是否属于局域网 IP / mDNS（用于旧版本配置自动迁移）
    private static func looksLikeLocalAddress(_ urlStr: String) -> Bool {
        guard let host = URL(string: urlStr)?.host?.lowercased() else { return false }
        return host.hasPrefix("192.168.")
            || host.hasPrefix("10.")
            || host.hasPrefix("172.")
            || host.hasPrefix("127.")
            || host == "localhost"
            || host.hasSuffix(".local")
            || host.hasSuffix(".lan")
    }

    /// 启动时自动恢复 Keychain 中的令牌，并智能探测当前最优线路（局域网优先 / 公网回退）
    func restoreSession() async {
        isRestoringSession = true
        defer { isRestoringSession = false }

        let accessToken = KeychainHelper.shared.read(forKey: "access_token") ?? ""
        let refreshToken = KeychainHelper.shared.read(forKey: "refresh_token") ?? ""

        guard (!localServerURL.isEmpty || !remoteServerURL.isEmpty), !accessToken.isEmpty else {
            isAuthenticated = false
            return
        }

        let endpoint = await EndpointRouter.shared.configure(
            localURL: localServerURL,
            remoteURL: remoteServerURL,
            routeMode: routeMode
        )

        guard !endpoint.url.isEmpty else {
            isAuthenticated = false
            return
        }

        APIClient.shared.configure(baseURL: endpoint.url, accessToken: accessToken, refreshToken: refreshToken)

        do {
            let user = try await APIClient.shared.fetchCurrentUser()
            currentUser = user
            lastUsername = user.username
            isAuthenticated = true
            isOfflineOnlyMode = false
        } catch {
            if case APIError.unauthorized = error {
                isAuthenticated = false
                errorMessage = "登录已过期，请重新登录"
            } else {
                // 断网或服务器暂不可达时仍允许进入，方便播放离线与缓存曲目
                isAuthenticated = true
                currentUser = SwingUser(id: 0, username: lastUsername.isEmpty ? "离线用户" : lastUsername)
            }
        }
    }

    /// 在设置页更新局域网 / 公网地址与切换策略（无需重新登录，立即生效）
    func updateEndpoints(rawLocalURL: String, rawRemoteURL: String, mode: ConnectionRouteMode) async {
        let normLocal = ServerConfig.normalizeURL(rawLocalURL, defaultScheme: "http")
        let normRemote = ServerConfig.normalizeURL(rawRemoteURL, defaultScheme: "https")
        persistEndpoints(local: normLocal, remote: normRemote, mode: mode)
        _ = await EndpointRouter.shared.configure(
            localURL: normLocal,
            remoteURL: normRemote,
            routeMode: mode
        )
    }

    /// 账号密码登录（支持同时填入内网 IP 与外网域名，自动选可用线路登录）
    func login(rawLocalURL: String, rawRemoteURL: String, username: String, password: String) async -> Bool {
        errorMessage = nil
        let normLocal = ServerConfig.normalizeURL(rawLocalURL, defaultScheme: "http")
        let normRemote = ServerConfig.normalizeURL(rawRemoteURL, defaultScheme: "https")

        guard !normLocal.isEmpty || !normRemote.isEmpty else {
            errorMessage = "请至少填写局域网地址或公网域名中的一项"
            return false
        }

        let endpoint = await EndpointRouter.shared.configure(
            localURL: normLocal,
            remoteURL: normRemote,
            routeMode: .auto
        )
        guard !endpoint.url.isEmpty, URL(string: endpoint.url) != nil else {
            errorMessage = "服务器地址格式无效，请检查后重试"
            return false
        }

        do {
            _ = try await APIClient.shared.login(baseURL: endpoint.url, username: username, password: password)
            let user = try await APIClient.shared.fetchCurrentUser()
            persistEndpoints(local: normLocal, remote: normRemote, mode: .auto)
            lastUsername = user.username
            currentUser = user
            isOfflineOnlyMode = false
            isAuthenticated = true
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Swing Music v3 网页端“设置 -> Pair device”生成的 6 位配对码一键登录
    func loginWithPairCode(rawLocalURL: String, rawRemoteURL: String, pairCode: String) async -> Bool {
        errorMessage = nil
        let normLocal = ServerConfig.normalizeURL(rawLocalURL, defaultScheme: "http")
        let normRemote = ServerConfig.normalizeURL(rawRemoteURL, defaultScheme: "https")

        guard !normLocal.isEmpty || !normRemote.isEmpty else {
            errorMessage = "请至少填写局域网地址或公网域名中的一项"
            return false
        }

        let cleanedCode = pairCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedCode.isEmpty else {
            errorMessage = "请输入网页端显示的配对码"
            return false
        }

        let endpoint = await EndpointRouter.shared.configure(
            localURL: normLocal,
            remoteURL: normRemote,
            routeMode: .auto
        )
        guard !endpoint.url.isEmpty, URL(string: endpoint.url) != nil else {
            errorMessage = "服务器地址格式无效，请检查后重试"
            return false
        }

        do {
            _ = try await APIClient.shared.pairWithCode(baseURL: endpoint.url, code: cleanedCode)
            let user = try await APIClient.shared.fetchCurrentUser()
            persistEndpoints(local: normLocal, remote: normRemote, mode: .auto)
            lastUsername = user.username
            currentUser = user
            isOfflineOnlyMode = false
            isAuthenticated = true
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// 无需登录直接进入离线播放模式
    func enterOfflineMode() {
        isOfflineOnlyMode = true
        isAuthenticated = true
    }

    func logout() {
        PlaybackManager.shared.clearQueue()
        APIClient.shared.clearCredentials()
        currentUser = nil
        isOfflineOnlyMode = false
        isAuthenticated = false
    }

    private func handleSessionExpired() {
        errorMessage = "登录已过期，请重新登录"
        isAuthenticated = false
    }
}
