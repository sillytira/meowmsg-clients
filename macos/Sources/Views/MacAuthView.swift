import SwiftUI

public struct MacAuthView: View {
    @ObservedObject private var auth = MeowMacAuthService.shared

    @State private var identifier = ""
    @State private var password = ""
    @State private var totpCode = ""
    @State private var isSubmitting = false

    public init() {}

    public var body: some View {
        ZStack {
            MeowMacTheme.canvas.ignoresSafeArea()
            RadialGradient(
                colors: [MeowMacTheme.accent.opacity(0.16), .clear],
                center: .topTrailing,
                startRadius: 30,
                endRadius: 520
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: "cat.fill")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundColor(MeowMacTheme.accent)
                Text("MeowMSG for macOS")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundColor(.white)
                Text("Liquid Glass • ScreenCaptureKit 1440p60 • P-256 E2EE")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(MeowMacTheme.textSecondary)

                VStack(spacing: 12) {
                    TextField("Email or Username", text: $identifier)
                        .textFieldStyle(.plain)
                        .padding(12)
                        .background(MeowMacTheme.elevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    SecureField("Password", text: $password)
                        .textFieldStyle(.plain)
                        .padding(12)
                        .background(MeowMacTheme.elevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onSubmit { Task { await signIn() } }

                    if auth.requires2FA {
                        TextField("6-Digit 2FA / Recovery Code", text: $totpCode)
                            .textFieldStyle(.plain)
                            .padding(12)
                            .background(MeowMacTheme.elevated)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if let err = auth.authError, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(MeowMacTheme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack {
                            if isSubmitting { ProgressView().controlSize(.small) }
                            Text("Sign In")
                                .font(.system(size: 14, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .foregroundColor(MeowMacTheme.accentInk)
                        .background(MeowMacTheme.accent)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)

                    Button {
                        Task { await signInPasskey() }
                    } label: {
                        Label(
                            auth.pendingWebAuthnOptions != nil ? "Verify Passkey" : "Sign in with Passkey",
                            systemImage: "person.badge.key.fill"
                        )
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .macGlassCapsule(interactive: true)
                    .disabled(isSubmitting)
                }
                .padding(22)
                .frame(width: 380)
                .macGlassCard(cornerRadius: 24, interactive: false)
            }
        }
    }

    private func signIn() async {
        isSubmitting = true
        defer { isSubmitting = false }
        let ok = await auth.login(identifier: identifier, password: password, totpCode: totpCode)
        if ok {
            await MeowMacStore.shared.startSessionIfAuthenticated()
        }
    }

    private func signInPasskey() async {
        isSubmitting = true
        defer { isSubmitting = false }
        let ok = await auth.loginWithPasskey(identifier: identifier, password: password)
        if ok {
            await MeowMacStore.shared.startSessionIfAuthenticated()
        }
    }
}
