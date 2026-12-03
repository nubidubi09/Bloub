import SwiftUI

/// Bloub, ported from the KLAX Campus mascot (src/components/Mascot.tsx): same cloud, same springs, same moods.
/// He is glad you are here: when you open the notch he hops and dashes around, and after 10 minutes away he zooms
/// through the whole bar. Every route is random. He follows the pointer, glances around, and at random moments
/// winks, frowns, hops or dashes off. While you type he drifts toward your text and watches it. While he thinks he
/// squints, looks up, frowns and glances around in random order; when the answer comes he looks surprised, then
/// winks. Typing cancels any show.
/// Reduce Motion: no moving, zooming, breathing or bob; his face still changes and he still blinks.
enum BloubEntrance: Equatable { case greet(big: Bool), listening, thinking, answered }

struct Bloub: View {
    let center: CGPoint             // his home spot on screen, in points
    let caret: CGVector?            // the end of your text, seen from his home spot (points, y down)
    let typedAt: Date               // when the last key was typed
    let entrance: BloubEntrance     // how he arrives
    let maxTravel: CGFloat          // how far right he may drift in the strip without hiding behind the camera
    let maxRight: CGFloat           // how far right he may zoom inside the bar
    let hidden: ClosedRange<CGFloat> // sideways positions where the camera would hide him unless he is low enough
    var ink: Color = .white          // his body: white on the black notch, the text colour in the app window
    var eyes: Color = .black         // his eyes: the background they sit on
    var pausesInBackground = true    // in the app window he holds still while Bloub isn't the app in front (Ben, 3 Dec); the notch keeps moving
    @State private var engine = BloubEngine()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var active: Bool { AppFront.shared.active }

    var body: some View {
        // With Reduce Motion he holds still and only his eyes follow you, a few times a second.
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.2 : 1.0 / 30, paused: pausesInBackground && !active)) { timeline in
            let typingCaret = timeline.date.timeIntervalSince(typedAt) < 2.5 ? caret : nil
            let f = engine.frame(at: timeline.date, center: center, caret: typingCaret, maxTravel: maxTravel, still: reduceMotion)
            Canvas { ctx, size in
                ctx.scaleBy(x: size.width / 100, y: size.height / 100)
                // the idle bob: up 5% and tilt 3 degrees, around the bottom middle
                ctx.translateBy(x: 50, y: 90)
                ctx.rotate(by: .degrees(-3 * f.bob))
                ctx.translateBy(x: -50, y: -90 - 5 * f.bob)
                // the body leans toward where he looks, stretches with speed and breathes
                var body = ctx
                body.translateBy(x: 50 + f.tx + f.gx * 1.2, y: 62 + f.ty)
                body.rotate(by: .degrees(f.rot + f.gx * 3))
                body.scaleBy(x: f.sx * (1 + f.stretch) * (1 - 0.007 * f.breathe), y: f.sy * (1 - 0.7 * f.stretch) * (1 + 0.014 * f.breathe))
                body.translateBy(x: -50, y: -62)
                body.fill(BloubEngine.cloud, with: .color(ink))
                let squeeze = 1 - 0.07 * min(1, abs(f.gx))
                for e in f.eyes { // x, y, width, height, tilt
                    let w = max(0.1, e[2]), h = max(0.1, e[3])
                    var eye = body
                    eye.translateBy(x: 53.4 + (e[0] - 53.4) * squeeze + f.gx * 7, y: e[1] + f.gy * 5)
                    eye.rotate(by: .degrees(e[4]))
                    eye.scaleBy(x: 1, y: f.blink)
                    eye.fill(Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: min(w, h) / 2),
                             with: .color(eyes))
                }
            }
            .offset(x: f.px, y: f.py)
        }
        .onAppear { engine.start(entrance, maxRight: maxRight, maxTravel: maxTravel, hidden: hidden) }
        .accessibilityLabel(entrance == .thinking ? "Bloub is thinking" : "Bloub")
    }
}

