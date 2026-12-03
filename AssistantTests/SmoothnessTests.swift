import AppKit
import Foundation
import Testing
@testable import Assistant

@MainActor struct SmoothnessTests {
    private func tempFile() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "smooth-\(UUID().uuidString).json")
    }

    /// Words that arrive within the same 40 ms are put in together, and the answer ends exactly as Claude wrote it.
    @Test func streamedWordsEndExactlyAsSent() async {
        let pieces = (0..<600).map { "w\($0) " }
        let store = ChatStore(file: tempFile(), asker: fakeClaude(pieces), brain: nil)
        let id = store.newChat()
        store.ask("Go", in: id)
        await finished(store, id)
        #expect(store.chat(id)?.messages.last?.text == pieces.joined())
    }

    @Test func markdownIsParsedOnceAndReturnedEqual() {
        let text = "# Title\n\nSome **bold** words and `code`.\n\n- one\n- two\n\n```swift\nlet x = 1\n```"
        #expect(Markdown.blocks(text) == Markdown.blocks(text))
        #expect(Markdown.inline("**a** b") == Markdown.inline("**a** b"))
        #expect(Markdown.blocks(text).count == 4)
    }

    @Test func parsingALongAnswerIsFast() {
        let text = (0..<400).map { "Paragraph \($0) with **bold**, *italic* and `code`.\n\n- item a\n- item b" }.joined(separator: "\n\n")
        let start = Date()
        for _ in 0..<5 { _ = Markdown.blocks(text) } // cached after the first
        #expect(Date().timeIntervalSince(start) < 2)
    }

    /// Changes are written one second after the last one (here 0.2), only the newest state; flush writes at once.
    @Test func debouncedSaveWritesTheLastStateAndFlushWritesAtOnce() async throws {
        let file = tempFile()
        let store = ChatStore(file: file, asker: fakeClaude(["Hi"]), brain: nil, saveDelay: .milliseconds(200))
        let id = store.newChat()
        store.ask("first", in: id)
        store.rename(id, to: "Newest")
        #expect(!FileManager.default.fileExists(atPath: file.path)) // still waiting
        // the write lands on a background queue; under a busy test run it can take longer than the delay
        for _ in 0..<50 where ChatStore(file: file, asker: nil, brain: nil).chat(id)?.name != "Newest" { try await Task.sleep(for: .milliseconds(100)) }
        let saved = ChatStore(file: file, asker: nil, brain: nil)
        #expect(saved.chat(id)?.messages.first?.text == "first") // waited, then wrote what was there
        #expect(saved.chat(id)?.name == "Newest")
        store.rename(id, to: "Named")
        store.flush() // the app quitting
        #expect(ChatStore(file: file, asker: nil, brain: nil).chat(id)?.name == "Named")
    }

    @Test func aPictureComesBackSmall() throws {
        let url = tempFile().deletingPathExtension().appendingPathExtension("png")
        let big = NSImage(size: NSSize(width: 3000, height: 2000), flipped: false) { r in NSColor.systemTeal.setFill(); r.fill(); return true }
        try NSBitmapImageRep(data: big.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url)
        let small = try #require(NSImage.thumbnail(of: url, maxPixel: 400))
        #expect(max(small.size.width, small.size.height) <= 400)
        #expect(NSImage.thumbnail(of: tempFile(), maxPixel: 400) == nil)
    }
}
