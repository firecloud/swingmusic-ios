# SwingMusic iOS 15 客户端 — 项目接力与开发规范手册（HANDOFF）

> 本文档供新环境中的 **Antigravity** 快速接手本项目。请先通读本文件与 [Windsurf.md](Windsurf.md) 的迭代记录，再开始修改代码或发版。

---

## 1. 项目概览与当前状态

- **项目定位**：面向自托管 **Swing Music v3.0.0** 服务端的原生 **Swift + SwiftUI** 客户端。
- **目标平台**：最低 **iOS 15.0**，适配 **TrollStore（巨魔）** 免签名 / ad-hoc 伪签名永久安装。
- **当前最新版本**：`v1.4.0`（`CURRENT_PROJECT_VERSION: 7`），所有历史版本 `v1.0.0` ~ `v1.4.0` 均已通过 GitHub Actions 编译并发布 Release。
- **GitHub 仓库**：`https://github.com/firecloud/swingmusic-ios`（默认分支 `main`）。
- **开发环境特点**：本地为 **Windows（无 Mac）**，通过 **XcodeGen (`project.yml`) + GitHub Actions** 云端编译打包 `.ipa`，下载 Artifact 后通过 GitHub Releases API 发布。

---

## 2. 不可违背的红线与避坑清单（极重要！）

### 2.1 iOS 15.0 编译兼容性红线
当前 Runner 使用 Xcode 16.4（iOS 18 SDK）交叉编译 `IPHONEOS_DEPLOYMENT_TARGET = 15.0`。**严禁**使用以下 iOS 16+ 专属 API，否则编译必挂：
- 禁用 `NavigationStack` / `NavigationPath` / `.navigationDestination` → 统一使用 `NavigationView`（带 `.navigationViewStyle(.stack)`）与 `NavigationLink`。
- 禁用 `PhotosPicker` → 已封装 iOS 15 兼容的 `PhotoPickerSheet`（基于 `PHPickerViewController`）。
- 禁用 `View.bold()`、`View.fontWeight()` → 只能用 `Font.bold()`（如 `.font(.subheadline.bold())`）或 `Text(...).bold()`，切勿对 `Label` / `HStack` 等 `View` 调 `.bold()`。
- 禁用 `.scrollContentBackground`、`.presentationDetents`、`LabeledContent`、`ShareLink`、`TextField` in `.alert`（弹窗输入框一律使用 `.sheet`）。
- 禁用自定义 `struct AnyShape: Shape`（与 iOS 16+ SwiftUI 内置 `AnyShape` 冲突，已改名为 `ClippedArtworkShape`）。
- 禁用扩展 `NSLock.withLock`（与 iOS 16+ Foundation `NSLocking.withLock` 冲突，已改名为 `synchronized`）。

### 2.2 GitHub Actions 打包红线（`.github/workflows/build-ipa.yml`）
- **Runner 必须使用 `macos-15-intel`**：`macos-15` / `macos-26` 等 arm64 池经常容量紧张排队超时失败；`macos-15-intel` 秒分配且同样交叉编译出标准 iOS `arm64` `.ipa`。
- **禁止使用 `brew install`**：Intel Sequoia 在 Homebrew 属于 Tier 3，会从源码编译 `xcodegen`/`openssl@3` 耗时 10 分钟且退出码为 1。当前已改用：
  - 直接下载官方预编译 `XcodeGen 2.49.1`（`xcodegen.zip`，2 秒装完）；
  - 直接使用 macOS 原生 `codesign --force --sign - --timestamp=none` 伪签所有内嵌 `Frameworks/*.framework` 及主 `.app`（附带 `SwingMusicIOS/Resources/Entitlements.plist`）。
- **必须保留 `OTHER_CPLUSPLUSFLAGS='$(inherited) -fexperimental-library'`**：`SFBAudioEngine 0.15.0` 使用了 C++20 `std::jthread` / `std::stop_token`，Xcode 16.4 默认不开启，去掉此参数必报 4 个 C++ 编译错误。
- **Windows 本地 `git push` 遇到 OpenSSL 443 报错**：执行 `git config http.sslBackend schannel` 即可稳定推送。
- **仅改文档不需要打包时**：commit message 中包含 `[skip ci]` 可跳过 GitHub Actions 避免浪费编译时间。

### 2.3 Swing Music v3.0.0 服务端 API 关键实测差异
全部接口均已对照 `swingmx/swingmusic` `v3.0.0` 源码核实，切勿凭旧版 v1/v2 经验乱改：
- **音频流地址**：`GET /file/<trackhash>/legacy?filepath=<urlEncodedFilepath>`（v3.0.0 源码中 `/file/<trackhash>` 已被注释，仅 `/legacy` 可用，且支持 `Range` 与 JWT Bearer）。
- **免鉴权快速探测**：`GET /onboarding-data`（用于 `EndpointRouter` 1.2 秒检测局域网 IP 是否可达）。
- **认证与续期**：`POST /auth/login`、`GET /auth/pair?code=<code>`（网页端 Pair device 6 位配对码）、`POST /auth/refresh`（Header 传 `Authorization: Bearer <refreshToken>`）。
- **文件夹完整加载**：`POST /folder` 传 `limit: -1` 可返回完整目录避免大目录截断；递归拿目录所有曲目用 `GET /folder/tracks/all?path=...`。
- **歌单更新与封面**：`PUT /playlists/<id>/update` 为 `multipart/form-data`，包含 `name`、`settings` JSON 字符串及 `image` 文件字段（不换图时必须发空文件名 `image` 字段满足 `flask-openapi3` 校验）；恢复默认拼图封面用 `DELETE /playlists/<id>/remove-img`；批量加歌用 `POST /playlists/<id>/add`（`itemtype: "tracks"`，`itemhash` 传逗号拼接的 trackhashes）。
- **歌词插件搜索**：`POST /plugins/lyrics/search` 返回的 JSON **不含 `synced` 字段**，直接将同步歌词数组放在 `lyrics` 字段中（`LyricsResponse.init(from:)` 已兼容）。
- **听歌统计与相似推荐**：`/logger/stats`（字段为 `cssclass/text/value/image`）、`/logger/top-tracks`、`/logger/top-artists`、`/logger/top-albums`、`/artist/<hash>/similar`、`/album/similar?artisthash=...`。

