import Foundation

struct WzUser {
    var id: String
    var name: String
    var number: String
    var college: String
    var major: String
    var classes: String
    var degree: String
    var gender: String
    var nation: String
    var phone: String
    var email: String
    var avatar: String
    var area: String
    var dorm: String
    var location: String
    var dormId: String
    var puid: String
    var inSchool: Int
}

/// 签到围栏：shape 0 圆（lat/lng/radius） 1 多边形（data）
struct SignArea: Equatable, Codable {
    var id: String
    var name: String
    var latitude: Double
    var longitude: Double
    var radius: Int
    var shape: Int
}

/// 一条签到。
/// signMode  0 现场 / 1 校区 / 2 定位 / 3 宿舍
/// signMethod 0 蓝牙 / 1 动态二维码 / 2 静态二维码 / 3 扫码器（仅 signMode=0 时有意义）
/// signStatus 0 未开始 / 1 进行中 / 2 已结束
/// type      0 未签 / 1 已签 / 2 已请假
struct SignItem: Equatable, Codable {
    var id: String
    var signId: String
    var schoolId: String
    var signTitle: String
    var signMode: Int
    var signMethod: Int
    var signStatus: Int
    var type: Int
    var start: Int64
    var end: Int64
    var date: Int64
    var createName: String
    var createCollege: String
    var head: String
    var signContext: String
    var area: String
    var areas: [SignArea]
    var qrCode: Int
    var isTeacher: Int
    var enableReason: Int
    var latitude: Double
    var longitude: Double
}

struct Leave: Equatable {
    var id: String
    var leaveType: String
    var leaveTypeId: String
    var beginTime: String
    var finalTime: String
    var reason: String
    var status: Int
    var isOutSchool: Int
    var destination: String
}

struct LeaveType: Equatable {
    var id: String
    var name: String
    var icon: String
    var seq: Int
    var commitmentName: String
    var commitmentContext: String
    var isRepairLeave: Int
    var isSend: Int
}

struct LeaveApprove: Equatable {
    var name: String
    var userType: String
    var avatar: String
    var isPass: Int
    var level: Int
    var context: String
    var createTime: String
    var college: String
}

struct LeaveField: Equatable {
    var id: String
    var field: String
    var name: String
    var type: Int
    var required: Bool
    var seq: Int
    var placeholder: String
    var maxLength: Int
}

struct LeaveDetail: Equatable {
    var id: String
    var leaveType: String
    var leaveTypeId: String
    var beginTime: String
    var endTime: String
    var reason: String
    var status: Int
    var isOutSchool: Int
    var outSchoolType: Int
    var destination: String
    var emergencyContact: String
    var leaveLocation: String
    var teacherName: String
    var teacherPhone: String
    var submitTime: String
    var attachments: [URL]
    var terminatedBy: String
    var terminatedAt: String
    var name: String
    var number: String
    var college: String
    var classesName: String
    var major: String
    var dorm: String
    var location: String
    var area: String
    var avatar: String
    var approves: [LeaveApprove]
    var fields: [LeaveField]
}

struct LeaveTrip: Identifiable {
    var id: String
    var vehicle: String
    var number: String
    var station: String
    var startTime: String
    var endTime: String
    var startCity: String
    var endCity: String

    init(_ row: JO) {
        id = row.str("id")
        vehicle = row.str("vehicle")
        number = row.str("number")
        station = row.str("station")
        startTime = row.str("startTime").replacingOccurrences(of: "T", with: " ")
        endTime = row.str("endTime").replacingOccurrences(of: "T", with: " ")
        startCity = row.str("startCity")
        endCity = row.str("endCity")
    }
}

/// 请假凭证：qrcode 字段就是二维码内容，官方每 50 秒刷新一次
struct LeaveProof: Equatable {
    var id: String
    var qrcode: String
    var name: String
    var number: String
    var college: String
    var grade: String
    var area: String
    var type: String
    var start: String
    var end: String
    var teacher: String
    var emergency: String
    var outSchoolLocation: String
    var isOutSchool: Int
    var logo: String
}

/// 选好类型和时段后拿到的动态表单 + 审批人
struct LeaveSetting: Equatable {
    var id: String
    var outSchoolType: Int
    var teachers: [(name: String, userId: String, userType: String)]
    var fields: [LeaveField]

