import Foundation

enum CardSync {
    static func authFailure(_ text: String) -> Bool {
        let message = text.lowercased()
        return ["token", "ticket", "未签发一卡通", "未登录", "登录失效", "登录过期",
                "会话失效", "会话过期", "重新登录", "授权失败", "sso"].contains(where: message.contains)
    }

    enum Status { case matched, waiting, unverified }

    // 预计金额只用于核验，绝不当成服务端返回的余额展示。
    static func status(actual: Int, expected: Int?, elapsed: TimeInterval) -> Status {
        guard let expected, expected != actual else { return .matched }
        return elapsed < 20 ? .waiting : .unverified
    }

    static func expected(previous: Int?, amounts: [Int], recharge: Bool) -> Int? {
        previous.map { $0 + (recharge ? 1 : -1) * amounts.reduce(0, +) }
    }
}
