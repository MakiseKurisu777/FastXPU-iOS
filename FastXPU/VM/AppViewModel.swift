import Foundation
import Combine

enum Ui<T> {
    case idle
    case loading
    case ok(T)
    case err(String)

    var value: T? { if case .ok(let v) = self { return v }; return nil }
    var error: String? { if case .err(let m) = self { return m }; return nil }
    var isLoading: Bool { if case .loading = self { return true }; return false }
}

/// 官方充值页要注入的东西：SSO cookie + 浴室 jwt（万一页面里带了 cloud-water 模块）
struct OfficialPage {
    var url: String
    var cookies: [(String, String)]
    var cloudWaterToken: String
}

enum Auth {
    case out
    case working
    case loggedIn
    case failed(String)
}

/// 消费流水可选范围。0 表示「全部」= 服务端能给的最早时间（官方流水页最远 6 个自然月）。
enum TradeRange {
    static let options = [0, 30, 90, 180]
    /// 服务端保留的自然月数（官方流水页 generateDate 就是 6 个月）
    static let maxMonths = 6

    static func label(_ days: Int) -> String { days <= 0 ? "全部" : "\(days) 天" }

    static func bounds(_ days: Int) -> (from: String, to: String) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let today = Date()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        if days <= 0 {
            let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: today)) ?? today
            let from = cal.date(byAdding: .month, value: -(maxMonths - 1), to: thisMonth) ?? thisMonth
            return (f.string(from: from), f.string(from: today))
        }
        let from = cal.date(byAdding: .day, value: -(max(1, days) - 1), to: today) ?? today
        return (f.string(from: from), f.string(from: today))
    }
}

@MainActor
final class AppViewModel: ObservableObject {

    private let prefs = UserDefaults.standard

    @Published var auth: Auth = .out
    @Published private(set) var account: String = ""

    private var portalAt: String = ""

    @Published var payCode: Ui<PayCode> = .idle
    @Published var cardUser: Ui<CardUser> = .idle
    @Published var trades: Ui<[Trade]> = .idle
    /// 流水实际生效的天数：请求 90 天失败回退 30 天时，这里会是 30
    @Published private(set) var tradesDays = 0

    /// 官方充值页地址（走完 SSO 后可用）
    @Published var official: Ui<OfficialPage> = .idle

    /// 年度考核测评（问卷填写）：拿授权码，交给 WebView 打开官方 H5
    @Published var yearly: Ui<String> = .idle

    /// 离返校官方页面（走完学工 SSO 后可用）
    @Published var inOut: Ui<OfficialPage> = .idle

    /// 校园网自助系统页面（解绑设备用）
    @Published var drSelf: Ui<OfficialPage> = .idle

    @Published var waterCode: Ui<WaterCode> = .idle
    @Published var bathRecords: Ui<[BathMonth]> = .idle
    @Published var timetable: Ui<PortalWeek> = .idle
    @Published var portalUser: Ui<PortalUser> = .idle
    @Published var notices: Ui<[PortalNotice]> = .idle
    @Published var grades: Ui<[Grade]> = .idle
    @Published var exams: Ui<[Exam]> = .idle
    @Published var student: Ui<StudentInfo> = .idle
    @Published var wzUser: Ui<WzUser> = .idle
    @Published var leaves: Ui<[Leave]> = .idle
    @Published var leaveDetail: Ui<LeaveDetail> = .idle
    @Published var leaveTypes: Ui<[LeaveType]> = .idle
    @Published var leaveSetting: Ui<LeaveSetting> = .idle
    @Published var leaveProof: Ui<LeaveProof> = .idle

    /// 写操作（签到/请假提交/撤回/销假）的结果提示
    @Published var action: Ui<String> = .idle
    @Published var leaveArea: Ui<LeaveArea> = .idle
    @Published var pdf: Ui<(String, String)> = .idle
    @Published var signs: Ui<[SignItem]> = .idle
    @Published var signDetail: Ui<SignItem> = .idle
    @Published var noticeCounts: Ui<NoticeCounts> = .idle
    @Published var dorm: Ui<[DormRoom]> = .idle
    @Published var net: Ui<NetAccount> = .idle
    @Published var devices: Ui<[NetDevice]> = .idle
    @Published var onlineLogs: Ui<[OnlineLog]> = .idle