    static func == (a: LeaveSetting, b: LeaveSetting) -> Bool {
        a.id == b.id && a.outSchoolType == b.outSchoolType && a.fields == b.fields
            && a.teachers.map(\.name) == b.teachers.map(\.name)
    }
}

/// 请假用的校区围栏。shape 0 圆（latitude/longitude/radius） 1 多边形（polygon）
struct LeaveArea: Equatable {
    var id: String
    var name: String
    var shape: Int
    var latitude: Double
    var longitude: Double
    var radius: Int
    var polygonJson: String
    /// 原始对象，销假时原样序列化回去当 terminateGPS
    var raw: String
}

struct FenceArea {
    var id: String
    var name: String
    var city: String
    var district: String
    var latitude: Double
    var longitude: Double
    var radius: Int
}

struct InOutBatch: Identifiable {
    var id: String
    var recordID: String
    var name: String
    var vacationStartDate: String
    var vacationEndDate: String
    var backStartDate: String
    var backEndDate: String
    var state: Int
    var vacationState: Int
    var backState: Int
    var showsDeparture: Bool
    var showsReturn: Bool

    func detailPath(returning: Bool) -> String {
        let base = "/h5/mobile/campushInOut/index/apply"
        let status = returning ? backState : vacationState
        // 未申请的批次从官方列表进入，保留承诺书、日期范围和校方动态表单。
        guard status != 0, !recordID.isEmpty else { return base }
        let detail = returning ? "backDetail" : "leaveDetail"
        return "\(base)/\(detail)?batchId=\(Portal.urlEnc(id))&id=\(Portal.urlEnc(recordID))&state=\(status)"
    }
}

struct StudentWebPage {
    let url: URL
    let cookies: [Cookie]
}

struct StudentSurveyService: Identifiable {
    let id: String
    let name: String
    let path: String
}

struct NoticeCounts: Equatable {
    var count1: Int
    var count2: Int
    var count3: Int
    var count4: Int
}

/// 学工系统 wzxy。鉴权只靠 SSO 落的 JWSESSION cookie，返回 {code:0,message,data}。
@MainActor
final class WzApi {

    private let portalAt: String
    private let http = Http()
    private let referer = "\(Const.wz)/h5/mobile/basicinfo/index/webview/index"
    private var sessionTask: Task<Void, Error>?

    init(portalAt: String) { self.portalAt = portalAt }

    /// 预加载：只走 SSO 拿 JWSESSION
    func warm() async throws {
        try await ensureSession()
    }

    func studentPage(path: String) async throws -> StudentWebPage {
        guard var requested = URLComponents(string: path), requested.scheme == nil,
              requested.host == nil, requested.path.hasPrefix("/h5/mobile/") else {
            throw XpuError("学工页面地址不可用")
        }
        // 学工登录会把传入路径放进 OAuth state，子页面查询的 &id、&state 会在这里丢失。
        let detailQuery = requested.percentEncodedQueryItems ?? []
        let fragment = requested.percentEncodedFragment
        requested.percentEncodedQuery = nil
        requested.percentEncodedFragment = nil
        guard let entry = requested.string else { throw XpuError("学工页面地址不可用") }
        let fresh = Http()
        let finalUrl = try await Portal.sso(
            portalAt,
            entry: "\(Const.wz)/basicinfo/mobile/login/oauthXpu?path=" + Portal.urlEnc(entry),
            target: fresh
        )
        let schoolHost = URL(string: Const.wz)?.host
        guard var landed = URLComponents(string: finalUrl), landed.scheme == "https",
              let host = landed.host, host == schoolHost || host == "webvpn.xpu.edu.cn",
              landed.path.contains("/h5/mobile/") else {
            throw XpuError("学校未返回学工页面，请重试")
        }
        if !detailQuery.isEmpty || fragment != nil {
            let route = "/" + requested.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let landing = "/" + landed.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard landing == route || (host == "webvpn.xpu.edu.cn" && landing.hasSuffix(route)) else {
                throw XpuError("学校跳转到了其他页面，请从学工入口重新打开")
            }
            let names = Set(detailQuery.map(\.name))
            let landingQuery = (landed.percentEncodedQueryItems ?? []).filter { !names.contains($0.name) }
            if !detailQuery.isEmpty { landed.percentEncodedQueryItems = landingQuery + detailQuery }
            if let fragment { landed.percentEncodedFragment = fragment }
        }
        guard let url = landed.url else { throw XpuError("学校未返回有效的学工页面") }
        return StudentWebPage(url: url, cookies: fresh.cookies.all())
    }

