import Foundation
import Combine
import UIKit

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

/// 学校最多提供最近六个自然月的流水。
enum TradeRange {
    static let options = [0, 30, 90, 180]
    static let maxMonths = 6

    static func label(_ days: Int) -> String { days == 0 ? "全部可查" : "近 \(days) 天" }

    static func start(_ days: Int, now: Date) -> String {
        let calendar = CampusDate.calendar
        let components = calendar.dateComponents([.year, .month], from: now)
        let month = calendar.date(from: components) ?? now
        let earliest = calendar.date(byAdding: .month, value: 1 - maxMonths, to: month) ?? month
        let requested = days == 0 ? earliest : CampusDate.addingDays(1 - days, to: now)
        return CampusDate.key(max(requested, earliest))
    }
}

@MainActor
final class AppViewModel: ObservableObject {

    private let prefs = UserDefaults.standard

    @Published var auth: Auth = .out
    @Published private(set) var automaticLogin = false
    @Published private(set) var account: String = ""

    private var sessionID = UUID()
    private var portalAt: String = ""

    @Published private(set) var payCode: Ui<UIImage> = .idle
    @Published private(set) var paySessionRevision = 0
    private let payClock = ContinuousClock()
    private let appStarted = ContinuousClock.now
    private var measuredFirstCode = false
    private var payRequest: Task<Bool, Never>?
    private var payExpiry: Task<Void, Never>?
    private var payValidUntil: ContinuousClock.Instant?
    @Published var widgetRoute: CampusRoute?
    @Published var cardUser: Ui<CardUser> = .idle
    @Published private(set) var trades: Ui<TradeHistory> = .idle
    @Published private(set) var recentTrades: Ui<[Trade]> = .idle
    private(set) var recentTradesDay: String?
    private var tradeStatsRequest: Task<Void, Never>?

    /// 官方充值页地址（走完 SSO 后可用）
    @Published var official: Ui<OfficialPage> = .idle

    /// 年度考核测评（问卷填写）：拿授权码，交给 WebView 打开官方 H5
    @Published var yearly: Ui<String> = .idle

    /// 校园网自助系统页面（解绑设备用）
    @Published var drSelf: Ui<OfficialPage> = .idle

    @Published var waterCode: Ui<WaterCode> = .idle
    @Published private(set) var bathRecords: Ui<[BathMonth]> = .idle
    private(set) var bathRecordsAsOf: Date?
    private var bathRecordsRequest: Task<Void, Never>?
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
    @Published var leaveProof: Ui<LeaveProof> = .idle

