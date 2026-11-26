import AppKit

/// A click on a file opens it only when its kind can't run anything. A script, an app or an unknown kind is shown in
/// Finder instead: Bloub, or a page he read, may have written it.
nonisolated enum SafeOpen {
    private static let harmless: Set<String> = [
        "txt", "md", "markdown", "log", "csv", "json", "yml", "yaml", "xml", "toml", "css", "js", "ts", "tsx", "jsx",
        "swift", "c", "h", "cpp", "m", "rs", "go", "java", "kt", "rtf", "pdf", "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff",
    ]

    static func opens(_ url: URL) -> Bool { harmless.contains(url.pathExtension.lowercased()) }

    @MainActor static func open(_ url: URL) {
        if opens(url) { NSWorkspace.shared.open(url) } else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}
