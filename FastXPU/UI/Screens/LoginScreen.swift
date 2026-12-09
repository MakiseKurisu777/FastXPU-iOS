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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("X")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(pal.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("XPU").font(.system(size: 22)).foregroundStyle(pal.ink)
                    Text("西安工程大学 · 校园服务").font(.system(size: 12)).foregroundStyle(pal.inkSub)
                }
            }

            Spacer().frame(height: 36)

            Text("学号").font(.system(size: 13)).foregroundStyle(pal.inkSub)
            Spacer().frame(height: 6)
            TextField("请输入学号", text: $account)
                .font(.system(size: 16))
                .foregroundStyle(pal.ink)
                .keyboardType(.numberPad)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(working)
                .focused($field, equals: .account)
                .submitLabel(.next)
                .onSubmit { field = .password }
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(pal.fieldBg)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(pal.divider, lineWidth: 1))

            Spacer().frame(height: 16)

            Text("统一认证密码").font(.system(size: 13)).foregroundStyle(pal.inkSub)
            Spacer().frame(height: 6)
            HStack(spacing: 0) {
                Group {
                    if showPwd {
                        TextField("", text: $password)
                    } else {
                        SecureField("", text: $password)
                    }
                }
                .font(.system(size: 16))
                .foregroundStyle(pal.ink)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(working)
                .focused($field, equals: .password)
                .submitLabel(.go)
                .onSubmit { if !account.isEmpty && !password.isEmpty { submit() } }
                .padding(.leading, 14)

                Button { showPwd.toggle() } label: {
                    Image(systemName: showPwd ? "eye.slash" : "eye")
                        .font(.system(size: 17))
                        .foregroundStyle(pal.inkFaint)
                        .frame(width: 44, height: 44)
                }
                .pressable()
            }
            .frame(height: 48)
            .background(pal.fieldBg)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(pal.divider, lineWidth: 1))

            if let failed {
                Spacer().frame(height: 12)
                Text(failed).font(.system(size: 13)).foregroundStyle(pal.bad)
            }

            Spacer().frame(height: 28)

            if working {
                HStack(spacing: 10) {
                    ProgressView().tint(pal.accent)
                    Text("正在登录…").font(.system(size: 14)).foregroundStyle(pal.inkSub)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 46)
            } else {
                PrimaryButton("登录", enabled: !account.isEmpty && !password.isEmpty) {
                    submit()
                }
            }

            Spacer().frame(height: 20)
            Text("密码只用于向学校统一认证换取一次性票据，不会发送到任何第三方服务器。")
                .font(.system(size: 12))
                .foregroundStyle(pal.inkFaint)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pal.bg.ignoresSafeArea())
        .sensoryFeedback(.error, trigger: failed) { _, new in new != nil }
    }
}