    var savedPassword: String { prefs.string(forKey: "password") ?? "" }

    /// 预加载状态：登录后后台把各子系统会话先跑一遍
    @Published private(set) var preloading = false
    @Published private(set) var preloadDone = 0
    @Published private(set) var preloadTotal = 0
    var preloadStage: String { StageBus.shared.text }

    /// 进程级只允许一轮预加载：1.5.0/1.6.0 实测跑了 4 轮，互相抢 webvpn 单会话
    private static var preloadRunning = false

    /// 课表缓存多久对一次账：2 小时
    private static let refreshGapMs: Int64 = 2 * 60 * 60 * 1000

    init() {
        account = prefs.string(forKey: "account") ?? ""
    }

    /// 记住过密码就直接登，冷启动不用再点一次（入口在 RootView 的 onAppear，保证日志先初始化）
    func autoLoginIfNeeded() {
        let a = prefs.string(forKey: "account") ?? ""
        let p = prefs.string(forKey: "password") ?? ""
        guard !a.isEmpty, !p.isEmpty else { return }
        if case .out = auth {} else { return }
        login(account: a, password: p, remember: true)
    }

    // MARK: - 登录 / 登出

    func login(account: String, password: String, remember: Bool) {
        auth = .working
        Task {
            do {
                let at = try await Portal.login(user: account, pwd: password)
                portalAt = at
                if self.account != account { prefs.removeObject(forKey: AppViewModel.waterCodeKey) }
                self.account = account
                prefs.set(account, forKey: "account")
                prefs.set(remember ? password : "", forKey: "password")
                auth = .loggedIn
                restoreTimetableCache()
                preload()
            } catch {
                auth = .failed(error.localizedDescription)
            }
        }
    }

    /// 退出登录。默认把记住的密码一起清掉，否则下次冷启动又会自动登回来。
    func logout(clearPassword: Bool = true) {
        if clearPassword { prefs.set("", forKey: "password") }
        portalAt = ""
        yktApi = nil
        bathApi = nil
        jwApi = nil
        portalApi = nil
        wzApi = nil
        xgApi = nil
        drApi = nil
        rechargeApi = nil
        jwTimetable = nil
        TimetableCache.clear()
        prefs.removeObject(forKey: AppViewModel.waterCodeKey)
        TradeCache.clear()
        WebVpn.clear()
        auth = .out
        payCode = .idle
        cardUser = .idle
        trades = .idle
        official = .idle
        yearly = .idle
        waterCode = .idle
        bathRecords = .idle
        timetable = .idle
        portalUser = .idle
        notices = .idle
        grades = .idle
        exams = .idle
        student = .idle
        wzUser = .idle
        leaves = .idle
        leaveDetail = .idle
        leaveTypes = .idle
        leaveSetting = .idle
        leaveProof = .idle
        leaveArea = .idle
        pdf = .idle
        action = .idle
        signs = .idle
        signDetail = .idle
        noticeCounts = .idle
        dorm = .idle
        net = .idle
        devices = .idle
        onlineLogs = .idle
    }

    // MARK: - 通用加载 / 写操作

    private func load<T>(_ kp: ReferenceWritableKeyPath<AppViewModel, Ui<T>>,
                         silent: Bool = false,
                         _ block: @escaping () async throws -> T) {
        // silent：已经有缓存内容时不打回 loading，避免整页闪骨架
        if !silent { self[keyPath: kp] = .loading }
        Task {
            do {
                // 45 秒兜底：服务端不响应时转成错误，不再永远转圈
                let v = try await withTimeout(45) { try await block() }
                self[keyPath: kp] = .ok(v)
            } catch {
                LogStore.e("load failed: \(error.localizedDescription)", error)
                self[keyPath: kp] = .err(error.localizedDescription)
            }
        }
    }

    /// 写操作：不设 Loading，成功后给一句提示
    private func act(_ ok: String, _ block: @escaping () async throws -> Void) {
        action = .loading
        Task {
            do {
                try await block()
                action = .ok(ok)
            } catch {
                LogStore.e("action failed: \(error.localizedDescription)", error)
                action = .err(error.localizedDescription)
            }
        }
    }

