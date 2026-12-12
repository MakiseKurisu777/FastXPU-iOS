import SwiftUI
import UIKit

/// 调试日志页。
///
/// 全部日志都在文件里（App 启动即记录、每条实时落盘），这里按尾部增量读：
///  - 每次最多读 256 KB，列表只渲染最近 300 行，「加载更早」再往前取
///  - 单行显示截断到 400 字，超长内容用长按整行复制或导出看
///  - 只显示错误 / 全部 一键切换
///  - 可切换查看历史会话文件，导出当前文件
struct LogScreen: View {
    @Environment(\.pal) private var pal
    @State private var lines: [String] = []
    @State private var loadedBytes = 0
    @State private var fileSize = 0
    @State private var onlyErr = false
    @State private var confirmClear = false
    @State private var showLimit = 300
    @State private var target: URL?
    @State private var fileInfos: [(url: URL, range: String)] = []

    private static let chunk = 256 * 1024
    private static let page = 300
    private static let maxChars = 400

    private var viewing: URL? { target ?? LogStore.currentFile() }

    private var filtered: [String] {
        onlyErr ? lines.filter { LogScreen.isErr($0) } : lines
    }

    private var shown: [String] { Array(filtered.suffix(showLimit)) }

    private var hasMore: Bool { shown.count < filtered.count || loadedBytes < fileSize }

    static func isErr(_ l: String) -> Bool {
        l.contains(" E ") || l.contains("FAILED") || l.contains("Exception") || l.contains("崩溃")
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("日志筛选", selection: $onlyErr) {
                    Text("全部").tag(false)
                    Text("仅错误").tag(true)
                }
                .pickerStyle(.segmented).sensoryFeedback(.selection, trigger: onlyErr)
                Label(statusText, systemImage: "doc.text.magnifyingglass").font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            .screenContent()

            ThinDivider()

            if shown.isEmpty {
                EmptyBox(text: onlyErr ? "没有错误日志" : "还没有日志", icon: "doc.text")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, l in
                            LogLine(line: l)
                        }
                        if hasMore {
                            Button {
                                showLimit += LogScreen.page
                                Task { await load(bytes: loadedBytes + LogScreen.chunk) }
                            } label: {
                                Text("加载更早（已读 \(loadedBytes / 1024) KB / 共 \(fileSize / 1024) KB）")
                                    .font(.system(size: 13))
                                    .foregroundStyle(pal.accent)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                            }
                            .pressable()
                        }
                    }
                    .screenContent(maxWidth: 900)
                }
            }
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("调试日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        target = nil
                        showLimit = LogScreen.page
                        Task { await load(bytes: LogScreen.chunk) }
                    } label: {
                        Label("当前会话", systemImage: "bolt.horizontal.circle")
                    }
                    if fileInfos.count > 1 {
                        Divider()
                        ForEach(fileInfos.dropFirst(), id: \.url) { f in
                            Button {
                                target = f.url
                                showLimit = LogScreen.page
                                Task { await load(bytes: LogScreen.chunk) }
                            } label: {
                                Text("\(f.url.lastPathComponent)  \(f.range)")
                            }
                        }
                    }
                } label: {
                    Label("日志文件", systemImage: "folder")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("导出当前文件", systemImage: "doc") { exportCurrent() }
                    Button("拷贝筛选结果", systemImage: "doc.on.doc") {
                        let text = filtered.joined(separator: "\n")
                        UIPasteboard.general.string = text
                        ToastCenter.shared.ok("已复制 \(text.count) 字")
                    }
                    Button("分享筛选结果", systemImage: "square.and.arrow.up") {
                        share(String(filtered.joined(separator: "\n").suffix(60000)))
                    }
                    Divider()
                    Button("清空日志", systemImage: "trash", role: .destructive) { confirmClear = true }
                } label: {
                    Label("日志操作", systemImage: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog("清空日志", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空日志", role: .destructive) {
                LogStore.clear()
                showLimit = LogScreen.page
                target = nil
                Task { await reloadFiles(); await load(bytes: LogScreen.chunk) }
                ToastCenter.shared.ok("已清空")
            }
        }
        .task {
            await reloadFiles()
            await load(bytes: LogScreen.chunk)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { break }
                // 只有盯着当前会话文件时才跟随新日志
                guard target == nil, let f = LogStore.currentFile() else { continue }
                if LogStore.fileSize(f) != fileSize {
                    await load(bytes: max(loadedBytes, LogScreen.chunk))
                }
            }
        }
    }

    private var statusText: String {
        let name = viewing?.lastPathComponent ?? "-"
        return "\(name) · 已读 \(lines.count) 行 · \(fileSize / 1024) KB"
    }

    /// 从文件尾部读 bytes 字节，全部在后台做
    private func load(bytes: Int) async {
        guard let f = viewing else { return }
        let r = await Task.detached { () -> ([String], Int, Int) in
            let size = LogStore.fileSize(f)
            let want = min(size, bytes)
            let text = LogStore.readTail(f, bytes: want)
            let ls = text.components(separatedBy: "\n").filter { !$0.isEmpty }
            return (ls, want, size)
        }.value
        lines = r.0
        loadedBytes = r.1
        fileSize = r.2
    }

    private func reloadFiles() async {
        let r = await Task.detached { () -> [(URL, String)] in
            LogStore.files().map { ($0, LogStore.sessionRange($0)) }
        }.value
        fileInfos = r.map { (url: $0.0, range: $0.1) }
    }

    private func exportCurrent() {
        guard let f = viewing else { return }
        let text = LogStore.readTail(f, bytes: 1_000_000)
        share(text)
    }

    private func share(_ text: String) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.keyWindow?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController { top = p }
        let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        }
        top.present(vc, animated: true)
    }
}

private struct LogLine: View {
    let line: String
    @Environment(\.pal) private var pal

    var body: some View {
        let isErr = LogScreen.isErr(line)
        let isWarn = line.contains(" W ")
        let text = line.count > 400
            ? String(line.prefix(400)) + "…（共 \(line.count) 字，完整内容用长按复制/导出看）"
            : line
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(isErr ? pal.bad : (isWarn ? pal.warn : pal.ink))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(isErr ? pal.bad.opacity(0.08) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contextMenu {
                Button {
                    UIPasteboard.general.string = line
                    ToastCenter.shared.ok("已复制这一行")
                } label: {
                    Label("复制这一行", systemImage: "doc.on.doc")
                }
            }
    }
}
