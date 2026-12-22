import Foundation
import Network

/// 内外网智能线路路由器
/// 原理（零权限、无需定位/Wi-Fi 特殊权限，100% 适配 iOS 15）：
/// 1. 监听系统 NWPathMonitor（Wi-Fi / 蜂窝网络切换）
/// 2. 蜂窝网络下：直接切换至公网域名（毫秒级，不探测内网）
/// 3. Wi-Fi 网络下：向局域网 IP 发起极轻量的免认证探测（GET /onboarding-data，超时 1.2s），
///    可达则切局域网直连，不可达（例如公司/咖啡店 Wi-Fi）自动切公网域名
/// 4. 支持请求失败时的即时故障转移（Failover），避免刚走出家门 Wi-Fi 未彻底断开时卡死
@MainActor
final class EndpointRouter: ObservableObject {
    static let shared = EndpointRouter()

    @Published private(set) var activeEndpoint: ActiveEndpointKind = .none
    @Published private(set) var isOnWiFi: Bool = false
    @Published private(set) var isOnCellular: Bool = false
    @Published private(set) var isNetworkAvailable: Bool = true
    @Published private(set) var isProbing: Bool = false

    private(set) var localURL: String = ""
    private(set) var remoteURL: String = ""
    private(set) var routeMode: ConnectionRouteMode = .auto

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.swingmusic.network.monitor")
    private let probeSession: URLSession
    private var lastPathSignature: String = ""

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.2
        config.timeoutIntervalForResource = 1.5
        config.waitsForConnectivity = false
        self.probeSession = URLSession(configuration: config)

        startMonitoring()
    }

    var networkSummary: String {
        if !isNetworkAvailable { return "无网络连接" }
        if isOnWiFi { return "Wi-Fi" }
        if isOnCellular { return "蜂窝移动网络" }
        return "有线/其他网络"
    }

    /// 配置局域网与公网地址，并立即解析最优线路
    func configure(localURL: String, remoteURL: String, routeMode: ConnectionRouteMode) async -> ActiveEndpointKind {
        self.localURL = ServerConfig.normalizeURL(localURL, defaultScheme: "http")
        self.remoteURL = ServerConfig.normalizeURL(remoteURL, defaultScheme: "https")
        self.routeMode = routeMode
        return await resolveBestEndpoint()
    }

    /// 根据当前网络类型与探测结果，决定并应用最优连接地址
    @discardableResult
    func resolveBestEndpoint() async -> ActiveEndpointKind {
        let local = localURL
        let remote = remoteURL

        // 1. 若用户手动锁定某条线路
        switch routeMode {
        case .localOnly:
            let target: ActiveEndpointKind = local.isEmpty ? (remote.isEmpty ? .none : .remote(url: remote)) : .local(url: local)
            applyEndpoint(target)
            return target
        case .remoteOnly:
            let target: ActiveEndpointKind = remote.isEmpty ? (local.isEmpty ? .none : .local(url: local)) : .remote(url: remote)
            applyEndpoint(target)
            return target
        case .auto:
            break
        }

        // 2. 仅配置了其中一个地址时直接使用
        if local.isEmpty && remote.isEmpty {
            applyEndpoint(.none)
            return .none
        }
        if local.isEmpty {
            let target = ActiveEndpointKind.remote(url: remote)
            applyEndpoint(target)
            return target
        }
        if remote.isEmpty {
            let target = ActiveEndpointKind.local(url: local)
            applyEndpoint(target)
            return target
        }

        // 3. 两个地址都配置了：蜂窝网络下直接走公网域名，不浪费时间等内网超时
        if isOnCellular && !isOnWiFi {
            let target = ActiveEndpointKind.remote(url: remote)
            applyEndpoint(target)
            return target
        }

        // 4. Wi-Fi 或未知网络下：先快速探测局域网 IP（1.2 秒超时）
        isProbing = true
        defer { isProbing = false }

        if await probeReachability(baseURL: local) {
            let target = ActiveEndpointKind.local(url: local)
            applyEndpoint(target)
            return target
        } else {
            let target = ActiveEndpointKind.remote(url: remote)
            applyEndpoint(target)
            return target
        }
    }

    /// 当普通 API 请求遇到网络错误时，尝试切换到另一条备用线路（故障转移）
    func failoverIfPossible() async -> Bool {
        guard routeMode == .auto else { return false }
        guard !localURL.isEmpty, !remoteURL.isEmpty else { return false }

        let fallback: ActiveEndpointKind
        switch activeEndpoint {
        case .local:
            fallback = .remote(url: remoteURL)
        case .remote:
            fallback = .local(url: localURL)
        case .none:
            let resolved = await resolveBestEndpoint()
            return resolved != .none
        }

        if await probeReachability(baseURL: fallback.url) {
            applyEndpoint(fallback)
            return true
        }
        return false
    }

    /// 极轻量探测接口：Swing Music v3 的 GET /onboarding-data 免认证且响应极小
    func probeReachability(baseURL: String) async -> Bool {
        guard let url = URL(string: "\(baseURL)/onboarding-data") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 1.2

        do {
            let (_, response) = try await probeSession.data(for: request)
            if let http = response as? HTTPURLResponse {
                // 只要服务器给出了正常 HTTP 状态码即说明该线路直通 Swing Music
                return (200...499).contains(http.statusCode)
            }
            return false
        } catch {
            return false
        }
    }

    private func applyEndpoint(_ endpoint: ActiveEndpointKind) {
        activeEndpoint = endpoint
        if !endpoint.url.isEmpty {
            APIClient.shared.updateBaseURL(endpoint.url)
        }
    }

    private func startMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi)
            let cellular = path.usesInterfaceType(.cellular)
            let satisfied = (path.status == .satisfied)
            let signature = "\(satisfied)-\(wifi)-\(cellular)-\(path.availableInterfaces.map(\.name).joined(separator: ","))"

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isOnWiFi = wifi
                self.isOnCellular = cellular
                self.isNetworkAvailable = satisfied

                // 避免相同网络状态重复触发探测
                guard signature != self.lastPathSignature else { return }
                self.lastPathSignature = signature

                guard satisfied, (!self.localURL.isEmpty || !self.remoteURL.isEmpty) else { return }
                await self.resolveBestEndpoint()
            }
        }
        monitor.start(queue: monitorQueue)
    }
}
