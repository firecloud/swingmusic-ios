import SwiftUI

/// 设置与缓存管理页
struct SettingsView: View {
    @EnvironmentObject var session: SessionStore
    @ObservedObject private var cache = AudioCacheManager.shared

    @State private var showLogoutConfirm: Bool = false

    private let cacheLimitsMB = [512, 1024, 2048, 5120]

    var body: some View {
        Form {
            Section(header: Text("服务器与账号")) {
                HStack {
                    Text("服务器地址")
                    Spacer()
                    Text(session.serverURL.isEmpty ? "离线模式" : session.serverURL)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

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

            Section(
                header: Text("播放与缓存策略"),
                footer: Text("开启边听边存后，在线播放的歌曲（含 OGG / Opus / FLAC）会自动缓存到本地，二次播放零流量且断网可听。")
            ) {
                Toggle("边听边存（自动缓存播放过的歌曲）", isOn: $cache.cacheWhileStreaming)
                Toggle("后台预缓存队列下一首", isOn: $cache.preloadNextTrack)

                Picker("边听边存容量上限", selection: $cache.maxStreamCacheMB) {
                    ForEach(cacheLimitsMB, id: \.self) { mb in
                        Text(mb >= 1024 ? "\(mb / 1024) GB" : "\(mb) MB").tag(mb)
                    }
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
                    Text("iOS 15.0+ (TrollStore 适配)")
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
        .confirmationDialog("确定退出当前登录状态吗？（已下载的离线歌曲会保留）", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                session.logout()
            }
            Button("取消", role: .cancel) {}
        }
    }
}
