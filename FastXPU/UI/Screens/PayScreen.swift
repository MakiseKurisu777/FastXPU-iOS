import SwiftUI
import UIKit

struct PayScreen: View {
    @ObservedObject var vm: AppViewModel
    var onRecharge: () -> Void = {}
    @Environment(\.pal) private var pal
    @Environment(\.scenePhase) private var scenePhase
    @State private var openedAt: ContinuousClock.Instant?

    private struct RefreshContext: Equatable {
        let phase: ScenePhase
        let revision: Int
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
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
                Button("充值", action: onRecharge)
            }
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
            if phase != .active { vm.stopPayWatch() }
        }
        .task(id: RefreshContext(phase: scenePhase, revision: vm.paySessionRevision)) {
            guard scenePhase == .active else { return }
            var ready = await vm.preparePayCode()
            // 先让 SwiftUI 显示已取到的二维码，再启动余额、流水和支付监听。
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            if vm.cardUser.value == nil { vm.loadCardUser() }
            if vm.recentTradesDay != CampusDate.key(.now) || vm.trades.value == nil {
                Task { await vm.loadTradeStatistics() }
            }
            if ready { vm.startPayWatch() }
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
                    Label("校园卡", systemImage: "creditcard")
                        .font(.headline)
                    Spacer()
                    Button("刷新付款码", systemImage: "arrow.clockwise") {
                        Task { await vm.preparePayCode(force: true) }
                    }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(vm.payCode.isLoading)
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
                Text("请出示给收银机扫码")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var cardInfo: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "卡片信息")
                switch vm.cardUser {
                case .ok(let card):
                    MetricRow {
                        Stat(label: "余额", value: card.balance.isEmpty ? "—" : card.balance, unit: "元")
                        Stat(label: "单笔限额", value: card.maxAmtQrcode.isEmpty ? "—" : card.maxAmtQrcode, unit: "元")
                        Stat(label: "单日限额", value: card.maxAmtTotalQrcode.isEmpty ? "—" : card.maxAmtTotalQrcode, unit: "元")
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
                NavigationLink { TradeStatsScreen(vm: vm) } label: {
                    Label("查看消费明细", systemImage: "chart.bar.xaxis")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .pressable()
            }
        }
    }
}