    func clearAction() { action = .idle }
    func clearPdf() { pdf = .idle }
    func clearOfficial() {
        official = .idle
        watchRecharge()
    }
    func clearYearly() { yearly = .idle }

    // MARK: - 各子系统实例

    private var yktApi: YktApi?
    private var bathApi: BathApi?
    private var jwApi: JwApi?
    private var wzApi: WzApi?
    private var xgApi: XgApi?
    private var drApi: DrApi?
    private var rechargeApi: RechargeApi?
    private var portalApi: PortalApi?

    /// 正方整学期课表缓存：切周只做本地过滤，不再重走 SSO
    private var jwTimetable: Timetable?

    /// 打开充值页前的余额（分），回来靠它判断充值是否到账
    private var rechargeBalanceBefore: Int?

    private func portal() -> PortalApi {
        if let v = portalApi { return v }
        let v = PortalApi(at: portalAt); portalApi = v; return v
    }
    private func ykt() -> YktApi {
        if let v = yktApi { return v }
        let v = YktApi(portalAt: portalAt); yktApi = v; return v
    }
    private func bath() -> BathApi {
        if let v = bathApi { return v }
        let v = BathApi(portalAt: portalAt); bathApi = v; return v
    }
    private func jw() -> JwApi {
        if let v = jwApi { return v }
        let v = JwApi(portalAt: portalAt); jwApi = v; return v
    }
    private func wz() -> WzApi {
        if let v = wzApi { return v }
        let v = WzApi(portalAt: portalAt); wzApi = v; return v
    }
    private func xg() -> XgApi {
        if let v = xgApi { return v }
        let v = XgApi(portalAt: portalAt); xgApi = v; return v
    }
    private func dr() -> DrApi {
        if let v = drApi { return v }
        let v = DrApi(portalAt: portalAt); drApi = v; return v
    }
    private func recharge() -> RechargeApi {
        if let v = rechargeApi { return v }
        let v = RechargeApi(portalAt: portalAt); rechargeApi = v; return v
    }

    // MARK: - 前后台会话

    private var backgroundedAt: Date?

    /// 退到后台的时刻。恢复逻辑在 onForeground，避免每次切后台都重登
    func markBackground() { backgroundedAt = Date() }

    /// 后台超过 5 分钟回来：门户 token 和各子系统会话大概率都已失效。
    /// 先用记住的密码把门户 session 续上，再作废子系统实例，下一次请求自动重走 SSO。
    /// 这样不用杀进程，也不会出现「点重试还是同一个死 token」。
    func onForeground() async {
        guard let t = backgroundedAt else { return }
        backgroundedAt = nil
        let gap = Int(Date().timeIntervalSince(t))
        guard gap >= 300 else { return }
        LogStore.i("回前台：后台 \(gap) 秒，校验门户会话")
        do {
            _ = try await Portal.ticket(portalAt)
        } catch {
            LogStore.w("门户 token 已失效: \(error.localizedDescription)")
            let p = savedPassword
            if !p.isEmpty, !account.isEmpty, let at = try? await Portal.login(user: account, pwd: p) {
                portalAt = at
                LogStore.i("已用记住的密码重登门户")
            } else {
                LogStore.w("门户重登失败，需要用户手动重新登录")
            }
        }
        invalidateSessions()
    }

    /// 丢弃全部子系统实例：token、cookie 一起失效，下次调用重新 SSO
    private func invalidateSessions() {
        yktApi = nil
        bathApi = nil
        jwApi = nil
        wzApi = nil
        xgApi = nil
        drApi = nil
        rechargeApi = nil
        portalApi = nil
        LogStore.i("子系统会话已全部作废，下次请求重走 SSO")
    }

    // MARK: - 预加载

    /// 冷启动先把缓存里的正方课表塞进内存，界面立刻能画，不用等 SSO
    private func restoreTimetableCache() {
        guard let c = TimetableCache.load() else { return }
        jwTimetable = c
        LogStore.i("课表缓存命中：\(c.lessons.count) 门，存于 \(TimetableCache.savedAt())")
    }

