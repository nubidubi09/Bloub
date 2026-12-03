import AppKit
import SwiftUI

/// Where Bloub wants to be, like a curious dog: at home beside his latest answer; now and then, at random, off to
/// have a look at whatever you point at; home and watching while you type; and every so often a little drift.
/// Window points, top left. `roll` gives 0..<1 (tests pass their own dice).
nonisolated struct Curiosity {
    static let lookChance = 0.3   // how often a pointer that comes to rest makes him go and look
    static let rest = 0.6         // seconds the pointer must stay still
    static let visit = 2.5        // seconds he stays to look

    private(set) var target = CGPoint.zero
    private var visitUntil = 0.0
    private var nextDrift = 0.0
    private var restSince = 0.0
    private var lastPointer = CGPoint(x: -999, y: -999)
    private var lastLook = CGPoint(x: -999, y: -999)
    private var decided = false

    mutating func step(now: Double, home: CGPoint, pointer: CGPoint?, typing: Bool, roll: () -> Double) -> CGPoint {
        if nextDrift == 0 { nextDrift = now + 12 + roll() * 14 }
        if typing { // you're typing: he comes home and watches you
            visitUntil = 0
            target = home
            return home
        }
        if now < visitUntil { return target }
        if let p = pointer {
            if hypot(p.x - lastPointer.x, p.y - lastPointer.y) > 3 {
                lastPointer = p
                restSince = now
                decided = false
            } else if !decided, now - restSince >= Self.rest,
                      hypot(p.x - lastLook.x, p.y - lastLook.y) > 60, hypot(p.x - home.x, p.y - home.y) > 60 {
                decided = true // one roll per resting spot
                if roll() < Self.lookChance {
                    lastLook = p
                    target = CGPoint(x: p.x - 30, y: p.y - 30) // just above and left of what you point at
                    visitUntil = now + Self.visit
                    return target
                }
            }
        }
        if now >= nextDrift { // a little drift near home, to show he's alive
            nextDrift = now + 12 + roll() * 14
            target = CGPoint(x: home.x + roll() * 50 - 25, y: home.y + roll() * 40 - 20)
            visitUntil = now + 1.5
            return target
        }
        target = home
        return home
    }
}

/// Bloub floating over the whole window, in Chat and in Code sessions. He only appears where he has written something
/// (or is thinking), and never takes a click.
struct FloatingBloub: View {
    let place: WindowPlace
    static var lastTyped = Date.distantPast // the typing rows tell him
    @State private var motion = Motion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var active: Bool { AppFront.shared.active } // holds still while Bloub isn't the app in front

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.2 : 1.0 / 30, paused: !active)) { timeline in // Reduce Motion: he stays home
            let now = timeline.date.timeIntervalSinceReferenceDate
            if let row = WindowProbe.frame("home") {
                let home = CGPoint(x: row.minX - 22, y: row.minY + 13)
                let typing = timeline.date.timeIntervalSince(Self.lastTyped) < 2.5
                let target = reduceMotion || isTestRun ? home // tests and Reduce Motion: he stays home
                    : motion.curiosity.step(now: now, home: home, pointer: pointer, typing: typing) { Double.random(in: 0..<1) }
                let p = motion.move(toward: target, now: now)
                let screen = CGPoint(x: place.frame.minX + p.x, y: place.frame.maxY - p.y)
                let caret = WindowProbe.frame("input").map { CGVector(dx: $0.minX + 60 - p.x, dy: $0.midY - p.y) }
                Bloub(center: screen, caret: caret, typedAt: Self.lastTyped, entrance: .greet(big: false), maxTravel: 0,
                      maxRight: 0, hidden: 0...0, ink: .primary, eyes: Color(nsColor: .windowBackgroundColor))
                    .frame(width: 32, height: 32)
                    .rotationEffect(.degrees(max(-14, min(14, motion.velocity.dx * 0.03)))) // leans into the flight
                    .position(p)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea() // measured from the window's top edge, like the markers (the title bar is 66 pt)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Your pointer in window points (top left), nil outside the window.
    private var pointer: CGPoint? {
        let m = NSEvent.mouseLocation
        guard place.frame.contains(m) else { return nil }
        return CGPoint(x: m.x - place.frame.minX, y: place.frame.maxY - m.y)
    }

    /// His position and speed, moved a little every frame like a spring: quick and a bit bouncy, as if excited.
    final class Motion {
        var curiosity = Curiosity()
        private(set) var position: CGPoint?
        private(set) var velocity = CGVector.zero
        private var last = 0.0

        func move(toward target: CGPoint, now: Double) -> CGPoint {
            guard var p = position else { position = target; last = now; return target }
            let dt = min(max(now - last, 0), 1.0 / 30)
            last = now
            velocity.dx += ((target.x - p.x) * 70 - velocity.dx * 11) * dt
            velocity.dy += ((target.y - p.y) * 70 - velocity.dy * 11) * dt
            p.x += velocity.dx * dt
            p.y += velocity.dy * dt
            position = p
            return p
        }
    }
}
