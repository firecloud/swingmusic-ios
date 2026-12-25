import SwiftUI

/// 外观模式（跟随系统 / 浅色 / 深色）
enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色模式"
        case .dark: return "深色模式"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 主题强调色方案
enum AppAccentTheme: String, CaseIterable, Identifiable {
    case indigo = "indigo"
    case rose = "rose"
    case emerald = "emerald"
    case amber = "amber"
    case purple = "purple"
    case teal = "teal"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .indigo: return "经典靛蓝"
        case .rose: return "苹果玫红"
        case .emerald: return "森系翠绿"
        case .amber: return "黑胶琥珀"
        case .purple: return "星夜紫罗兰"
        case .teal: return "清透海青"
        }
    }

    var color: Color {
        switch self {
        case .indigo: return Color(red: 0.31, green: 0.49, blue: 0.96)
        case .rose: return Color(red: 0.96, green: 0.27, blue: 0.42)
        case .emerald: return Color(red: 0.14, green: 0.72, blue: 0.48)
        case .amber: return Color(red: 0.95, green: 0.62, blue: 0.14)
        case .purple: return Color(red: 0.62, green: 0.36, blue: 0.96)
        case .teal: return Color(red: 0.10, green: 0.68, blue: 0.74)
        }
    }
}

/// 全局外观与主题管理器（持久化于 UserDefaults，即时生效）
@MainActor
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    @Published var appearance: AppAppearanceMode {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "pref_app_appearance") }
    }

    @Published var accentTheme: AppAccentTheme {
        didSet { UserDefaults.standard.set(accentTheme.rawValue, forKey: "pref_app_accent_theme") }
    }

    private init() {
        let savedAppearance = UserDefaults.standard.string(forKey: "pref_app_appearance") ?? ""
        self.appearance = AppAppearanceMode(rawValue: savedAppearance) ?? .system

        let savedAccent = UserDefaults.standard.string(forKey: "pref_app_accent_theme") ?? ""
        self.accentTheme = AppAccentTheme(rawValue: savedAccent) ?? .indigo
    }
}
