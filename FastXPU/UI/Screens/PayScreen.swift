import SwiftUI
import UIKit

struct PayScreen: View {
    @ObservedObject var vm: AppViewModel
    var onRecharge: () -> Void = {}
    @Environment(\.pal) private var pal

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                codeCard
                cardInfo
                statsCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("付款码")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("充值", action: onRecharge)
            }
        }
        .refreshable { loadAll() }
        .onAppear {
            loadAll()
            UIApplication.shared.isIdleTimerDisabled = true
            vm.startPayWatch()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            vm.stopPayWatch()
        }
        .task {
            // 付款码 60 秒自动刷新
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { break }
                await MainActor.run { vm.loadPayCode() }
            }
        }
    }

    private func loadAll() {
        vm.loadPayCode()
        vm.loadCardUser()
        // 默认拉 90 天，接口报错自动回退 30 天
        vm.loadTradesRange(days: 90)
    }

    private var codeCard: some View {
        SectionCard(padding: 16) {
            switch vm.payCode {
            case .ok(let p):
                HStack {
                    Text("校园卡付款码").font(.system(size: 13)).foregroundStyle(pal.inkSub)
                    Spacer()
                    Text(p.userName).font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                }
                Spacer().frame(height: 10)
                QrView(content: p.qrcode)
                    .frame(width: 200, height: 200)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Spacer().frame(height: 8)
                Text(p.qrcode)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(pal.inkFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)
                Spacer().frame(height: 2)
                Text("每 60 秒自动刷新")
                    .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                    .frame(maxWidth: .infinity)
            case .idle, .loading:
                Loading(text: "正在取码…").frame(height: 200)
            case .err(let m):
                Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                Spacer().frame(height: 10)
                GhostButton("重试") { vm.loadPayCode() }
            }
        }
    }

    private var cardInfo: some View {
        SectionCard {
            CardTitle(text: "校园卡", trailing: vm.cardUser.value?.idSerial)
            Spacer().frame(height: 12)
            switch vm.cardUser {
            case .ok(let c):
                HStack {
                    Stat(label: "余额", value: c.balance.isEmpty ? "0.00" : c.balance, unit: "元")
                    Spacer()
                    Stat(label: "单笔限额", value: c.maxAmtQrcode.isEmpty ? "-" : c.maxAmtQrcode, unit: "元")
                    Spacer()
                    Stat(label: "单日限额", value: c.maxAmtTotalQrcode.isEmpty ? "-" : c.maxAmtTotalQrcode, unit: "元")
                }
                Spacer().frame(height: 10)
                ThinDivider()
                Spacer().frame(height: 8)
                InfoGrid(pairs: [
                    ("状态", c.accStatusName), ("二维码", c.qrcodeStatusName),
                    ("院系", c.departName), ("身份", c.positionName),
                    ("有效期", c.effectDate), ("卡号", c.accNo),
                ])
            case .idle, .loading:
                Loading().frame(height: 90)
            case .err(let m):
                Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
            }
        }
    }

    private var statsCard: some View {
        SectionCard {
            CardTitle(text: "消费统计",
                      trailing: vm.tradesDays > 0 ? "近 \(vm.tradesDays) 天" : nil)
            Spacer().frame(height: 10)
            switch vm.trades {
            case .ok(let list):
                let spends = TradeStat.spends(list)
                let total = TradeStat.sum(spends)
                let span = max(1, vm.tradesDays)
                HStack {
                    Stat(label: "消费总额", value: String(format: "%.2f", total), unit: "元")
                    Spacer()
                    Stat(label: "笔数", value: "\(spends.count)", unit: "笔")
                    Spacer()
                    Stat(label: "日均", value: String(format: "%.2f", total / Double(span)), unit: "元")
                }
                let top = TradeStat.byMerchant(spends)
                if !top.isEmpty {
                    Spacer().frame(height: 10)
                    ThinDivider()
                    Spacer().frame(height: 4)
                    ForEach(Array(top.prefix(3).enumerated()), id: \.offset) { i, m in
                        HStack {
                            Text("\(i + 1)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(pal.inkFaint)
                                .frame(width: 18, alignment: .leading)
                            Text(m.name).font(.system(size: 13)).foregroundStyle(pal.ink).lineLimit(1)
                            Spacer()
                            Text(String(format: "%.2f", m.amount))
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(pal.ink)
                            Text("\(m.count) 笔").font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                        }
                        .padding(.vertical, 6)
                    }
                }
                Spacer().frame(height: 6)
                NavigationLink { TradeStatsScreen(vm: vm) } label: {
                    HStack {
                        Text("查看详细统计")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(pal.accent)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(pal.inkFaint)
                    }
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .pressable()
            case .idle, .loading:
                Loading().frame(height: 90)
            case .err(let m):
                Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                Spacer().frame(height: 8)
                GhostButton("重试") { vm.loadTradesRange(days: 90) }
            }
        }
    }
}

/// 紧凑信息块：两列 key-value，标签小字在上、值在下
struct InfoGrid: View {
    let pairs: [(String, String)]
    @Environment(\.pal) private var pal

    private var rows: [[(String, String)]] {
        stride(from: 0, to: pairs.count, by: 2).map {
            Array(pairs[$0..<min($0 + 2, pairs.count)])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, p in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.0)
                                .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                            Text(p.1.isEmpty ? "-" : p.1)
                                .font(.system(size: 13)).foregroundStyle(pal.ink)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if row.count == 1 { Color.clear.frame(maxWidth: .infinity) }
                }
            }
        }
    }
}
