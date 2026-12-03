import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// The + in the typing row: choose files to attach (with connectors it opens `PlusButton`'s list first).
struct AttachButton: View {
    var help = "Attach images, PDFs or text files"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            InkIcon("plus", size: 16)
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(.primary.opacity(0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    /// The Mac's own file picker, several files at once.
    @MainActor static func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .pdf, .text, .sourceCode, .json, .commaSeparatedText, .data]
        panel.prompt = "Attach"
        return panel.runModal() == .OK ? panel.urls : []
    }
}

/// Files waiting to go with your next question, and why one was refused.
struct AttachTray: View {
    let attachments: [Attachment]
    let folder: URL
    var refused: String? = nil
    let remove: (Attachment) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { file in AttachmentChip(attachment: file, folder: folder) { remove(file) } }
                    }
                    .padding(.vertical, 1)
                }
                .scrollIndicators(.never)
            }
            if let refused {
                Label(refused, ink: "warning", size: 14)
                    .font(.system(size: 13))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One file: a picture's thumbnail, or a file icon with its name and size. × takes it off (only before sending);
/// a click on a sent one opens it.
struct AttachmentChip: View {
    let attachment: Attachment
    let folder: URL
    var remove: (() -> Void)? = nil
    var big = false // above a sent question, pictures show larger

    var body: some View {
        let url = folder.appending(path: attachment.file)
        Group {
            if attachment.kind == .image, let image = NSImage.thumbnail(of: url, maxPixel: 400) { // at most 132 × 92 points: no need to decode the whole picture
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: big ? 132 : 46, height: big ? 92 : 46)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.1)))
                    .overlay(alignment: .topTrailing) { if let remove { RemoveButton(name: attachment.name, action: remove).padding(3) } }
            } else {
                HStack(spacing: 9) {
                    InkIcon("file", size: 18).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(attachment.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Text(attachment.detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let remove { RemoveButton(name: attachment.name, action: remove) }
                }
                .padding(.leading, 10)
                .padding(.trailing, remove == nil ? 12 : 6)
                .frame(maxWidth: 240, minHeight: 46)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if remove == nil { SafeOpen.open(url) } }
        .help(remove == nil ? "Open \(attachment.name)" : attachment.name)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(attachment.name), \(attachment.detail)")
    }
}

private struct RemoveButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            InkIcon("close", size: 9)
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .background(Circle().fill(.regularMaterial))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(name)")
    }
}

/// While you drag files over the chat.
struct DropZone: View {
    var body: some View {
        VStack(spacing: 8) {
            InkIcon("attach", size: 30).foregroundStyle(bloubTint)
            Text("Drop to attach").font(.system(size: 17, weight: .semibold))
            Text("Images, PDFs and text files, up to 32 MB together").font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(bloubTint.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(bloubTint, style: StrokeStyle(lineWidth: 2, dash: [7, 5])))
        .padding(12)
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// ⌘V with a picture on the clipboard (and no text) attaches it; anything else pastes as usual.
struct PasteCatcher: View {
    let image: (NSImage) -> Void

    var body: some View {
        Button("Paste") {
            let board = NSPasteboard.general
            if board.string(forType: .string) == nil, let picture = NSImage(pasteboard: board) {
                image(picture)
            } else {
                NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            }
        }
        .keyboardShortcut("v", modifiers: .command)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Files and pictures dropped here are attached.
    func acceptsAttachments(dropping: Binding<Bool>, urls: @escaping ([URL]) -> Void, image: @escaping (NSImage) -> Void) -> some View {
        onDrop(of: [.fileURL, .image], isTargeted: dropping) { providers in
            for provider in providers {
                if provider.canLoadObject(ofClass: URL.self) {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url { Task { @MainActor in urls([url]) } }
                    }
                } else if provider.canLoadObject(ofClass: NSImage.self) {
                    _ = provider.loadObject(ofClass: NSImage.self) { picture, _ in
                        if let picture = picture as? NSImage { Task { @MainActor in image(picture) } }
                    }
                }
            }
            return true
        }
        .overlay { if dropping.wrappedValue { DropZone() } }
        .animation(.spring(duration: 0.25), value: dropping.wrappedValue)
    }
}

extension NSImage {
    /// The picture shrunk to at most `maxPixel` on its longer side, without decoding the full size first. Nil when it isn't a picture.
    nonisolated static func thumbnail(of url: URL, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                                                        kCGImageSourceThumbnailMaxPixelSize: maxPixel] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
    }
}
