import SwiftUI

/// An answer that types itself out at a steady pace (Ben, 24 Nov: "not all at once"), the newest letters rising out
/// of a soft blur. It keeps up with text that is still streaming in and speeds up when far behind, so a long answer
/// never takes ages. The whole text is laid out from the start, so lines don't jump while it types.
/// With Reduce Motion it is simply there.
struct TypingText: View {
    let text: String
    @State private var shown = 0.0 // how many letters are out
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .textRenderer(Typewriter(shown: reduceMotion ? .infinity : shown))
            .task(id: text) { await type() } // runs again as more text streams in, carrying on from where it was
    }

    private func type() async {
        let total = Double(text.count) + 4 // 4 past the end: the last letters finish fading in (they stayed faint, Ben 24 Nov)
        while !reduceMotion, shown < total, !Task.isCancelled {
            shown = min(total, shown + max(100, (total - shown) / 3) / 60) // about 100 letters a second (Ben: a bit faster), more when far behind
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}

/// Draws the letters that are out; the last few are still arriving.
struct Typewriter: TextRenderer {
    var shown: Double

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var i = 0.0
        for line in layout {
            for run in line {
                if shown - i >= Double(run.count) + 3 { ctx.draw(run); i += Double(run.count); continue } // all of it settled: one draw
                for glyph in run {
                    let p = min(1, max(0, (shown - i) / 4))
                    if p == 0 { return } // everything after this letter is still to come
                    i += 1
                    var g = ctx
                    if p < 1 {
                        g.opacity = p
                        g.translateBy(x: 0, y: (1 - p) * 3)
                        g.addFilter(.blur(radius: (1 - p) * 2))
                    }
                    g.draw(glyph)
                }
            }
        }
    }
}
