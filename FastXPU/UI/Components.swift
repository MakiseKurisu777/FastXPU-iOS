import SwiftUI

// MARK: - 按压反馈（官方 ButtonStyle + sensoryFeedback）

/// 统一按压反馈：按下缩到 0.975 并变淡，抬起回弹；同时出官方触感
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.975
    var feedback: SensoryFeedback = .impact(weight: .light, intensity: 0.6)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.74 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .sensoryFeedback(feedback, trigger: configuration.isPressed) { _, pressed in pressed }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                    guard !reduceMotion else { return }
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
        Group {
          if let it = center.item {
            HStack(spacing: 8) {
                Image(systemName: it.kind == .ok ? "checkmark.circle.fill"
                      : it.kind == .bad ? "exclamationmark.triangle.fill" : "info.circle.fill")
                Text(it.text).font(.subheadline.weight(.medium))
            }
            .foregroundStyle(pal.onAccent)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(it.kind == .bad ? pal.bad : it.kind == .ok ? pal.ok : pal.ink)
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
            .padding(.bottom, 88)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .allowsHitTesting(false)
          }
        }
        .sensoryFeedback(.success, trigger: center.item) { _, new in new?.kind == .ok }
        .sensoryFeedback(.error, trigger: center.item) { _, new in new?.kind == .bad }
    }
}

extension View {
    /// 挂 Toast 层：成功 / 失败自动出官方触感
    func toastLayer() -> some View {
        overlay(alignment: .bottom) { ToastLayer() }
    }
}

// MARK: - 卡片与行

/// 分组页面中的内容容器。
struct SectionCard<Content: View>: View {
    @Environment(\.pal) private var pal
    var padding: CGFloat = 18
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(pal.surface, in: RoundedRectangle(cornerRadius: Shape.l, style: .continuous))
    }
}

struct CardTitle: View {
    @Environment(\.pal) private var pal
    let text: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.headline).foregroundStyle(pal.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.footnote).foregroundStyle(pal.inkSub)
            }
        }
    }
}

/// 紧凑列表行：左标签右值，整行可点；最小高度 44 保证点得中
struct Row2: View {
    @Environment(\.pal) private var pal
    @Environment(\.dynamicTypeSize) private var typeSize
    let label: String
    let value: String
    var valueColor: Color?
    var onClick: (() -> Void)? = nil

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        let row = layout {
            Text(label).font(.subheadline).foregroundStyle(pal.inkSub)
                .layoutPriority(1)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            Text(value).font(.subheadline).foregroundStyle(valueColor ?? pal.ink)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
            if onClick != nil && !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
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
        Divider()
    }
}

// MARK: - 按钮

/// 页面主要操作。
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
                .font(.body.weight(.semibold))
                .foregroundStyle(pal.onAccent)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
                .background(pal.accent, in: Capsule())
        }
        .pressable()
        .disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }
}

/// 页面次要操作。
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
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .foregroundStyle(pal.accent)
                .background(pal.accentSoft, in: Capsule())
        }
        .pressable()
        .disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }
}

// MARK: - 三态：加载 / 错误 / 空（官方控件）

struct Loading: View {
    @Environment(\.pal) private var pal
    var text: String = "加载中…"

    var body: some View {
        ProgressView(text)
            .font(.footnote)
            .foregroundStyle(pal.inkSub)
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
                Text(value).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(pal.ink)
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit).font(.caption).foregroundStyle(pal.inkSub)
                }
            }
            Text(label).font(.footnote).foregroundStyle(pal.inkSub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// 小屏维持横向读数，无障碍大字号改为纵向排列。
struct MetricRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout { content }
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

struct ServiceIcon: View {
    let symbol: String
    @Environment(\.pal) private var pal
    var body: some View {
        Image(systemName: symbol).font(.title3.weight(.semibold))
            .foregroundStyle(pal.accent).frame(width: 42, height: 42)
            .background(pal.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension View {
    func campusList() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
    }
}

struct RefreshNow: View {
    let action: () async -> Void
    @State private var busy = false

    var body: some View {
        Button {
            guard !busy else { return }
            busy = true
            Task {
                defer { busy = false }
                await action()
            }
        } label: {
            if busy { ProgressView().controlSize(.small) }
            else { Image(systemName: "arrow.clockwise") }
        }
        .disabled(busy)
        .accessibilityLabel(busy ? "正在刷新" : "立即刷新")
    }
}