    /// 登录后后台预热：按 SSO 全局串行把 6 个子系统的会话先拿到。单个失败只记日志。
    private func preload() {
        if AppViewModel.preloadRunning { return }
        AppViewModel.preloadRunning = true
        preloading = true
        preloadDone = 0
        Task {
            defer {
                StageBus.shared.text = ""
                preloading = false
                AppViewModel.preloadRunning = false
                LogStore.i("预加载结束")
            }
            let names = ["一卡通", "浴室", "教务", "学工", "智慧学工", "校园网"]
            preloadTotal = names.count
            for (i, name) in names.enumerated() {
                StageBus.shared.text = "预加载 \(name)（\(i + 1)/\(names.count)）"
                let t0 = Date()
                do {
                    switch name {
                    case "一卡通": _ = try await ykt().ensureToken()
                    case "浴室": try await bath().warm()
                    case "教务": try await jw().warm()
                    case "学工": try await wz().warm()
                    case "智慧学工": try await xg().warm()
                    default: try await dr().warm()
                    }
                    LogStore.i("预加载 \(name) 完成 \(Int(Date().timeIntervalSince(t0) * 1000))ms")
                } catch {
                    LogStore.w("预加载 \(name) 失败: \(error.localizedDescription)")
                }
                preloadDone = i + 1
            }
        }
    }

    // MARK: - 一卡通

    func loadPayCode() { load(\.payCode) { try await self.ykt().payCode() } }
    func loadCardUser() { load(\.cardUser) { try await self.ykt().user() } }
    func loadTrades(from: String, to: String) {
        load(\.trades) { try await self.ykt().trades(from: from, to: to) }
    }

    /// 按天数拉消费流水。接口按月切片 + 月内分页，30/90/180 天分别是 1/3/6 个月。
    /// 命中磁盘缓存时先渲染缓存，后台静默补最新，不再整页转圈。
    func loadTradesRange(days: Int) {
        var hasCache = false
        if let c = TradeCache.load(days: days) {
            trades = .ok(c.list)
            tradesDays = days
            hasCache = true
            LogStore.i("流水缓存命中：\(c.list.count) 条（\(days) 天，存于 \(c.savedAt)）")
        }
        load(\.trades, silent: hasCache) {
            let (from, to) = TradeRange.bounds(days)
            let v = try await self.ykt().trades(from: from, to: to, maxMonths: TradeRange.maxMonths)
            TradeCache.save(v, days: days)
            self.tradesDays = days > 0 ? days : Self.spanDays(from, to)
            let ds = v.map { String($0.date.prefix(10)) }.filter { $0.count == 10 }
            LogStore.i("流水 \(from)~\(to)（\(days) 天）→ \(v.count) 条，实际 \(ds.min() ?? "-")~\(ds.max() ?? "-")")
            return v
        }
    }

    static func spanDays(_ from: String, _ to: String) -> Int {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        guard let a = f.date(from: from), let b = f.date(from: to) else { return 30 }
        return max(1, (Calendar.current.dateComponents([.day], from: a, to: b).day ?? 29) + 1)
    }

    /// 官方充值页：走一遍全新 SSO，把落地 URL（带 tid + singleAppId=recharge）交给 WebView
    func openOfficialRecharge() {
        // 记下当前余额，回到 App 后靠余额变化判断充值是否到账
        if case .ok(let u) = cardUser, let b = Int(u.balance) { rechargeBalanceBefore = b }
        load(\.official) {
            let (url, cookies) = try await self.recharge().officialEntry()
            return OfficialPage(url: url, cookies: cookies, cloudWaterToken: try await self.bath().token())
        }
    }

    /// 充值页关闭后轮询余额：变多就是充值到账，给一次 toast（官方 H5 没有回传通道）
    private func watchRecharge() {
        guard let before = rechargeBalanceBefore else { return }
        rechargeBalanceBefore = nil
        Task {
            for _ in 0..<5 {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard let u = try? await self.ykt().user(), let now = Int(u.balance) else { continue }
                if now > before {
                    let add = Double(now - before) / 100
                    ToastCenter.shared.ok(String(format: "充值成功 +¥%.2f", add))
                    self.cardUser = .ok(u)
                    self.loadTradesRange(days: self.tradesDays == 0 ? 30 : self.tradesDays)
                    return
                }
            }
            LogStore.i("充值后余额未变化（\(before)），不出 toast")
        }
    }

