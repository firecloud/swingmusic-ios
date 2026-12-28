import SwiftUI

/// 应用主容器：管理启动恢复态、登录页与主 5-Tab 导航 + 悬浮迷你播放器 + 全屏播放器
struct ContentView: View {
    @EnvironmentObject var session: SessionStore
    @ObservedObject private var playback = PlaybackManager.shared

    @StateObject private var libraryVM = LibraryViewModel()
    @StateObject private var playlistVM = PlaylistViewModel()

    var body: some View {
        Group {
            if session.isRestoringSession {
                VStack(spacing: 14) {
                    ProgressView()
                        .scaleEffect(1.2)
                    Text("正在连接 Swing Music...")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            } else if !session.isAuthenticated {
                LoginView()
            } else {
                mainTabs
            }
        }
    }

    private var mainTabs: some View {
        ZStack(alignment: .bottom) {
            TabView {
                HomeView(libraryVM: libraryVM, playlistVM: playlistVM)
                    .tabItem {
                        Label("首页", systemImage: "house.fill")
                    }

                FolderBrowserView(playlistVM: playlistVM)
                    .tabItem {
                        Label("文件夹", systemImage: "folder.fill")
                    }

                LibraryView(libraryVM: libraryVM, playlistVM: playlistVM)
                    .tabItem {
                        Label("音乐库", systemImage: "square.stack.fill")
                    }

                PlaylistsView(playlistVM: playlistVM)
                    .tabItem {
                        Label("歌单", systemImage: "music.note.list")
                    }

                SearchView(libraryVM: libraryVM, playlistVM: playlistVM)
                    .tabItem {
                        Label("搜索", systemImage: "magnifyingglass")
                    }
            }

            // 悬浮于 TabBar 上方的迷你播放器
            if playback.currentTrack != nil {
                MiniPlayerBar()
                    .padding(.bottom, 52)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $playback.showFullPlayer) {
            FullPlayerView(playlistVM: playlistVM) {
                playback.showFullPlayer = false
            }
        }
    }
}
