import SwiftUI

// The app's own controls, in HALO's glass (Ben-Brain/nsac-2026, liquid-glass-navbar). Like HALO, the glass bends what
// is behind it: the window's backdrop (soft colour clouds and fine lines) is drawn again inside each control and bent
// through our lens (HaloLens.metal: magnified middle, light bent at the rim, a ripple, colour fringes), then softened
// as HALO does (blur 2, saturate 1.2, brighten 1.08). On top: a light tint, HALO's water light that follows the
// cursor and ripples on clicks (haloLight), a bright top edge, our white-blue-purple rim and a soft blue shadow.
// Text scrolling behind a control is not bent; only the backdrop is.

/// Our rim: white at the top, into light blue and purple, like the notch.
let glassRim = LinearGradient(colors: [.white.opacity(0.6), Color(red: 0.6, green: 0.8, blue: 1).opacity(0.35),
                                       Color(red: 0.75, green: 0.6, blue: 1).opacity(0.3)],
                              startPoint: .top, endPoint: .bottom)

/// Soft blue shadow from HALO (rgb 0, 40, 90).
let glassShadow = Color(red: 0, green: 40 / 255, blue: 90 / 255)

extension View {
    /// HALO glass behind this view, in `shape` (`cornerRadius` nil = a capsule). `glow` brightens the rim.
    func haloGlass<S: InsettableShape>(in shape: S, cornerRadius: CGFloat? = nil, glow: Bool = false) -> some View {
        modifier(HaloGlass(shape: shape, cornerRadius: cornerRadius, glow: glow))
    }
}

struct HaloGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var cornerRadius: CGFloat?
    var glow: Bool
    @State private var hovering = false
    @State private var cursor = CGPoint.zero
    @State private var hoverChanged = Date.distantPast
    @State private var ripples: [GlassRipple] = []
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    GeometryReader { geo in
                        LensedBackdrop(frame: geo.frame(in: .global), dark: dark)
                    }
                    .clipShape(shape)
                    shape.fill(dark ? Color(red: 10 / 255, green: 18 / 255, blue: 40 / 255).opacity(0.26) : .white.opacity(0.14))
                    GlassLight(cornerRadius: cornerRadius, hovering: hovering, cursor: cursor,
                               hoverChanged: hoverChanged, ripples: ripples)
                }
            }
            .overlay {
                shape.strokeBorder(glassRim, lineWidth: glow ? 1.5 : 1)
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.34 : 0.7), .clear],
                                                  startPoint: .top, endPoint: .center), lineWidth: 1) // bright top edge
            }
            .shadow(color: glassShadow.opacity(glow ? 0.35 : 0.2), radius: glow ? 16 : 12, y: 8)
            .shadow(color: glassShadow.opacity(0.08), radius: 3, y: 2)
            .onContinuousHover { phase in // the cursor lifts the water where it is
                switch phase {
                case .active(let point):
                    if !hovering { hoverChanged = .now }
                    hovering = true
                    cursor = point
                case .ended:
                    hovering = false
                    hoverChanged = .now
                }
            }
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in // every click sends a ripple
                ripples = ripples.filter { Date.now.timeIntervalSince($0.at) < 2.4 } + [GlassRipple(at: tap.location)]
            })
    }
}

struct GlassRipple {
    var x: CGFloat, y: CGFloat
    var at = Date.now
    var strength: Float = 0.8 // HALO's tap strength
    init(at point: CGPoint) { x = point.x; y = point.y }
}

/// HALO's water light over the glass (haloLight in HaloLens.metal). The cursor's bump eases in and out over about
/// 0.15 s, as in HALO. No idle wave: the light only moves while you point at the glass or a ripple runs.
struct GlassLight: View {
    let cornerRadius: CGFloat?
    let hovering: Bool
    let cursor: CGPoint
    let hoverChanged: Date
    let ripples: [GlassRipple]
    @State private var still = true // nothing to animate: no pointer on it, light faded, no ripple running

