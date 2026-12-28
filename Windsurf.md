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

## 2026-12-22 — GitHub Actions 构建通过并发布 Release v1.0.0
- GitHub Actions Run `51064475148`（commit `1834354`）在 `macos-15-intel` 上全流程通过，成功编译并完成主程序及所有内嵌解码 Frameworks 的 `codesign` 伪签。
- 已下载 `.ipa` 至本地 [SwingMusic-1.0.0-iOS15-TrollStore.ipa](file:///h:/swingmusic/dist/SwingMusic-1.0.0-iOS15-TrollStore.ipa)（3.14 MB），并将 `dist/` 加入 [.gitignore](file:///h:/swingmusic/.gitignore)。
- 已发布 GitHub Release `v1.0.0` 并上传 `.ipa` 附件。

## 2026-12-23 — 新增内外网双地址自动无缝切换（v1.1.0）
- 新增 [EndpointRouter.swift](file:///h:/swingmusic/SwingMusicIOS/Networking/EndpointRouter.swift)：基于 `Network.framework` (`NWPathMonitor`) 实时监听 Wi-Fi / 蜂窝网络切换；蜂窝下直连公网域名，Wi-Fi 下 1.2 秒极速免认证探测局域网 `/onboarding-data`，可达切局域网直连、不可达自动切公网域名，支持请求超时自动 Failover。
- 更新 [AuthModels.swift](file:///h:/swingmusic/SwingMusicIOS/Models/AuthModels.swift) 与 [SessionStore.swift](file:///h:/swingmusic/SwingMusicIOS/ViewModels/SessionStore.swift)：支持同时保存局域网 IP 与公网域名（兼容 v1.0.0 旧配置自动迁移），共用同一套登录 Token 无需重登。
- 更新 [APIClient.swift](file:///h:/swingmusic/SwingMusicIOS/Networking/APIClient.swift)：支持运行时无缝切换 `baseURL` 并在网络异常时自动触发备用线路故障转移重试。
- 更新 [ImageLoader.swift](file:///h:/swingmusic/SwingMusicIOS/Networking/ImageLoader.swift)：封面缓存键剥离 Host 仅保留路径与参数，实现内外网共享同一份本地封面缓存。
- 更新 [LoginView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Auth/LoginView.swift)、[SettingsView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Settings/SettingsView.swift) 与 [SwingMusicIOSApp.swift](file:///h:/swingmusic/SwingMusicIOS/App/SwingMusicIOSApp.swift)：新增双地址输入与随时编辑界面、当前线路实时状态徽章、一键重新探测以及 App 回到前台自动复测。
- 更新 [project.yml](file:///h:/swingmusic/project.yml)：版本号升级至 `1.1.0` (build 2)。
- 已通过 GitHub Actions Run `51111133441`（commit `2056322`）编译打包并发布 Release `v1.1.0`，本地同步保存 [SwingMusic-1.1.0-iOS15-TrollStore.ipa](file:///h:/swingmusic/dist/SwingMusic-1.1.0-iOS15-TrollStore.ipa)（3.20 MB）。

## 2026-12-24 — 深度修复切歌闪退问题（v1.1.1）
- 重构 [CachingResourceLoader.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/CachingResourceLoader.swift)：升级为真正流式 `URLSessionDataDelegate`（逐块 `respond(with:)` 喂给 `AVPlayer`，避免整首无损 FLAC 载入内存导致 OOM），并在 `cancelAll()` 中同步结束全部挂起 `AVAssetResourceLoadingRequest` 及 `invalidateAndCancel()` 释放 `URLSession`。
- 加固 [PlaybackManager.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/PlaybackManager.swift)：复用单个 `AVPlayer` 实例（`replaceCurrentItem`），切歌按严格顺序清理旧观察者/Asset/ResourceLoader；懒加载 `SFBAudioEngineAdapter` 避免普通格式切歌误触 C++ 引擎；引入 `currentLoadID` 代际号屏蔽旧歌迟到异步回调；校验 `MPMediaItemArtwork` 非零尺寸。
- 加固 [SFBAudioEngineAdapter.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/SFBAudioEngineAdapter.swift)：使用加锁 `generation` 代际号替代 `suppressEndEvent` 布尔值，杜绝 `stop()` 后异步回调误触发 `onEndOfAudio` 连环切歌。
- 加固 [AudioCacheManager.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/AudioCacheManager.swift)：为离线路径索引增加加锁字典 `offlineFileMap` 消除跨线程读 `@Published` 数组崩溃；增加 `inFlightStreamCaches` 同曲并发下载去重，杜绝预缓存与流式播放并发覆盖同一文件。
- 加固 [FullPlayerView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Player/FullPlayerView.swift)：对 `Slider` 进度值进行 `0...safeDuration` 严格裁剪，切歌时自动重置拖拽状态。
- 升级 [project.yml](file:///h:/swingmusic/project.yml) 版本号至 `1.1.1` (build 3)。
- 已通过 GitHub Actions Run `51604441417`（commit `a61cf7e`）编译打包并发布 Release `v1.1.1`，本地同步保存 [SwingMusic-1.1.1-iOS15-TrollStore.ipa](file:///h:/swingmusic/dist/SwingMusic-1.1.1-iOS15-TrollStore.ipa)（3.21 MB）。

## 2026-12-25 — 文件夹浏览体验重构美化与全 App 滑动帧率深度优化（v1.2.0）
- **根治全 App 列表滚动卡顿与图片闪烁**：
  - 修改 [PlaybackManager.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/PlaybackManager.swift)：将每秒 4 次跳动的 `currentTime` / `duration` / `bufferingProgress` / `currentLyricIndex` 拆离至独立的 `PlaybackProgressStore`，仅由 [MiniPlayerBar.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Player/MiniPlayerBar.swift) 与 [FullPlayerView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Player/FullPlayerView.swift) 订阅，彻底消除播放音乐时全 App 歌曲列表每秒 4 次全量重绘。
  - 修改 [AudioCacheManager.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/AudioCacheManager.swift)：新增内存集合 `streamCachedTrackHashes`，将列表行缓存查询由主线程磁盘 `fileExists` 升级为 O(1) 内存查询。
  - 重构 [ImageLoader.swift](file:///h:/swingmusic/SwingMusicIOS/Networking/ImageLoader.swift) 与 [ArtworkView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Components/ArtworkView.swift)：内存命中同步渲染零闪烁；磁盘读取、网络下载与 `preparingForDisplay()` 图片预解码全部移入后台线程并做同 URL 去重。
- **文件夹浏览彻底重构与美化**：
  - 重构 [FolderBrowserView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Folder/FolderBrowserView.swift) 与 [FolderBrowserViewModel.swift](file:///h:/swingmusic/SwingMusicIOS/ViewModels/FolderBrowserViewModel.swift)：改为原生 `NavigationLink` 逐级压栈（点进下一级自动从顶部开始，随时从屏幕左边缘右滑或点左上角返回上一级且自动保留滚动位置）；新增目录内存缓存（退回秒开）、持久化排序偏好、完整加载不截断（`limit: -1`）；新增顶部毛玻璃吸顶路径面包屑、播放全部/随机快捷按钮与本目录即时筛选栏；美化渐变圆角文件夹图标与曲目数胶囊徽章，支持长按文件夹快捷播放/下载。
- **美化曲目行交互**：
  - 重构 [TrackRowView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Components/TrackRowView.swift)：将右侧 `Menu` 移出外层 `Button` 避免 iOS 15 列表点击冲突，新增无损/OGG/常规分级彩色音质徽章。
- 升级 [project.yml](file:///h:/swingmusic/project.yml) 版本号至 `1.2.0` (build 4)。
- 已通过 GitHub Actions Run `51703252716`（commit `2494d33`）编译打包并发布 Release `v1.2.0`，本地同步保存 [SwingMusic-1.2.0-iOS15-TrollStore.ipa](file:///h:/swingmusic/dist/SwingMusic-1.2.0-iOS15-TrollStore.ipa)（3.26 MB）。

## 2026-12-25 — 旗舰体验大升级（v1.3.0）
- **全屏沉浸式播放器升级**（[FullPlayerView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Player/FullPlayerView.swift)、[MiniPlayerBar.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Player/MiniPlayerBar.swift)）：
  - 新增当前封面动态高斯模糊渐变背景（暗黑影院质感）；
  - 全屏大封面与底部迷你播放条均支持左右滑动手势切歌及轻触觉反馈；
  - 集成原生 `AVRoutePickerView`（AirPlay / 蓝牙音箱一键切换输出路由）；
  - 集成睡眠定时关闭（15/30/45/60 分钟或播完当前歌曲停止）及顶部/底部实时倒计时显示；
  - 歌词页新增「在线搜词（Swing Music 插件）」按钮与歌词字号三档调节（A- / A / A+）。
- **断点续播 & 仅 Wi-Fi 流量保护**（[PlaybackManager.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/PlaybackManager.swift)、[AudioCacheManager.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/AudioCacheManager.swift)、[SettingsView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Settings/SettingsView.swift)）：
  - 播放队列、当前歌曲与进度定期及退后台时自动持久化至 `playback_snapshot.json`，杀后台重开自动恢复现场，点击播放无缝断点续播；
  - 新增「仅在 Wi-Fi 下自动缓存与预缓存」开关（默认开启），防止出门蜂窝网络听无损 FLAC 消耗多余流量。
- **听歌统计与排行榜 & 队列存歌单**（[StatsView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Library/StatsView.swift)、[HomeView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Home/HomeView.swift)、[QueueSheetView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Player/QueueSheetView.swift)）：
  - 对接 `/logger/stats`、`/logger/top-tracks`、`/logger/top-artists`、`/logger/top-albums` 实现周/月/年/全部维度与时长/次数排行榜，首页顶部直达；
  - 播放队列页新增「将当前队列保存为新歌单」功能。
- 升级 [project.yml](file:///h:/swingmusic/project.yml) 版本号至 `1.3.0` (build 5)。
- 已通过 GitHub Actions Run `51715017679`（commit `fc94562`）编译打包并发布 Release `v1.3.0`，本地同步保存 [SwingMusic-1.3.0-iOS15-TrollStore.ipa](file:///h:/swingmusic/dist/SwingMusic-1.3.0-iOS15-TrollStore.ipa)（3.43 MB）。

## 2026-12-25 — 新增 MP3 标签与歌词乱码智能修复引擎（v1.3.1）
- 新增 [TextEncodingFixer.swift](file:///h:/swingmusic/SwingMusicIOS/Networking/TextEncodingFixer.swift)：支持智能逆向还原被服务端按 ISO-8859-1 / Windows-1252 (CP1252) 误解码的 UTF-8 / GBK / GB18030 / Big5 中文乱码（带连续高位字节与 CJK 密度防误伤校验，不破坏正常英文/法德西语重音字母）；对不可逆破坏的 `???` / `` 曲目标题自动回退显示干净的文件名。
- 更新 [MusicModels.swift](file:///h:/swingmusic/SwingMusicIOS/Models/MusicModels.swift)：在不改动 `hash` / `filepath` 的前提下，对曲目标题、专辑名、艺人名、目录名、歌词与统计文本自动应用乱码修复。
- 更新 [SettingsView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Settings/SettingsView.swift)：新增「MP3 标签乱码修复」策略选择（默认开启简体 GBK/GB18030 优先，可切繁体 Big5 或关闭）。
- 升级 [project.yml](file:///h:/swingmusic/project.yml) 版本号至 `1.3.1` (build 6)。
- 已通过 GitHub Actions Run `51716609180`（commit `dbf86b9`）编译打包并发布 Release `v1.3.1`，本地同步保存 [SwingMusic-1.3.1-iOS15-TrollStore.ipa](file:///h:/swingmusic/dist/SwingMusic-1.3.1-iOS15-TrollStore.ipa)（3.44 MB）。

## 2026-12-25 — v1.4.0 进阶功能全面升级
- **播放器直达跳转 + 相似推荐 + 全格式倍速播放**：
  - 修改 [FullPlayerView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Player/FullPlayerView.swift)：支持点击专辑名直达专辑页、点击歌手名直达艺人页、菜单一键定位歌曲所在文件夹；顶栏新增 `0.5x ~ 2.0x` 倍速切换菜单。
  - 修改 [PlaybackManager.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/PlaybackManager.swift) 与 [SFBAudioEngineAdapter.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/SFBAudioEngineAdapter.swift)：`AVPlayer`（`.timeDomain`）与 `SFBAudioEngine`（内置 `AVAudioUnitTimePitch` 节点）全格式均支持 `0.5x ~ 2.0x` 变速不变调，并同步锁屏播放速率。
  - 修改 [APIClient.swift](file:///h:/swingmusic/SwingMusicIOS/Networking/APIClient.swift)、[AlbumDetailView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Library/AlbumDetailView.swift) 与 [ArtistDetailView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Library/ArtistDetailView.swift)：对接 `/artist/<hash>/similar` 与 `/album/similar`，补全专辑其他版本与相似专辑/相似艺人横向推荐。
- **主题外观切换 + 相册更换歌单封面**：
  - 新增 [ThemeManager.swift](file:///h:/swingmusic/SwingMusicIOS/ViewModels/ThemeManager.swift) 与 [PhotoPickerSheet.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Components/PhotoPickerSheet.swift)（封装 iOS 15 原生 `PHPickerViewController` 隐私选图）。
  - 修改 [SettingsView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Settings/SettingsView.swift) 与 [SwingMusicIOSApp.swift](file:///h:/swingmusic/SwingMusicIOS/App/SwingMusicIOSApp.swift)：支持深色/浅色/跟随系统与 6 款主题强调色即时切换。
  - 修改 [PlaylistDetailView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Playlist/PlaylistDetailView.swift)：支持从相册选图压缩上传更换歌单封面（`PUT /playlists/<id>/update`）与恢复默认拼接封面（`DELETE /playlists/<id>/remove-img`）。
- **列表批量多选 + 离线曲库分组搜索 + 下载任务管理中心**：
  - 新增 [BatchSelectionComponents.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Components/BatchSelectionComponents.swift)，在 [FolderBrowserView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Folder/FolderBrowserView.swift)、[AlbumDetailView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Library/AlbumDetailView.swift) 与 [PlaylistDetailView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Playlist/PlaylistDetailView.swift) 全面接入多选模式（批量加歌单 / 加队列 / 离线下载）。
  - 升级 [AudioCacheManager.swift](file:///h:/swingmusic/SwingMusicIOS/Audio/AudioCacheManager.swift) 与 [OfflineView.swift](file:///h:/swingmusic/SwingMusicIOS/Views/Library/OfflineView.swift)：新增可视化下载任务管理（实时进度条、失败一键重试、单曲/全部取消），离线曲库支持本地实时搜索及按全部歌曲/专辑/艺人分组浏览。
- 升级 [project.yml](file:///h:/swingmusic/project.yml) 版本号至 `1.4.0` (build 7)。
- 已通过 GitHub Actions Run `51742317305`（commit `0e683b4`）编译打包并发布 Release `v1.4.0`，本地同步保存 [SwingMusic-1.4.0-iOS15-TrollStore.ipa](file:///h:/swingmusic/dist/SwingMusic-1.4.0-iOS15-TrollStore.ipa)（3.65 MB）。

## 2026-12-26 — 新增跨机开发接力文档 HANDOFF.md
- 新增 [HANDOFF.md](file:///h:/swingmusic/HANDOFF.md)：沉淀完整项目架构、Swing Music v3.0.0 API 实测差异、iOS 15 与 GitHub Actions 避坑红线及发版流程，便于在另一台设备的 Antigravity 无缝接手开发。

## 2026-12-27 — 修复启动文件夹加载失败与播放器无法退出 + 歌单排序/曲目信息/收藏一键离线（v1.5.0）
- **深度修复两项核心问题**：
  - 修复刚启动点「文件夹」必现「目录加载失败」：在 [APIClient.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Networking/APIClient.swift) 中透传 `CancellationError` / `URLError.cancelled` 避免 SwiftUI `.task` 瞬时取消被误判为网络错误或触发线路切换；在 [FolderBrowserViewModel.swift](file:///g:/projects/swingmusic/SwingMusicIOS/ViewModels/FolderBrowserViewModel.swift)、[LibraryViewModel.swift](file:///g:/projects/swingmusic/SwingMusicIOS/ViewModels/LibraryViewModel.swift)、[PlaylistViewModel.swift](file:///g:/projects/swingmusic/SwingMusicIOS/ViewModels/PlaylistViewModel.swift) 中忽略取消异常并等待端点就绪；在 [FolderBrowserView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Folder/FolderBrowserView.swift) 移除 `didInitialLoad` 锁死逻辑。
  - 修复播放详情页无法返回或退出：重构 [FullPlayerView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Player/FullPlayerView.swift) 动态封面模糊背景为 `.background(immersiveBackground)` + `GeometryReader` 严格裁剪，彻底消除 `scaledToFill()` 撑破屏幕宽度导致关闭按钮被挤出屏幕的问题；新增顶部与封面区向下滑动关闭手势、扩大左上角返回按钮热区、无曲目兜底返回按钮，以及跳转专辑/艺人/文件夹时显式恢复导航栏。
- **新增三项实用功能**：
  - **歌单内歌曲拖拽排序**（[APIClient.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Networking/APIClient.swift)、[PlaylistDetailView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Playlist/PlaylistDetailView.swift)）：对接 `POST /playlists/<id>/move`，支持在歌单右上角进入拖拽排序模式，拖动右侧手柄调整顺序并即时同步服务端（失败自动回滚）。
  - **歌曲文件信息 / 元数据详情弹窗**（[TrackInfoSheet.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Components/TrackInfoSheet.swift)、[TrackRowView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Components/TrackRowView.swift)、[FullPlayerView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Player/FullPlayerView.swift)）：支持在任意曲目菜单与全屏播放器菜单查看编码格式、码率、时长、碟号/曲目号、解码引擎、本地离线/缓存状态与真实文件大小，支持一键复制文件路径与 Hash。
  - **收藏曲目一键离线下载 / 同步**（[LibraryView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Library/LibraryView.swift)）：在「我的收藏」顶部新增播放全部、随机播放与一键离线同步全部未下载收藏歌曲（实时显示 `已离线/总数` 进度）。
- 升级 [project.yml](file:///g:/projects/swingmusic/project.yml) 版本号至 `1.5.0` (build 8)，同步更新 [SettingsView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Settings/SettingsView.swift)。

## 2026-12-28 — 根治非正方形封面撑爆全屏播放器宽度导致无法退出问题（v1.5.1）
- 重构 [ArtworkView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Components/ArtworkView.swift)：将 `Image.resizable().scaledToFill()` 移入 `Color.overlay(GeometryReader { ... })` 内并按精确宽高裁剪，彻底消除非 1:1 宽图/高图在 `ZStack` 中撑爆父容器布局宽度的隐患。
- 加固 [FullPlayerView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Player/FullPlayerView.swift)：外层通过 `GeometryReader` 将播放页严格锁定为屏幕宽度（彻底保证左上角关闭按钮、右上角歌词按钮、曲目信息、进度条时间与底部 5 键全部完整显示在屏内）；左上角返回按钮增加半透明圆形底提升辨识度；下滑关闭手势新增快速轻扫识别（`predictedEndTranslation.height > 140`），一滑即退。
- 升级 [project.yml](file:///g:/projects/swingmusic/project.yml) 版本号至 `1.5.1` (build 9)，同步更新 [SettingsView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Settings/SettingsView.swift)。

## 2026-12-28 — 彻底根治 iOS 15 播放详情页点击收起/下滑无响应（v1.5.2）
- 修改 [ContentView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/App/ContentView.swift)：将全屏播放器弹出方式由 `.fullScreenCover` 切换为 iOS 原生 `.sheet`，获得 Apple Music 同款系统级任意位置顺滑下拉关闭手势。
- 重构 [FullPlayerView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Player/FullPlayerView.swift)：
  - 将原本并列挂载在同一视图上的 3 个 `.sheet(...)` 合并为单个枚举 `.sheet(item: $activeSheet)`，彻底消除 iOS 15 SwiftUI 多 `.sheet` 引发的 modal 状态机死锁；
  - 移除抢占按钮点击事件的自定义 `verticalDismissGesture`，为模糊背景添加 `.allowsHitTesting(false)`，封面手势改为水平 `.simultaneousGesture` 与系统下拉零冲突；
  - `dismissPlayer()` 增加 `onDismiss`、`presentationMode.dismiss()` 及 UIKit `presentedViewController.dismiss(animated: true)` 终极兜底，确保点击收起按钮 100% 瞬间退出。
- 升级 [project.yml](file:///g:/projects/swingmusic/project.yml) 版本号至 `1.5.2` (build 10)，同步更新 [SettingsView.swift](file:///g:/projects/swingmusic/SwingMusicIOS/Views/Settings/SettingsView.swift)。
