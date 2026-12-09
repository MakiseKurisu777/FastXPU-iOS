import Foundation

struct XgAccount {
    var id: String
    var dlzh: String
    var name: String
    var roleId: String
    var puid: String
    var unitId: String
    var lastLoginTime: String
}

struct DormRoom: Equatable {
    var buildingName: String
    var roomId: String
    var roomName: String
    var roomType: String
    var totalBeds: Int
    var checkedBeds: Int
    var residents: [String]
    var surplusElectric: Double?
    var surplusGiveElectric: Double?
    var arrears: Double?
    var collectTime: String?
}

struct AirLease {
    var buildingName: String
    var roomName: String
    var agreementStatus: Int
    var paymentStatus: Int
}

/// 智慧学工 xpuxg（超星）。
/// SSO 落 cookie 后调 /pedestal/user/ermLogin 换 JWT，之后所有请求带 X-Token。
/// code === 20000 为成功。
@MainActor
final class XgApi {

    private let portalAt: String
    private let http = Http()
    private var token: String = ""
    /// 单飞：并发调用只走一次登录
    private var tokenTask: Task<String, Error>?

    init(portalAt: String) { self.portalAt = portalAt }

    /// 预加载：SSO + ermLogin 换 JWT
    func warm() async throws {
        _ = try await ensureToken()
    }

    private func ensureToken(force: Bool = false) async throws -> String {
        if force {
            token = ""
            tokenTask = nil
            http.cookies.clear()
        }
        if !token.isEmpty { return token }
        if let t = tokenTask { return try await t.value }
        let task = Task { try await self.fetchToken() }
        tokenTask = task
        do {
            let v = try await task.value
            token = v
            tokenTask = nil
            return v
        } catch {
            tokenTask = nil
            throw error
        }
    }

    private func fetchToken() async throws -> String {
        _ = try await Portal.sso(portalAt,
                                 entry: "\(Const.xg)/sfrz/oauth/login/\(Const.xgUnitId)?redirectUrl=",
                                 target: http)
        let r = try await http.get("\(Const.xg)/pedestal/user/ermLogin",
                                   headers: ["Referer": "\(Const.xg)/"])
        let j = JO.parse(r.body) ?? JO(nil)
        if j.int("code") != 20000 {
            let m = j.str("message")
            throw XpuError(m.isEmpty ? "智慧学工登录失败" : m)
        }
        let t = j.obj("data").str("token")
        if t.isEmpty { throw XpuError("智慧学工登录失败：没有 token") }
        return t
    }

    private func get(_ path: String, params: [String: String] = [:]) async throws -> JO {
        var body = try await getOnce(path, params: params, forceLogin: false)
        let first = JO.parse(body) ?? JO(nil)
        if first.int("code") != 20000 {
            LogStore.w("智慧学工 \(path) -> \(first.int("code"))，token 失效，重登后重试")
            body = try await getOnce(path, params: params, forceLogin: true)
        }
        let j = JO.parse(body) ?? JO(nil)
        if j.int("code") != 20000 {
            let m = j.str("message")
            throw XpuError(m.isEmpty ? "智慧学工请求失败: \(path)" : m)
        }
        return j.obj("data")
    }

    private func getOnce(_ path: String, params: [String: String], forceLogin: Bool) async throws -> String {
        _ = try await ensureToken(force: forceLogin)
        var q = ""
        if !params.isEmpty {
            q = "?" + params.map { "\(Portal.urlEnc($0.key))=\(Portal.urlEnc($0.value))" }.joined(separator: "&")
        }
        return try await http.get(Const.xg + path + q, headers: [
            "X-Token": token,
            "Referer": "\(Const.xg)/",
            "X-Requested-With": "XMLHttpRequest",
        ]).body
    }

    func accounts() async throws -> [XgAccount] {
        let a = try await get("/pedestal/user/getZhAndJsList").arr("userList")
        return a.map { o in
            XgAccount(id: o.str("id"), dlzh: o.str("dlzh"), name: o.str("xm"),
                      roleId: o.str("roleid"), puid: o.str("puid"),
                      unitId: o.str("unitId"), lastLoginTime: o.str("lastLoginTime"))
        }
    }

    private func parseRoom(_ o: JO) -> DormRoom {
        DormRoom(
            buildingName: o.str("buildingName"),
            roomId: o.str("roomId"),
            roomName: o.str("roomName"),
            roomType: o.str("roomType"),
            totalBeds: o.int("totalBeds"),
            checkedBeds: o.int("checkedBeds"),
            residents: o.arr("residentList").map { $0.asString },
            surplusElectric: o.has("surplusElectric") ? o.dbl("surplusElectric") : nil,
            surplusGiveElectric: o.has("surplusGiveElectric") ? o.dbl("surplusGiveElectric") : nil,
            arrears: o.has("arrears") ? o.dbl("arrears") : nil,
            collectTime: o.has("collectTime") ? o.str("collectTime") : nil
        )
    }

    /// 宿舍电费。学校未接电表时 surplusElectric / arrears 为 null。
    func electricity(pageNum: Int = 1, pageSize: Int = 10) async throws -> [DormRoom] {
        let d = try await get("/housemaster/sg/ElectricityBill/listDetails",
                              params: ["pageNum": "\(pageNum)", "pageSize": "\(pageSize)"])
        return d.arr("list").map { parseRoom($0) }
    }

    func airLease(pageNum: Int = 1, pageSize: Int = 10) async throws -> [AirLease] {
        let d = try await get("/housemaster/sg/ElectricityBill/listAirLease",
                              params: ["pageNum": "\(pageNum)", "pageSize": "\(pageSize)"])
        return d.arr("list").map { o in
            AirLease(buildingName: o.str("buildingName"), roomName: o.str("roomName"),
                     agreementStatus: o.int("agreementStatus"), paymentStatus: o.int("paymentStatus"))
        }
    }

    /// 辅导员名单，key 是 personId，value 是「姓名(工号)」。
    func counselors() async throws -> [String: String] {
        guard let m = try await get("/pedestal/common/teacher/getBjFdyList").objOrNil("map")?.dict else {
            return [:]
        }
        var out: [String: String] = [:]
        for (k, v) in m { out[k] = JO.toStr(v) }
        return out
    }
}
