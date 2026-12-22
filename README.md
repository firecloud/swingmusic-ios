# SwingMusic iOS 15 客户端（TrollStore 巨魔专版）

面向 **Swing Music v3.0.0** 服务端打造的原生 **Swift + SwiftUI** iOS 音乐客户端，最低支持 **iOS 15.0**，通过 **GitHub Actions** 云端自动编译打包免签名/伪签名 `.ipa`，可直接通过 **TrollStore（巨魔）** 永久安装使用。

## 核心特性

- **精确适配 Swing Music v3.0.0 API**
  - 支持 **账号密码登录** 与网页端 **Pair device（6 位配对码）一键登录**
  - 支持 JWT 自动注入与 401 无感刷新（`/auth/refresh`），以及断网直入**离线模式**
  - 支持直连家庭局域网 HTTP / 内网穿透地址（已配置 ATS 允许明文 HTTP 与本地网络访问）
- **双引擎全格式音频播放**
  - **AVPlayer + 自定义流式缓存代理**：原生流畅播放 MP3 / AAC / M4A / WAV / ALAC / FLAC，支持精确 Range 进度拖拽与后台边听边存
  - **SFBAudioEngine 0.15.0 扩展解码引擎**：原生本地解码 **OGG Vorbis / OGG Opus / FLAC / APE / WavPack / Musepack / TTA / Speex** 等非苹果原生格式，并在 AVPlayer 遇错时自动降级兜底
  - 完整支持 **后台播放**、**锁屏封面与进度控制**、**蓝牙/耳机线控**、**同步滚动 LRC 歌词** 与 **播放记录自动上报**
- **完整音乐库与特色功能**
  - **首页**：动态展示服务端最近播放、最近添加、推荐专辑/艺人/歌单
  - **文件夹浏览**：完整支持 Swing Music 特色的层级目录浏览、多种排序、整目录播放/随机、整目录离线下载与保存目录为歌单
  - **歌单管理**：新建、重命名、置顶、删除歌单，添加曲目/专辑/目录到歌单，左滑移出曲目，以及“最近添加/最近播放”智能歌单
  - **离线下载 & 边听边存**：
    - 支持单曲、专辑、歌单、文件夹一键离线下载（同步离线保存封面与歌词，完全断网也能听）
    - 支持开启“边听边存”与“后台预缓存下一首”，支持自定义缓存上限与 LRU 自动清理
  - **全局搜索**：实时模糊搜索歌曲、专辑、艺人

---

## GitHub Actions 一键云端打包指南（无需 Mac）

1. 在 GitHub 上新建一个仓库（公开或私有均可）。
2. 将当前项目推送到你的 GitHub 仓库：
   ```bash
   git init
   git add .
   git commit -m "feat: initial SwingMusic iOS 15 client"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<你的仓库名>.git
   git push -u origin main
   ```
3. 打开 GitHub 仓库页面 → 点击顶部的 **Actions** → 选中 **Build iOS 15 TrollStore IPA**（推送 `main` 后会自动触发，也可以点击右上角 **Run workflow** 手动触发）。
4. 等待约 5~10 分钟编译完成（首次需拉取 `SFBAudioEngine` XCFramework 依赖，后续会命中缓存明显加快）。
5. 在构建详情页底部的 **Artifacts** 中下载 `SwingMusic-iOS15-TrollStore-IPA` 压缩包，解压得到 `.ipa` 文件。
   - 如果你推送了版本号 Tag（例如 `git tag v1.0.0 && git push origin v1.0.0`），还会自动在 **Releases** 页面生成 `.ipa` 直接下载链接。

## 手机巨魔（TrollStore）安装方法

1. 将打包好的 `SwingMusic-xxx-iOS15-TrollStore.ipa` 发送到 iPhone（通过 Safari 下载、AirDrop、文件 App 等）。
2. 点击 `.ipa` 文件 → 分享 → 选择 **TrollStore** → 点击 **Install** 即可永久安装。
3. 打开 App：
   - 方式一：输入你的 Swing Music 服务器地址（例如 `http://192.168.1.10:1970`）及用户名密码登录；
   - 方式二：在网页端打开 **Settings → Pair device** 获取 6 位配对码，在 App 切换到 **配对码登录** 一键登入。

## 目录结构

- `project.yml`：XcodeGen 工程配置（iOS 15.0 + `SFBAudioEngine` SwiftPM 依赖）
- `.github/workflows/build-ipa.yml`：GitHub Actions 编译、ldid 伪签与巨魔 `.ipa` 打包工作流
- `SwingMusicIOS/Models/`：严格对齐 Swing Music v3.0.0 的数据模型与离线索引模型
- `SwingMusicIOS/Networking/`：Keychain 存储、JWT 自动续期 `APIClient`、磁盘+内存封面缓存加载器
- `SwingMusicIOS/Audio/`：`AudioCacheManager`、`CachingResourceLoaderDelegate`、`SFBAudioEngineAdapter`、`PlaybackManager`
- `SwingMusicIOS/ViewModels/`：会话、音乐库、文件夹浏览、歌单管理状态层
- `SwingMusicIOS/Views/`：全套 iOS 15 兼容 SwiftUI 界面