---

## 3. 核心架构与性能守则

```
SwingMusicIOS/
├── App/
│   ├── SwingMusicIOSApp.swift          # 入口、全局 ThemeManager 主题挂载、前台自动复测内外网
│   └── ContentView.swift               # 登录态路由、5-Tab 主框架、悬浮 MiniPlayerBar、FullPlayerView
├── Models/
│   ├── AuthModels.swift                # ServerConfig（双地址）、ConnectionRouteMode、SwingUser
│   ├── MusicModels.swift               # Track/Album/Artist/Folder/Playlist/Lyrics/Stats（解码时自动修复乱码）
│   └── OfflineModels.swift             # OfflineTrackRecord、DownloadTaskState、CacheStats
├── Networking/
│   ├── KeychainHelper.swift            # Keychain 安全存储 JWT Token
│   ├── EndpointRouter.swift            # NWPathMonitor 内外网自动切换（Wi-Fi 1.2s 探内网 / 蜂窝直连公网 / Failover）
│   ├── APIClient.swift                 # REST 客户端（JWT 自动续期 + 故障转移重试）
│   ├── ImageLoader.swift               # 内存同步快路径 + 后台磁盘读与 preparingForDisplay() + 去 Host 缓存键
│   └── TextEncodingFixer.swift         # MP3 标签与歌词乱码还原（UTF-8 / GB18030 / CP1252 / Big5 + 不可逆回退文件名）
├── Audio/
│   ├── AudioCacheManager.swift         # 永久离线 + 边听边存（LRU + 仅 Wi-Fi 策略 + 下载队列管理 + 线程安全内存索引）
│   ├── CachingResourceLoader.swift     # AVPlayer 流式 URLSessionDataDelegate 代理（逐块喂数据、同步安全 cancelAll）
│   ├── SFBAudioEngineAdapter.swift     # SFBAudioEngine 0.15.0 封装（OGG/Opus/APE/WV + AVAudioUnitTimePitch 倍速 + 代际号）
│   └── PlaybackManager.swift           # 双引擎统一调度 + 独立 PlaybackProgressStore + 断点续播 + 睡眠定时 + 锁屏控制
├── ViewModels/
│   ├── SessionStore.swift              # 双地址持久化、登录/配对、旧版单地址自动迁移
│   ├── ThemeManager.swift              # 外观深浅色 + 6 款主题强调色持久化
│   ├── LibraryViewModel.swift          # 首页、专辑/艺人分页、收藏、防抖搜索
│   ├── FolderBrowserViewModel.swift    # 单层目录加载 + FolderMemoryCache + 持久化排序
│   └── PlaylistViewModel.swift         # 歌单增删改查
└── Views/                              # 全套 iOS 15 兼容 SwiftUI 界面
```

### 架构设计底线（后续修改请务必维持）
1. **防列表掉帧底线**：高频 4Hz 播放进度（`currentTime` / `duration` / `bufferingProgress` / `currentLyricIndex`）已剥离到独立的 `PlaybackProgressStore.shared`，**严禁**重新放回 `PlaybackManager` 触发全 App 列表重绘；`TrackRowView` 严禁同步做磁盘 `fileExists` 或把 `Menu` 嵌套进外层 `Button`。
2. **防切歌闪退底线**：复用单个 `AVPlayer` 实例（`replaceCurrentItem`）；切歌前必须按序解绑旧 Item 观察者 → `replaceCurrentItem(with: nil)` → `asset.cancelLoading()` → `resourceLoaderDelegate.cancelAll()`；`SFBAudioEngineAdapter` 保持懒加载并用加锁 `generation` 隔离后台事件线程回调。
3. **内外网共享底线**：封面缓存键剥离 Host 仅取 `path + query`；乱码修复绝不修改任何 `hash` 与 `filepath`。

---

## 4. 每次发版的标准流程

1. 修改代码并在 `Windsurf.md` 追加本次中文变更记录。
2. 递增 `project.yml` 中的 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION`，同步更新 `SettingsView.swift` 底部版本号显示。
3. `git add . && git commit -m "..." && git push origin main` 触发 GitHub Actions (`Build iOS 15 TrollStore IPA`)。
4. 等待 `macos-15-intel` 编译绿勾（常规 5~7 分钟），下载 Artifact 解压 `.ipa` 至 `dist/`，并调用 GitHub Releases API 创建对应 Tag Release 上传 `.ipa` 附件，将直链交付用户使用 TrollStore 覆盖安装。

---

## 5. 可继续拓展的候选方向（此前用户尚未勾选但有潜力的功能）

- 蓝牙 / 车载中控屏实时滚动歌词（动态更新 `MPNowPlayingInfoCenter`）
- 10 段专业均衡器（基于 `SFBAudioEngine` 的 `AVAudioUnitEQ` 节点）
- 桌面小组件（WidgetKit Extension + App Groups）
- 歌单内歌曲拖拽排序、歌词时间戳手动微调偏移（±0.5s）
