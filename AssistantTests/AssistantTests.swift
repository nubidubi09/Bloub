import CoreGraphics
import Testing
@testable import Assistant

struct NotchGeometryTests {
    @Test func notchSitsInTheGapAtTheTop() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let rect = NotchPanel.notchRect(screen: screen,
                                        leftArea: CGRect(x: 0, y: 950, width: 657, height: 32),
                                        rightArea: CGRect(x: 855, y: 950, width: 657, height: 32),
                                        topInset: 32)
        #expect(rect == CGRect(x: 657, y: 950, width: 198, height: 32))
    }

    @Test func screenWithoutNotchGetsTopCentreArea() {
        let rect = NotchPanel.notchRect(screen: CGRect(x: 0, y: 0, width: 1000, height: 800),
                                        leftArea: nil, rightArea: nil, topInset: 0)
        #expect(rect == CGRect(x: 400, y: 768, width: 200, height: 32))
    }
}

struct BloubMathTests {
    @Test func blinkClosesToTenPercentThenOpens() {
        #expect(BloubEngine.blinkOpenness(sinceBlink: 0) == 1)
        #expect(abs(BloubEngine.blinkOpenness(sinceBlink: 0.4 * 0.19) - 0.1) < 0.0001)
        #expect(BloubEngine.blinkOpenness(sinceBlink: 0.19) == 1)
        #expect(BloubEngine.blinkOpenness(sinceBlink: 5) == 1)
    }

    @Test func gazeNeverLongerThanOne() {
        let far = BloubEngine.gaze(dx: 5000, dy: -3000)
        #expect(hypot(far.x, far.y) <= 1.0001)
        let near = BloubEngine.gaze(dx: 10, dy: 0)
        #expect(near.x > 0 && near.x < 0.3 && near.y == 0)
    }
}