    /// 付款码页轮询：扫码付款完成后服务端没有推送，只能比对最新流水
    private var payWatchOn = false
    private var payBaseline: Set<String>?

    func startPayWatch() {
        payWatchOn = true
        Task {
            guard let base = try? await self.ykt().latestTrades() else { return }
            payBaseline = Set(base.map { $0.journo })
            for i in 0..<50 {
                // 前 60 秒 2 秒一轮（扫码后最快出提示），之后退到 6 秒，总共约 5 分钟
                let gap: UInt64 = i < 30 ? 2_000_000_000 : 6_000_000_000
                try? await Task.sleep(nanoseconds: gap)
                guard self.payWatchOn else { return }
                guard let list = try? await self.ykt().latestTrades(),
                      let base = self.payBaseline else { continue }
                if let t = list.first(where: { !base.contains($0.journo) && (Double($0.amt) ?? 0) < 0 }) {
                    ToastCenter.shared.ok(String(format: "支付成功 ¥%.2f", abs(Double(t.amt) ?? 0)))
                    self.loadCardUser()
                    self.loadTradesRange(days: self.tradesDays == 0 ? 30 : self.tradesDays)
                    return
                }
            }
        }
    }

    func stopPayWatch() {
        payWatchOn = false
        payBaseline = nil
    }

    /// 年度考核测评（问卷填写）：拿授权码，交给 WebView 打开官方 H5
    func openYearly() {
        load(\.yearly) {
            let code = try await Portal.yearlyCode(self.portalAt)
            return "\(Portal.yearlyRu)/?code=\(code)"
        }
    }

    // MARK: - 浴室

    /// 用水码长期有效：不手动重置就一直不变，没必要每次进页面都联网取（和课表缓存同一套做法）
    private struct CachedWaterCode: Codable {
        var bookCode: String
        var resetCount: Int
        var savedAt: Int64
    }
    private static let waterCodeKey = "waterCodeCache"

    private func cachedWaterCode() -> CachedWaterCode? {
        guard let d = prefs.data(forKey: AppViewModel.waterCodeKey) else { return nil }
        return try? JSONDecoder().decode(CachedWaterCode.self, from: d)
    }

    private func saveWaterCode(_ c: WaterCode) {
        let v = CachedWaterCode(bookCode: c.bookCode, resetCount: c.resetCount,
                                savedAt: Int64(Date().timeIntervalSince1970))
        if let d = try? JSONEncoder().encode(v) { prefs.set(d, forKey: AppViewModel.waterCodeKey) }
    }

    /// force=false 命中缓存就直接显示，不发请求；下拉刷新和重置走 force/联网
    func loadWaterCode(force: Bool = false) {
        if !force, let c = cachedWaterCode() {
            waterCode = .ok(WaterCode(bookCode: c.bookCode, resetCount: c.resetCount))
            LogStore.i("用水码缓存命中：\(c.bookCode)（重置次数 \(c.resetCount)）")
            return
        }
        load(\.waterCode) {
            let c = try await self.bath().applyWaterCode()
            self.saveWaterCode(c)
            return c
        }
    }

    func resetWaterCode() {
        load(\.waterCode) {
            let c = try await self.bath().resetCode()
            self.saveWaterCode(c)
            return c
        }
    }
    func loadBathRecords() {
        var hasCache = false
        if let c = BathCache.load() {
            bathRecords = .ok(c.months)
            hasCache = true
            LogStore.i("洗澡缓存命中：\(c.months.count) 个月（存于 \(c.savedAt)）")
        }
        load(\.bathRecords, silent: hasCache) {
            let v = try await self.bath().allDebitRecords()
            BathCache.save(v)
            return v
        }
    }

    // MARK: - 教务

    /// 课表数据源用正方，不用门户（门户第 16 周只返回 2 门且教师拼错）；门户只取周次、日期、节次时间
    func loadTimetable(_ week: Int = 0) {
        load(\.timetable) {
            let pw = try await self.portal().week(week)
            let tt: Timetable
            if let cached = self.jwTimetable {
                tt = cached
            } else {
                tt = try await self.jw().timetable()
                self.jwTimetable = tt
                TimetableCache.save(tt)
            }
            return self.buildWeek(pw, tt)
        }
    }

