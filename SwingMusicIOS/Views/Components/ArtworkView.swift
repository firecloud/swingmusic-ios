import SwiftUI
import UIKit

/// 封面展示模式
enum ArtworkSource: Equatable {
    case track(image: String, albumhash: String, trackhash: String, size: String = "medium")
    case album(image: String, albumhash: String, size: String = "medium")
    case artist(image: String, size: String = "medium")
    case playlist(playlist: Playlist)
}

/// 高性能异步封面组件：
/// - 内存缓存命中时同步直接渲染，彻底消除列表滚动复用时的灰底闪烁
/// - 磁盘与网络读取、图片解压全在后台线程完成，保障 60/120fps 滑动流畅度
struct ArtworkView: View {
    let source: ArtworkSource
    var cornerRadius: CGFloat = 8
    var isCircular: Bool = false

    @State private var loadedImage: UIImage?

    private var remoteURL: URL? {
        switch source {
        case .track(let image, _, _, let size):
            return APIClient.shared.thumbnailURL(image: image, size: size)
        case .album(let image, _, let size):
            return APIClient.shared.thumbnailURL(image: image, size: size)
        case .artist(let image, let size):
            return APIClient.shared.artistImageURL(image: image, size: size)
        case .playlist(let playlist):
            if let custom = playlist.validCustomImage {
                return APIClient.shared.playlistImageURL(image: custom)
            } else if let first = playlist.images.first {
                return APIClient.shared.thumbnailURL(image: first, size: "medium")
            }
            return nil
        }
    }

    /// 优先同步读取内存缓存，命中直接显示零闪烁
    private var displayedImage: UIImage? {
        if let loaded = loadedImage {
            return loaded
        }
        switch source {
        case .track(_, let albumhash, let trackhash, _):
            if let off = ImageCacheManager.shared.memoryOfflineArtwork(albumhash: albumhash, trackhash: trackhash) {
                return off
            }
        case .album(_, let albumhash, _):
            if let off = ImageCacheManager.shared.memoryOfflineArtwork(albumhash: albumhash, trackhash: "") {
                return off
            }
        default:
            break
        }
        return ImageCacheManager.shared.memoryImage(for: remoteURL)
    }

    var body: some View {
        Color(UIColor.secondarySystemFill)
            .overlay(
                GeometryReader { geo in
                    if let image = displayedImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    } else {
                        Image(systemName: placeholderIcon)
                            .font(.title3)
                            .foregroundColor(.secondary.opacity(0.7))
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            )
            .clipped()
            .clipShape(ClippedArtworkShape(isCircular: isCircular, cornerRadius: cornerRadius))
            .task(id: source) {
                await loadIfNeeded()
            }
    }

    private var placeholderIcon: String {
        switch source {
        case .artist: return "person.fill"
        case .playlist: return "music.note.list"
        default: return "music.note"
        }
    }

    private func loadIfNeeded() async {
        // 先检查内存是否已命中，避免不必要异步切换
        if let mem = displayedImage {
            if loadedImage !== mem { loadedImage = mem }
            return
        }
        loadedImage = nil

        switch source {
        case .track(_, let albumhash, let trackhash, _):
            if let offline = await ImageCacheManager.shared.loadOfflineArtworkAsync(albumhash: albumhash, trackhash: trackhash) {
                loadedImage = offline
                return
            }
        case .album(_, let albumhash, _):
            if let offline = await ImageCacheManager.shared.loadOfflineArtworkAsync(albumhash: albumhash, trackhash: "") {
                loadedImage = offline
                return
            }
        default:
            break
        }

        if let fetched = await ImageCacheManager.shared.loadImage(from: remoteURL) {
            loadedImage = fetched
        }
    }
}

/// iOS 15 兼容的圆角/圆形裁剪形状（避免与 iOS 16+ SwiftUI.AnyShape 命名冲突）
private struct ClippedArtworkShape: Shape {
    let isCircular: Bool
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        if isCircular {
            return Circle().path(in: rect)
        } else {
            return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
        }
    }
}
