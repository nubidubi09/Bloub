import SwiftUI

/// Closed: a black notch that grows a little under the pointer. Open: a Liquid Glass bar that grows out of the middle
/// of the notch, with Bloub at the top, your question and the answer, and the typing row at the bottom.
/// Nothing fades: the shape morphs, its growing outline uncovers the content, and things blur into place.
/// The conversation scrolls once the bar reaches its full height.
struct NotchView: View {
    @Bindable var model: NotchModel
    let onToggle: () -> Void
    let onOpenApp: () -> Void
    var onSeeNews: () -> Void = {}
    @FocusState private var typing: Bool
    @State private var conversationHeight: CGFloat = 0
    @State private var requestHeight: CGFloat = 0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let font = NSFont.systemFont(ofSize: 17)
    private static let textInset: CGFloat = 28 // every line of text starts here, from the bar's left edge
    private static let bottomPadding: CGFloat = 8

    var body: some View {
        let open = model.isOpen
        let pill = open && model.request == nil && (model.thinking || model.listening || model.sending) // the real notch, only stretched (mockup approved 26 Nov)
        let flare = pill ? NotchModel.pillFlare : NotchModel.flare
        let radius: CGFloat = pill ? NotchModel.pillRadius : open ? 30 : 10
        VStack(spacing: 0) {
            if pill {
                thinkingPill
                    .transition(reduceMotion ? .identity : .modifier(active: Settle(progress: 0, anchor: .top), identity: Settle(progress: 1, anchor: .top)))
            } else if open {
                VStack(alignment: .leading, spacing: 0) {
                    band
                    if let question = model.question { conversation(question) }
                    if let news = model.news, model.question == nil {
                        NewsCard(item: news, model: model, typing: $typing, see: onSeeNews, later: onToggle)
                            .padding(.horizontal, Self.textInset - 14).padding(.bottom, 6)
                    }
                    if let request = model.request { // a tool waits for your OK: it stays in sight above the typing row
                        ToolRequestCard(request: request, store: model.store.connectors, notch: true)
                            .padding(.horizontal, Self.textInset - 14)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { requestHeight = $0 }
                    }
                    if !(model.news?.asking == true && model.question == nil) { input } // a question brings its own field
                }
                .padding(.bottom, Self.bottomPadding)
                .transition(reduceMotion ? .identity : .modifier(active: Settle(progress: 0, anchor: .top), identity: Settle(progress: 1, anchor: .top)))
            }
        }
        .frame(width: pill ? model.notch.width + 2 * NotchModel.pillSide : open ? NotchModel.barWidth
                           : model.notch.width + (model.hovering ? NotchModel.hoverGrow : 0))
        .frame(minHeight: model.notch.height + (model.hovering ? NotchModel.hoverDrop : 0), alignment: .top)
        .padding(.horizontal, flare)
        .background { background(open: open && !pill, flare: flare, radius: radius) } // one background for every state, so it grows smoothly
        .clipShape(NotchShape(flare: flare, radius: radius)) // the growing outline uncovers the content
        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.barSize = $0 }
        .shadow(color: Color(red: 0, green: 0.16, blue: 0.35).opacity(open && !pill ? 0.5 : 0), radius: 14, y: 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .onChange(of: model.isOpen) { typing = model.isOpen }
    }