    /// 写操作（签到/请假提交/撤回/销假）的结果提示
    @Published var action: Ui<String> = .idle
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
        login(account: a, password: p, remember: true, coldStart: true)
    }

    // MARK: - 登录 / 登出

    func login(account: String, password: String, remember: Bool, coldStart: Bool = false) {
        if case .working = auth { return }
        automaticLogin = coldStart
        auth = .working
        let start = payClock.now
        if coldStart, remember, let cached = CardSessionStore.load(account: account) {
            // 一卡通会话独立有效时，取码和门户自动登录可以同时进行。
            yktApi = YktApi(portalAt: "", rememberedAccount: account, restored: cached)
            LogStore.i("冷启动：复用有效的一卡通会话")
            _ = requestPayCode()
        }
        Task {
            defer { automaticLogin = false }
            do {
                let at = try await Portal.login(user: account, pwd: password)
                portalAt = at
                if self.account != account {
                    if !self.account.isEmpty { CardSessionStore.remove(account: self.account) }
                    prefs.removeObject(forKey: AppViewModel.waterCodeKey)
                    TimetableCache.clear()
                    ScheduleSharing.clear()
                    TradeCache.clear()
                    BathCache.clear()
                }
                if !remember { CardSessionStore.remove(account: account) }
                self.account = account
                prefs.set(account, forKey: "account")
                prefs.set(remember ? password : "", forKey: "password")
                yktApi?.updatePortalSession(at)
                LogStore.i("门户登录耗时：\(start.duration(to: payClock.now))")
                auth = .loggedIn
                if coldStart { ToastCenter.shared.show(.ok, "已自动登录", seconds: 1.3) }
                restoreTimetableCache()
                preload()
            } catch {
                yktApi?.cancelAuthentication()
                yktApi = nil
                resetPayCode()
                auth = .failed(error.localizedDescription)
            }
        }
    }

    /// 退出登录。默认把记住的密码一起清掉，否则下次冷启动又会自动登回来。
    func logout(clearPassword: Bool = true) {
        restoring?.cancel()
        restoring = nil
        lastValidation = nil
        sessionID = UUID()
        for task in listRequests.values { task.cancel() }
        listRequests.removeAll()
        scheduleRequest?.cancel()
        scheduleRequest = nil
        if clearPassword { prefs.set("", forKey: "password") }
        if !account.isEmpty { CardSessionStore.remove(account: account) }
        portalAt = ""
        yktApi?.cancelAuthentication()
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
        ScheduleSharing.clear()
        prefs.removeObject(forKey: AppViewModel.waterCodeKey)
        TradeCache.clear()
        BathCache.clear()
        WebVpn.clear()
        auth = .out
        resetPayCode()
        cardUser = .idle
        tradeStatsRequest?.cancel()
        tradeStatsRequest = nil
        trades = .idle
        recentTrades = .idle
        recentTradesDay = nil
        official = .idle
        yearly = .idle
        waterCode = .idle
        bathRecordsRequest?.cancel()
        bathRecordsRequest = nil
        bathRecordsAsOf = nil
        bathRecords = .idle
        timetable = .idle
        portalUser = .idle
        notices = .idle
        grades = .idle
        exams = .idle
        widgetRoute = nil
        student = .idle
        wzUser = .idle
        leaves = .idle
        leaveDetail = .idle
        leaveTypes = .idle
        leaveProof = .idle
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
        let session = sessionID
        if !silent { self[keyPath: kp] = .loading }
        Task {
            do {
                // 45 秒兜底：服务端不响应时转成错误，不再永远转圈
                let v = try await withTimeout(45) { try await block() }
                guard self.sessionID == session else { return }
                self[keyPath: kp] = .ok(v)
            } catch {
                guard self.sessionID == session else { return }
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
        guard rechargeOpen else { return }
        rechargeOpen = false
        official = .idle
        loadCardUser(recheck: true)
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
    private var rechargeActivity: CardActivity?
    private var paymentActivity: CardActivity?
    private var rechargeWatch: Task<Void, Never>?
    private var payWatch: Task<Void, Never>?
    private var rechargeOpen = false

    private func portal() -> PortalApi {
        if let v = portalApi { return v }
        let v = PortalApi(at: portalAt); portalApi = v; return v
    }
    private func ykt() -> YktApi {
        if let v = yktApi { return v }
        let remembered = !account.isEmpty && !savedPassword.isEmpty ? account : nil
        let v = YktApi(portalAt: portalAt, rememberedAccount: remembered)
        yktApi = v
        return v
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
    private var restoring: Task<Void, Never>?
    private var lastValidation: Date?
    func markBackground() {
        backgroundedAt = Date()
        // 被挂起的请求即使返回也不能再写入或清理下一次取码。
        payRequest?.cancel()
        payRequest = nil
        balanceJob?.cancel()
        balanceJob = nil
        if cardUser.value != nil { balancePending = true }
    }

    // 两个 scenePhase 回调的执行次序不固定，先到者建立任务。
    func onForeground(recover: Bool = false) async {
        if let restoring { await restoring.value; return }
        let gap = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        guard case .loggedIn = auth, gap >= 300 ||
            (recover && (lastValidation?.timeIntervalSinceNow ?? -60) < -30) else { return }
        let id = sessionID
        restoring = Task {
            defer { if id == sessionID { restoring = nil } }
            guard id == sessionID, !Task.isCancelled else { return }
            lastValidation = .now
            await validatePortal()
        }
        await restoring?.value
    }

    private func validatePortal() async {
        let id = sessionID
        let activeAccount = account
        let activeSession = portalAt
        LogStore.i("校验门户会话")
        do {
            _ = try await Portal.ticket(activeSession)
        } catch {
            guard id == sessionID, account == activeAccount, portalAt == activeSession, case .loggedIn = auth else { return }
            LogStore.w("门户会话校验失败")
            let p = savedPassword
            if !p.isEmpty, !activeAccount.isEmpty, let at = try? await Portal.login(user: activeAccount, pwd: p) {
                guard id == sessionID, account == activeAccount, portalAt == activeSession, case .loggedIn = auth else { return }
                portalAt = at
                LogStore.i("已用记住的密码重登门户")
            } else {
                LogStore.w("门户重登失败，需要用户手动重新登录")
            }
        }
        guard id == sessionID, account == activeAccount, case .loggedIn = auth else { return }
        invalidateSessions()
    }

    /// 丢弃全部子系统实例：token、cookie 一起失效，下次调用重新 SSO
    private func invalidateSessions() {
        yktApi?.updatePortalSession(portalAt)
        bathApi = nil
        jwApi = nil
        wzApi = nil
        xgApi = nil
        drApi = nil
        rechargeApi = nil
        portalApi = nil
        LogStore.i("门户相关子系统会话已更新")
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
        let firstCode = hasUsablePayCode ? nil : requestPayCode()
        Task {
            defer {
                StageBus.shared.text = ""
                preloading = false
                AppViewModel.preloadRunning = false
                LogStore.i("预加载结束")
            }
            let names = ["浴室", "教务", "学工", "智慧学工", "校园网"]
            let login = portalAt
            preloadTotal = names.count + 1
            StageBus.shared.text = "正在准备付款码"
            _ = await firstCode?.value
            guard !login.isEmpty, portalAt == login else { return }
            preloadDone = 1
            for (i, name) in names.enumerated() {
                guard portalAt == login else { return }
                StageBus.shared.text = "预加载 \(name)（\(i + 2)/\(preloadTotal)）"
                let t0 = Date()
                do {
                    switch name {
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
                preloadDone = i + 2
            }
        }
    }

    // MARK: - 一卡通

    /// 预取、页面打开和手动刷新共用同一次取码。付款码只保存在当前进程。
    @discardableResult
    func preparePayCode(force: Bool = false) async -> Bool {
        guard case .loggedIn = auth else { return false }
        let id = sessionID
        await onForeground()
        guard id == sessionID, !Task.isCancelled, case .loggedIn = auth else { return false }
        if let payRequest { return await payRequest.value }
        if !force, hasUsablePayCode { return true }
        if let until = payValidUntil, until <= payClock.now {
            payExpiry?.cancel()
            payValidUntil = nil
            payCode = .loading
        }

        return await requestPayCode().value
    }

    private var hasUsablePayCode: Bool {
        guard let until = payValidUntil else { return false }
        return payClock.now.advanced(by: .seconds(8)) < until && payCode.value != nil
    }

    private func requestPayCode() -> Task<Bool, Never> {
        if let payRequest { return payRequest }
        let api = ykt()
        let start = payClock.now
        let task = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return false }
            defer { if !Task.isCancelled, self.yktApi === api { self.payRequest = nil } }
            do {
                let code: PayCode
                do {
                    code = try await api.payCode()
                } catch {
                    try Task.checkCancellation()
                    guard self.yktApi === api, case .loggedIn = self.auth,
                          CardSync.authFailure(error.localizedDescription) else { throw error }
                    await self.onForeground(recover: true)
                    try Task.checkCancellation()
                    guard self.yktApi === api else { return false }
                    api.discardCredential()
                    code = try await api.payCode()
                }
                let received = self.payClock.now
                LogStore.i("付款码接口返回：\(start.duration(to: received))")
                let content = code.qrcode
                let render = Task.detached(priority: .userInitiated) { Qr.raster(content) }
                guard let raster = await render.value else { throw XpuError("付款码图像生成失败") }
                try Task.checkCancellation()
                guard self.yktApi === api else { return false }
                // 现行服务要求每 60 秒刷新；从发起取码开始保守计时。
                let deadline = start.advanced(by: .seconds(50))
                guard self.payClock.now < deadline else { throw XpuError("取码超时，请重试") }
                if let quoted = CardActivity.cents(code.balance), let current = self.cents,
                   quoted != current, self.balanceJob == nil, case .loggedIn = self.auth {
                    self.loadCardUser(recheck: true)
                }
                self.payExpiry?.cancel()
                self.payValidUntil = deadline
                self.payCode = .ok(UIImage(cgImage: raster))
                self.payExpiry = Task { [weak self] in
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    guard let self, !Task.isCancelled else { return }
                    self.payValidUntil = nil
                    if case .ok = self.payCode {
                        self.payCode = self.payRequest == nil ? .err("付款码已过期，请刷新") : .loading
                    }
                }
                if !self.measuredFirstCode {
                    self.measuredFirstCode = true
                    LogStore.i("付款码首次就绪：应用初始化后 \(self.appStarted.duration(to: self.payClock.now))")
                }
                LogStore.i("付款码图像准备耗时：\(received.duration(to: self.payClock.now))")
                return true
            } catch {
                guard !Task.isCancelled, self.yktApi === api else { return false }
                LogStore.w("付款码取码失败：\(Http.errCode(error))，耗时 \(start.duration(to: self.payClock.now))")
                if self.payCode.value == nil { self.payCode = .err(CardSync.authFailure(error.localizedDescription)
                    ? "一卡通授权失败，请重试或重新登录" : error.localizedDescription.replacingOccurrences(of: "失败失败", with: "失败")) }
                return false
            }
        }
        if payCode.value == nil { payCode = .loading }
        payRequest = task
        return task
    }

    func waitForPaymentPreparation() async { _ = await payRequest?.value }

    var paymentRefreshDelay: Duration {
        guard let deadline = payValidUntil else { return .seconds(8) }
        return max(.seconds(1), payClock.now.duration(to: deadline) - .seconds(15))
    }

    private func resetPayCode() {
        stopPayWatch()
        balanceJob?.cancel()
        balanceJob = nil
        balancePending = false
        balanceChecked = nil
        balanceUnverified = false
        reconciliationStarted = nil
        expectedBalance = nil
        rechargeWatch?.cancel()
        rechargeWatch = nil
        rechargeActivity = nil
        rechargeBalanceBefore = nil
        rechargeOpen = false
        payRequest?.cancel()
        payExpiry?.cancel()
        payRequest = nil
        payExpiry = nil
        payValidUntil = nil
        payCode = .idle
        paySessionRevision += 1
    }
    @Published private(set) var balancePending = false
    @Published private(set) var balanceChecked: Date?
    private var balanceJob: Task<Void, Never>?
    private var expectedBalance: Int?
    private var reconciliationStarted: Date?
    @Published private(set) var balanceUnverified = false
    private var cents: Int? { cardUser.value.flatMap { CardActivity.cents($0.balance) } }

    // 所有余额写入都走同一个任务，避免旧响应覆盖新结果。
    func loadCardUser(recheck: Bool = false, periodic: Bool = false) {
        guard case .loggedIn = auth else { return }
        if periodic && balanceJob != nil { return }
        balanceJob?.cancel()
        let id = sessionID
        let delays = (recheck || expectedBalance != nil) && !periodic ? [0, 2, 3, 5, 10] : [0]
        if !periodic { balancePending = true }
        if cardUser.value == nil { cardUser = .loading }
        balanceJob = Task {
            defer { if !Task.isCancelled && id == sessionID { balanceJob = nil } }
            await onForeground()
            for delay in delays {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, id == sessionID,
                      UIApplication.shared.applicationState == .active else { return }
                do {
                    let card = try await ykt().user()
                    try Task.checkCancellation()
                    guard id == sessionID, let amount = CardActivity.cents(card.balance) else {
                        throw XpuError("余额暂不可用")
                    }
                    if paymentBalanceBefore == nil { paymentBalanceBefore = amount }
                    cardUser = .ok(card)
                    balanceChecked = .now
                    let status = CardSync.status(actual: amount, expected: expectedBalance,
                                                 elapsed: -(reconciliationStarted?.timeIntervalSinceNow ?? 0))
                    balanceUnverified = status == .unverified
                    balancePending = status == .waiting
                    if status != .matched { continue }
                    if expectedBalance != nil {
                        paymentBalanceBefore = amount
                        expectedBalance = nil
                        reconciliationStarted = nil
                        return
                    }
                    if !recheck { return }
                } catch {
                    guard !Task.isCancelled, id == sessionID else { return }
                    balancePending = true
                    if cardUser.value == nil { cardUser = .err("暂时无法读取卡片信息") }
                }
            }
        }
    }

    func loadTradeStatistics() async {
        guard case .loggedIn = auth else { return }
        if let tradeStatsRequest { return await tradeStatsRequest.value }

        let api = ykt()
        let now = Date.now
        let today = CampusDate.key(now)
        let monday = CampusDate.key(CampusDate.monday(containing: now))
        let earliest = TradeRange.start(0, now: now)

        if trades.value == nil {
            trades = TradeCache.load().map { .ok($0) } ?? .loading
        }
        if recentTradesDay != today || recentTrades.value == nil { recentTrades = .loading }
        recentTradesDay = today

        let request = Task {
            defer { if self.yktApi === api { self.tradeStatsRequest = nil } }

            do {
                let week = try await withTimeout(25) { try await api.trades(from: monday, to: today) }
                try Task.checkCancellation()
                guard self.yktApi === api else { return }
                guard week.isComplete else { throw XpuError("学校返回的本周流水不完整") }
                recentTrades = .ok(week.rows)
            } catch {
                guard !Task.isCancelled, self.yktApi === api else { return }
                recentTrades = .err(error.localizedDescription)
            }

            do {
                let history = try await withTimeout(45) {
                    try await api.trades(from: earliest, to: today, maxMonths: TradeRange.maxMonths)
                }
                try Task.checkCancellation()
                guard self.yktApi === api else { return }
                if history.isComplete {
                    TradeCache.save(history)
                    if recentTrades.value == nil { recentTrades = .ok(history.rows) }
                }
                trades = .ok(history)
            } catch {
                guard !Task.isCancelled, self.yktApi === api else { return }
                if let history = trades.value {
                    trades = .ok(TradeHistory(rows: history.rows, isComplete: false))
                } else {
                    trades = .err(error.localizedDescription)
                }
            }
        }
        tradeStatsRequest = request
        await request.value
    }

    /// 官方充值页：走一遍全新 SSO，把落地 URL（带 tid + singleAppId=recharge）交给 WebView
    func openOfficialRecharge() {
        rechargeWatch?.cancel()
        rechargeWatch = nil
        rechargeOpen = true
        rechargeBalanceBefore = cardUser.value.flatMap { CardActivity.cents($0.balance) }
        rechargeActivity = CardActivity(.recharge)
        load(\.official) {
            let (url, cookies) = try await self.recharge().officialEntry()
            return OfficialPage(url: url, cookies: cookies, cloudWaterToken: try await self.bath().token())
        }
    }

    /// 余额变化只作辅助信息。仅在服务端有对应新交易时显示成功。
    private func watchRecharge() {
        guard let activity = rechargeActivity, rechargeWatch == nil, case .loggedIn = auth else { return }
        let api = ykt()
        rechargeWatch = Task {
            defer { if !Task.isCancelled { rechargeWatch = nil } }
            for delay in [0, 2, 3, 4, 6, 8, 10, 12] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, self.yktApi === api else { return }
                guard UIApplication.shared.applicationState == .active else { continue }
                let typed = try? await api.latestRecharges(since: activity.started)
                guard !Task.isCancelled, self.yktApi === api else { return }
                var added = rechargeActivity?.consume(typed ?? [], typedRecharge: true) ?? []
                if added.isEmpty {
                    let latest = try? await api.latestTrades()
                    guard !Task.isCancelled, self.yktApi === api else { return }
                    added = rechargeActivity?.consume(latest ?? []) ?? []
                }
                if !added.isEmpty {
                    rechargeActivity = nil
                    confirmed(added, recharge: true)
                    rechargeBalanceBefore = nil
                    return
                }
                if delay >= 8 { loadCardUser(periodic: true) }
            }
            if !rechargeOpen {
                rechargeActivity = nil
                rechargeBalanceBefore = nil
                loadCardUser(periodic: true)
            }
        }
    }

    func resumeRechargeIfNeeded() {
        guard let activity = rechargeActivity else { return }
        if Date.now.timeIntervalSince(activity.started) > 900 {
            rechargeActivity = nil
            rechargeBalanceBefore = nil
            rechargeWatch?.cancel()
            rechargeWatch = nil
            return
        }
        watchRecharge()
    }

    private func confirmed(_ amounts: [Int], recharge: Bool) {
        let sum = Double(amounts.reduce(0, +)) / 100
        let title = recharge ? "充值到账" : "支付成功"
        let count = amounts.count > 1 ? " · \(amounts.count) 笔" : ""
        ToastCenter.shared.show(.ok, title + count + String(format: " ¥%.2f", sum), seconds: 3.5)
        let baseline = recharge ? rechargeBalanceBefore : paymentBalanceBefore
        expectedBalance = CardSync.expected(previous: expectedBalance ?? baseline, amounts: amounts, recharge: recharge)
        reconciliationStarted = .now
        paymentBalanceBefore = expectedBalance
        loadCardUser(recheck: true)
        let session = sessionID
        Task {
            if let pending = tradeStatsRequest { await pending.value }
            guard sessionID == session else { return }
            await loadTradeStatistics()
        }
    }

    private var paymentBalanceBefore: Int?
    func startPayWatch() {
        guard payWatch == nil, case .loggedIn = auth else { return }
        if paymentActivity == nil {
            paymentActivity = CardActivity(.payment)
            paymentBalanceBefore = cents
        }
        let api = ykt()
        payWatch = Task {
            defer { if !Task.isCancelled { self.payWatch = nil } }
            await onForeground()
            var attempts = 0
            while !Task.isCancelled, self.yktApi === api {
                if let rows = try? await api.latestTrades(), !Task.isCancelled, self.yktApi === api {
                    let payments = paymentActivity?.consume(rows) ?? []
                    if !payments.isEmpty {
                        confirmed(payments, recharge: false)
                        _ = await preparePayCode(force: true)
                        attempts = 0
                    }
                }
                guard !Task.isCancelled else { return }
                attempts += 1
                if attempts % 5 == 0 { loadCardUser(periodic: true) }
                try? await Task.sleep(for: .seconds(attempts < 25 ? 2 : 6))
            }
        }
    }

    func stopPayWatch(pause: Bool = false) {
        if !pause { paymentActivity = nil; paymentBalanceBefore = nil }
        payWatch?.cancel()
        payWatch = nil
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
            LogStore.i("用水码缓存命中")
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
    func loadBathRecords() { Task { await refreshBathRecords() } }

    func refreshBathRecords(manual: Bool = false) async {
        let saved = bathRecordsAsOf
        await updateBathRecords()
        if manual {
            if saved == bathRecordsAsOf { ToastCenter.shared.bad("洗浴记录未更新，请稍后重试") }
            else { ToastCenter.shared.ok("洗浴记录已更新") }
        }
    }

    private func updateBathRecords() async {
        guard case .loggedIn = auth else { return }
        if let bathRecordsRequest { return await bathRecordsRequest.value }
        let api = bath()
        let activeAccount = account
        if bathRecords.value == nil {
            if let cached = BathCache.load() {
                bathRecordsAsOf = cached.savedAt
                bathRecords = .ok(cached.months)
            } else {
                bathRecords = .loading
            }
        }
        let request = Task {
            defer { if !Task.isCancelled { self.bathRecordsRequest = nil } }
            do {
                let records = try await withTimeout(45) { try await api.allDebitRecords() }
                try Task.checkCancellation()
                guard self.account == activeAccount else { return }
                BathCache.save(records)
                bathRecordsAsOf = .now
                bathRecords = .ok(records)
            } catch {
                guard !Task.isCancelled, self.account == activeAccount else { return }
                if bathRecords.value == nil {
                    bathRecords = .err(error.localizedDescription)
                } else {
                    LogStore.w("洗浴记录刷新失败：\(error.localizedDescription)")
                }
            }
        }
        bathRecordsRequest = request
        await request.value
    }

    // MARK: - 教务

    /// 课表数据源用正方，不用门户（门户第 16 周只返回 2 门且教师拼错）；门户只取周次、日期、节次时间
    func loadTimetable() {
        guard !timetable.isLoading else { return }
        load(\.timetable) { try await self.fetchTimetable(week: 0, reuseCurrent: false) }
    }

    func fetchTimetable(week: Int, reuseCurrent: Bool = true) async throws -> PortalWeek {
        let session = sessionID
        let reference: PortalWeek
        if reuseCurrent, let current = timetable.value,
           let monday = CampusDate.parseDay(current.startDate),
           monday == CampusDate.monday(containing: .now) {
            reference = current
        } else {
            reference = try await portal().week(includeCourses: false)
        }

        guard session == sessionID else { throw CancellationError() }
        var target = reference
        if week > 0, week != reference.week, let monday = CampusDate.parseDay(reference.startDate) {
            target.week = week
            target.weekName = "第 \(week) 周"
            target.startDate = CampusDate.key(CampusDate.addingDays((week - reference.week) * 7, to: monday))
        }

        if let cached = jwTimetable {
            if Schedule.read() == nil { ScheduleSharing.publish(cached, reference: reference, api: jw()) }
            return buildWeek(target, cached)
        }
        let fresh = try await jw().timetable()
        try Task.checkCancellation()
        guard session == sessionID else { throw CancellationError() }
        jwTimetable = fresh
        TimetableCache.save(fresh)
        ScheduleSharing.publish(fresh, reference: reference, api: jw())
        return buildWeek(target, fresh)
    }

    private var scheduleRequest: Task<Bool, Never>?
    func refreshTimetable() {
        let last = TimetableCache.savedAt()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if last > 0 && now - last < AppViewModel.refreshGapMs {
            LogStore.i("课表缓存未过期，跳过对账")
            return
        }
        guard jwTimetable != nil else { return }
        Task { _ = await updateSchedule(manual: false) }
    }

    func updateSchedule(manual: Bool) async -> Bool {
        let session = sessionID
        if scheduleRequest == nil {
            scheduleRequest = Task {
                defer { if session == sessionID { scheduleRequest = nil } }
                do {
                    let fresh = try await withTimeout(45) { try await self.jw().timetable() }
                    try Task.checkCancellation()
                    let current = try await withTimeout(30) { try await self.portal().week(includeCourses: false) }
                    guard sessionID == session, !Task.isCancelled else { return false }
                    jwTimetable = fresh
                    TimetableCache.save(fresh)
                    ScheduleSharing.publish(fresh, reference: current, api: jw())
                    timetable = .ok(buildWeek(current, fresh))
                    return true
                } catch {
                    LogStore.w("课表刷新失败")
                    return false
                }
            }
        }
        let success = await scheduleRequest?.value ?? false
        if manual && session == sessionID {
            ToastCenter.shared.show(success ? .ok : .bad, success ? "课表已更新" : "课表刷新失败，请稍后重试")
        }
        return success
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
    private var listRequests: [String: Task<Bool, Never>] = [:]

    /// 同一列表的自动加载、下拉与工具栏共用一次网络请求。
    private func refreshList<T>(_ key: String, title: String, manual: Bool,
                                state: ReferenceWritableKeyPath<AppViewModel, Ui<T>>,
                                save: @escaping (T) -> Void = { _ in },
                                fetch: @escaping () async throws -> T) async {
        guard case .loggedIn = auth else { return }
        let session = sessionID
        if listRequests[key] == nil {
            if self[keyPath: state].value == nil { self[keyPath: state] = .loading }
            listRequests[key] = Task {
                defer { if session == sessionID { listRequests[key] = nil } }
                do {
                    let value = try await withTimeout(45, fetch)
                    guard sessionID == session, !Task.isCancelled else { return false }
                    save(value)
                    self[keyPath: state] = .ok(value)
                    return true
                } catch {
                    if sessionID == session, self[keyPath: state].value == nil {
                        self[keyPath: state] = .err(error.localizedDescription)
                    }
                    return false
                }
            }
        }
        let success = await listRequests[key]?.value ?? false
        if manual && session == sessionID {
            ToastCenter.shared.show(success ? .ok : .bad, title + (success ? "已更新" : "刷新失败，请稍后重试"))
        }
    }

    func loadGrades() { Task { await refreshGrades() } }
    func refreshGrades(manual: Bool = false) async {
        await refreshList("grades", title: "成绩", manual: manual, state: \.grades) { try await self.jw().grades() }
    }

    func loadExams() { Task { await refreshExams() } }
    func refreshExams(manual: Bool = false) async {
        let key = "exams-" + account.utf8.map { String(format: "%02x", $0) }.joined()
        if case .idle = exams, let cached = ListCache.load(key, [Exam].self) {
            exams = .ok(cached)
            ScheduleSharing.publishExams(cached)
        }
        await refreshList(key, title: "考试", manual: manual, state: \.exams,
                          save: { ListCache.save(key, $0); ScheduleSharing.publishExams($0) }) { try await self.jw().exams() }
    }

    func loadSigns() { Task { await refreshSigns() } }
    func refreshSigns(manual: Bool = false) async {
        let key = "signs-" + account.utf8.map { String(format: "%02x", $0) }.joined()
        if case .idle = signs, let cached = ListCache.load(key, [SignItem].self) { signs = .ok(cached) }
        await refreshList(key, title: "签到", manual: manual, state: \.signs,
                          save: { ListCache.save(key, $0) }) { try await self.wz().signs() }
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
    func loadLeaveProof(id: String) { load(\.leaveProof) { try await self.wz().proof(leavesId: id) } }

    func applyLeave(submit: Int, body: [String: Any]) {
        act(submit == 1 ? "请假已提交" : "草稿已保存") { try await self.wz().applyLeave(submit: submit, body: body) }
    }
    func revokeLeave(id: String) { act("已撤回") { try await self.wz().revokeLeave(id: id) } }
    func deleteLeave(id: String) { act("已删除") { try await self.wz().deleteLeave(leavesId: id) } }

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
        let today = CampusDate.key(.now)
        loadOnlineLogs(start: today, end: today)
    }

    func studentServices() throws -> WzApi {
        guard case .loggedIn = auth else { throw XpuError("请先登录校园账号") }
        return wz()
    }

    /// 校园网自助系统：解绑设备要在官方页面里点（解绑接口没开放）
    func openDrSelf() {
        load(\.drSelf) {
            let (url, cookies) = try await self.dr().selfEntry()
            return OfficialPage(url: url, cookies: cookies, cloudWaterToken: "")
        }
    }
}
