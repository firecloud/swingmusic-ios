import Foundation
import CoreFoundation

/// 乱码修复优先编码方案
enum TagEncodingPreference: String, Codable, CaseIterable, Identifiable {
    case autoGB18030 = "gb18030"
    case autoBig5 = "big5"
    case disabled = "disabled"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .autoGB18030: return "自动修复（简体 GBK / GB18030 优先）"
        case .autoBig5: return "自动修复（繁体 Big5 优先）"
        case .disabled: return "关闭自动修复"
        }
    }
}

/// MP3 ID3 标签与歌词乱码智能修复器
/// 核心能力：
/// 1. 精准逆向还原被服务端按 ISO-8859-1 / Windows-1252 (CP1252) 误解码的 GBK / GB18030 / Big5 中文乱码
///    例如："ÖÜ½ÜÂ×" -> "周杰伦"、"Ò»Ê×¼òµ¥µÄ¸è" -> "一首简单的歌"
/// 2. 严格防误伤：绝不破坏正常英文、正常中文、日韩文及法/德/西语重音字母（如 Beyoncé、Café、Über）
/// 3. 对已被服务端不可逆替换成 "" 或 "???" 的损坏曲目标题，支持优雅回退显示干净的文件名
final class TextEncodingFixer {
    static let shared = TextEncodingFixer()

    private let prefKey = "pref_tag_encoding_fix_mode"