    /// 后台重拉正方课表，与缓存比对：有差异才更新缓存和界面
    func refreshTimetable() {
        let last = TimetableCache.savedAt()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if last > 0 && now - last < AppViewModel.refreshGapMs {
            LogStore.i("课表缓存未过期，跳过对账")
            return
        }
        Task {
            do {
                let fresh = try await jw().timetable()
                if TimetableCache.same(jwTimetable, fresh) {
                    LogStore.i("课表后台刷新：无变化，沿用缓存")
                } else {
                    jwTimetable = fresh
                    TimetableCache.save(fresh)
                    LogStore.i("课表后台刷新：有更新，已换缓存")
                    if let pw = try? await portal().week(0) {
                        timetable = .ok(buildWeek(pw, fresh))
                    }
                }
            } catch {
                LogStore.w("课表后台刷新失败: \(error.localizedDescription)")
            }
        }
    }

    /// 把整学期课表按周过滤成 PortalWeek 的形态
    private func buildWeek(_ pw: PortalWeek, _ tt: Timetable) -> PortalWeek {
        var w = pw
        var cs: [PortalCourse] = []
        for L in tt.lessons {
            for s in L.slots where s.weeks.contains(pw.week) {
                cs.append(PortalCourse(
                    name: L.courseName,
                    weekday: s.weekday,
                    startUnit: s.startUnit,
                    endUnit: s.endUnit,
                    weeks: s.weeks.sorted().map(String.init).joined(separator: ","),
                    place: s.place,
                    teacher: s.teacher,
                    campus: L.campus,
                    code: "",
                    type: L.courseType,
                    className: L.className,
                    classroomId: "",
                    hasStream: false,
                    canPlay: false
                ))
            }
        }
        w.courses = cs
        return w
    }

    func loadPortalUser() { load(\.portalUser) { try await self.portal().userInfo() } }
    func loadNotices(page: Int = 1, search: String = "") {
        load(\.notices) { try await self.portal().notices(page: page, pageSize: 20, search: search) }
    }
    func loadGrades() { load(\.grades) { try await self.jw().grades() } }
    /// 未考考试：先给缓存秒开，再后台对账；有差异才换。
    /// 已有数据时不再进 loading，从二级页返回主页不闪。
    func loadExams() {
        if case .idle = exams, let c = ListCache.load("exams", [Exam].self) { exams = .ok(c) }
        if case .ok = exams {
            Task { await reconcileExams() }
            return
        }
        load(\.exams) {
            let v = try await self.jw().exams()
            ListCache.save("exams", v)
            return v
        }
    }

    private func reconcileExams() async {
        guard let v = try? await jw().exams() else { return }
        ListCache.save("exams", v)
        if v != exams.value { exams = .ok(v) }
    }

    /// 待办签到：同考试，先缓存后对账
    func loadSigns() {
        if case .idle = signs, let c = ListCache.load("signs", [SignItem].self) { signs = .ok(c) }
        if case .ok = signs {
            Task { await reconcileSigns() }
            return
        }
        load(\.signs) {
            let v = try await self.wz().signs()
            ListCache.save("signs", v)
            return v
        }
    }

    private func reconcileSigns() async {
        guard let v = try? await wz().signs() else { return }
        ListCache.save("signs", v)
        if v != signs.value { signs = .ok(v) }
    }

    func loadStudent() { load(\.student) { try await self.jw().studentInfo() } }

    // MARK: - 学工

    func loadWzUser() { load(\.wzUser) { try await self.wz().user() } }
    func loadNoticeCounts() { load(\.noticeCounts) { try await self.wz().noticeCounts() } }
    func loadSignDetail(id: String, schoolId: String, signId: String) {
        load(\.signDetail) { try await self.wz().signDetail(id: id, schoolId: schoolId, signId: signId) }
    }

