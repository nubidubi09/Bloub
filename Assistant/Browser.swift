import SwiftUI
import WebKit

/// Bloub's browser in Code mode (P4b, mockup approved 24 Nov): you browse in it, and Bloub opens pages or files of
/// the project there to show you his work, and looks at them (a picture of the page and its text). Bloub doesn't
/// click or type until P4c (25 Nov: BrowserPageActions.swift). Page text is information for him, never instructions.
@MainActor @Observable final class Browser: NSObject, WKNavigationDelegate, PageDriver {
    @ObservationIgnored let view: WKWebView
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var loading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var looking = false // Bloub is looking at the page: the column says so
    var driving = false              // Bloub is clicking or typing in it (P4c): a frame, a bar and Stop
    @ObservationIgnored var guarding = false       // while he acts: a move to another site is stopped, not followed
    @ObservationIgnored var guardHost: String?
    @ObservationIgnored var approved: Set<String> = [] // sites you said yes to
    @ObservationIgnored var blockedURL: URL?
    private(set) var failure: String? // why the last page didn't load
    var address = ""                 // what the address bar shows, or what you are typing into it
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    @ObservationIgnored var root: URL? // the session's project folder: its files show as "project/file"

    override init() {
        view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        super.init()
        view.navigationDelegate = self
        view.allowsBackForwardNavigationGestures = true
        // The title arrives a moment after the page, and a page can change its address without loading: watch them.
        watches = [view.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.update() } },
                   view.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.update() } },
                   view.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.update() } },
                   view.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.update() } }]
    }

    /// What the address bar means: a web address, `localhost…`, a file of the project (relative to `root`) or any
    /// file path, a bare domain like `apple.com`, and otherwise words to search for (DuckDuckGo: it doesn't track you).
    nonisolated static func target(_ typed: String, root: URL?) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https", "file"].contains(scheme) { return url }
        if text.hasPrefix("localhost") || text.hasPrefix("127.0.0.1") { return URL(string: "http://" + text) }
        let name = (root?.lastPathComponent ?? "") + "/" // a project file as the address bar shows it: "project/index.html"
        let file = text.hasPrefix("/") || text.hasPrefix("~") ? URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
                                                               : root?.appending(path: text.hasPrefix(name) ? String(text.dropFirst(name.count)) : text)
        if let file, FileManager.default.fileExists(atPath: file.path) { return file }
        if !text.contains(" "), text.contains("."), let url = URL(string: "https://" + text), url.host() != nil { return url }
        var search = URLComponents(string: "https://duckduckgo.com/")!
        search.queryItems = [URLQueryItem(name: "q", value: text)]
        return search.url
    }

    /// How a page's address shows: a web address as it is, a project file as "project/file", another file as its
    /// path with ~ for your home folder.
    nonisolated static func shown(_ url: URL, root: URL? = nil) -> String {
        guard url.isFileURL else { return url.absoluteString }
        let path = url.resolvingSymlinksInPath().path
        if let root = root?.resolvingSymlinksInPath(), path.hasPrefix(root.path + "/") { return root.lastPathComponent + path.dropFirst(root.path.count) }
        return path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    func go(_ typed: String, root: URL?) {
        if let url = Self.target(typed, root: root) { open(url, root: root) }
    }

    /// A project file may load the files next to it (styles, pictures), so the whole project folder is readable.
    func open(_ url: URL, root: URL? = nil) {
        if url.isFileURL { view.loadFileURL(url, allowingReadAccessTo: root ?? url.deletingLastPathComponent()) }
        else { view.load(URLRequest(url: url)) }
        self.root = root ?? self.root
        address = Self.shown(url, root: self.root)
        loading = true
        failure = nil
    }

    /// Puts the page's address back, as browsers do when you leave the address bar without pressing Return.
    func showAddress() {
        if let url { address = Self.shown(url, root: root) }
    }

    /// "Save a copy…": the page as a file you choose where to keep. A project file is copied as it is; a web page is saved
    /// as it looks now (its HTML).
    func saveCopy() {
        guard let url else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.isFileURL ? url.lastPathComponent : ((title.isEmpty ? "page" : title) + ".html")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url else { return }
        if url.isFileURL {
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: url, to: target)
        } else {
            Task {
                let html = (try? await view.evaluateJavaScript("'<!doctype html>\\n' + document.documentElement.outerHTML") as? String) ?? ""
                try? html.write(to: target, atomically: true, encoding: .utf8)
            }
        }
    }

    /// "Open in your default browser".
    func openInDefaultBrowser() { if let url { NSWorkspace.shared.open(url) } }

    func back() { view.goBack() }
    func forward() { view.goForward() }
    func reload() { view.reload() }

    /// Waits until the page has loaded, at most 10 seconds.
    func waitUntilLoaded() async {
        for _ in 0..<100 where loading { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// What Bloub sees when he looks: where he is, the page's text (at most 20,000 letters) and a picture of it.
    func look() async -> (text: String, picture: Data?) {
        looking = true
        await waitUntilLoaded()
        let text = (try? await view.evaluateJavaScript("document.body ? document.body.innerText : ''") as? String) ?? ""
        let picture = (try? await view.takeSnapshot(configuration: nil)).flatMap { Attachment.jpeg($0, longEdge: 1568) }
        try? await Task.sleep(for: .milliseconds(800)) // long enough to notice that he's looking
        looking = false
        let place = url.map { Self.shown($0, root: root) } ?? "nothing"
        return ("Page: \(title.isEmpty ? place : title) (\(place))\n\n" + String(text.prefix(20_000)), picture)
    }

    private func update() {
        if let new = view.url, new != url { address = Self.shown(new, root: root) } // only a new page replaces what you typed
        url = view.url
        title = view.title ?? ""
        canGoBack = view.canGoBack
        canGoForward = view.canGoForward
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { update() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { update(); loading = false }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        update()
        loading = false
        if (error as NSError).code != NSURLErrorCancelled { failure = error.localizedDescription } // cancelled: a newer page took over
    }
}

/// The browser's page itself, for SwiftUI.
struct WebPage: NSViewRepresentable {
    let browser: Browser
    func makeNSView(context: Context) -> WKWebView { browser.view }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