    var body: some View {
        GeometryReader { geo in
            // The light only moves while you point at the glass or a ripple runs; otherwise it rests (calmer, less battery).
            TimelineView(.animation(paused: still)) { timeline in
                let now = timeline.date
                let since = now.timeIntervalSince(hoverChanged)
                let strength = hovering ? min(1, since * 7) : max(0, 1 - since * 7)
                let waves: [Float] = ripples.flatMap { [Float($0.x), Float($0.y), Float(now.timeIntervalSince($0.at)), $0.strength] }
                let size = geo.size
                Rectangle().fill(ShaderLibrary.haloLight(
                    .float2(size),
                    .float(Float(cornerRadius ?? size.height / 2)),
                    .float3(Float(cursor.x), Float(cursor.y), Float(strength)),
                    .float(Float(now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000))),
                    .floatArray(waves.isEmpty ? [0, 0, 0, 0] : waves),
                    .float(0))) // the idle wave is off: the glass is calm until you point at it
            }
        }
        .allowsHitTesting(false)
        .task(id: "\(hovering)-\(ripples.count)") {
            still = false
            if hovering { return }
            try? await Task.sleep(for: .seconds(ripples.isEmpty ? 0.3 : 2.5)) // let the light fade and the ripple finish
            if !Task.isCancelled { still = true }
        }
    }
}

/// The window's backdrop, drawn in window points so every piece of it lines up: soft colour clouds, and fine lines
/// only where `lines` is on (inside the glass, so the bending shows; the window itself stays calm).
enum BackdropPattern {
    static func draw(_ ctx: inout GraphicsContext, region: CGRect, dark: Bool, lines showLines: Bool) {
        ctx.translateBy(x: -region.minX, y: -region.minY)
        ctx.fill(Path(region), with: .color(Color(nsColor: .windowBackgroundColor)))
        let clouds: [(CGPoint, Color, CGFloat)] = [
            (CGPoint(x: 160, y: 110), Color(red: 0.45, green: 0.65, blue: 1), 360),
            (CGPoint(x: 760, y: 560), Color(red: 0.7, green: 0.55, blue: 1), 420),
            (CGPoint(x: 520, y: 40), .white, 300),
        ]
        for (center, color, radius) in clouds {
            ctx.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)),
                     with: .radialGradient(Gradient(colors: [color.opacity(dark ? 0.16 : 0.22), .clear]),
                                           center: center, startRadius: 0, endRadius: radius))
        }
        guard showLines else { return }
        // Fine diagonal lines: the glass bends them, which is what makes it read as glass.
        var lines = Path()
        let step: CGFloat = 18
        var x = ((region.minX - region.height) / step).rounded(.down) * step
        while x < region.maxX {
            lines.move(to: CGPoint(x: x, y: region.minY))
            lines.addLine(to: CGPoint(x: x + region.height, y: region.maxY))
            x += step
        }
        ctx.stroke(lines, with: .color((dark ? Color.white : .black).opacity(dark ? 0.09 : 0.08)), lineWidth: 1)
    }
}

