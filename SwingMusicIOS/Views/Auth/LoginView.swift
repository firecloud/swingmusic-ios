import SwiftUI

/// Swing Music v3.0.0 登录界面
/// 支持：1. 同时配置局域网 IP + 外网域名自动切换 2. 账号密码或 Pair Device 配对码登录 3. 离线模式直入
struct LoginView: View {
    @EnvironmentObject var session: SessionStore
    @ObservedObject private var cache = AudioCacheManager.shared

    enum LoginMode: Int {
        case credentials = 0
        case pairCode = 1
    }

    @State private var mode: LoginMode = .credentials
    @State private var localServerURL: String = ""
    @State private var remoteServerURL: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var pairCode: String = ""
    @State private var isLoading: Bool = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 10) {
                        Image(systemName: "music.quarternote.3")
                            .font(.system(size: 52))
                            .foregroundColor(.accentColor)
                            .padding(.top, 20)

                        Text("Swing Music")
                            .font(.largeTitle)
                            .bold()

                        Text("iOS 15 原生客户端 · 内外网自动无缝切换")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }

                    Picker("登录方式", selection: $mode) {
                        Text("账号密码").tag(LoginMode.credentials)
                        Text("配对码登录").tag(LoginMode.pairCode)
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("局域网地址（在家 Wi-Fi 优先直连）", systemImage: "wifi")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("选填")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            TextField("例如 http://192.168.1.10:1970", text: $localServerURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                                .padding(12)
                                .background(Color(UIColor.secondarySystemBackground))
                                .cornerRadius(10)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("公网域名（外出自动切换）", systemImage: "globe")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("选填")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            TextField("例如 https://music.example.com", text: $remoteServerURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                                .padding(12)
                                .background(Color(UIColor.secondarySystemBackground))
                                .cornerRadius(10)
                        }

                        Text("提示：两个地址填同一个服务器，在家连 Wi-Fi 自动走局域网 IP，外出自动切域名，无需重新登录（至少填一项，也可登录后在设置里补填）。")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if mode == .credentials {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("用户名")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                TextField("输入用户名", text: $username)
                                    .textInputAutocapitalization(.never)
                                    .disableAutocorrection(true)
                                    .padding(12)
                                    .background(Color(UIColor.secondarySystemBackground))
                                    .cornerRadius(10)
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("密码")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                SecureField("输入密码", text: $password)
                                    .padding(12)
                                    .background(Color(UIColor.secondarySystemBackground))
                                    .cornerRadius(10)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("6 位配对码（在网页端 设置 → Pair device 获取）")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                TextField("输入配对码", text: $pairCode)
                                    .textInputAutocapitalization(.never)
                                    .disableAutocorrection(true)
                                    .padding(12)
                                    .background(Color(UIColor.secondarySystemBackground))
                                    .cornerRadius(10)
                            }
                        }
                    }

                    if let error = session.errorMessage, !error.isEmpty {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            if isLoading {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                    .padding(.trailing, 6)
                            }
                            Text(mode == .credentials ? "连接并登录" : "使用配对码登录")
                                .bold()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(canSubmit ? Color.accentColor : Color.gray.opacity(0.4))
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    .disabled(!canSubmit || isLoading)

                    if !cache.offlineRecords.isEmpty {
                        Button {
                            session.enterOfflineMode()
                        } label: {
                            Label("进入离线模式（已有 \(cache.offlineRecords.count) 首离线歌曲）", systemImage: "arrow.down.circle")
                                .font(.subheadline)
                                .foregroundColor(.accentColor)
                        }
                        .padding(.top, 4)
                    }

                    Spacer(minLength: 20)
                }
                .padding(.horizontal, 24)
            }
            .navigationBarHidden(true)
            .onAppear {
                if localServerURL.isEmpty {
                    localServerURL = session.localServerURL
                }
                if remoteServerURL.isEmpty {
                    remoteServerURL = session.remoteServerURL
                }
                if username.isEmpty {
                    username = session.lastUsername
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var canSubmit: Bool {
        let hasLocal = !localServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasRemote = !remoteServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasServer = hasLocal || hasRemote
        if mode == .credentials {
            return hasServer && !username.isEmpty && !password.isEmpty
        } else {
            return hasServer && !pairCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func submit() async {
        isLoading = true
        defer { isLoading = false }
        if mode == .credentials {
            _ = await session.login(
                rawLocalURL: localServerURL,
                rawRemoteURL: remoteServerURL,
                username: username,
                password: password
            )
        } else {
            _ = await session.loginWithPairCode(
                rawLocalURL: localServerURL,
                rawRemoteURL: remoteServerURL,
                pairCode: pairCode
            )
        }
    }
}