    func attachmentPage(url: URL) async throws -> StudentWebPage {
        guard attachmentURLs(url.absoluteString).contains(url) else { throw XpuError("学校附件地址不可用") }
        if url.host == URL(string: Const.wz)?.host {
            try await ensureSession()
            guard let destination = URL(string: WebVpn.rewrite(url.absoluteString)),
                  destination.scheme == "https" else { throw XpuError("学校附件地址不可用") }
            return StudentWebPage(url: destination, cookies: http.cookies.all())
        }
        return StudentWebPage(url: url, cookies: [])
    }

    private func ensureSession() async throws {
        if let sessionTask { return try await sessionTask.value }
        if let cookie = http.cookies.find("JWSESSION"), cookie.expires.map({ $0 > Date() }) ?? true { return }
        let task = Task {
            _ = try await Portal.sso(
                portalAt,
                entry: "\(Const.wz)/basicinfo/mobile/login/oauthXpu?path="
                    + Portal.urlEnc("/h5/mobile/leave2/index/publish"),
                target: http
            )
            guard http.cookies.find("JWSESSION") != nil else { throw XpuError("学校未返回学工会话") }
        }
        sessionTask = task
        defer { sessionTask = nil }
        try await task.value
    }

    private func unwrap(_ body: String) async throws -> JO {
        let j = JO.parse(body) ?? JO(nil)
        let code = j.dict?["code"] == nil ? -1 : j.int("code")
        if code == 102 || code == 103 {
            throw XpuError("学工会话已过期，请重试")
        }
        if code != 0 {
            let m = j.str("message")
            throw XpuError(m.isEmpty ? "学工请求失败" : m)
        }
        return j.objOrNil("data") ?? JO([String: Any]())
    }

    private func query(_ params: [String: String]) -> String {
        if params.isEmpty { return "" }
        return "?" + params.map { "\(Portal.urlEnc($0.key))=\(Portal.urlEnc($0.value))" }.joined(separator: "&")
    }

    @discardableResult
    private func get(_ path: String, params: [String: String] = [:]) async throws -> JO {
        try await ensureSession()
        let issued = http.cookies.find("JWSESSION")?.value
        let url = Const.wz + path + query(params)
        let headers = ["Referer": referer, "X-Requested-With": "XMLHttpRequest"]
        var r = try await http.get(url, headers: headers)
        if let code = JO.parse(r.body)?.int("code"), code == 102 || code == 103 {
            if sessionTask == nil, http.cookies.find("JWSESSION")?.value == issued { http.cookies.clear() }
            try await ensureSession()
            r = try await http.get(url, headers: headers)
        }
        return try await unwrap(r.body)
    }

    @discardableResult
    private func post(_ path: String, payload: [String: Any] = [:]) async throws -> JO {
        try await postQ(path, params: [:], payload: payload)
    }

    @discardableResult
    private func postQ(_ path: String, params: [String: String], payload: [String: Any]) async throws -> JO {
        try await ensureSession()
        let issued = http.cookies.find("JWSESSION")?.value
        let r = try await http.postJson(
            Const.wz + path + query(params), json: JO.stringify(payload),
            headers: ["Referer": referer, "X-Requested-With": "XMLHttpRequest"]
        )
        if let code = JO.parse(r.body)?.int("code"), code == 102 || code == 103,
           sessionTask == nil, http.cookies.find("JWSESSION")?.value == issued { http.cookies.clear() }
        return try await unwrap(r.body)
    }

    private func arr(_ v: JO) -> [JO] { v.raw is [Any] ? v.list : [] }
    private func obj(_ v: JO) -> JO { v.raw is [String: Any] ? v : JO([String: Any]()) }

