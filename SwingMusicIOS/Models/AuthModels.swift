import Foundation

/// 服务器连接配置（持久化于 UserDefaults / Keychain）
struct ServerConfig: Codable, Equatable {
    var baseURL: String
    var username: String

    /// 规范化后的基础 URL（自动补全协议并去除末尾斜杠）
    var normalizedBaseURL: String {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "http://" + trimmed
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

/// GET /auth/users 返回的用户列表（可选用于在登录页快速选账号）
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
