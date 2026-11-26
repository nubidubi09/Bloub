import AppKit
import SwiftUI

/// While you talk to Bloub: a soft glow around the screen (Bloub is looking) and a half see-through blue trail behind
/// your pointer that fades after 0.8 s (what he is following). It lets every click through, and as part of Bloub it is left out of
/// his own screenshots, which get their own drawn path.
final class ScreenGlow {
    private var window: NSPanel?
    private let ink = Ink()

    func show() {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        else { return }
        // shortcut: stays on the screen where you started talking; follow the pointer across screens if that matters
        let w = window ?? make()
        w.setFrame(screen.frame, display: false)
        ink.frame = screen.frame
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            ink.notch = CGRect(x: left.maxX - screen.frame.minX, y: 0, width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        } else {
            ink.notch = nil
        }
        ink.points = []
        w.alphaValue = 0
        w.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; w.animator().alphaValue = 1 }
    }

    func hide() {
        guard let w = window, w.isVisible else { return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.4; w.animator().alphaValue = 0 } completionHandler: {
            MainActor.assumeIsolated { w.orderOut(nil) }
        }
    }

    private func make() -> NSPanel {
        let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .statusBar // over every app, under the notch
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = NSHostingView(rootView: GlowView(ink: ink))
        hosting.sizingOptions = []
        w.contentView = hosting
        window = w
        return w
    }
}

/// Where the pointer has been in the last 0.8 s, in screen points. Read and written each frame by the view only.
final class Ink {
    static let life: TimeInterval = 0.8 // Ben, 26 Nov: fainter and gone sooner
    var frame = CGRect.zero
    var notch: CGRect? // the camera notch, in view points from the top left
    var points: [(at: CGPoint, time: TimeInterval)] = []
}

private struct GlowView: View {
    let ink: Ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let blue = Color(red: 0.45, green: 0.65, blue: 1)
    private static let purple = Color(red: 0.62, green: 0.48, blue: 1)

    var body: some View {
        ZStack {
            let edge = AngularGradient(colors: [Self.blue, .white, Self.purple, Self.blue], center: .center)
            ScreenEdge(notch: ink.notch).stroke(edge, lineWidth: 14).blur(radius: 10).opacity(0.8)
            ScreenEdge(notch: ink.notch).stroke(edge, lineWidth: 3).opacity(0.7)
            TimelineView(.animation(paused: reduceMotion)) { timeline in // Reduce Motion: the glow stays, no trail
                Canvas { context, size in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    let mouse = NSEvent.mouseLocation
                    if ink.points.last?.at != mouse { ink.points.append((mouse, now)) }
                    ink.points.removeAll { now - $0.time > Ink.life }
                    // screen points (origin bottom left) to this view (origin top left)
                    let local = ink.points.map { (CGPoint(x: $0.at.x - ink.frame.minX, y: ink.frame.maxY - $0.at.y), $0.time) }
                    // A smooth curve through the middles between points, solid colour (see-through pieces overlap
                    // into dots; the whole layer is made see-through instead), getting thinner with age until it is gone.
                    func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
                    for i in local.indices.dropFirst().dropLast() {
                        var piece = Path()
                        piece.move(to: middle(local[i - 1].0, local[i].0))
                        piece.addQuadCurve(to: middle(local[i].0, local[i + 1].0), control: local[i].0)
                        let fresh = 1 - (now - local[i].1) / Ink.life
                        context.stroke(piece, with: .color(Self.blue),
                                       style: StrokeStyle(lineWidth: 10 * fresh, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .opacity(0.5)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// The screen's own outline: rounded top corners, and around the camera notch.
private struct ScreenEdge: Shape {
    var notch: CGRect?
    var corner: CGFloat = 10 // shortcut: the MacBook's top corners, by eye; Apple gives apps no number for them

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + corner))
        p.addQuadCurve(to: CGPoint(x: r.minX + corner, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        if let n = notch {
            let k: CGFloat = 8 // the notch's lower corners
            p.addLine(to: CGPoint(x: n.minX, y: r.minY))
            p.addLine(to: CGPoint(x: n.minX, y: n.maxY - k))
            p.addQuadCurve(to: CGPoint(x: n.minX + k, y: n.maxY), control: CGPoint(x: n.minX, y: n.maxY))
            p.addLine(to: CGPoint(x: n.maxX - k, y: n.maxY))
            p.addQuadCurve(to: CGPoint(x: n.maxX, y: n.maxY - k), control: CGPoint(x: n.maxX, y: n.maxY))
            p.addLine(to: CGPoint(x: n.maxX, y: r.minY))
        }
        p.addLine(to: CGPoint(x: r.maxX - corner, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + corner), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
