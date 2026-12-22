import Foundation

/// 全局会话与认证状态管理器
/// 支持：1. 账号密码登录 2. Swing Music v3 配对码（Pair device）一键登录 3. 无网离线模式浏览已下载歌曲
@MainActor
final class SessionStore: ObservableObject {
    @Published var isAuthenticated: Bool = false
    @Published var isOfflineOnlyMode: Bool = false
    @Published var isRestoringSession: Bool = true
    @Published var currentUser: SwingUser?
    @Published var serverURL: String = ""
    @Published var errorMessage: String?

    private let serverURLKey = "swing_server_url"
    private let usernameKey = "swing_last_username"

    var lastUsername: String {
        get { UserDefaults.standard.string(forKey: usernameKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: usernameKey) }
    }

    init() {
        serverURL = UserDefaults.standard.string(forKey: serverURLKey) ?? ""

        APIClient.shared.onSessionExpired = { [weak self] in
            Task { @MainActor in
                self?.handleSessionExpired()
            }
        }

        Task {
            await restoreSession()
        }
    }

    /// 启动时自动恢复 Keychain 中的令牌并验证连接
    func restoreSession() async {
        isRestoringSession = true
        defer { isRestoringSession = false }

        let savedURL = UserDefaults.standard.string(forKey: serverURLKey) ?? ""
        let accessToken = KeychainHelper.shared.read(forKey: "access_token") ?? ""
        let refreshToken = KeychainHelper.shared.read(forKey: "refresh_token") ?? ""

        guard !savedURL.isEmpty, !accessToken.isEmpty else {
            isAuthenticated = false
            return
        }

        let normalized = ServerConfig(baseURL: savedURL, username: lastUsername).normalizedBaseURL
        serverURL = normalized
        APIClient.shared.configure(baseURL: normalized, accessToken: accessToken, refreshToken: refreshToken)

        do {
            let user = try await APIClient.shared.fetchCurrentUser()
            currentUser = user
            lastUsername = user.username
            isAuthenticated = true
            isOfflineOnlyMode = false
        } catch {
            // 如果有本地令牌但当前断网，也允许直接进入主界面，以便播放离线/缓存音乐
            if case APIError.unauthorized = error {
                isAuthenticated = false
                errorMessage = "登录已过期，请重新登录"
            } else {
                isAuthenticated = true
                currentUser = SwingUser(id: 0, username: lastUsername.isEmpty ? "离线用户" : lastUsername)
            }
        }
    }

    /// 账号密码登录
    func login(rawServerURL: String, username: String, password: String) async -> Bool {
        errorMessage = nil
        let config = ServerConfig(baseURL: rawServerURL, username: username)
        let normalized = config.normalizedBaseURL
        guard URL(string: normalized) != nil else {
            errorMessage = "请输入有效的服务器地址，例如 http://192.168.1.10:1970"
            return false
        }

        do {
            _ = try await APIClient.shared.login(baseURL: normalized, username: username, password: password)
            let user = try await APIClient.shared.fetchCurrentUser()
            UserDefaults.standard.set(normalized, forKey: serverURLKey)
            lastUsername = user.username
            serverURL = normalized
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
    func loginWithPairCode(rawServerURL: String, pairCode: String) async -> Bool {
        errorMessage = nil
        let config = ServerConfig(baseURL: rawServerURL, username: "")
        let normalized = config.normalizedBaseURL
        guard URL(string: normalized) != nil else {
            errorMessage = "请输入有效的服务器地址"
            return false
        }
        let cleanedCode = pairCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedCode.isEmpty else {
            errorMessage = "请输入网页端显示的配对码"
            return false
        }

        do {
            _ = try await APIClient.shared.pairWithCode(baseURL: normalized, code: cleanedCode)
            let user = try await APIClient.shared.fetchCurrentUser()
            UserDefaults.standard.set(normalized, forKey: serverURLKey)
            lastUsername = user.username
            serverURL = normalized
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