    var preference: TagEncodingPreference {
        get {
            if let raw = UserDefaults.standard.string(forKey: prefKey),
               let mode = TagEncodingPreference(rawValue: raw) {
                return mode
            }
            return .autoGB18030
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: prefKey)
        }
    }

    private let gb18030Encoding: String.Encoding
    private let big5Encoding: String.Encoding

    /// Windows-1252 (CP1252) 0x80...0x9F 区间 Unicode 码点到原始单字节的逆映射表
    /// 很多老 MP3 标签工具在 Windows 下按 CP1252 读取 GBK，产生 € ‚ ƒ „ … 等字符，必须完整逆还原
    private static let cp1252ReverseMap: [UInt32: UInt8] = [
        0x20AC: 0x80, // €
        0x201A: 0x82, // ‚
        0x0192: 0x83, // ƒ
        0x201E: 0x84, // „
        0x2026: 0x85, // …
        0x2020: 0x86, // †
        0x2021: 0x87, // ‡
        0x02C6: 0x88, // ˆ
        0x2030: 0x89, // ‰
        0x0160: 0x8A, // Š
        0x2039: 0x8B, // ‹
        0x0152: 0x8C, // Œ
        0x017D: 0x8E, // Ž
        0x2018: 0x91, // ‘
        0x2019: 0x92, // ’
        0x201C: 0x93, // “
        0x201D: 0x94, // ”
        0x2022: 0x95, // •
        0x2013: 0x96, // –
        0x2014: 0x97, // —
        0x02DC: 0x98, // ˜
        0x2122: 0x99, // ™
        0x0161: 0x9A, // š
        0x203A: 0x9B, // ›
        0x0153: 0x9C, // œ
        0x017E: 0x9E, // ž
        0x0178: 0x9F  // Ÿ
    ]

    private init() {
        let gbCF = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        let big5CF = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)
        )
        self.gb18030Encoding = String.Encoding(rawValue: gbCF)
        self.big5Encoding = String.Encoding(rawValue: big5CF)
    }

    /// 修复通用标签文本（歌名、专辑名、艺人名、歌词行等）
    func fix(_ input: String) -> String {
        let mode = preference
        guard mode != .disabled, !input.isEmpty else { return input }

        // 1. 纯 ASCII 字符串无需任何处理（零开销）
        var hasHighLatinOrCP1252 = false
        var hasValidCJK = false
        var hasNonRecoverableUnicode = false

        for scalar in input.unicodeScalars {
            let v = scalar.value
            if v < 0x80 {
                continue
            } else if v <= 0xFF || Self.cp1252ReverseMap[v] != nil {
                hasHighLatinOrCP1252 = true
            } else if Self.isCJKScalar(v) {
                hasValidCJK = true
            } else {
                hasNonRecoverableUnicode = true
            }
        }

        // 若没有 Latin-1 / CP1252 高位字符，或者已经包含正常中日韩文字且无可修复拉丁乱码，直接返回
        if !hasHighLatinOrCP1252 || hasValidCJK || hasNonRecoverableUnicode {
            return input
        }

        // 2. 逆向还原为原始单字节流，同时统计高位字节是否成对连续出现（避免误伤法语 Café / Beyoncé 等单个重音字母）
        var rawBytes: [UInt8] = []
        rawBytes.reserveCapacity(input.unicodeScalars.count)
        var consecutiveHighCount = 0
        var maxConsecutiveHigh = 0
        var totalHighBytes = 0

        for scalar in input.unicodeScalars {
            let v = scalar.value
            let byte: UInt8
            if v <= 0xFF {
                byte = UInt8(v)
            } else if let mapped = Self.cp1252ReverseMap[v] {
                byte = mapped
            } else {
                return input
            }
            rawBytes.append(byte)

            if byte >= 0x80 {
                totalHighBytes += 1
                consecutiveHighCount += 1
                if consecutiveHighCount > maxConsecutiveHigh {
                    maxConsecutiveHigh = consecutiveHighCount
                }
            } else {
                consecutiveHighCount = 0
            }
        }

        // GBK/Big5 汉字至少需要 2 个连续高位字节，单个孤立高位字节（如 Café、Über、Été）直接放行不误伤
        guard totalHighBytes >= 2, maxConsecutiveHigh >= 2 else {
            return input
        }

        let rawData = Data(rawBytes)

        // 3. 按最严格顺序尝试解码并验证结果质量：
        //    UTF-8 校验最严格（几乎零误判，专门修复 UTF-8-as-Latin1），其次按用户偏好尝试 GB18030 / Big5
        let encodingsToTry: [String.Encoding] = (mode == .autoBig5)
            ? [.utf8, big5Encoding, gb18030Encoding]
            : [.utf8, gb18030Encoding, big5Encoding]

        for enc in encodingsToTry {
            if let decoded = String(data: rawData, encoding: enc),
               isValidDecodedCJKResult(decoded, originalHighBytes: totalHighBytes) {
                return decoded
            }
        }

        return input
    }

    /// 针对曲目标题的增强修复：
    /// 先尝试编码还原；若服务端本身已将非法字节不可逆地破坏为 "" 或 "???"，则优雅回退展示干净文件名
    func fixTrackTitle(_ title: String, filepath: String) -> String {
        let fixed = fix(title)
        guard preference != .disabled else { return fixed }

        if isIrreversiblyCorrupted(fixed), !filepath.isEmpty {
            let fileName = URL(fileURLWithPath: filepath).deletingPathExtension().lastPathComponent
            let cleanedFileName = fix(fileName).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanedFileName.isEmpty && !isIrreversiblyCorrupted(cleanedFileName) {
                return cleanedFileName
            }
        }
        return fixed
    }

    /// 判断字符串是否已被不可逆损坏（例如包含 Unicode 替换符 "" 或纯问号串 "???"）
    private func isIrreversiblyCorrupted(_ text: String) -> Bool {
        if text.contains("\u{FFFD}") { return true }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        let qCount = trimmed.filter { $0 == "?" || $0 == "？" }.count
        return Double(qCount) / Double(trimmed.count) >= 0.6
    }

    /// 校验重新解码后的字符串确实是高质量中文/CJK 文本，防止误把欧洲语言转成乱七八糟的生僻字
    private func isValidDecodedCJKResult(_ decoded: String, originalHighBytes: Int) -> Bool {
        guard !decoded.isEmpty, !decoded.contains("\u{FFFD}") else { return false }

        var cjkCharCount = 0
        var weirdControlCount = 0
        for scalar in decoded.unicodeScalars {
            let v = scalar.value
            if Self.isCJKScalar(v) {
                cjkCharCount += 1
            } else if v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D {
                weirdControlCount += 1
            }
        }

        // 必须真正解码出至少 1 个 CJK 汉字/标点，且无非法控制字符
        guard cjkCharCount > 0, weirdControlCount == 0 else { return false }

        // 高位字节对大多数应成功合并成 CJK 字符（每个双字节字符消耗 2 个高位字节）
        let expectedPairs = max(1, originalHighBytes / 2)
        return Double(cjkCharCount) >= Double(expectedPairs) * 0.5
    }

    private static func isCJKScalar(_ v: UInt32) -> Bool {
        return (0x4E00...0x9FFF).contains(v)   // CJK Unified Ideographs（常用汉字）
            || (0x3400...0x4DBF).contains(v)   // CJK Extension A
            || (0x3000...0x303F).contains(v)   // 中文标点（、。〈〉《》「」等）
            || (0xFF00...0xFFEF).contains(v)   // 全角标点与全角字母数字
            || (0x3040...0x30FF).contains(v)   // 日文平假名/片假名
            || (0xAC00...0xD7AF).contains(v)   // 韩文音节
    }
}
