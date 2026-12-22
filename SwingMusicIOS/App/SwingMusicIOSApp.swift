import SwiftUI

@main
struct SwingMusicIOSApp: App {
    @StateObject private var session = SessionStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .onChange(of: scenePhase) { newPhase in
                    // 每次从后台切回前台时自动静默复测最优线路（回家秒切内网，出门秒切公网）
                    if newPhase == .active, session.isAuthenticated, !session.isOfflineOnlyMode {
                        Task {
                            _ = await EndpointRouter.shared.resolveBestEndpoint()
                        }
                    }
                }
        }
    }
}
