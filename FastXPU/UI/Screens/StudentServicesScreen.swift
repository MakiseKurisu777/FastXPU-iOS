import SwiftUI

struct StudentWebScreen: View {
    let vm: AppViewModel
    let title: String
    private let source: Source
    @State private var page: Ui<StudentWebPage> = .idle
    @State private var attempt = 0
    @State private var waiting = true

    private enum Source {
        case route(String)
        case attachment(URL)
    }

    init(vm: AppViewModel, title: String, path: String) {
        self.vm = vm
        self.title = title
        source = .route(path)
    }

    init(vm: AppViewModel, attachment: URL) {
        self.vm = vm
        title = "附件预览"
        source = .attachment(attachment)
    }

    var body: some View {
        Group {
            switch page {
            case .ok(let page):
                WebViewContainer(url: page.url, referer: Const.wz, tag: "student-services",
                                 onFinish: { _ in waiting = false }, studentCookies: page.cookies,
                                 onFailure: { message in self.page = .err(message) })
                    .overlay {
                        if waiting {
                            ProgressView("正在打开学校页面…")
                                .padding(22)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Shape.m))
                                .allowsHitTesting(false)
                        }
                    }
            case .idle, .loading:
                ProgressView("正在登录学工…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .err(let message):
                ErrorBox(message: message) { attempt += 1 }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("重新加载", systemImage: "arrow.clockwise") { attempt += 1 }
                    .labelStyle(.iconOnly)
                    .disabled(page.isLoading)
            }
        }
        .task(id: attempt) {
            waiting = true
            page = .loading
            do {
                let api = try vm.studentServices()
                let opened: StudentWebPage
                switch source {
                case .route(let path): opened = try await api.studentPage(path: path)
                case .attachment(let url): opened = try await api.attachmentPage(url: url)
                }
                guard !Task.isCancelled else { return }
                page = .ok(opened)
            } catch {
                if !Task.isCancelled { page = .err(error.localizedDescription) }
            }
        }
    }
}

struct StudentSurveyScreen: View {
    let vm: AppViewModel
    private let workbench = "/h5/mobile/basicinfo/index/home/homeStudent"
    @State private var services: Ui<[StudentSurveyService]> = .idle
    @State private var search = ""
    @State private var retry = 0

    var body: some View {
        List {
            Section("问卷服务") {
                switch services {
                case .idle, .loading:
                    ProgressView("正在查找学工问卷…")
                case .err(let message):
                    Text(message).foregroundStyle(.secondary)
                    Button("重新加载") { retry += 1 }
                case .ok(let list):
                    let matches = list.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
                    if matches.isEmpty {
                        Text(list.isEmpty ? "可在学校学工工作台查看已开通的问卷。" : "没有匹配的问卷服务")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(matches) { service in
                        NavigationLink {
                            StudentWebScreen(vm: vm, title: service.name, path: service.path)
                        } label: {
                            HStack { ServiceIcon(symbol: "list.bullet.rectangle"); Text(service.name).font(.headline) }
                        }
                    }
                }
            }
            Section {
                NavigationLink {
                    StudentWebScreen(vm: vm, title: "学工工作台", path: workbench)
                } label: {
                    Label("打开学校学工工作台", systemImage: "rectangle.grid.2x2")
                }
            }
        }
        .campusList()
        .navigationTitle("学工问卷")
        .searchable(text: $search, prompt: "搜索问卷服务")
        .refreshable { await load() }
        .task(id: retry) { await load() }
    }

    private func load() async {
        guard !services.isLoading else { return }
        services = .loading
        do {
            let entries = try await vm.studentServices().surveyServices()
            services = Task.isCancelled ? .idle : .ok(entries)
        } catch {
            services = Task.isCancelled ? .idle : .err(error.localizedDescription)
        }
    }
}

struct InOutScreen: View {
    let vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var batches = [InOutBatch]()
    @State private var page = 0
    @State private var hasMore = true
    @State private var loading = false
    @State private var failure: String?

    var body: some View {
        List {
            if batches.isEmpty {
                Section {
                    if loading {
                        ProgressView("正在读取批次…")
                    } else if failure == nil, page > 0 {
                        Label("暂无离返校批次", systemImage: "calendar")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(batches) { batch in
                Section {
                    if batch.showsDeparture { direction(batch, returning: false) }
                    if batch.showsReturn { direction(batch, returning: true) }
                    if !batch.showsDeparture && !batch.showsReturn {
                        Text("此批次没有可用的办理项").foregroundStyle(.secondary)
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Label(batch.name, systemImage: "calendar").font(.headline)
                        Spacer(minLength: 8)
                        Text(status(batch.state))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(batch.state == 1 ? Color.accentColor : .secondary)
                    }
                    .textCase(nil)
                    .accessibilityElement(children: .combine)
                }
            }

            if let failure {
                Section {
                    Text(failure).font(.footnote).foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }
                }
            } else if page > 0, hasMore {
                Button {
                    Task { await load() }
                } label: {
                    if loading { ProgressView() } else { Text("加载更多批次") }
                }
                .pressable().disabled(loading)
            }
            Section {
                NavigationLink {
                    StudentWebScreen(vm: vm, title: "办理离返校", path: "/h5/mobile/campushInOut/index/apply")
                } label: {
                    Label("打开学校办理页", systemImage: "arrow.up.right.square")
                }
            }
        }
        .campusList()
        .navigationTitle("离返校")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .refreshable { await load(replacing: true) }
        .task { if page == 0 { await load() } }
    }

    private func direction(_ batch: InOutBatch, returning: Bool) -> some View {
        let start = returning ? batch.backStartDate : batch.vacationStartDate
        let end = returning ? batch.backEndDate : batch.vacationEndDate
        let heading = returning ? "返校" : "离校"
        return NavigationLink {
            StudentWebScreen(vm: vm, title: heading, path: batch.detailPath(returning: returning))
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(heading).font(.body.weight(.medium))
                    if !start.isEmpty || !end.isEmpty {
                        Text([start, end].filter { !$0.isEmpty }.joined(separator: " 至 "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: returning ? "arrow.turn.down.left" : "arrow.turn.up.right")
                    .foregroundStyle(Color.accentColor)
            }
        }
    }

    private func status(_ state: Int) -> String {
        switch state {
        case 0: "未开始"
        case 1: "进行中"
        case 2: "已结束"
        default: "查看批次"
        }
    }

    private func load(replacing: Bool = false) async {
        guard !loading else { return }
        loading = true
        failure = nil
        defer { loading = false }
        let requestPage = replacing ? 1 : page + 1
        do {
            let result = try await vm.studentServices().inOutBatches(page: requestPage)
            guard !Task.isCancelled else { return }
            if replacing { batches.removeAll() }
            var seen = Set(batches.map(\.id))
            let added = result.batches.filter { seen.insert($0.id).inserted }
            batches.append(contentsOf: added)
            page = requestPage
            hasMore = result.hasMore && !added.isEmpty
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}
