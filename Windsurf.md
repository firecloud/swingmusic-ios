# Windsurf 修改记录

## 2026-12-22 — 初始化 SwingMusic iOS 15 客户端（适配 Swing Music v3.0.0 & TrollStore）

### 新增工程与配置
- 新增 [project.yml](file:///h:/swingmusic/project.yml)：配置 XcodeGen 工程，部署目标 `iOS 15.0`，通过 SwiftPM 引入 `SFBAudioEngine` `0.15.0`（支持 OGG / Opus / FLAC / APE / WavPack 等全格式解码），禁用苹果代码签名以适配无证书编译。
- 新增 [.gitignore](file:///h:/swingmusic/.gitignore)、[Info.plist](file:///h:/swingmusic/SwingMusicIOS/Resources/Info.plist)（后台音频播放、ATS 明文 HTTP 允许、本地网络权限声明）、[Entitlements.plist](file:///h:/swingmusic/SwingMusicIOS/Resources/Entitlements.plist)（TrollStore `ldid` 伪签权限）、AppIcon 与 AccentColor 资源。
- 新增 [.github/workflows/build-ipa.yml](file:///h:/swingmusic/.github/workflows/build-ipa.yml)：配置 `macos-15` Runner 自动执行 `xcodegen generate`、`xcodebuild` 编译、`ldid` 伪签主程序及内嵌 Frameworks，打包输出巨魔 `.ipa` 到 Artifacts 与 Release。

### 新增核心代码模块
- **模型层（对齐 Swing Music v3.0.0）**：
  - `SwingMusicIOS/Models/AuthModels.swift`
  - `SwingMusicIOS/Models/MusicModels.swift`
  - `SwingMusicIOS/Models/OfflineModels.swift`
- **网络与鉴权层**：
  - `SwingMusicIOS/Networking/KeychainHelper.swift`：Keychain 令牌安全存储。
  - `SwingMusicIOS/Networking/APIClient.swift`：完整封装登录、配对码登录、JWT 401 自动刷新、首页 `/nothome/`、文件夹 `/folder`、歌单 `/playlists` 全套增删改查、专辑/艺人/收藏、搜索、歌词 `/lyrics`、播放上报 `/logger/track/log` 与音频流 `/file/<trackhash>/legacy`。
  - `SwingMusicIOS/Networking/ImageLoader.swift`：内存 + 磁盘 + 离线封面异步加载缓存器。
- **双引擎播放与缓存层**：
  - `SwingMusicIOS/Audio/AudioCacheManager.swift`：永久离线下载（含封面/歌词同步）与边听边存缓存（LRU 上限管理、后台预缓存）。
  - `SwingMusicIOS/Audio/CachingResourceLoader.swift`：`AVAssetResourceLoaderDelegate` 流式代理（自动带 JWT 与 Range 请求 + 边听边存）。
  - `SwingMusicIOS/Audio/SFBAudioEngineAdapter.swift`：`SFBAudioEngine` 封装（OGG / Opus / FLAC / APE / WV 等全格式解码播放）。
  - `SwingMusicIOS/Audio/PlaybackManager.swift`：双引擎统一调度、队列管理、后台播放、锁屏控制、同步滚动歌词与播放记录上报。
- **ViewModels 与 SwiftUI 界面层（100% iOS 15 兼容）**：
  - `SessionStore`、`LibraryViewModel`、`FolderBrowserViewModel`、`PlaylistViewModel`
  - `LoginView`、`HomeView`、`FolderBrowserView`、`LibraryView`、`AlbumDetailView`、`ArtistDetailView`、`OfflineView`、`PlaylistsView`、`PlaylistDetailView`、`SearchView`、`MiniPlayerBar`、`FullPlayerView`、`QueueSheetView`、`SettingsView`、`ContentView`、`SwingMusicIOSApp`。
- 新增 [README.md](file:///h:/swingmusic/README.md)：提供 GitHub Actions 打包与 TrollStore 安装说明。

## 2026-12-22 — 修复 Xcode 16.4 编译 SFBAudioEngine 缺失 `std::jthread` 报错
- 修改 [project.yml](file:///h:/swingmusic/project.yml) 与 [.github/workflows/build-ipa.yml](file:///h:/swingmusic/.github/workflows/build-ipa.yml)：添加 `OTHER_CPLUSPLUSFLAGS='$(inherited) -fexperimental-library'` 以在 Xcode 16.4 libc++ 中启用 C++20 `std::jthread` / `std::stop_token`。

## 2026-12-22 — 切换 GitHub Actions Runner 至 `macos-26`
- 修改 [.github/workflows/build-ipa.yml](file:///h:/swingmusic/.github/workflows/build-ipa.yml)：由排队的 `macos-15` 切换为主力空闲池 `macos-26`。

## 2026-12-22 — 修复 NSLock.withLock iOS 15 命名冲突并切换至 `macos-15-intel` 规避 arm64 拥堵
- 修改 [APIClient.swift](file:///h:/swingmusic/SwingMusicIOS/Networking/APIClient.swift)：将自定义扩展 `NSLock.withLock` 重命名为 `synchronized`，避免与 iOS 16+ Foundation `NSLocking.withLock` 产生编译冲突。
- 修改 [.github/workflows/build-ipa.yml](file:///h:/swingmusic/.github/workflows/build-ipa.yml)：GitHub 官方提示 `macOS arm64` 池容量紧张导致排队超时，切换至 `macos-15-intel` 池交叉编译 iOS arm64 IPA。

## 2026-12-22 — 改为直接下载预编译 XcodeGen 避免 Intel Sequoia Homebrew 源码编译失败
- 修改 [.github/workflows/build-ipa.yml](file:///h:/swingmusic/.github/workflows/build-ipa.yml)：从 GitHub Release 直接下载预编译 `xcodegen.zip` (2.49.1)，仅使用 Homebrew 快速安装 `ldid`。

## 2026-12-22 — 移除 Homebrew 依赖，改用 macOS 原生 `codesign --sign -` 伪签巨魔 IPA
- 修改 [.github/workflows/build-ipa.yml](file:///h:/swingmusic/.github/workflows/build-ipa.yml)：去除耗时的 `brew install ldid`，改用系统内置 `codesign --force --sign - --timestamp=none --entitlements` 完成 TrollStore ad-hoc 伪签名，环境准备从 10 分钟缩短至 2 秒。
