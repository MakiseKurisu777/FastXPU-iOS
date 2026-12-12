import SwiftUI
import UIKit

/// 设计系统底座。颜色走语义色：深浅色自动跟随系统，换主题只改这一处。
struct Palette {
    var accent: Color
    var onAccent: Color
    var accentSoft: Color
    var ink: Color
    var inkSub: Color
    var inkFaint: Color
    var surface: Color
    var bg: Color
    var fieldBg: Color
    var divider: Color
    var bad: Color
    var ok: Color
    var warn: Color

    static func light() -> Palette {
        Palette(
            accent: Color(0xFF205CE5), onAccent: .white,
            accentSoft: Color(0xFFEAF0FF),
            ink: Color(uiColor: .label), inkSub: Color(uiColor: .secondaryLabel), inkFaint: Color(0xFF67676D),
            surface: Color(uiColor: .secondarySystemGroupedBackground), bg: Color(uiColor: .systemGroupedBackground),
            fieldBg: Color(uiColor: .secondarySystemFill), divider: Color(uiColor: .separator),
            bad: Color(0xFFB62930), ok: Color(0xFF176C3F), warn: Color(0xFF8A520B)
        )
    }

    static func dark() -> Palette {
        Palette(
            accent: Color(0xFF91B5FF), onAccent: Color(0xFF08203D),
            accentSoft: Color(0xFF192B50),
            ink: Color(uiColor: .label), inkSub: Color(uiColor: .secondaryLabel), inkFaint: Color(0xFFA5A5AD),
            surface: Color(uiColor: .secondarySystemGroupedBackground), bg: Color(uiColor: .systemGroupedBackground),
            fieldBg: Color(uiColor: .secondarySystemFill), divider: Color(uiColor: .separator),
            bad: Color(0xFFFF9287), ok: Color(0xFF76DBA4), warn: Color(0xFFFFC26B)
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

enum Shape {
    static let s: CGFloat = 11
    static let m: CGFloat = 16
    static let l: CGFloat = 24
}

extension View {
    func screenContent(maxWidth: CGFloat = 680) -> some View {
        frame(maxWidth: maxWidth)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// 分组背景跟随系统，强调操作使用蓝色。
struct XpuTheme<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    var body: some View {
        let palette = scheme == .dark ? Palette.dark() : Palette.light()
        content().environment(\.pal, palette).tint(palette.accent)
            .environment(\.defaultMinListRowHeight, 50)
            .listSectionSpacing(16)
            .buttonBorderShape(.capsule)
    }
}