    func user() async throws -> WzUser {
        let o = obj(try await get("/notice/mobile/publish/getSessionUser"))
        return WzUser(
            id: o.str("id"), name: o.str("name"), number: o.str("number"),
            college: o.str("college"), major: o.str("major"), classes: o.str("classes"),
            degree: o.str("degree"), gender: o.str("gender"), nation: o.str("nation"),
            phone: o.str("phone"), email: o.str("email"), avatar: o.str("avatar"),
            area: o.str("area"), dorm: o.str("dorm"), location: o.str("location"),
            dormId: o.str("dormId"), puid: o.str("puid"), inSchool: o.int("inSchool")
        )
    }

    // MARK: - 签到

    private func parseSign(_ o: JO) -> SignItem {
        let areas = o.arr("areaList").map { d -> SignArea in
            SignArea(
                id: d.str("id"),
                name: d.str("name"),
                latitude: Double(d.str("latitude")) ?? 0,
                longitude: Double(d.str("longitude")) ?? 0,
                radius: d.int("radius"),
                shape: d.int("shape")
            )
        }
        let lat = Double(o.str("latitude")) ?? o.dbl("latitude")
        let lng = Double(o.str("longitude")) ?? o.dbl("longitude")
        return SignItem(
            id: o.str("id"), signId: o.str("signId"), schoolId: o.str("schoolId"),
            signTitle: o.str("signTitle"), signMode: o.int("signMode"),
            signMethod: o.int("signMethod"), signStatus: o.int("signStatus"),
            type: o.int("type"), start: Int64(o.dbl("start")), end: Int64(o.dbl("end")),
            date: Int64(o.dbl("date")), createName: o.str("createName"),
            createCollege: o.str("createCollege"), head: o.str("head"),
            signContext: o.str("signContext"), area: o.str("area"), areas: areas,
            qrCode: o.int("qrCode"), isTeacher: o.int("isTeacher"),
            enableReason: o.int("enableReason"), latitude: lat, longitude: lng
        )
    }

    /// 我的签到消息列表
    func signs() async throws -> [SignItem] {
        arr(try await get("/sign/mobile/receive/getMySignLogs")).map { parseSign($0) }
    }

    func signDetail(id: String, schoolId: String, signId: String) async throws -> SignItem {
        let d = try await get("/sign/mobile/receive/getSignLog",
                              params: ["id": id, "schoolId": schoolId, "signId": signId])
        return parseSign(obj(d))
    }

    /// 扫码拿到 key 后查签到信息
    func signDetailByQr(key: String) async throws -> SignItem {
        parseSign(obj(try await get("/sign/mobile/receive/getSignLogByQrCode", params: ["key": key])))
    }

    /// 校区签到：必须在围栏内
    func signByArea(id: String, schoolId: String, signId: String,
                    areaId: String, areaName: String, latitude: Double, longitude: Double) async throws {
        let areaJSON = JO.stringify(["id": areaId, "name": areaName])
        _ = try await postQ("/sign/mobile/receive/doSignByArea",
                            params: ["id": id, "schoolId": schoolId, "signId": signId],
                            payload: ["inArea": 1, "areaJSON": areaJSON,
                                      "latitude": latitude, "longitude": longitude])
    }

    /// 定位签到
    func signByLocation(id: String, schoolId: String, signId: String,
                        latitude: Double, longitude: Double,
                        country: String, province: String, city: String,
                        district: String, street: String) async throws {
        _ = try await postQ("/sign/mobile/receive/doSignByLocation",
                            params: ["id": id, "schoolId": schoolId, "signId": signId],
                            payload: ["latitude": latitude, "longitude": longitude,
                                      "country": country, "province": province, "city": city,
                                      "district": district, "street": street])
    }

    /// 扫码签到：qrcodeId 是二维码里的 key
    func signByQrcode(id: String, schoolId: String, signId: String, qrcodeId: String) async throws {
        _ = try await post("/sign/mobile/receive/doSignByQrcode", payload: [
            "id": id, "schoolId": schoolId, "signId": signId, "qrcodeId": qrcodeId,
        ])
    }

    /// 手动同步签到状态
    func syncSign(signId: String) async throws -> String {
        obj(try await get("/sign/mobile/receive/toSign", params: ["signId": signId])).str("data")
    }

