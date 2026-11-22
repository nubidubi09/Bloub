import SwiftUI

// The app's own controls, in HALO's glass (Ben-Brain/nsac-2026, liquid-glass-navbar): real glass with a light tint,
// a bright top edge, a thin white inner border, our white-blue-purple rim and a soft blue shadow. Light and dark.

/// Our rim: white at the top, into light blue and purple, like the notch.
let glassRim = LinearGradient(colors: [.white.opacity(0.6), Color(red: 0.6, green: 0.8, blue: 1).opacity(0.35),
                                       Color(red: 0.75, green: 0.6, blue: 1).opacity(0.3)],
                              startPoint: .top, endPoint: .bottom)

/// Soft blue shadow from HALO (rgb 0, 40, 90).
let glassShadow = Color(red: 0, green: 40 / 255, blue: 90 / 255)

extension View {
    /// HALO glass behind this view, in `shape`. `glow` brightens it, for hover and focus.
    func haloGlass<S: InsettableShape>(in shape: S, glow: Bool = false) -> some View {
        modifier(HaloGlass(shape: shape, glow: glow))
    }
}

struct HaloGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var glow: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    Color.clear.glassEffect(.regular.tint(dark ? Color(red: 10 / 255, green: 18 / 255, blue: 40 / 255).opacity(0.26)
                                                               : .white.opacity(0.14)), in: shape)
                }
            }
            .overlay {
                shape.strokeBorder(glassRim, lineWidth: glow ? 1.5 : 1)
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.34 : 0.7), .clear],
                                                  startPoint: .top, endPoint: .center), lineWidth: 1) // bright top edge
            }
            .shadow(color: glassShadow.opacity(glow ? 0.35 : 0.2), radius: glow ? 16 : 12, y: 8)
            .shadow(color: glassShadow.opacity(0.08), radius: 3, y: 2)
    }
}

/// A glass capsule button. It glows under the pointer and dips a little when pressed.
struct HaloButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlassButton(configuration: configuration)
    }

    private struct GlassButton: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 14)
                .frame(height: 34)
                .haloGlass(in: Capsule(), glow: hovering)
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.spring(duration: 0.25, bounce: 0.3), value: configuration.isPressed)
                .animation(.spring(duration: 0.3), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// Chat or Code, as a glass pill. The chosen side is a bright glass drop that slides over (HALO's nimbus-drop).
struct GlassModeSwitch: View {
    @Binding var mode: AppMode
    @Namespace private var drop
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppMode.allCases, id: \.self) { option in
                Button {
                    withAnimation(.spring(duration: 0.4, bounce: 0.25)) { mode = option }
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 13, weight: mode == option ? .semibold : .medium))
                        .foregroundStyle(mode == option ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background {
                            if mode == option {
                                Capsule()
                                    .fill(.white.opacity(scheme == .dark ? 0.16 : 0.38))
                                    .overlay(Capsule().fill(RadialGradient(colors: [.white.opacity(scheme == .dark ? 0.3 : 0.75), .clear],
                                                                           center: UnitPoint(x: 0.3, y: 0), startRadius: 0, endRadius: 40)))
                                    .overlay(Capsule().strokeBorder(.white.opacity(scheme == .dark ? 0.3 : 0.55), lineWidth: 1))
                                    .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                                    .matchedGeometryEffect(id: "drop", in: drop)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == option ? .isSelected : [])
            }
        }
        .padding(3)
        .haloGlass(in: Capsule())
    }
}

/// Our glow behind the app's content, so the glass has something to bend.
struct GlowBackdrop: View {
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.45, green: 0.65, blue: 1).opacity(0.14), .clear],
                           center: .top, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.7, green: 0.55, blue: 1).opacity(0.10), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 480)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