    private var band: some View {
        HStack {
            Bloub(center: model.mascotCenter, caret: caret, typedAt: model.lastTyped,
                  entrance: model.answeredRecently ? .answered : .greet(big: model.greetBig),
                  maxTravel: model.maxTravel, maxRight: model.maxRight, hidden: model.hidden, pausesInBackground: false)
                .frame(width: NotchModel.mascotBox, height: NotchModel.mascotBox)
                .padding(.leading, NotchModel.inset - 3) // the cloud starts 3 points into its box
            Spacer()
            Button(action: onOpenApp) { // right of the camera: carry this chat over into the app window
                Image(systemName: "macwindow")
            }
            .buttonStyle(NotchIconStyle())
            .help("Open in the app")
            .accessibilityLabel("Open in the app")
            .padding(.trailing, NotchModel.inset - 6)
        }
        .frame(maxWidth: .infinity, minHeight: model.bandHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
    }

    /// While you talk, and while Bloub thinks: the notch itself, stretched to both sides, with three dots right of the
    /// camera. They rise with your voice, or light up in turn while he thinks.
    private var thinkingPill: some View {
        HStack(spacing: 0) {
            Spacer(minLength: model.notch.width + NotchModel.pillSide) // the left side and the camera
            Group {
                if model.listening { VoiceBars(level: model.micLevel) } else { ThinkingDots() }
            }
            .frame(width: NotchModel.pillSide)
        }
        .frame(height: model.notch.height)
    }

    private var room: CGFloat { // what is left for the conversation
        max(0, model.maxHeight - model.bandHeight - NotchModel.rowHeight - Self.bottomPadding - (model.request == nil ? 0 : requestHeight))
    }

    /// Where the end of your text is, seen from Bloub's home spot (points, y down). Nil while the row is empty.
    private var caret: CGVector? {
        guard !model.text.isEmpty else { return nil }
        let width = NSAttributedString(string: model.text, attributes: [.font: Self.font]).size().width
        let x = Self.textInset + min(width, NotchModel.barWidth - 2 * Self.textInset)
        let y = model.bandHeight + (model.question == nil ? 0 : min(conversationHeight, room)) + (model.request == nil ? 0 : requestHeight)
            + NotchModel.rowHeight / 2
        return CGVector(dx: x - model.home.x, dy: y - model.home.y)
    }

    private func conversation(_ question: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(question)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                if let answer = model.answer {
                    Group {
                        if model.answerIsOld { AnswerView(text: answer) } // formatted, as in the app
                        else { TypingText(text: answer) }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .font(Font(Self.font))
            .foregroundStyle(.white.opacity(0.92))
            .textSelection(.enabled)
            .padding(.horizontal, Self.textInset - 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                withAnimation(.spring(duration: 0.45, bounce: 0.15)) { conversationHeight = height }
            }
        }
        .frame(height: min(conversationHeight, room))
        .id(question) // a new question rises in, the old one settles away
        .transition(reduceMotion ? .identity : .modifier(active: Settle(progress: 0, anchor: .bottom, rise: 24), identity: Settle(progress: 1, anchor: .bottom, rise: 24)))
    }

    private var input: some View {
        HStack {
            TextField(model.hint ?? "Ask Bloub", text: $model.text)
                .textFieldStyle(.plain)
                .font(Font(Self.font))
                .foregroundStyle(.white)
                .focused($typing)
            if model.micTrouble {
                Button("Choose microphone") { // opens the Mac's Sound settings, where the microphone is picked
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                }
                .buttonStyle(NotchButtonStyle())
                .transition(.modifier(active: Settle(progress: 0, anchor: .trailing), identity: Settle(progress: 1, anchor: .trailing)))
            }
        }
            .onSubmit { model.send() }
            .onChange(of: model.text) { model.lastTyped = .now }
            .padding(.horizontal, Self.textInset)
            .frame(height: NotchModel.rowHeight)
            .onAppear { typing = true } // ready to type again when the answer is there
    }

    /// Apple's Liquid Glass, tinted only lightly so it bends the light at its edges like HALO's glass; solid black
    /// where it meets the camera; a thin rim from white into light blue and purple. Closed, a black layer covers it,
    /// and that layer melts away as the bar opens. Reduce Transparency makes it solid, Increase Contrast a white edge.
    private func background(open: Bool, flare: CGFloat, radius: CGFloat) -> some View {
        let shape = NotchShape(flare: flare, radius: radius)
        return ZStack {
            if reduceTransparency {
                shape.fill(Color(white: 0.08))
            } else {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.2)), in: shape)
            }
            shape.fill(.black).mask(alignment: .top) {
                LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: model.bandHeight + 6)
            }
            shape.stroke(contrast == .increased ? AnyShapeStyle(.white.opacity(0.7)) : AnyShapeStyle(LinearGradient(colors: [.clear, .white.opacity(0.25),
                                                 Color(red: 0.6, green: 0.8, blue: 1).opacity(0.35),
                                                 Color(red: 0.75, green: 0.6, blue: 1).opacity(0.3)],
                                        startPoint: .top, endPoint: .bottom)), lineWidth: 1)
            shape.fill(.black).opacity(open ? 0 : 1)
        }
    }
}