    /// 手动同步请假状态
    func syncLeave(signId: String) async throws -> String {
        obj(try await get("/sign/mobile/receive/toLeave", params: ["signId": signId])).str("data")
    }

    func isOpenLeave() async throws -> Bool {
        let d = try await get("/sign/pc/config/isOpenLeave")
        if let n = d.raw as? NSNumber { return n.boolValue }
        return false
    }

    // MARK: - 请假

    private func parseField(_ d: JO) -> LeaveField {
        LeaveField(id: d.str("id"), field: d.str("field"), name: d.str("name"),
                   type: d.int("type"), required: d.bool("required"), seq: d.int("seq"),
                   placeholder: d.str("placeholder"), maxLength: d.int("maxLength"))
    }

    private func dest(_ o: JO) -> String {
        [o.str("destinationProvince"), o.str("destinationCity"),
         o.str("destinationStreet"), o.str("destinationLocation")]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    func leaves(page: Int = 1, size: Int = 10) async throws -> [Leave] {
        let a = arr(try await get("/leave2/mobile/student/leave/getMyLeavesList",
                                  params: ["page": "\(page)", "size": "\(size)"]))
        return a.map { o in
            Leave(id: o.str("id"), leaveType: o.str("leaveType"), leaveTypeId: o.str("leaveTypeId"),
                  beginTime: o.str("beginTime"), finalTime: o.str("finalTime"),
                  reason: o.str("reason"), status: o.int("status"),
                  isOutSchool: o.int("isOutSchool"), destination: dest(o))
        }
    }

    func leaveTypes() async throws -> [LeaveType] {
        arr(try await get("/leave2/mobile/common/getAllStudentLeaveType")).map { o in
            LeaveType(id: o.str("id"), name: o.str("name"), icon: o.str("icon"), seq: o.int("seq"),
                      commitmentName: o.str("commitmentName"),
                      commitmentContext: o.str("commitmentContext"),
                      isRepairLeave: o.int("isRepairLeave"), isSend: o.int("isSend"))
        }
    }

    func leaveDetail(leavesId: String) async throws -> LeaveDetail {
        let o = obj(try await get("/leave2/mobile/student/leave/getLeavesInfo",
                                  params: ["leavesId": leavesId]))
        let l = o.objOrNil("leaves").map { obj($0) } ?? JO([String: Any]())
        let ap = o.arr("approveList")
        let fl = o.arr("fieldList")
        guard l.has("id") else { throw XpuError("学校没有返回这条请假记录") }
        var leaveLocation = l.str("leaveLocation")
        leaveLocation = leaveLocation.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        let extra = fl.flatMap { field in
            [l.value(field.str("field")), l.value(field.str("id")), field.value("value")].flatMap(attachmentURLs)
        }
        let urls = attachmentURLs(l.value("accessory")) + extra
        var seen = Set<URL>()
        return LeaveDetail(
            id: l.str("id"), leaveType: l.str("leaveType"), leaveTypeId: l.str("leaveTypeId"),
            beginTime: l.str("beginTime"), endTime: l.str("endTime"), reason: l.str("reason"),
            status: l.int("status"), isOutSchool: l.int("isOutSchool"),
            outSchoolType: l.int("outSchoolType"), destination: dest(l),
            emergencyContact: l.str("emergencyContact"), leaveLocation: leaveLocation,
            teacherName: l.str("teacherName"), teacherPhone: l.str("teacherPhone"),
            submitTime: l.str("submitTime"),
            attachments: urls.filter { seen.insert($0).inserted },
            terminatedBy: l.str("terminateUserName"), terminatedAt: l.str("terminateTime"),
            name: l.str("name"), number: l.str("number"), college: l.str("college"),
            classesName: l.str("classesName"), major: l.str("major"), dorm: l.str("dorm"),
            location: l.str("location"), area: l.str("area"), avatar: l.str("avatar"),
            approves: ap.map { d in
                LeaveApprove(name: d.str("name"), userType: d.str("userType"), avatar: d.str("avatar"),
                             isPass: d.int("isPass"), level: d.int("level"),
                             context: d.str("context"), createTime: d.str("createTime"),
                             college: d.str("college"))
            },
            fields: fl.map { parseField($0) }
        )
    }

    private func attachmentURLs(_ raw: Any?) -> [URL] {
        if let list = raw as? [Any] { return list.flatMap(attachmentURLs) }
        if let object = raw as? [String: Any] {
            return ["url", "fileUrl", "src"].flatMap { attachmentURLs(object[$0]) }
        }
        guard let raw = raw as? String else { return [] }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return [] }
        if value.hasPrefix("[") || value.hasPrefix("{") || value.hasPrefix("\"") {
            if let parsed = JO.parse(value), !parsed.isNull { return attachmentURLs(parsed.raw) }
        }
        let allowedHosts = ["jwoss.wozaixiaoyuan.com", "jwoss-h5.wozaixiaoyuan.com", "jwoss.xpu.edu.cn",
                            "wzxy.xpu.edu.cn", "wzxy-www.oss-cn-hangzhou.aliyuncs.com"]
        let parts = value.components(separatedBy: ",https://").enumerated().map { index, part in
            index == 0 ? part : "https://" + part
        }
        return parts.compactMap { part in
            let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
            let address = text.hasPrefix("//") ? "https:" + text : text
            guard let url = URL(string: address), url.scheme == "https", let host = url.host,
                  allowedHosts.contains(host), url.user == nil, url.password == nil else { return nil }
            return url
        }
    }