enum BloubMood { case idle, excited, wink, hmm, surprised, squint, lookUp }

final class BloubEngine {
    struct Frame {
        var sx, sy, rot, tx, ty, gx, gy, blink, breathe, bob, px, py, stretch: Double
        var eyes: [[Double]]
    }

    nonisolated struct Spring {
        var x: Double, v = 0.0, t: Double
        init(_ x: Double) { self.x = x; t = x }
        mutating func step(_ dt: Double, k: Double, z: Double) {
            v += (k * (t - x) - 2 * z * k.squareRoot() * v) * dt
            x += v * dt
        }
        mutating func snap() { x = t; v = 0 }
    }

    /// Eyes as x, y, width, height, tilt in his 100 x 100 box; how far the eyes follow; body tilt; the squash kick
    /// (sideways, up) and a jump when the mood starts. Values from the KLAX mascot; squint and look-up are new.
    nonisolated struct Mood { let eyes: [[Double]]; let gaze, tilt, kickX, kickY, jump: Double }
    static let moods: [BloubMood: Mood] = [
        .idle: Mood(eyes: [[43.9, 44.8, 10, 20.4, -6], [62.9, 42.8, 10, 20.4, -6]], gaze: 1, tilt: 0, kickX: 1.4, kickY: -1.8, jump: 0),
        .excited: Mood(eyes: [[40.5, 47.5, 15.5, 36, 14], [64, 51, 15.5, 36, 16]], gaze: 0.6, tilt: 0, kickX: -1.2, kickY: 2.4, jump: -60),
        .wink: Mood(eyes: [[40.5, 45.2, 10.4, 20.5, 6], [62.5, 46.8, 21, 4.6, 5]], gaze: 0.85, tilt: 0, kickX: 1.6, kickY: -2, jump: 0),
        .hmm: Mood(eyes: [[41.5, 47.5, 18, 4.6, -4], [62.5, 44, 9.6, 17.5, -6]], gaze: 0.6, tilt: -3, kickX: 0.8, kickY: -1, jump: 0),
        .surprised: Mood(eyes: [[38, 48, 21, 21, 0], [62.5, 47.5, 21, 21, 0]], gaze: 1.1, tilt: 0, kickX: 1.8, kickY: -2.2, jump: -35),
        .squint: Mood(eyes: [[43.9, 46.5, 12, 4.5, -4], [62.9, 44.5, 12, 4.5, -4]], gaze: 0.8, tilt: 2, kickX: 0.8, kickY: -1.2, jump: 0),
        .lookUp: Mood(eyes: [[44.5, 39.5, 9.5, 17.5, -6], [63.5, 37.5, 9.5, 17.5, -6]], gaze: 1, tilt: -2, kickX: 0.6, kickY: 1, jump: 0),
    ]

    private var sx = Spring(1), sy = Spring(1), rot = Spring(0), tx = Spring(0), ty = Spring(0)
    private var gx = Spring(0), gy = Spring(0)
    private var px = Spring(0), py = Spring(0) // where he is, in points from his home spot
    private var eyes = BloubEngine.moods[.idle]!.eyes.map { $0.map(Spring.init) }
    private var mood = BloubMood.idle
    private var moodEnds = Double.infinity
    private var thinking = false
    private var thinkLook = CGPoint(x: 0, y: -0.6)
    private var nextMood: (BloubMood, Double)?
    private var route: [(at: Double, x: Double, y: Double)] = []
    private var maxRight = 300.0, maxTravel = 60.0, hidden = 70.0...300.0
    private var last: TimeInterval?
    private var nextBlink = Date.now.timeIntervalSinceReferenceDate + 1.5 + .random(in: 0..<3)
    private var blinkAt = -1e9
    private var second = false
    private var wanderAt = 0.0
    private var wander = CGPoint(x: 0, y: 0.08)
    private var lastMouse = CGPoint.zero
    private var mouseMovedAt = -1e9
    private var nextSurprise = Date.now.timeIntervalSinceReferenceDate + .random(in: 8..<16)

