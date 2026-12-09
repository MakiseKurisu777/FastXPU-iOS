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

    var body: some View {
        ZStack {
            pal.surface.ignoresSafeArea()
            switch vm.auth {
            case .loggedIn:
                HomeScreen(vm: vm)
            default:
                LoginScreen(vm: vm)
            }
        }
        .onAppear { vm.autoLoginIfNeeded() }
        .onChange(of: scenePhase) { _, p in
            switch p {
            case .background: vm.markBackground()
            case .active: Task { await vm.onForeground() }
            default: break
            }
        }
        .toastLayer()
    }
}
