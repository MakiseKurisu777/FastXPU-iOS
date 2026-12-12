import SwiftUI

struct BathScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                codeCard
                BathWeekCard(phase: vm.bathRecords, asOf: vm.bathRecordsAsOf, retry: vm.loadBathRecords)
                historyCard
            }
            .screenContent()
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("浴室")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                RefreshNow {
                    vm.loadWaterCode(force: true)
                    await vm.refreshBathRecords(manual: true)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            vm.loadWaterCode(force: true)
            await vm.refreshBathRecords()
        }
        .task {
            if case .idle = vm.waterCode { vm.loadWaterCode() }
            if case .idle = vm.bathRecords { await vm.refreshBathRecords() }
        }
        .confirmationDialog("重置用水码", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("重置用水码", role: .destructive) { vm.resetWaterCode() }
        } message: {
            Text("重置会消耗一次重置次数。")
        }
    }

    private var codeCard: some View {
        SectionCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack { ServiceIcon(symbol: "shower.fill"); CardTitle(text: "洗浴用水码") }
                switch vm.waterCode {
                case .ok(let code):
                    HStack(spacing: 4) {
                        ForEach(Array(code.bookCode.enumerated()), id: \.offset) { _, character in
                            Text(String(character))
                                .font(.title2.weight(.semibold)).monospacedDigit()
                                .minimumScaleFactor(0.55)
                                .lineLimit(1)
                                .foregroundStyle(pal.accent)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(pal.accentSoft, in: RoundedRectangle(cornerRadius: Shape.s))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("用水码 \(code.bookCode.map(String.init).joined(separator: " "))")

                    LabeledContent("剩余重置次数", value: "\(code.resetCount)").font(.footnote)
                    MetricRow {
                        GhostButton("刷新") { vm.loadWaterCode(force: true) }
                        GhostButton("重置码", enabled: code.resetCount > 0) { confirmReset = true }
                    }
                case .idle, .loading:
                    ProgressView("正在读取用水码…").font(.subheadline)
                case .err(let message):
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("重新读取用水码") { vm.loadWaterCode(force: true) }
                }
            }
        }
    }

    private var historyCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "洗浴总统计")
                switch vm.bathRecords {
                case .ok(let months):
                    BathMetrics(records: BathStat.flat(months), totals: true)
                case .idle, .loading:
                    ProgressView("正在读取洗浴历史…").font(.subheadline)
                case .err(let message):
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("重新读取洗浴历史", action: vm.loadBathRecords)
                }
                Divider()
                NavigationLink { BathStatsScreen(vm: vm) } label: {
                    Label("查看用水统计", systemImage: "chart.bar.xaxis")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .pressable()
            }
        }
    }
}
