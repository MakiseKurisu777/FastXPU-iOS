import Foundation

/// 只接受本次出示付款码或进入充值页以后、带有效时间的入账记录。
struct CardActivity {
    enum Kind { case payment, recharge }
    let kind: Kind
    let started: Date
    private var seen = Set<String>()

    init(_ kind: Kind, started: Date = .now) {
        self.kind = kind
        self.started = started
    }

    static func cents(_ raw: String) -> Int? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.range(of: #"^[+-]?[0-9]{1,10}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return NSDecimalNumber(decimal: amount * 100).intValue
    }

    static func timestamp(_ raw: String) -> Date? {
        guard let date = CampusDate.parseDay(raw) else { return nil }
        let time = raw.dropFirst(10).drop(while: { $0 == " " || $0 == "T" }).prefix(8)
        let parts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, let hour = Int(parts[0]), let minute = Int(parts[1]), let second = Int(parts[2]),
              (0..<24).contains(hour), (0..<60).contains(minute), (0..<60).contains(second) else { return nil }
        return date.addingTimeInterval(Double(hour * 3600 + minute * 60 + second))
    }

    mutating func consume(_ rows: [Trade], now: Date = .now, typedRecharge: Bool = false) -> [Int] {
        var result: [Int] = []
        for row in rows {
            guard let date = Self.timestamp(row.date), date >= started, date <= now.addingTimeInterval(2),
                  let amount = Self.cents(row.amt), amount != 0 else { continue }
            let label = row.merchantName + " " + row.summary
            guard !["退款","撤销","冲正","补助","补贴","失败","待支付","处理中","未支付","未到账"].contains(where: label.contains) else { continue }
            let topUp = ["充值","圈存","充卡"].contains(where: label.contains)
            switch kind {
            case .payment:
                guard amount < 0, !topUp,
                      !["浴室","淋浴","洗浴","澡堂"].contains(where: label.contains) else { continue }
            case .recharge:
                guard amount > 0, topUp || typedRecharge else { continue }
            }
            // 两种流水接口的流水号不一致，按时间和分值跨接口去重。
            let id = "\(Int(date.timeIntervalSince1970))|\(amount)"
            if seen.insert(id).inserted { result.append(abs(amount)) }
        }
        return result
    }
}