/// The backdrop behind a window area.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let region = geo.frame(in: .global)
            Canvas { ctx, _ in BackdropPattern.draw(&ctx, region: region, dark: scheme == .dark, lines: false) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// The backdrop under a control, bent through the lens. Drawn a little larger than the control so the lens has
/// something to pull in at the rim.
struct LensedBackdrop: View {
    let frame: CGRect // the control, in window points
    let dark: Bool
    private let pad: CGFloat = 20

    var body: some View {
        let size = CGSize(width: frame.width + 2 * pad, height: frame.height + 2 * pad)
        let region = CGRect(x: frame.minX - pad, y: frame.minY - pad, width: size.width, height: size.height)
        Canvas { ctx, _ in BackdropPattern.draw(&ctx, region: region, dark: dark, lines: true) }
            .frame(width: size.width, height: size.height)
            .layerEffect(ShaderLibrary.haloLens(.float2(size), .float(1)), maxSampleOffset: CGSize(width: pad, height: pad))
            .blur(radius: 0.5)
            .saturation(1.2)
            .brightness(0.04)
            .offset(x: -pad, y: -pad)
            .allowsHitTesting(false)
    }
}

/// Pick one of a few options, as a glass pill. The chosen one is a bright glass drop that slides over (HALO's
/// nimbus-drop).
struct GlassPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    var danger: Value? = nil // Turbo (Ben, 3 Dec): a small warning sign and orange text
    @Namespace private var drop
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { option, title in
                Button {
                    withAnimation(.spring(duration: 0.4, bounce: 0.25)) { selection = option }
                } label: {
                    HStack(spacing: 4) {
                        if option == danger { InkIcon("warning", size: 13) }
                        Text(title)
                    }
                        .font(.system(size: 15, weight: selection == option ? .semibold : .medium))
                        .foregroundStyle(option == danger ? AnyShapeStyle(.orange) : selection == option ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background {
                            if selection == option {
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
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(3)
        .haloGlass(in: Capsule())
    }
}

/// A solid text field. `secret` hides what you type, for keys.
struct GlassField: View {
    let title: String
    @Binding var text: String
    var secret = false

    var body: some View {
        Group {
            if secret { SecureField(title, text: $text) } else { TextField(title, text: $text) }
        }
        .textFieldStyle(.plain)
        .font(.system(size: 15))
        .padding(.horizontal, 14)
        .frame(height: 38)
        .solidField()
    }
}

/// The glass behind menus and dialogs.
extension View {
    func glassCard() -> some View {
        haloGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), cornerRadius: 16)
    }
}

/// A row in a glass menu: highlights under the pointer. Destructive rows are red.
struct GlassMenuRow: ButtonStyle {
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, destructive: destructive)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        let destructive: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 15))
                .foregroundStyle(destructive ? AnyShapeStyle(Color.red) : enabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.16 : hovering ? 0.09 : 0)))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.spring(duration: 0.2), value: hovering)
        }
    }
}

// ---- Solid surfaces (like VoiceOS): everything that does not float above the content.

/// A calm, solid button. `prominent` is the one bright main button of a view (solid white in dark, black in light).
struct SolidButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false // red, for the one button that deletes

    func makeBody(configuration: Configuration) -> some View {
        SolidButton(configuration: configuration, prominent: prominent, destructive: destructive)
    }

    private struct SolidButton: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let destructive: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 15, weight: prominent ? .semibold : .medium))
                .foregroundStyle(destructive || prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(destructive ? AnyShapeStyle(Color.red) : prominent ? AnyShapeStyle(bloubAccent)
                                                       : AnyShapeStyle(.primary.opacity(hovering ? 0.11 : 0.07))))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(prominent ? 0 : 0.08), lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.spring(duration: 0.2), value: configuration.isPressed)
                .animation(.spring(duration: 0.2), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

extension View {
    /// A solid card with a thin rim, like VoiceOS's mode boxes.
    func solidCard(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 1))
    }

    /// A solid field background (search, name, key).
    func solidField() -> some View { // a rounded rectangle, like the solid buttons
        self.background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 1))
    }
}

/// The sidebars' own colour: solid (97 % opaque), a step apart from the chat side (Ben: "more solid, like 3 % transparency").
struct SidebarFill: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        (scheme == .dark ? Color(white: 0.095) : Color(white: 0.94)).opacity(0.97).ignoresSafeArea()
    }
}

/// Bloub's colours, the app's one accent: selection, the main buttons, the send arrow (focus rings follow the
/// AccentColor asset, the same blue). Dark enough that white text on it stays readable (about 5:1).
let bloubTint = Color(red: 0.36, green: 0.42, blue: 0.95)
let bloubAccent = LinearGradient(colors: [Color(red: 0.27, green: 0.40, blue: 0.91), Color(red: 0.42, green: 0.29, blue: 0.88)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)
