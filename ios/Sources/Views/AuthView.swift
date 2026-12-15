import SwiftUI

public struct AuthView: View {
    @ObservedObject private var auth = MeowAuthService.shared

    @State private var isRegisterMode = false
    @State private var identifier = ""
    @State private var email = ""
    @State private var username = ""
    @State private var displayName = ""
    @State private var password = ""
    @State private var totpCode = ""
    @State private var inviteCode = ""
    @State private var isSubmitting = false

    public init() {}

    public var body: some View {
        ZStack {
            MeowTheme.canvas.ignoresSafeArea()

            RadialGradient(
                colors: [MeowTheme.accent.opacity(0.18), Color.clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 380
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 36)

                    VStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(MeowTheme.accent.opacity(0.16))
                                .frame(width: 72, height: 72)
                            Image(systemName: "cat.fill")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundColor(MeowTheme.accent)
                        }
                        Text("MeowMSG")
                            .font(.system(size: 30, weight: .heavy))
                            .foregroundColor(.white)
                        Text("End-to-End Encrypted • Liquid Glass Native")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(MeowTheme.textSecondary)
                    }

                    VStack(spacing: 14) {
                        Picker("Mode", selection: $isRegisterMode) {
                            Text("Sign In").tag(false)
                            Text("Create Account").tag(true)
                        }
                        .pickerStyle(.segmented)

                        if isRegisterMode {
                            glassField("Email", text: $email, icon: "envelope.fill", keyboard: .emailAddress)
                            glassField("Username", text: $username, icon: "at")
                            glassField("Display Name", text: $displayName, icon: "person.fill")
                        } else {
                            glassField("Email or Username", text: $identifier, icon: "person.crop.circle.fill", keyboard: .emailAddress)
                        }

                        glassSecureField("Password", text: $password, icon: "lock.fill")

                        if isRegisterMode {
                            glassField("Invite Code (Optional)", text: $inviteCode, icon: "ticket.fill")
                        } else if auth.requires2FA {
                            glassField("6-Digit 2FA / Recovery Code", text: $totpCode, icon: "key.fill", keyboard: .numberPad)
                        }

                        if let err = auth.authError, !err.isEmpty {
                            Text(err)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(MeowTheme.danger)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }

                        Button {
                            Task { await submit() }
                        } label: {
                            HStack(spacing: 8) {
                                if isSubmitting {
                                    ProgressView()
                                        .tint(MeowTheme.accentInk)
                                }
                                Text(isRegisterMode ? "Create Native Account" : "Sign In")
                                    .font(.system(size: 15, weight: .bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .foregroundColor(MeowTheme.accentInk)
                            .background(MeowTheme.accent)
                            .clipShape(Capsule())
                        }
                        .disabled(isSubmitting)

                        if !isRegisterMode {
                            Button {
                                Task { await submitPasskey() }
                            } label: {
                                Label(
                                    auth.pendingWebAuthnOptions != nil ? "Verify Passkey" : "Sign in with Passkey",
                                    systemImage: "person.badge.key.fill"
                                )
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                            .meowGlassCapsule(interactive: true)
                            .disabled(isSubmitting)
                        }
                    }
                    .padding(20)
                    .meowGlassCard(cornerRadius: 28, interactive: false)
                    .padding(.horizontal, 20)

                    Text("Connected to \(MeowConfig.appOrigin)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(MeowTheme.textMuted)
                }
                .padding(.bottom, 32)
            }
        }
    }

    private func glassField(
        _ title: String,
        text: Binding<String>,
        icon: String,
        keyboard: UIKeyboardType = .default
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(MeowTheme.accent)
                .frame(width: 20)
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(keyboard)
                .foregroundColor(.white)
                .font(.system(size: 14))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(MeowTheme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(MeowTheme.border, lineWidth: 1)
        )
    }

    private func glassSecureField(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(MeowTheme.accent)
                .frame(width: 20)
            SecureField(title, text: text)
                .textInputAutocapitalization(.never)
                .foregroundColor(.white)
                .font(.system(size: 14))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(MeowTheme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(MeowTheme.border, lineWidth: 1)
        )
    }

    private func submit() async {
        isSubmitting = true
        defer { isSubmitting = false }
        let ok: Bool
        if isRegisterMode {
            ok = await auth.register(
                email: email,
                username: username,
                displayName: displayName,
                password: password,
                inviteCode: inviteCode
            )
        } else {
            ok = await auth.login(identifier: identifier, password: password, totpCode: totpCode)
        }
        if ok {
            await MeowAppStore.shared.startSessionIfAuthenticated()
        }
    }

    private func submitPasskey() async {
        isSubmitting = true
        defer { isSubmitting = false }
        let ok = await auth.loginWithPasskey(identifier: identifier, password: password)
        if ok {
            await MeowAppStore.shared.startSessionIfAuthenticated()
        }
    }
}
