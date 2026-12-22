import SwiftUI
import UIKit

/// 封面展示模式
enum ArtworkSource: Equatable {
    case track(image: String, albumhash: String, trackhash: String, size: String = "medium")
    case album(image: String, albumhash: String, size: String = "medium")
    case artist(image: String, size: String = "medium")
    case playlist(playlist: Playlist)
}

/// 带内存+磁盘+离线本地缓存的异步封面组件（全面适配 iOS 15）
struct ArtworkView: View {
    let source: ArtworkSource
    var cornerRadius: CGFloat = 8
    var isCircular: Bool = false

    @State private var uiImage: UIImage?

    var body: some View {
        ZStack {
            Color(UIColor.secondarySystemFill)

            if let image = uiImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: placeholderIcon)
                    .font(.title2)
                    .foregroundColor(.secondary)
            }
        }
        .clipped()
        .clipShape(ClippedArtworkShape(isCircular: isCircular, cornerRadius: cornerRadius))
        .task(id: source) {
            await load()
        }
    }

    private var placeholderIcon: String {
        switch source {
        case .artist: return "person.fill"
        case .playlist: return "music.note.list"
        default: return "music.note"
        }
    }

    private func load() async {
        // 1. 先检查离线封面
        switch source {
        case .track(_, let albumhash, let trackhash, _):
            if let offline = ImageCacheManager.shared.loadOfflineArtwork(albumhash: albumhash, trackhash: trackhash) {
                uiImage = offline
                return
            }
        case .album(_, let albumhash, _):
            if let offline = ImageCacheManager.shared.loadOfflineArtwork(albumhash: albumhash, trackhash: "") {
                uiImage = offline
                return
            }
        default:
            break
        }

        // 2. 构造远程 URL 并走缓存加载器
        let url: URL?
        switch source {
        case .track(let image, _, _, let size):
            url = APIClient.shared.thumbnailURL(image: image, size: size)
        case .album(let image, _, let size):
            url = APIClient.shared.thumbnailURL(image: image, size: size)
        case .artist(let image, let size):
            url = APIClient.shared.artistImageURL(image: image, size: size)
        case .playlist(let playlist):
            if let custom = playlist.validCustomImage {
                url = APIClient.shared.playlistImageURL(image: custom)
            } else if let first = playlist.images.first {
                url = APIClient.shared.thumbnailURL(image: first, size: "medium")
            } else {
                url = nil
            }
        }

        if let loaded = await ImageCacheManager.shared.loadImage(from: url) {
            uiImage = loaded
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