    private var now: Double { Date.now.timeIntervalSinceReferenceDate }

    private func set(_ m: BloubMood, for seconds: Double? = nil, then next: (BloubMood, Double)? = nil) {
        let spec = Self.moods[m]!
        mood = m
        moodEnds = seconds.map { now + $0 } ?? .infinity
        nextMood = next
        for i in 0..<2 { for j in 0..<5 { eyes[i][j].t = spec.eyes[i][j] } }
        sx.v += spec.kickX
        sy.v += spec.kickY
        ty.v += spec.jump
    }

    func start(_ entrance: BloubEntrance, maxRight: Double, maxTravel: Double, hidden: ClosedRange<CGFloat>) {
        self.maxRight = maxRight
        self.maxTravel = maxTravel
        self.hidden = Double(hidden.lowerBound)...Double(hidden.upperBound)
        switch entrance {
        case .greet(let big):
            if big {
                set(.excited, for: 1.9, then: (.wink, 0.7))
                route = randomRoute(stops: .random(in: 6...8), right: maxRight)
            } else {
                set(.excited, for: 0.8)
                route = randomRoute(stops: 2, right: maxTravel)
            }
        case .listening:
            set(.surprised, for: 0.45) // all ears
        case .thinking:
            thinking = true
            set(.squint, for: 0.7)
        case .answered:
            set(.surprised, for: 0.35, then: (.wink, 0.8))
        }
    }

    /// A random dash through the bar and back home. Where the camera would hide him, he stays low.
    private func randomRoute(stops: Int, right: Double) -> [(at: Double, x: Double, y: Double)] {
        var t = now, list: [(at: Double, x: Double, y: Double)] = []
        for _ in 0..<stops {
            t += .random(in: 0.15...0.28)
            let x = Double.random(in: 0...max(1, right))
            list.append((t, x, hidden.contains(x) ? .random(in: 38...52) : .random(in: 4...52)))
        }
        list.append((t + 0.25, 0, 0))
        return list
    }

    func frame(at date: Date, center: CGPoint, caret: CGVector?, maxTravel: Double, still: Bool) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        let dt = min(max(now - (last ?? now), 0), 0.05)
        last = now
        let mouse = NSEvent.mouseLocation
        if mouse != lastMouse { lastMouse = mouse; mouseMovedAt = now }

        if now >= moodEnds {
            if thinking { // a new thinking face, in random order and for a random time
                set([.squint, .lookUp, .hmm, .idle].randomElement()!, for: .random(in: 0.45...1.4))
                thinkLook = CGPoint(x: .random(in: -0.9...0.9), y: .random(in: -0.9...0.1))
                rot.v += .random(in: -40...40)
            } else if let (m, seconds) = nextMood {
                set(m, for: seconds)
            } else {
                set(.idle)
            }
        }
        if caret != nil || still || thinking { route.removeAll() } // typing cancels the show
        let zooming = route.contains { $0.at > now - 0.25 }
        if !thinking, mood == .idle, caret == nil, !zooming, now >= nextSurprise { // a surprise now and then
            switch Int.random(in: 0..<4) {
            case 0: set(.wink, for: 0.8)
            case 1: set(.hmm, for: 1.3)
            case 2: set(.excited, for: 0.5)
            default:
                set(.excited, for: 0.9)
                route = randomRoute(stops: .random(in: 2...3), right: maxRight)
            }
            nextSurprise = now + .random(in: 10..<25)
        }

