import SwiftUI

public struct MacGlassContainer<Content: View>: View {
    private let spacing: CGFloat
    private let content: () -> Content

    public init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

public extension View {
    @ViewBuilder
    func macGlassCapsule(interactive: Bool = true, tinted: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if tinted {
                self.glassEffect(
                    interactive ? .regular.tint(MeowMacTheme.accent).interactive() : .regular.tint(MeowMacTheme.accent),
                    in: .capsule
                )
            } else {
                self.glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
            }
        } else {
            fallbackMacCapsule(tinted: tinted)
        }
        #else
        fallbackMacCapsule(tinted: tinted)
        #endif
    }

    @ViewBuilder
    private func fallbackMacCapsule(tinted: Bool) -> some View {
        self
            .background {
                if tinted {
                    Capsule().fill(MeowMacTheme.accent.opacity(0.92))
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
    }

    @ViewBuilder
    func macGlassCard(cornerRadius: CGFloat = 20, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            fallbackMacCard(cornerRadius: cornerRadius)
        }
        #else
        fallbackMacCard(cornerRadius: cornerRadius)
        #endif
    }

    @ViewBuilder
    private func fallbackMacCard(cornerRadius: CGFloat) -> some View {
        self
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.25), Color.white.opacity(0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
    }

    @ViewBuilder
    func macGlassButtonStyle(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            self.buttonStyle(.plain)
        }
        #else
        self.buttonStyle(.plain)
        #endif
    }
}
