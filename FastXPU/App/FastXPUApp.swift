import SwiftUI

@main
struct FastXPUApp: App {
    @StateObject private var vm = AppViewModel()

    init() {
        LogStore.initStore()
        LogStore.i("app 启动 \(UIDevice.current.model) iOS \(UIDevice.current.systemVersion)")
        _ = Crypto.selfTest()
    }

    var body: some Scene {
        WindowGroup {
            XpuTheme {
                RootView(vm: vm)
            }
        }
    }
}

struct RootView: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var checking = true
    private var signedIn: Bool { if case .loggedIn = vm.auth { return true }; return false }

    var body: some View {
        ZStack {
            pal.bg.ignoresSafeArea()
            if signedIn {
                HomeScreen(vm: vm)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
            } else if checking || vm.automaticLogin {
                VStack(spacing: 16) {
                    ServiceIcon(symbol: "graduationcap.fill")
                    Text("FastXPU").font(.largeTitle.bold())
                    ProgressView("正在自动登录…").foregroundStyle(.secondary)
                }.transition(.opacity)
            } else { LoginScreen(vm: vm).transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.24), value: signedIn)
        .onAppear {
            vm.autoLoginIfNeeded()
            checking = false
        }
        .onChange(of: scenePhase) { _, p in
            switch p {
            case .background: vm.markBackground()
            case .active:
                Task { await vm.onForeground(); vm.resumeRechargeIfNeeded() }
            default: break
            }
        }
        .onOpenURL { url in
            if url.scheme == "fastxpu", let host = url.host, let route = CampusRoute(rawValue: host) {
                vm.widgetRoute = route
            }
        }
        .toastLayer()
    }
}
