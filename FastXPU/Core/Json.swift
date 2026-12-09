import Foundation

/// 轻量 JSON 包装，语义对齐 Android 侧的 org.json（optString / optInt / optJSONObject）。
final class JO {
    let raw: Any?

    init(_ any: Any?) { raw = any }

    static func parse(_ s: String) -> JO? {
        guard let d = s.data(using: .utf8), !d.isEmpty else { return nil }
        return parseData(d)
    }

    static func parseData(_ d: Data) -> JO? {
        guard let any = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) else { return nil }
        return JO(any)
    }

    var dict: [String: Any]? { raw as? [String: Any] }
    var list: [JO] {
        if let a = raw as? [Any] { return a.map { JO($0) } }
        return []
    }
    var isNull: Bool { raw == nil || raw is NSNull }
    var count: Int {
        if let a = raw as? [Any] { return a.count }
        if let d = raw as? [String: Any] { return d.count }
        return 0
    }

    subscript(i: Int) -> JO {
        if let a = raw as? [Any], i >= 0, i < a.count { return JO(a[i]) }
        return JO(nil)
    }

    func has(_ k: String) -> Bool { dict?[k] != nil && !(dict?[k] is NSNull) }

    func value(_ k: String) -> Any? {
        guard let v = dict?[k], !(v is NSNull) else { return nil }
        return v
    }

    func str(_ k: String) -> String { JO.toStr(value(k)) }

    func int(_ k: String) -> Int {
        if let n = value(k) as? NSNumber { return n.intValue }
        if let s = value(k) as? String { return Int(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
    }

    func dbl(_ k: String) -> Double {
        if let n = value(k) as? NSNumber { return n.doubleValue }
        if let s = value(k) as? String { return Double(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
    }

    func bool(_ k: String) -> Bool {
        if let n = value(k) as? NSNumber { return n.boolValue }
        if let s = value(k) as? String { return s == "true" || s == "1" }
        return false
    }

    func obj(_ k: String) -> JO { JO(value(k)) }
    func objOrNil(_ k: String) -> JO? { value(k) == nil ? nil : JO(value(k)) }
    func arr(_ k: String) -> [JO] {
        if let a = value(k) as? [Any] { return a.map { JO($0) } }
        return []
    }

    /// 元素可能是对象也可能是字符串
    func arrAny(_ k: String) -> [JO] {
        guard let a = value(k) as? [Any] else { return [] }
        return a.map { JO($0) }
    }

    static func toStr(_ v: Any?) -> String {
        switch v {
        case nil: return ""
        case is NSNull: return ""
        case let s as String: return s
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            let d = n.doubleValue
            if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
            return String(describing: n)
        case let a as [Any]: return "[" + a.map { toStr($0) }.joined(separator: ",") + "]"
        case let d as [String: Any]:
            if let data = try? JSONSerialization.data(withJSONObject: d),
               let s = String(data: data, encoding: .utf8) { return s }
            return ""
        default: return String(describing: v!)
        }
    }

    var asString: String { JO.toStr(raw) }

    /// 字典转 JSON 字符串，失败时给空对象
    static func stringify(_ d: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(d),
              let data = try? JSONSerialization.data(withJSONObject: d),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    var asInt: Int {
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) ?? 0 }
        return 0
    }
    var asDouble: Double {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) ?? 0 }
        return 0
    }
}

struct XpuError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}