    /// 选好类型和起止时间后调，返回动态表单和审批人
    func leaveSetting(leaveTypeId: String, startTime: String, endTime: String, isOut: Int,
                      province: String = "", city: String = "", street: String = "") async throws -> LeaveSetting {
        let o = obj(try await get("/leave2/mobile/common/getLeaveSettingFields", params: [
            "leaveTypeId": leaveTypeId,
            "startTime": startTime,
            "endTime": endTime,
            "isOut": "\(isOut)",
            "destinationProvince": province,
            "destinationCity": city,
            "destinationStreet": street,
        ]))
        let ls = o.objOrNil("leaveSetting").map { obj($0) } ?? JO([String: Any]())
        return LeaveSetting(
            id: ls.str("id"),
            outSchoolType: ls.int("outSchoolType"),
            teachers: o.arr("teacherList").map { d in
                (name: d.str("name"), userId: d.str("userId"), userType: d.str("userType"))
            },
            fields: o.arr("fieldList").map { parseField($0) }
        )
    }

    /// 提交或保存请假。submit = 1 提交给审批人，0 存草稿。
    func applyLeave(submit: Int, body: [String: Any]) async throws {
        _ = try await postQ("/leave2/mobile/student/leave/applyForLeave",
                            params: ["submit": "\(submit)"], payload: body)
    }

    func revokeLeave(id: String) async throws {
        _ = try await post("/leave2/mobile/student/leave/revokeLeaves", payload: ["id": id])
    }

    func deleteLeave(leavesId: String) async throws {
        _ = try await postQ("/leave2/mobile/student/leave/deleteLeave",
                            params: ["leavesId": leavesId], payload: [:])
    }

    /// 销假用的围栏。官方 /schoolMap 页就是拿这个再让地图组件定位。
    func leaveArea() async throws -> LeaveArea {
        let o = obj(try await get("/leave2/mobile/student/leave/getArea"))
        let lat = Double(o.str("latitude")) ?? o.dbl("latitude")
        let lng = Double(o.str("longitude")) ?? o.dbl("longitude")
        return LeaveArea(
            id: o.str("id"), name: o.str("name"), shape: o.int("shape"),
            latitude: lat, longitude: lng, radius: o.int("radius"),
            polygonJson: o.str("data"),
            raw: o.dict.map { JO.stringify($0) } ?? "{}"
        )
    }

    /// 能否直接销假。这两个接口成功时 data 为空，只能看 code。
    func canTerminate(leavesId: String) async throws -> Bool {
        try await ensureSession()
        let r = try await http.get(
            "\(Const.wz)/leave2/mobile/student/leave/isFinishTrip?leavesId=\(Portal.urlEnc(leavesId))",
            headers: ["Referer": referer, "X-Requested-With": "XMLHttpRequest"]
        )
        let j = JO.parse(r.body) ?? JO(nil)
        return j.dict?["code"] == nil ? false : j.int("code") == 0
    }

