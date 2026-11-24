import AppKit
import PDFKit
import UniformTypeIdentifiers

/// A file you attached to a question. Ben, 24 Nov: it stays with the chat, so you can keep asking about it; it is
/// sent again with every later question (Claude has no memory between questions). The file is copied into Bloub's
/// folder (Attachments, next to chats.json); the chat keeps only this note about it.
/// Limits from Claude's docs (read 24 Nov): images JPEG/PNG/GIF/WebP up to 10 MB and 8000×8000 px, read at most
/// 2,576 px on the long side; PDFs up to 600 pages; requests up to 32 MB here to stay well inside every limit.
nonisolated struct Attachment: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case image, pdf, text }

    var id = UUID()
    var name: String
    var kind: Kind
    var bytes: Int
    var pages: Int?

    /// Its copy in Bloub's folder.
    var file: String { "\(id.uuidString).\(kind == .image ? "jpg" : kind == .pdf ? "pdf" : "txt")" }

    /// What its chip says under the name.
    var detail: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        switch kind {
        case .image: return "Image · \(size)"
        case .pdf: return "PDF · \(pages ?? 0) \(pages == 1 ? "page" : "pages") · \(size)"
        case .text: return "Text · \(size)"
        }
    }

    static let maxTotal = 32_000_000          // all files of one chat together: every request carries them all
    static let maxText = 1_000_000            // a text file, about 250,000 tokens
    static let maxPages = 600
    static let maxLongEdge: CGFloat = 2576    // Claude shrinks anything larger anyway

    enum Refusal: Error, Equatable {
        case kind(String), tooBig(String), unreadable(String)

        var message: String {
            switch self {
            case .kind(let name): "\(name) can't be attached: Bloub reads images, PDFs and text files."
            case .tooBig(let name): "\(name) is too big: a chat's files can be 32 MB together, a text file 1 MB, a PDF 600 pages."
            case .unreadable(let name): "\(name) couldn't be read. Try saving it again or exporting it as a PDF."
            }
        }
    }

    /// Copies the file at `url` into `folder`, as a smaller JPEG for images; refuses what Claude can't read.
    static func make(from url: URL, into folder: URL) throws -> Attachment {
        let name = url.lastPathComponent
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        if type?.conforms(to: .pdf) == true {
            guard let document = PDFDocument(url: url), let data = try? Data(contentsOf: url) else { throw Refusal.unreadable(name) }
            guard document.pageCount <= maxPages, data.count <= maxTotal else { throw Refusal.tooBig(name) }
            return try save(Attachment(name: name, kind: .pdf, bytes: data.count, pages: document.pageCount), data, in: folder)
        }
        if type?.conforms(to: .image) == true {
            guard let image = NSImage(contentsOf: url) else { throw Refusal.unreadable(name) }
            return try make(image: image, name: name, into: folder)
        }
        // Text: anything macOS calls text, or a small file that is plain UTF-8 (code, notes, CSV, JSON…).
        guard let data = try? Data(contentsOf: url) else { throw Refusal.unreadable(name) }
        let looksLikeText = type?.conforms(to: .text) == true || (!data.contains(0) && String(data: data, encoding: .utf8) != nil)
        guard looksLikeText, String(data: data, encoding: .utf8) != nil else { throw Refusal.kind(name) }
        guard data.count <= maxText else { throw Refusal.tooBig(name) }
        return try save(Attachment(name: name, kind: .text, bytes: data.count), data, in: folder)
    }

    /// A pasted or dropped picture: drawn on white (JPEG has no transparency), at most 2,576 px on the long side.
    static func make(image: NSImage, name: String, into folder: URL) throws -> Attachment {
        guard let jpeg = jpeg(image, longEdge: maxLongEdge) else { throw Refusal.unreadable(name) }
        return try save(Attachment(name: name, kind: .image, bytes: jpeg.count), jpeg, in: folder)
    }

    /// A picture as a JPEG drawn on white (JPEG has no transparency), at most `longEdge` pixels on its long side.
    static func jpeg(_ image: NSImage, longEdge: CGFloat) -> Data? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, longEdge / CGFloat(max(source.width, source.height)))
        let width = max(1, Int((CGFloat(source.width) * scale).rounded())), height = max(1, Int((CGFloat(source.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    private static func save(_ attachment: Attachment, _ data: Data, in folder: URL) throws -> Attachment {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: attachment.file))
        } catch {
            throw Refusal.unreadable(attachment.name)
        }
        return attachment
    }

    /// What goes to Claude with the question; nil when its copy is gone.
    func block(in folder: URL) -> Claude.FileBlock? {
        guard let data = try? Data(contentsOf: folder.appending(path: file)) else { return nil }
        return Claude.FileBlock(kind: kind, name: name, data: data)
    }
}
