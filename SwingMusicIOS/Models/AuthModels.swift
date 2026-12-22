import Foundation

/// 服务器线路切换模式
enum ConnectionRouteMode: String, Codable, CaseIterable, Identifiable {
    case auto = "auto"
    case localOnly = "localOnly"
    case remoteOnly = "remoteOnly"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动切换（推荐）"
        case .localOnly: return "仅使用局域网"
        case .remoteOnly: return "仅使用公网域名"
        }
    }
}

/// 当前正在生效的连接线路
enum ActiveEndpointKind: Equatable {
    case local(url: String)
    case remote(url: String)
    case none

    var url: String {
        switch self {
        case .local(let u), .remote(let u): return u
        case .none: return ""
        }
    }

    var badgeText: String {
        switch self {
        case .local: return "局域网直连"
        case .remote: return "公网域名"
        case .none: return "未连接"
        }
    }

    var isLocal: Bool {
        if case .local = self { return true }
        return false
    }
}

/// 服务器连接配置（同时支持局域网 IP 与外网域名，共用同一套登录令牌）
struct ServerConfig: Codable, Equatable {
    var localURL: String
    var remoteURL: String
    var routeMode: ConnectionRouteMode
    var username: String

    init(
        localURL: String = "",
        remoteURL: String = "",
        routeMode: ConnectionRouteMode = .auto,
        username: String = ""
    ) {
        self.localURL = localURL
        self.remoteURL = remoteURL
        self.routeMode = routeMode
        self.username = username
    }

    var normalizedLocalURL: String {
        Self.normalizeURL(localURL, defaultScheme: "http")
    }

    var normalizedRemoteURL: String {
        Self.normalizeURL(remoteURL, defaultScheme: "https")
    }

    var hasAnyURL: Bool {
        !normalizedLocalURL.isEmpty || !normalizedRemoteURL.isEmpty
    }

    /// 规范化基础 URL（自动补全协议并去除末尾斜杠）
    static func normalizeURL(_ raw: String, defaultScheme: String = "http") -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "\(defaultScheme)://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}

/// POST /auth/login 请求体
struct LoginRequest: Encodable {
    let username: String
    let password: String
}

/// 登录 / 配对 / 刷新 Token 响应（对齐 Swing Music v3.0.0 auth.py）
struct AuthTokenResponse: Decodable {
    let msg: String?
    let accesstoken: String
    let refreshtoken: String
    let maxage: Int?
}

/// GET /auth/user 返回的当前用户信息
struct SwingUser: Codable, Identifiable, Equatable {
    let id: Int
    let username: String
    let email: String?
    let roles: [String]

    enum CodingKeys: String, CodingKey {
        case id, username, email, roles
    }

    init(id: Int, username: String, email: String? = nil, roles: [String] = []) {
        self.id = id
        self.username = username
        self.email = email
        self.roles = roles
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        email = try container.decodeIfPresent(String.self, forKey: .email)
        roles = try container.decodeIfPresent([String].self, forKey: .roles) ?? []
    }
}

/// GET /auth/users 返回的用户列表
struct UsersListResponse: Decodable {
    let users: [SwingUser]

    enum CodingKeys: String, CodingKey {
        case users
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        users = try container.decodeIfPresent([SwingUser].self, forKey: .users) ?? []
    }
}