    /// 销假。官方只传 id 和 terminateGPS（围栏对象序列化），不传经纬度。
    func terminateLeave(id: String, areaJson: String) async throws {
        _ = try await post("/leave2/mobile/student/leave/terminateLeaves",
                           payload: ["id": id, "terminateGPS": areaJson])
    }

    /// 延期草稿与可延期状态。code 1 时 message 是挡路的状态码。
    func canDelay() async throws -> JO {
        try await ensureSession()
        let r = try await http.get(
            "\(Const.wz)/leave2/mobile/student/leave/isFinishedLeaves?isDelay=1",
            headers: ["Referer": referer, "X-Requested-With": "XMLHttpRequest"]
        )
        return JO.parse(r.body) ?? JO(nil)
    }

    /// 延期表单的初始值。成功时 data 为空，值要从 getLeavesInfo 拿。
    func delayInfo(leavesId: String) async throws -> JO {
        try await ensureSession()
        let r = try await http.get(
            "\(Const.wz)/leave2/mobile/student/leave/getDelayInfo?leavesId=\(Portal.urlEnc(leavesId))",
            headers: ["Referer": referer, "X-Requested-With": "XMLHttpRequest"]
        )
        return JO.parse(r.body) ?? JO(nil)
    }

    /// 延期记录（多次延期时 tab 列表）。
    func delayList(leavesId: String) async throws -> [String] {
        arr(try await get("/leave2/mobile/student/leave/getDelayIdList", params: ["leavesId": leavesId]))
            .map { $0.str("id") }.filter { !$0.isEmpty }
    }

    func leaveTrips(leavesId: String) async throws -> [LeaveTrip] {
        arr(try await get("/leave2/mobile/student/leave/getTripList", params: ["leavesId": leavesId]))
            .map(LeaveTrip.init).filter { !$0.id.isEmpty }
    }

    func leaveTrip(id: String) async throws -> LeaveTrip {
        let data = try await get("/leave2/mobile/student/leave/getTripInfo", params: ["tripId": id])
        let trip = data.obj("trip")
        guard trip.dict != nil else { throw XpuError("学校没有返回该行程") }
        return LeaveTrip(trip)
    }

    func applyDelay(submit: Int, body: [String: Any]) async throws {
        _ = try await postQ("/leave2/mobile/student/leave/applyForDelay",
                            params: ["submit": "\(submit)"], payload: body)
    }

    /// 假条发到邮箱。返回 (文件名, 解压密码)。
    func sendLeavePdf(leavesId: String) async throws -> (String, String) {
        let email = obj(try await get("/leave2/mobile/common/getMyEmail")).str("email")
        guard !email.isEmpty else { throw XpuError("学工系统未绑定接收假条的邮箱") }
        try await ensureSession()
        let r = try await http.postJson(
            "\(Const.wz)/leave2/mobile/student/leave/sendLeavesPDF"
                + "?leavesId=\(Portal.urlEnc(leavesId))&email=\(Portal.urlEnc(email))",
            json: "{}",
            headers: ["Referer": referer, "X-Requested-With": "XMLHttpRequest"]
        )
        guard let j = JO.parse(r.body), j.has("code") else { throw XpuError("学校未确认假条发送结果") }
        if j.int("code") != 0 {
            let m = j.str("message")
            throw XpuError(m.isEmpty ? "发送假条失败" : m)
        }
        let d = j.obj("data")
        return (d.str("filename"), d.str("password"))
    }

    /// 请假凭证，qrcode 字段直接渲染成二维码
    func proof(leavesId: String) async throws -> LeaveProof {
        let o = obj(try await get("/leave2/mobile/student/leave/getProof", params: ["leavesId": leavesId]))
        return LeaveProof(
            id: o.str("id"), qrcode: o.str("qrcode"), name: o.str("name"),
            number: o.str("number"), college: o.str("college"), grade: o.str("grade"),
            area: o.str("area"), type: o.str("type"), start: o.str("start"),
            end: o.str("end"), teacher: o.str("teacher"), emergency: o.str("emergency"),
            outSchoolLocation: o.str("outSchoolLocation").trimmingCharacters(in: .whitespaces),
            isOutSchool: o.int("isOutSchool"), logo: o.str("logo")
        )
    }

