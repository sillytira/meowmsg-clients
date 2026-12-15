import SwiftUI
import UIKit

public struct MeowGlassContainer<Content: View>: View {
    private let spacing: CGFloat
    private let content: () -> Content

    public init(spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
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
    func meowGlassCapsule(interactive: Bool = true, tinted: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if tinted {
                self.glassEffect(
                    interactive ? .regular.tint(MeowTheme.accent).interactive() : .regular.tint(MeowTheme.accent),
                    in: .capsule
                )
            } else {
                self.glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
            }
        } else {
            fallbackGlassCapsule(tinted: tinted)
        }
        #else
        fallbackGlassCapsule(tinted: tinted)
        #endif
    }

    @ViewBuilder
    private func fallbackGlassCapsule(tinted: Bool) -> some View {
        self
            .background {
                ZStack {
                    if tinted {
                        Capsule().fill(MeowTheme.accent.opacity(0.92))
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.14), Color.white.opacity(0.03), MeowTheme.accent.opacity(0.07)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                }
            }
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.36), Color.white.opacity(0.08), MeowTheme.accent.opacity(0.24)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.45), radius: 16, x: 0, y: 8)
    }

    @ViewBuilder
    func meowGlassCard(cornerRadius: CGFloat = 22, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            fallbackGlassCard(cornerRadius: cornerRadius)
        }
        #else
        fallbackGlassCard(cornerRadius: cornerRadius)
        #endif
    }

    @ViewBuilder
    private func fallbackGlassCard(cornerRadius: CGFloat) -> some View {
        self
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.12), Color.white.opacity(0.02), MeowTheme.accent.opacity(0.05)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.32), Color.white.opacity(0.07), MeowTheme.accent.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.45), radius: 18, x: 0, y: 10)
    }

    @ViewBuilder
    func meowGlassUnion<ID: Hashable & Sendable>(id: ID, namespace: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffectUnion(id: id, namespace: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func meowGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func meowGlassButtonStyle(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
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

/// UIKit `UIGlassEffect` / `UIGlassContainerEffect` backdrop for full-screen video & screen-share stages.
public struct MeowUIKitGlassBackdrop: UIViewRepresentable {
    public var cornerRadius: CGFloat
    public var interactive: Bool

    public init(cornerRadius: CGFloat = 24, interactive: Bool = true) {
        self.cornerRadius = cornerRadius
        self.interactive = interactive
    }

    public func makeUIView(context: Context) -> UIVisualEffectView {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let container = UIVisualEffectView(effect: UIGlassContainerEffect())
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = interactive
            let inner = UIVisualEffectView(effect: glass)
            inner.translatesAutoresizingMaskIntoConstraints = false
            inner.layer.cornerRadius = cornerRadius
            inner.clipsToBounds = true
            container.contentView.addSubview(inner)
            NSLayoutConstraint.activate([
                inner.leadingAnchor.constraint(equalTo: container.contentView.leadingAnchor),
                inner.trailingAnchor.constraint(equalTo: container.contentView.trailingAnchor),
                inner.topAnchor.constraint(equalTo: container.contentView.topAnchor),
                inner.bottomAnchor.constraint(equalTo: container.contentView.bottomAnchor),
            ])
            return container
        }
        #endif
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        blur.layer.cornerRadius = cornerRadius
        blur.layer.borderWidth = 1
        blur.layer.borderColor = UIColor.white.withAlphaComponent(0.2).cgColor
        blur.clipsToBounds = true
        return blur
    }

    public func updateUIView(_ uiView: UIVisualEffectView, context: Context) {}
}
