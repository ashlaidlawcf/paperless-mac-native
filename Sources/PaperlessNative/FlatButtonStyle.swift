import SwiftUI

/// The app's flat button look: solid accent fill for the primary action, a soft tinted
/// fill for everything else. No gradients, borders, shadows or glass.
struct FlatButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        FlatButton(configuration: configuration, prominent: prominent)
    }

    private struct FlatButton: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @State private var hovering = false

        private var metrics: (font: Font, h: CGFloat, v: CGFloat, radius: CGFloat) {
            switch controlSize {
            case .mini, .small: return (.caption.weight(.medium), 8, 3, 6)
            case .large, .extraLarge: return (.body.weight(.medium), 16, 8, 10)
            default: return (.callout.weight(.medium), 12, 5, 8)
            }
        }

        var body: some View {
            let m = metrics
            configuration.label
                .font(m.font)
                .lineLimit(1)
                .padding(.horizontal, m.h)
                .padding(.vertical, m.v)
                .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(background, in: RoundedRectangle(cornerRadius: m.radius, style: .continuous))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: m.radius, style: .continuous))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
        }

        private var background: AnyShapeStyle {
            let pressed = configuration.isPressed
            if prominent {
                return AnyShapeStyle(Color.accentColor.opacity(pressed ? 0.75 : (hovering && isEnabled ? 0.9 : 1)))
            }
            return AnyShapeStyle(Color.primary.opacity(pressed ? 0.16 : (hovering && isEnabled ? 0.11 : 0.07)))
        }
    }
}

extension ButtonStyle where Self == FlatButtonStyle {
    static var flat: FlatButtonStyle { FlatButtonStyle() }
    static var flatProminent: FlatButtonStyle { FlatButtonStyle(prominent: true) }
}