        // Where to go and where to look: the route, else your text, else the pointer, else his own glances.
        var look = CGPoint.zero, quick = false, go = CGPoint.zero
        if thinking {
            look = thinkLook
        } else if let stop = route.last(where: { $0.at <= now }) {
            go = CGPoint(x: stop.x, y: stop.y)
            let speed = max(hypot(px.v, py.v), 1)
            look = CGPoint(x: px.v / speed * 0.9, y: py.v / speed * 0.9)
            if !zooming { route.removeAll(); sy.v -= 2 } // landed
        } else if let caret {
            go.x = maxTravel * min(1, max(0, caret.dx / 360)) // the further you type, the further right he drifts
            look = Self.gaze(dx: caret.dx - px.x, dy: caret.dy - py.x)
        } else if now - mouseMovedAt < 4 {
            look = Self.gaze(dx: mouse.x - center.x - px.x, dy: center.y - mouse.y - py.x) // screen y points up
        } else {
            if now >= wanderAt {
                let a = Double.random(in: 0..<2 * .pi), r = 0.5 + .random(in: 0..<0.45)
                wander = .random(in: 0..<1) < 0.55 ? CGPoint(x: 0, y: 0.08) : CGPoint(x: cos(a) * r, y: sin(a) * r * 0.8)
                wanderAt = now + 1.8 + .random(in: 0..<3.2)
            }
            look = wander
            go.x = min(maxTravel, max(0, wander.x * 14)) // a small step toward where he glances
            quick = true
        }
        let amp = Self.moods[mood]!.gaze
        gx.t = look.x * amp
        gy.t = look.y * amp
        px.t = go.x
        py.t = go.y

        if still {
            for i in 0..<7 { update(i) { $0.snap() } }
            px.snap(); py.snap()
            for i in 0..<2 { for j in 0..<5 { eyes[i][j].snap() } }
        } else {
            rot.t = Self.moods[mood]!.tilt + max(-12, min(12, px.v * 0.03)) // lean into the move
            let n = max(1, Int((dt * 120).rounded(.up))), h = dt / Double(n)
            let (pk, pz) = zooming ? (140.0, 0.55) : (90.0, 0.85)
            for _ in 0..<n {
                for i in 0..<5 { update(i) { $0.step(h, k: 520, z: 0.62) } }
                for i in 0..<2 { for j in 0..<5 { eyes[i][j].step(h, k: 420, z: 0.62) } }
                gx.step(h, k: quick ? 420 : 170, z: quick ? 0.86 : 0.72)
                gy.step(h, k: quick ? 420 : 170, z: quick ? 0.86 : 0.72)
                px.step(h, k: pk, z: pz)
                py.step(h, k: pk, z: pz)
            }
        }

