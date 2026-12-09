import SwiftUI

/// 设计系统底座。颜色走语义色：深浅色自动跟随系统，换主题只改这一处。
struct Palette {
    var accent: Color
    var onAccent: Color
    var accentSoft: Color
    var onAccentSoft: Color
    var ink: Color
    var inkSub: Color
    var inkFaint: Color
    var surface: Color
    var bg: Color
    var fieldBg: Color
    var divider: Color
    var bad: Color
    var ok: Color
    var warn = Color(0xFFE08A1E)

    static func light() -> Palette {
        Palette(
            accent: Color(0xFF1F4E8C), onAccent: .white,
            accentSoft: Color(0xFFDCE6F5), onAccentSoft: Color(0xFF0B2A52),
            ink: Color(0xFF1A1C1E), inkSub: Color(0xFF5A5E66), inkFaint: Color(0xFF9A9EA6),
            surface: .white, bg: Color(0xFFF6F7F9), fieldBg: Color(0xFFF1F2F5),
            divider: Color(0xFFE4E6EA), bad: Color(0xFFD9483B), ok: Color(0xFF17A673)
        )
    }

    static func dark() -> Palette {
        Palette(
            accent: Color(0xFFA8C8F5), onAccent: Color(0xFF0B2A52),
            accentSoft: Color(0xFF1D3F6B), onAccentSoft: Color(0xFFDCE6F5),
            ink: Color(0xFFE3E5E8), inkSub: Color(0xFFB9BDC4), inkFaint: Color(0xFF8A8F97),
            surface: Color(0xFF1A1C1F), bg: Color(0xFF111316), fieldBg: Color(0xFF26292E),
            divider: Color(0xFF33373D), bad: Color(0xFFFF8A7A), ok: Color(0xFF6FD9AE)
        )
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.light()
}

extension EnvironmentValues {
    var pal: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension Color {
    init(_ hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255,
                  opacity: 1)
    }
}

/// 圆角规格：small 10 / medium 14 / large 20
enum Shape {
    static let s: CGFloat = 10
    static let m: CGFloat = 14
    static let l: CGFloat = 20
}

/// 深色跟随系统；主色固定学校蓝，不启用动态色（保持品牌识别）
struct XpuTheme<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    var body: some View {
        content().environment(\.pal, scheme == .dark ? Palette.dark() : Palette.light())
    }
}