/// Three short bars that grow with your voice.
struct VoiceBars: View {
    let level: Double // how loud, 0 to 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(.white).frame(width: 4, height: 5 + level * [8, 12, 9][i])
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.18, bounce: 0.5), value: level)
        .accessibilityElement()
        .accessibilityLabel("Listening")
    }
}

/// Three dots right of the camera. While Bloub thinks a wave runs through them, left to right, every 1.35 s (from the
/// KLAX mascot); while you talk they bounce with your voice.
struct ThinkingDots: View {
    var level: Double? = nil // while you talk: how loud, 0 to 1
    var ink: Color = .white
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) { // each dot has a fixed 10-point spot, so growing never shifts the gaps
                ForEach(0..<3, id: \.self) { i in
                    let p = level.map { (scale: 1 + $0 * [0.9, 1.4, 1.1][i], opacity: 0.55 + 0.45 * $0) }
                        ?? Self.pulse(i, at: t, still: reduceMotion)
                    Circle()
                        .fill(ink.opacity(p.opacity))
                        .frame(width: 7, height: 7)
                        .scaleEffect(p.scale)
                        .offset(y: reduceMotion ? 0 : -(level ?? 0) * [4, 7, 5][i])
                        .frame(width: 10, height: 10)
                }
            }
            .animation(.spring(duration: 0.18, bounce: 0.5), value: level)
        }
        .accessibilityLabel(level == nil ? "Thinking" : "Listening")
    }

    /// Each dot swells and brightens in turn.
    nonisolated static func pulse(_ i: Int, at t: Double, still: Bool) -> (scale: Double, opacity: Double) {
        if still { return (1, i == 1 ? 1 : 0.45) }
        let ph = t / 1.35 - Double(i) / 3
        let c = 0.5 + 0.5 * cos(2 * .pi * (ph - ph.rounded(.down)))
        return (1 + 0.2 * c * c * c, 0.42 + 0.58 * pow(c, 1.5))
    }
}

/// Things settle into place: they grow from a bit smaller, rise a little and come out of a blur.
struct Settle: ViewModifier {
    var progress: Double
    var anchor: UnitPoint
    var rise: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.6 + 0.4 * progress, anchor: anchor)
            .offset(y: (1 - progress) * rise)
            .blur(radius: (1 - progress) * 10)
            .opacity(min(1, progress * 3)) // only the first third, so it never reads as a fade
    }
}

/// The notch outline: square top, shoulders that bend in from the screen edge, rounded bottom corners.
struct NotchShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set { (flare, radius) = (newValue.first, newValue.second) }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX - flare, y: r.minY), tangent2End: CGPoint(x: r.maxX - flare, y: r.minY + flare), radius: flare)
        p.addArc(tangent1End: CGPoint(x: r.maxX - flare, y: r.maxY), tangent2End: CGPoint(x: r.minX + flare, y: r.maxY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.minX + flare, y: r.maxY), tangent2End: CGPoint(x: r.minX + flare, y: r.minY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.minX + flare, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: flare)
        p.closeSubpath()
        return p
    }
}

/// An icon on the black notch that answers the pointer: it grows, brightens and gets a soft glass circle on hover,
/// and gives a little when pressed.
struct NotchIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Icon(configuration: configuration) }

    private struct Icon: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.75))
                .frame(width: 30, height: 30)
                .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.22 : hovering ? 0.12 : 0)))
                .overlay(Circle().strokeBorder(glassRim, lineWidth: 1).opacity(hovering ? 1 : 0))
                .scaleEffect(configuration.isPressed ? 1.05 : hovering ? 1.25 : 1)
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .animation(.spring(duration: 0.3, bounce: 0.35), value: hovering)
                .animation(.spring(duration: 0.2), value: configuration.isPressed)
        }
    }
}

/// A button on the black notch, in our style instead of Apple's: white text, a dark glass capsule, our rim.
struct NotchButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.2 : 0.1)))
            .overlay(Capsule().strokeBorder(glassRim, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}
