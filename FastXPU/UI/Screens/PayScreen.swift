import SwiftUI
import UIKit

struct PayScreen: View {
    @ObservedObject var vm: AppViewModel
    let onSpending: () -> Void
    @State private var showingRecharge = false
    @Environment(\.pal) private var pal
    @Environment(\.scenePhase) private var scenePhase
    @State private var openedAt: ContinuousClock.Instant?

    private struct RefreshContext: Equatable {
        let phase: ScenePhase
        let revision: Int
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                codeCard
                cardInfo
                TimelineView(.everyMinute) { context in
                    let today = CampusDate.key(context.date)
                    TradePeriodCard(phase: vm.recentTradesDay == today ? vm.recentTrades : .loading,
                                    date: context.date) {
                        Task { await vm.loadTradeStatistics() }
                    }
                    .task(id: today) {
                        if vm.payCode.value != nil, vm.recentTradesDay != today {
                            await vm.loadTradeStatistics()
                        }
                    }
                }
                totalStats
            }
            .screenContent(maxWidth: 620)
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("付款码")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("充值") {
                    vm.openOfficialRecharge()
                    showingRecharge = true
                }
            }
        }
        // 两种入口共用当前导航栈，按钮关闭和侧滑返回都触发到账核验。
        .navigationDestination(isPresented: $showingRecharge) {
            switch vm.official {
            case .ok(let page):
                OfficialWebView(page: page) { vm.clearOfficial() }
            case .idle, .loading:
                Loading(text: "正在准备官方充值页…")
            case .err(let message):
                ErrorBox(message: message) { vm.openOfficialRecharge() }
            }
        }
        .onChange(of: showingRecharge) { _, presented in
            if !presented { vm.clearOfficial() }
        }
        .refreshable {
            await vm.preparePayCode(force: true)
            vm.loadCardUser()
            await vm.loadTradeStatistics()
        }
        .onAppear {
            openedAt = .now
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            vm.stopPayWatch()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { vm.stopPayWatch(pause: true) }
        }
        .task(id: RefreshContext(phase: scenePhase, revision: vm.paySessionRevision)) {
            guard scenePhase == .active else { return }
            vm.loadCardUser()
            vm.startPayWatch()
            var ready = await vm.preparePayCode()
            guard !Task.isCancelled else { return }
            if ready { vm.startPayWatch() }
            // 历史统计延后读取，避免阻塞首屏。
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            if vm.recentTradesDay != CampusDate.key(.now) || vm.trades.value == nil {
                Task { await vm.loadTradeStatistics() }
            }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: ready ? vm.paymentRefreshDelay : .seconds(8))
                } catch { return }
                ready = await vm.preparePayCode(force: true)
                guard !Task.isCancelled else { return }
                if ready { vm.startPayWatch() }
            }
        }
    }

    private func logFirstDisplayIfReady() {
        guard let openedAt, vm.payCode.value != nil else { return }
        LogStore.ui("付款码图像进入页面：\(openedAt.duration(to: .now))")
        self.openedAt = nil
    }

    private var codeCard: some View {
        SectionCard(padding: 16) {
            VStack(spacing: 10) {
                HStack {
                    ServiceIcon(symbol: "creditcard.fill")
                    Text("校园卡")
                        .font(.headline)
                    Spacer()
                    Button("刷新付款码", systemImage: "arrow.clockwise") {
                        Task { await vm.preparePayCode(force: true) }
                    }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .pressable().disabled(vm.payCode.isLoading)
                }
                switch vm.payCode {
                case .ok(let image):
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 208, maxHeight: 208)
                        .padding(16)
                        .background(.white, in: RoundedRectangle(cornerRadius: Shape.m))
                        .accessibilityLabel("校园卡付款二维码")
                        .task {
                            await Task.yield()
                            logFirstDisplayIfReady()
                        }
                case .idle, .loading:
                    Loading(text: "正在取码…").frame(minHeight: 240)
                case .err(let message):
                    VStack(spacing: 8) {
                        Text(message).font(.callout).foregroundStyle(pal.bad)
                        Button("重试") { Task { await vm.preparePayCode(force: true) } }
                            .buttonStyle(.bordered)
                    }
                    .frame(minHeight: 240)
                }
                Label("请出示给收银机扫码", systemImage: "viewfinder")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var cardInfo: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "卡片信息", trailing: "人民币")
                switch vm.cardUser {
                case .ok(let card):
                    MetricRow {
                        Stat(label: vm.balancePending ? "余额待更新" : vm.balanceUnverified ? "上次查询" : "余额", value: vm.balancePending ? "—" : card.balance, unit: "元")
                        Stat(label: "单笔限额", value: card.maxAmtQrcode.isEmpty ? "—" : card.maxAmtQrcode, unit: "元")
                        Stat(label: "单日限额", value: card.maxAmtTotalQrcode.isEmpty ? "—" : card.maxAmtTotalQrcode, unit: "元")
                    }
                    if vm.balanceUnverified {
                        Text("余额与流水不一致，请核对学校账单后再支付。")
                            .font(.footnote.bold()).foregroundStyle(pal.bad)
                    }
                    if let checked = vm.balanceChecked {
                        HStack {
                            Text(vm.balancePending ? "待更新 · 上次查询" : "余额查询")
                            Text(checked, format: .dateTime.month().day().hour().minute().second())
                            Spacer()
                            Button("刷新") { vm.loadCardUser() }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                case .idle, .loading:
                    ProgressView("正在读取卡片信息…").font(.subheadline)
                case .err(let message):
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("重新读取卡片信息") { vm.loadCardUser() }
                }
            }
        }
    }

    private var totalStats: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "总消费统计")
                switch vm.trades {
                case .ok(let history):
                    let spends = TradeStat.spends(history.rows)
                    let total = TradeStat.sum(spends)
                    MetricRow {
                        Stat(label: "消费总额", value: TradeStat.yuan(total), unit: "元")
                        Stat(label: "消费笔数", value: "\(spends.count)", unit: "笔")
                        Stat(label: "平均每笔", value: TradeStat.yuan(total / Double(max(1, spends.count))), unit: "元")
                    }
                    if !history.isComplete {
                        Text("当前只取得部分历史流水").font(.footnote).foregroundStyle(.secondary)
                    }
                case .idle, .loading:
                    ProgressView("正在读取消费历史…").font(.subheadline)
                case .err(let message):
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("重新读取消费历史") { Task { await vm.loadTradeStatistics() } }
                }

                Divider()
                Button(action: onSpending) {
                    Label("查看消费分析与明细", systemImage: "chart.bar.xaxis")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .pressable()
            }
        }
    }
}