    /// 能否再申请请假。接口在有未完成请假时返回 code=1，message 是状态码。
    func canApplyLeave() async throws -> Bool {
        try await ensureSession()
        let r = try await http.get(
            "\(Const.wz)/leave2/mobile/student/leave/isFinishedLeaves?isDelay=0",
            headers: ["Referer": referer, "X-Requested-With": "XMLHttpRequest"]
        )
        let j = JO.parse(r.body) ?? JO(nil)
        switch j.int("code") {
        case 0: return true
        case 1:
            switch j.str("message") {
            case "10": throw XpuError("你还有待审核的请假，先等老师审核")
            case "20": throw XpuError("你还有待开始的请假，先销假")
            case "40": throw XpuError("你还有进行中的请假，先销假")
            default:
                let m = j.str("message")
                throw XpuError(m.isEmpty ? "当前不能申请请假" : m)
            }
        default:
            let m = j.str("message")
            throw XpuError(m.isEmpty ? "学工请求失败" : m)
        }
    }

    // MARK: - 其他

    /// 校区围栏：请假/签到用的地理范围。
    func fences() async throws -> [FenceArea] {
        let o = obj(try await get("/leave2/mobile/student/leave/getLeaveConfig"))
        return o.arr("areaAll").map { d in
            FenceArea(id: d.str("id"), name: d.str("name"), city: d.str("city"),
                      district: d.str("district"),
                      latitude: Double(d.str("latitude")) ?? 0,
                      longitude: Double(d.str("longitude")) ?? 0,
                      radius: d.int("radius"))
        }
    }

    func inOutBatches(page: Int) async throws -> (batches: [InOutBatch], hasMore: Bool) {
        let size = 10
        let data = try await get("/campushInOut/pc/StudentMobileWeb/getBatchList",
                                 params: ["page": "\(page)", "size": "\(size)"])
        guard data.has("list") else { throw XpuError("学校没有返回离返校批次列表") }
        let rows = data.arr("list")
        let batches = rows.compactMap { d -> InOutBatch? in
            let id = d.str("batchId")
            guard !id.isEmpty else { return nil }
            let modes = d.str("typeName")
            let canReturn = d.int("isStayConfirmBack") != 7
                || (d.int("vacationState") == 7 && d.int("isStayConfirmBack") == 1)
            return InOutBatch(id: id, recordID: d.str("id"), name: d.str("name"),
                       vacationStartDate: d.str("vacationStartDate"),
                       vacationEndDate: d.str("vacationEndDate"),
                       backStartDate: d.str("backStartDate"),
                       backEndDate: d.str("backEndDate"),
                       state: d.int("state"), vacationState: d.int("vacationState"),
                       backState: d.int("backState"),
                       showsDeparture: modes.contains("0") || (modes.isEmpty && d.has("vacationStartDate")),
                       showsReturn: canReturn && (modes.contains("1") || (modes.isEmpty && d.has("backStartDate"))))
        }
        return (batches, rows.count == size)
    }

    func surveyServices() async throws -> [StudentSurveyService] {
        let groups = try await post("/basicinfo/mobile/my/app").list
        var seen = Set<String>()
        return groups.flatMap { $0.arr("apps") }.compactMap { app in
            let name = app.str("name")
            let page = app.str("page")
            guard name.contains("问卷") || name.contains("调查") || name.contains("调研") else { return nil }
            guard app.int("appType") == 0, page.hasPrefix("/"), !page.hasPrefix("//"),
                  !page.contains("\\"), seen.insert(page).inserted else { return nil }
            let path = page.hasPrefix("/h5/mobile/") ? page : "/h5/mobile/basicinfo/index" + page
            return StudentSurveyService(id: page, name: name, path: path)
        }
    }

    func noticeCounts() async throws -> NoticeCounts {
        let a = arr(try await post("/notice/mobile/student/getAllNoticeMesTotal", payload: [:]))
        guard let o = a.first else { return NoticeCounts(count1: 0, count2: 0, count3: 0, count4: 0) }
        return NoticeCounts(count1: o.int("count1"), count2: o.int("count2"),
                            count3: o.int("count3"), count4: o.int("count4"))
    }
}
