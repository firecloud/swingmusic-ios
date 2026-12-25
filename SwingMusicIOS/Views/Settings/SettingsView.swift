import SwiftUI

/// 设置、内外网线路切换与缓存管理页
struct SettingsView: View {
    @EnvironmentObject var session: SessionStore
    @ObservedObject private var router = EndpointRouter.shared
    @ObservedObject private var cache = AudioCacheManager.shared
    @ObservedObject private var theme = ThemeManager.shared

    @State private var showLogoutConfirm: Bool = false
    @State private var showEditEndpointsSheet: Bool = false
    @State private var tagFixMode: TagEncodingPreference = TextEncodingFixer.shared.preference

    private let cacheLimitsMB = [512, 1024, 2048, 5120]

    var body: some View {
        Form {
            // MARK: - 内外网自动切换状态与配置
            Section(
                header: Text("内外网自动切换"),
                footer: Text("自动模式下：连接 Wi-Fi 时优先探测局域网 IP（1.2 秒快速检测），在家直接内网满速直连；在公司 Wi-Fi 或移动网络下自动无缝切至公网域名，且共享同一份登录态与封面缓存。")
            ) {
                HStack {
                    Text("当前生效线路")
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(endpointDotColor)
                            .frame(width: 8, height: 8)
                        Text(router.activeEndpoint.badgeText)
                            .font(.subheadline.bold())
                            .foregroundColor(endpointDotColor)
                    }
                }

                if !router.activeEndpoint.url.isEmpty {
                    HStack {
                        Text("当前连接地址")
                        Spacer()
                        Text(router.activeEndpoint.url)
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                HStack {
                    Text("设备网络环境")
                    Spacer()
                    Text(router.networkSummary)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                HStack {
                    Label("局域网 IP", systemImage: "wifi")
                    Spacer()
                    Text(session.localServerURL.isEmpty ? "未设置" : session.localServerURL)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                HStack {
                    Label("公网域名", systemImage: "globe")
                    Spacer()
                    Text(session.remoteServerURL.isEmpty ? "未设置" : session.remoteServerURL)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Picker("线路切换策略", selection: Binding(
                    get: { session.routeMode },
                    set: { newMode in
                        Task {
                            await session.updateEndpoints(
                                rawLocalURL: session.localServerURL,
                                rawRemoteURL: session.remoteServerURL,
                                mode: newMode
                            )
                        }
                    }
                )) {
                    ForEach(ConnectionRouteMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Button {
                    showEditEndpointsSheet = true
                } label: {
                    Label("编辑局域网 / 公网地址", systemImage: "pencil")
                }

                Button {
                    Task {
                        _ = await router.resolveBestEndpoint()
                    }
                } label: {
                    HStack {
                        Label("立即重新探测最优线路", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if router.isProbing {
                            ProgressView()
                        }
                    }
                }
                .disabled(router.isProbing)
            }

            // MARK: - 账号
            Section(header: Text("账号信息")) {
                HStack {
                    Text("当前用户")
                    Spacer()
                    Text(session.currentUser?.username ?? "离线")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Button(role: .destructive) {
                    showLogoutConfirm = true
                } label: {
                    Text(session.isOfflineOnlyMode ? "前往登录服务器" : "退出登录")
                }
            }

            // MARK: - 外观与主题配色
            Section(header: Text("外观与主题")) {
                Picker("深浅色外观", selection: $theme.appearance) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("主题强调色")
                        .font(.subheadline)
                    HStack(spacing: 12) {
                        ForEach(AppAccentTheme.allCases) { item in
                            Button {
                                theme.accentTheme = item
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(item.color)
                                        .frame(width: 30, height: 30)
                                    if theme.accentTheme == item {
                                        Circle()
                                            .stroke(Color.primary, lineWidth: 2.5)
                                            .frame(width: 36, height: 36)
                                        Image(systemName: "checkmark")
                                            .font(.caption2.bold())
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("当前配色：\(theme.accentTheme.displayName)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 4)
            }

            // MARK: - 播放与缓存策略
            Section(
                header: Text("播放与缓存策略"),
                footer: Text("开启“仅 Wi-Fi 自动缓存”后，出门用 4G/5G 公网听无损 FLAC 不会自动后台预缓存整首文件，有效保护移动流量；已离线或已缓存歌曲仍可直接本地播放。")
            ) {
                Toggle("边听边存（自动缓存播放过的歌曲）", isOn: $cache.cacheWhileStreaming)
                Toggle("后台预缓存队列下一首", isOn: $cache.preloadNextTrack)
                Toggle("仅在 Wi-Fi 下自动缓存与预缓存", isOn: $cache.cacheOnWiFiOnly)

                Picker("边听边存容量上限", selection: $cache.maxStreamCacheMB) {
                    ForEach(cacheLimitsMB, id: \.self) { mb in
                        Text(mb >= 1024 ? "\(mb / 1024) GB" : "\(mb) MB").tag(mb)
                    }
                }
            }

            // MARK: - MP3 标签乱码自动修复
            Section(
                header: Text("MP3 标签乱码修复"),
                footer: Text("自动识别并还原老 MP3 文件中因 GBK / GB18030 / Big5 / UTF-8 误解码造成的歌名、歌手、专辑与歌词乱码；对已被破坏成 ??? 的标题自动回退显示文件名。切换后下拉刷新列表即可生效。")
            ) {
                Picker("乱码修复策略", selection: $tagFixMode) {
                    ForEach(TagEncodingPreference.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .onChange(of: tagFixMode) { newMode in
                    TextEncodingFixer.shared.preference = newMode
                    FolderMemoryCache.shared.invalidateAll()
                }
            }

            Section(header: Text("本地空间占用")) {
                HStack {
                    Text("边听边存缓存")
                    Spacer()
                    Text("\(cache.cacheStats.streamCacheCount) 首 · \(CacheStats.formatBytes(cache.cacheStats.streamCacheBytes))")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                HStack {
                    Text("离线下载歌曲")
                    Spacer()
                    Text("\(cache.cacheStats.offlineCount) 首 · \(CacheStats.formatBytes(cache.cacheStats.offlineBytes))")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Button("清理边听边存缓存") {
                    cache.clearStreamCache()
                }

                Button("清理封面图片缓存") {
                    ImageCacheManager.shared.clearCache()
                }
            }

            Section(header: Text("音频引擎与兼容性")) {
                HStack {
                    Text("原生流式引擎")
                    Spacer()
                    Text("AVPlayer (MP3/AAC/M4A/ALAC/WAV/FLAC)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("全格式扩展解码")
                    Spacer()
                    Text("SFBAudioEngine (OGG/Opus/APE/WV/FLAC)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("目标系统")
                    Spacer()
                    Text("iOS 15.0+ (TrollStore 适配 · v1.4.0)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            cache.refreshStats()
        }
        .sheet(isPresented: $showEditEndpointsSheet) {
            EditEndpointsSheet()
                .environmentObject(session)
        }
        .confirmationDialog("确定退出当前登录状态吗？（已下载的离线歌曲会保留）", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                session.logout()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var endpointDotColor: Color {
        switch router.activeEndpoint {
        case .local: return .green
        case .remote: return .blue
        case .none: return .secondary
        }
    }
}

/// 编辑局域网 IP 与公网域名弹窗（100% 兼容 iOS 15）
private struct EditEndpointsSheet: View {
    @EnvironmentObject var session: SessionStore
    @Environment(\.presentationMode) private var presentationMode

    @State private var localURL: String = ""
    @State private var remoteURL: String = ""
    @State private var mode: ConnectionRouteMode = .auto
    @State private var isSaving: Bool = false

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("局域网地址（家里 Wi-Fi 优先）"),
                    footer: Text("例如 http://192.168.1.10:1970（未写协议默认补 http://）")
                ) {
                    TextField("http://192.168.x.x:1970", text: $localURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                }

                Section(
                    header: Text("公网域名（外出自动切换）"),
                    footer: Text("例如 https://music.example.com（未写协议默认补 https://）")
                ) {
                    TextField("https://music.example.com", text: $remoteURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                }

                Section(header: Text("切换策略")) {
                    Picker("切换策略", selection: $mode) {
                        ForEach(ConnectionRouteMode.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
            .navigationTitle("配置内外网地址")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            isSaving = true
                            await session.updateEndpoints(
                                rawLocalURL: localURL,
                                rawRemoteURL: remoteURL,
                                mode: mode
                            )
                            isSaving = false
                            presentationMode.wrappedValue.dismiss()
                        }
                    }
                    .disabled((localURL.trimmingCharacters(in: .whitespaces).isEmpty && remoteURL.trimmingCharacters(in: .whitespaces).isEmpty) || isSaving)
                }
            }
            .onAppear {
                localURL = session.localServerURL
                remoteURL = session.remoteServerURL
                mode = session.routeMode
            }
        }
    }
}
