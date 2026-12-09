import SwiftUI

// MARK: - 按压反馈（官方 ButtonStyle + sensoryFeedback）

/// 统一按压反馈：按下缩到 0.97 并变淡，抬起回弹；同时出官方触感
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    var feedback: SensoryFeedback = .impact(weight: .light, intensity: 0.6)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .sensoryFeedback(feedback, trigger: configuration.isPressed)
    }
}

extension View {
    /// 给任意可点区域加按压反馈与触感
    func pressable(_ feedback: SensoryFeedback = .impact(weight: .light, intensity: 0.6)) -> some View {
        buttonStyle(PressableStyle(feedback: feedback))
    }
}

// MARK: - 骨架屏（官方 redacted + 扫光）

struct SkeletonModifier: ViewModifier {
    let active: Bool
    @State private var x: CGFloat = -1

    func body(content: Content) -> some View {
        if active {
            content
                .redacted(reason: .placeholder)
                .overlay {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.35), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.5)
                            .offset(x: x * g.size.width * 1.5)
                    }
                    .allowsHitTesting(false)
                }
                .onAppear {
                    withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { x = 1 }
                }
        } else {
            content
        }
    }
}

extension View {
    /// 加载态骨架：把内容当占位符渲染并扫光
    func skeleton(_ active: Bool = true) -> some View {
        modifier(SkeletonModifier(active: active))
    }
}

// MARK: - Toast（零依赖，官方 overlay + 触感）

@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    struct Item: Identifiable, Equatable {
        enum Kind { case ok, bad, info }
        let id = UUID()
        let kind: Kind
        let text: String
    }

    @Published private(set) var item: Item?
    private var task: Task<Void, Never>?

    func show(_ kind: Item.Kind, _ text: String, seconds: Double = 2.2) {
        task?.cancel()
        let it = Item(kind: kind, text: text)
        withAnimation(.snappy) { item = it }
        task = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, item?.id == it.id else { return }
            withAnimation(.snappy) { item = nil }
        }
    }

    func ok(_ text: String) { show(.ok, text) }
    func bad(_ text: String) { show(.bad, text) }
    func info(_ text: String) { show(.info, text) }
}

struct ToastLayer: View {
    @ObservedObject private var center = ToastCenter.shared
    @Environment(\.pal) private var pal

    var body: some View {
        if let it = center.item {
            HStack(spacing: 8) {
                Image(systemName: it.kind == .ok ? "checkmark.circle.fill"
                      : it.kind == .bad ? "exclamationmark.triangle.fill" : "info.circle.fill")
                Text(it.text).font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(it.kind == .bad ? pal.bad : it.kind == .ok ? pal.ok : pal.ink)
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .allowsHitTesting(false)
            .sensoryFeedback(.success, trigger: center.item) { _, new in new?.kind == .ok }
            .sensoryFeedback(.error, trigger: center.item) { _, new in new?.kind == .bad }
        }
    }
}

extension View {
    /// 挂 Toast 层：成功 / 失败自动出官方触感
    func toastLayer() -> some View {
        overlay(alignment: .bottom) { ToastLayer() }
    }
}

// MARK: - 卡片与行

/// 分组卡片：细描边、无阴影，层级靠留白和描边区分
struct SectionCard<Content: View>: View {
    @Environment(\.pal) private var pal
    var padding: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(pal.surface)
            .overlay(RoundedRectangle(cornerRadius: Shape.m).stroke(pal.divider, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Shape.m))
    }
}

struct CardTitle: View {
    @Environment(\.pal) private var pal
    let text: String
    var trailing: String? = nil

    var body: some View {
        HStack {
            Text(text).font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
            Spacer()
            if let trailing {
                Text(trailing).font(.system(size: 12)).foregroundStyle(pal.inkFaint)
            }
        }
    }
}

/// 紧凑列表行：左标签右值，整行可点；最小高度 44 保证点得中
struct Row2: View {
    @Environment(\.pal) private var pal
    let label: String
    let value: String
    var valueColor: Color?
    var onClick: (() -> Void)? = nil

    var body: some View {
        let row = HStack(alignment: .center, spacing: 0) {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(pal.inkSub)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.system(size: 14))
                .foregroundStyle(valueColor ?? pal.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
        .padding(.vertical, 8)
        .contentShape(Rectangle())

        if let onClick {
            Button(action: onClick) { row }.pressable()
        } else {
            row
        }
    }
}

struct ThinDivider: View {
    @Environment(\.pal) private var pal
    var body: some View {
        Rectangle().fill(pal.divider).frame(height: 1)
    }
}

// MARK: - 按钮

/// 主按钮：48 高
struct PrimaryButton: View {
    @Environment(\.pal) private var pal
    let text: String
    var enabled: Bool = true
    let action: () -> Void

    init(_ text: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.text = text
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(pal.onAccent)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(enabled ? pal.accent : pal.accent.opacity(0.4))
                .clipShape(RoundedRectangle(cornerRadius: Shape.s))
        }
        .disabled(!enabled)
        .pressable(.impact(weight: .medium, intensity: 0.7))
    }
}

/// 次按钮：描边按钮，48 高
struct GhostButton: View {
    @Environment(\.pal) private var pal
    let text: String
    var enabled: Bool = true
    let action: () -> Void

    init(_ text: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.text = text
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(pal.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .overlay(RoundedRectangle(cornerRadius: Shape.s).stroke(pal.divider, lineWidth: 1))
        }
        .disabled(!enabled)
        .pressable()
    }
}

// MARK: - 三态：加载 / 错误 / 空（官方控件）

struct Loading: View {
    @Environment(\.pal) private var pal
    var text: String = "加载中…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().tint(pal.accent)
            Text(text).font(.system(size: 12)).foregroundStyle(pal.inkSub)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ErrorBox: View {
    let message: String
    var onRetry: (() -> Void)? = nil

    var body: some View {
        ContentUnavailableView {
            Label("出错了", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if let onRetry {
                Button("重试", action: onRetry).buttonStyle(.borderedProminent)
            }
        }
    }
}

struct EmptyBox: View {
    let text: String
    var icon: String = "tray"

    var body: some View {
        ContentUnavailableView(text, systemImage: icon)
    }
}

/// 数值强调块：数字大、单位小、标签在下面
struct Stat: View {
    @Environment(\.pal) private var pal
    let label: String
    let value: String
    var unit: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                Text(value).font(.system(size: 24, weight: .semibold)).foregroundStyle(pal.ink)
                if !unit.isEmpty {
                    Text(unit).font(.system(size: 12)).foregroundStyle(pal.inkSub).padding(.bottom, 4)
                }
            }
            Text(label).font(.system(size: 12)).foregroundStyle(pal.inkSub)
        }
    }
}

/// 分段选择（官方 Picker）
struct Segmented: View {
    let labels: [String]
    @Binding var selected: Int

    var body: some View {
        Picker("", selection: $selected) {
            ForEach(labels.indices, id: \.self) { i in
                Text(labels[i]).tag(i)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
    }
}

/// 把 Ui<T> 渲染成「加载 / 错误 / 内容」三态
struct UiStateView<T, Content: View>: View {
    let state: Ui<T>
    var loadingText: String = "加载中…"
    var onRetry: (() -> Void)? = nil
    @ViewBuilder let content: (T) -> Content

    var body: some View {
        switch state {
        case .idle, .loading:
            Loading(text: loadingText)
        case .err(let m):
            ErrorBox(message: m, onRetry: onRetry)
        case .ok(let v):
            content(v)
        }
    }
}