        if now >= nextBlink {
            blinkAt = now
            let twice = !second && .random(in: 0..<1) < 0.22
            second = twice
            nextBlink = now + (twice ? 0.25 : 3 + .random(in: 0..<4))
        }
        return Frame(sx: sx.x, sy: sy.x, rot: rot.x, tx: tx.x, ty: ty.x, gx: gx.x, gy: gy.x,
                     blink: Self.blinkOpenness(sinceBlink: now - blinkAt),
                     breathe: still ? 0 : sin(now * 2 * .pi / 3.8),
                     bob: still ? 0 : (1 - cos(now * 2 * .pi / 3.6)) / 2,
                     px: px.x, py: py.x, stretch: min(0.22, hypot(px.v, py.v) / 2500),
                     eyes: eyes.map { $0.map(\.x) })
    }

    private func update(_ i: Int, _ change: (inout Spring) -> Void) {
        switch i {
        case 0: change(&sx)
        case 1: change(&sy)
        case 2: change(&rot)
        case 3: change(&tx)
        case 4: change(&ty)
        case 5: change(&gx)
        default: change(&gy)
        }
    }

    /// Direction to look, at most 1 long; things close by pull the eyes less far.
    nonisolated static func gaze(dx: Double, dy: Double) -> CGPoint {
        var k = 1.25 / (dx * dx + dy * dy + 60 * 60).squareRoot()
        let length = hypot(dx, dy) * k
        if length > 1 { k /= length }
        return CGPoint(x: dx * k, y: dy * k)
    }

    /// 1 = open. A blink takes 0.19 s: closes to 10% in the first 40%, then opens again.
    nonisolated static func blinkOpenness(sinceBlink s: Double) -> Double {
        let t = s / 0.19
        guard t >= 0, t < 1 else { return 1 }
        return 1 - 0.9 * (t < 0.4 ? pow(t / 0.4, 2) : pow(1 - (t - 0.4) / 0.6, 2))
    }

    static let cloud = smooth(cloudPoints)

    /// Closed Catmull-Rom spline through x, y pairs, as cubic curves.
    static func smooth(_ p: [Double]) -> Path {
        let n = p.count / 2
        let pt = { (i: Int) in CGPoint(x: p[(i % n) * 2], y: p[(i % n) * 2 + 1]) }
        var path = Path()
        path.move(to: pt(0))
        for i in 0..<n {
            let a = pt(i + n - 1), b = pt(i), c = pt(i + 1), e = pt(i + 2)
            path.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                          control2: CGPoint(x: c.x - (e.x - b.x) / 6, y: c.y - (e.y - b.y) / 6))
        }
        path.closeSubpath()
        return path
    }

    /// The cloud outline in a 100 x 100 box: 96 points traced from the mascot (KLAX mascotShapes.ts).
    static let cloudPoints: [Double] = [
        50, 15.46, 52.17, 16.88, 54.26, 18.29, 56.77, 18.84, 59.29, 17.94, 62.01, 17.42, 64.93, 17.41, 67.69, 17.74, 
        70.25, 18.4, 72.69, 19.49, 74.9, 20.76, 76.85, 22.31, 78.69, 24.16, 80.18, 26.2, 81.4, 28.36, 82.36, 30.67, 
        83.02, 33.26, 83.13, 36.02, 84.12, 38.45, 86.13, 40.13, 87.99, 42.1, 89.51, 44.18, 90.82, 46.44, 91.8, 48.85, 
        92.56, 51.43, 93, 54.17, 93.1, 57.04, 92.83, 59.87, 92.23, 62.52, 91.32, 64.98, 90.17, 67.28, 88.77, 69.41, 
        87.04, 71.46, 85.05, 73.33, 82.85, 74.86, 80.63, 76.12, 78.15, 77.05, 75.66, 77.8, 72.82, 78.02, 70.48, 
        78.87, 68.8, 80.8, 66.75, 82.28, 64.65, 83.65, 62.52, 84.76, 60.16, 85.73, 57.6, 86.38, 54.94, 86.93, 52.13, 
        87.14, 49.26, 87.03, 46.49, 86.7, 43.91, 86.04, 41.46, 85.18, 39.06, 84.09, 36.87, 82.88, 34.91, 81.29, 
        32.85, 79.97, 30.02, 79.96, 27.19, 79.75, 24.52, 79.21, 22.12, 78.42, 19.87, 77.37, 17.68, 76.06, 15.59, 
        74.5, 13.71, 72.74, 12, 70.73, 10.5, 68.55, 9.32, 66.26, 8.3, 63.84, 7.64, 61.2, 7.23, 58.51, 7.11, 55.64, 
        7.32, 52.8, 7.86, 50.1, 8.74, 47.57, 9.77, 45.19, 11.13, 42.93, 12.7, 40.9, 14.52, 39.05, 16.42, 37.38, 
        18.09, 35.28, 18.85, 32.82, 19.02, 30, 19.71, 27.39, 20.68, 25.03, 21.87, 22.84, 23.37, 20.77, 25.2, 18.85, 
        27.14, 17.21, 29.27, 15.8, 31.56, 14.71, 34, 13.84, 36.59, 13.18, 39.43, 12.97, 42.3, 13.07, 45.01, 13.58, 
        47.59, 14.37
    ]
}

/// Whether Bloub is the app in front: the mascots in the app window hold still otherwise (Ben, 3 Dec).
@Observable final class AppFront {
    static let shared = AppFront()
    private(set) var active = NSApplication.shared.isActive
    private init() {
        for (name, value) in [(NSApplication.didBecomeActiveNotification, true), (NSApplication.didResignActiveNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppFront.shared.active = value }
            }
        }
    }
}
