import SwiftUI

struct BathScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                codeCard
                statsCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("浴室")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            vm.loadWaterCode(force: true)
            vm.loadBathRecords()
        }
        .onAppear {
            vm.loadWaterCode()
            vm.loadBathRecords()
        }
    }

    private var codeCard: some View {
        SectionCard(padding: 16) {
            Text("洗澡用水码").font(.system(size: 13)).foregroundStyle(pal.inkSub)
            Spacer().frame(height: 12)
            switch vm.waterCode {
            case .ok(let c):
                // 9 位码按宽度均分，固定宽度在小屏上会截掉末位
                HStack(spacing: 4) {
                    ForEach(Array(c.bookCode), id: \.self) { ch in
                        Text(String(ch))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(pal.accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(pal.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                Spacer().frame(height: 10)
                Text("剩余重置次数 \(c.resetCount)")
                    .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                    .frame(maxWidth: .infinity)
                Spacer().frame(height: 14)
                HStack(spacing: 10) {
                    GhostButton("刷新") { vm.loadWaterCode() }
                    PrimaryButton("重置码") { vm.resetWaterCode() }
                }
            case .idle, .loading:
                Loading(text: "正在取码…").frame(height: 120)
            case .err(let m):
                Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                Spacer().frame(height: 10)
                GhostButton("重试") { vm.loadWaterCode() }
            }
        }
    }

    private var statsCard: some View {
        SectionCard {
            CardTitle(text: "洗澡统计", trailing: vm.bathRecords.value.map { "\($0.count) 个月" })
            Spacer().frame(height: 10)
            switch vm.bathRecords {
            case .ok(let months):
                let all = BathStat.flat(months)
                let total = BathStat.sum(all)
                let seconds = all.reduce(0) { $0 + $1.usedTime }
                HStack {
                    Stat(label: "总花费", value: String(format: "%.2f", total), unit: "元")
                    Spacer()
                    Stat(label: "次数", value: "\(all.count)", unit: "次")
                    Spacer()
                    Stat(label: "总时长", value: BathStat.dur(seconds), unit: "")
                }
                if let newest = months.first?.month, let oldest = months.last?.month {
                    Spacer().frame(height: 6)
                    Text("记录范围 \(oldest) ~ \(newest) · 共 \(months.count) 个月")
                        .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                let top = BathStat.byDevice(all)
                if !top.isEmpty {
                    Spacer().frame(height: 10)
                    ThinDivider()
                    Spacer().frame(height: 4)
                    ForEach(Array(top.prefix(3).enumerated()), id: \.offset) { i, d in
                        HStack {
                            Text("\(i + 1)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(pal.inkFaint)
                                .frame(width: 18, alignment: .leading)
                            Text(d.name).font(.system(size: 13)).foregroundStyle(pal.ink).lineLimit(1)
                            Spacer()
                            Text(String(format: "%.2f", d.amount))
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(pal.ink)
                            Text("\(d.count) 次").font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                        }
                        .padding(.vertical, 6)
                    }
                }
                Spacer().frame(height: 6)
                NavigationLink { BathStatsScreen(vm: vm) } label: {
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
                GhostButton("重试") { vm.loadBathRecords() }
            }
        }
    }
}
