import AppKit
import ScreenCaptureKit

/// What Bloub sees: a screenshot of the screen under your pointer, with Bloub's own windows left out.
/// Needs the Screen Recording permission (System Settings > Privacy & Security); macOS asks the first time.
nonisolated enum Screen {
    typealias Place = (id: CGDirectDisplayID, frame: CGRect)

    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// The screen your pointer is on, in screen points.
    @MainActor static func underPointer() -> Place? {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return nil }
        return (id, screen.frame)
    }

    /// One screenshot at the screen's point size (about 1500 px wide on a MacBook), as JPEG, with `trail`
    /// (where your pointer went, in screen points) drawn on it. Nil without the permission.
    static func shot(of place: Place, trail: [CGPoint] = []) async -> Data? {
        guard !isTestRun else { return nil } // a test run must not make macOS ask you for the permission
        guard allowed || CGRequestScreenCaptureAccess() else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == place.id }) else { return nil }
            let bloub = content.applications.filter { $0.processID == getpid() }
            let config = SCStreamConfiguration()
            config.width = Int(place.frame.width)
            config.height = Int(place.frame.height)
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: display, excludingApplications: bloub, exceptingWindows: []),
                configuration: config)
            let scale = CGFloat(image.width) / place.frame.width
            return jpeg(image, trail: trail.map { CGPoint(x: ($0.x - place.frame.minX) * scale, y: ($0.y - place.frame.minY) * scale) })
        } catch {
            return nil
        }
    }

    #if DEBUG
    /// The self-test's view of the real screen, Bloub's own windows included (they are what it checks).
    static func everything(on place: Place) async -> CGImage? {
        guard allowed else { return nil } // never asks: the test only runs where you already allowed it
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == place.id }) else { return nil }
        let config = SCStreamConfiguration()
        config.width = Int(place.frame.width)
        config.height = Int(place.frame.height)
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []),
                                                           configuration: config)
    }
    #endif

    /// Draws the pointer's path in Bloub's blue on a white edge, so it shows on light and dark screens.
    /// `trail` is in image pixels; both have their origin at the bottom left.
    static func jpeg(_ image: CGImage, trail: [CGPoint]) -> Data? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if trail.count > 1 {
            let path = CGMutablePath()
            path.addLines(between: trail)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            for (color, width) in [(CGColor(gray: 1, alpha: 0.9), 9.0), (CGColor(red: 0.42, green: 0.4, blue: 1, alpha: 1), 5.0)] {
                context.addPath(path)
                context.setStrokeColor(color)
                context.setLineWidth(width)
                context.strokePath()
            }
        }
        guard let marked = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: marked).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
    }
}

/// Follows your pointer while you talk. Circling around one thing for a moment and then moving on makes a gesture;
/// each gesture becomes one screenshot with its path drawn on it, so Bloub knows what "this" and "here" are.
nonisolated struct PointerTrail {
    static let reach: CGFloat = 90        // a gesture stays this close to its middle
    static let linger: TimeInterval = 0.6 // lasts at least this long
    static let movement: CGFloat = 60     // and really moves (circling), so a pointer that just sits there doesn't count

    private var points: [CGPoint] = []
    private var started: TimeInterval = 0
    private var last: TimeInterval = 0

    /// Adds where the pointer is at time `t`. Returns the finished gesture's path when you move on from it.
    mutating func add(_ point: CGPoint, at t: TimeInterval) -> [CGPoint]? {
        if points.isEmpty || hypot(point.x - middle.x, point.y - middle.y) <= Self.reach {
            if points.isEmpty { started = t }
            points.append(point)
            last = t
            return nil
        }
        let done = finish()
        points = [point]
        started = t
        last = t
        return done
    }

    /// The gesture you were still making when you let go, if it counts as one.
    func finish() -> [CGPoint]? {
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        return last - started >= Self.linger && length >= Self.movement ? points : nil
    }

    private var middle: CGPoint {
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }
}