    func signByArea(id: String, schoolId: String, signId: String,
                    areaId: String, areaName: String, lat: Double, lng: Double) {
        act("签到成功") {
            try await self.wz().signByArea(id: id, schoolId: schoolId, signId: signId,
                                           areaId: areaId, areaName: areaName,
                                           latitude: lat, longitude: lng)
        }
    }

    func signByLocation(id: String, schoolId: String, signId: String,
                        lat: Double, lng: Double,
                        country: String, province: String, city: String,
                        district: String, street: String) {
        act("签到成功") {
            try await self.wz().signByLocation(id: id, schoolId: schoolId, signId: signId,
                                               latitude: lat, longitude: lng,
                                               country: country, province: province, city: city,
                                               district: district, street: street)
        }
    }

    func signByQrcode(id: String, schoolId: String, signId: String, key: String) {
        act("签到成功") { try await self.wz().signByQrcode(id: id, schoolId: schoolId, signId: signId, qrcodeId: key) }
    }

    func syncSign(signId: String) { act("已同步") { _ = try await self.wz().syncSign(signId: signId) } }

    func loadLeaves() { load(\.leaves) { try await self.wz().leaves() } }
    func loadLeaveDetail(id: String) { load(\.leaveDetail) { try await self.wz().leaveDetail(leavesId: id) } }
    func loadLeaveTypes() { load(\.leaveTypes) { try await self.wz().leaveTypes() } }
    func loadLeaveSetting(typeId: String, start: String, end: String, isOut: Int,
                          province: String = "", city: String = "", street: String = "") {
        load(\.leaveSetting) {
            try await self.wz().leaveSetting(leaveTypeId: typeId, startTime: start, endTime: end,
                                             isOut: isOut, province: province, city: city, street: street)
        }
    }
    func loadLeaveProof(id: String) { load(\.leaveProof) { try await self.wz().proof(leavesId: id) } }

    func applyLeave(submit: Int, body: [String: Any]) {
        act(submit == 1 ? "请假已提交" : "草稿已保存") { try await self.wz().applyLeave(submit: submit, body: body) }
    }
    func revokeLeave(id: String) { act("已撤回") { try await self.wz().revokeLeave(id: id) } }
    func deleteLeave(id: String) { act("已删除") { try await self.wz().deleteLeave(leavesId: id) } }
    func loadLeaveArea() { load(\.leaveArea) { try await self.wz().leaveArea() } }

    /// 销假：官方只传 id + terminateGPS（围栏对象），先确认能销
    func terminateLeave(id: String, areaJson: String) {
        act("销假成功") {
            if try await self.wz().canTerminate(leavesId: id) == false {
                throw XpuError("这条请假现在不能销假")
            }
            try await self.wz().terminateLeave(id: id, areaJson: areaJson)
        }
    }

    func sendLeavePdf(id: String) { load(\.pdf) { try await self.wz().sendLeavePdf(leavesId: id) } }

    func applyDelay(submit: Int, body: [String: Any]) {
        act(submit == 1 ? "延期已提交" : "草稿已保存") { try await self.wz().applyDelay(submit: submit, body: body) }
    }

    // MARK: - 智慧学工 / 校园网

    func loadDorm() { load(\.dorm) { try await self.xg().electricity() } }
    func loadNet() { load(\.net) { try await self.dr().account() } }
    func loadDevices() { load(\.devices) { try await self.dr().devices() } }
    func loadOnlineLogs(start: String, end: String) {
        load(\.onlineLogs) { try await self.dr().onlineLogs(start: start, end: end).0 }
    }

    /// 拉今天的在线记录，用来判断哪台设备还在线
    func loadOnlineToday() {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: Date())
        loadOnlineLogs(start: today, end: today)
    }

    /// 离返校：走学工 SSO 后把官方 H5 交给 WebView
    func openInOut() {
        load(\.inOut) {
            let (url, cookies) = try await self.wz().inOutEntry()
            return OfficialPage(url: url, cookies: cookies, cloudWaterToken: "")
        }
    }

    /// 校园网自助系统：解绑设备要在官方页面里点（解绑接口没开放）
    func openDrSelf() {
        load(\.drSelf) {
            let (url, cookies) = try await self.dr().selfEntry()
            return OfficialPage(url: url, cookies: cookies, cloudWaterToken: "")
        }
    }
}
