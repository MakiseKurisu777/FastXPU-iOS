import SwiftUI

struct LoginScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var account = ""
    @State private var password = ""
    @State private var showPwd = false
    @FocusState private var field: Field?

    private enum Field: Hashable { case account, password }

    private var working: Bool {
        if case .working = vm.auth { return true }
        return false
    }

    private var failed: String? {
        if case .failed(let m) = vm.auth { return m }
        return nil
    }

    private func submit() {
        field = nil
        vm.login(account: account.trimmingCharacters(in: .whitespaces),
                 password: password, remember: true)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Image(systemName: "graduationcap.fill")
                        .frame(width: 76, height: 76).background(pal.accentSoft, in: RoundedRectangle(cornerRadius: Shape.l))
                        .font(.largeTitle)
                        .foregroundStyle(pal.accent)
                        .accessibilityHidden(true)
                    Text("Fast XPU").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("西安工程大学 · 第三方校园服务").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)

                SectionCard(padding: 0) {
                    credentialRow("学号") {
                        TextField("请输入学号", text: $account)
                            .keyboardType(.numberPad)
                            .textContentType(.username)
                            .focused($field, equals: .account)
                            .submitLabel(.next)
                            .onSubmit { field = .password }
                    }
                    Divider().padding(.leading, 16)
                    credentialRow("统一认证密码") {
                        HStack {
                            Group {
                                if showPwd {
                                    TextField("请输入密码", text: $password)
                                } else {
                                    SecureField("请输入密码", text: $password)
                                }
                            }
                            .textContentType(.password)
                            .focused($field, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { if canSubmit { submit() } }
                            Button {
                                showPwd.toggle()
                                field = .password
                            } label: {
                                Image(systemName: showPwd ? "eye.slash" : "eye")
                                    .frame(width: 44, height: 44)
                            }
                            .pressable()
                            .accessibilityLabel(showPwd ? "隐藏密码" : "显示密码")
                        }
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(working)

                if let failed {
                    Label(failed, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(pal.bad)
                }

                if working {
                    ProgressView("正在登录…")
                        .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    PrimaryButton("登录", enabled: canSubmit) { submit() }
                }

                Text("密码用于学校统一认证。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24)
            .screenContent(maxWidth: 420)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(pal.bg.ignoresSafeArea())
        .sensoryFeedback(.error, trigger: failed) { _, new in new != nil }
    }

    private var canSubmit: Bool {
        !account.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    private func credentialRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
            content()
                .accessibilityLabel(label)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}
