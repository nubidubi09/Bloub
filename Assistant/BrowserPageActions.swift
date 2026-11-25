import SwiftUI
import WebKit

/// Bloub acts in the page (P4c, mockup approved 25 Nov): numbered things on the page, click, type, scroll. What asks first is
/// decided by the app (`PageRules`), never by Bloub; this file only does what it is told.
extension Browser {
    func allow(host: String) { approved.insert(host.lowercased()) }
    func openPage(_ url: URL) { open(url, root: root) }

    /// The visible links, buttons and fields, numbered (at most 80). The numbers are written into the page so a click
    /// finds the same thing. A field's own value is never read: it may be a password.
    func snapshot() async -> [PageElement] {
        await waitUntilLoaded()
        guard let json = try? await view.evaluateJavaScript(Self.snapshotScript) as? String, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([PageElement].self, from: data)) ?? []
    }

    func click(_ id: Int) async -> PageOutcome {
        guard await run(id, Self.highlight) else { return .missing }
        try? await Task.sleep(for: .milliseconds(450)) // long enough to see what he is about to do
        begin()
        guard await run(id, "el.click()") else { guarding = false; return .missing }
        return await afterAction()
    }

    func type(_ id: Int, _ text: String, enter: Bool) async -> PageOutcome {
        guard await run(id, Self.highlight) else { return .missing }
        try? await Task.sleep(for: .milliseconds(450))
        let literal = (try? JSONEncoder().encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        let submit = enter ? Self.pressEnter : ""
        begin()
        let body = """
            el.focus();
            const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
            const setter = Object.getOwnPropertyDescriptor(proto, 'value');
            if (setter && setter.set) { setter.set.call(el, \(literal)); } else { el.value = \(literal); }
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
            \(submit)
            """
        guard await run(id, body) else { guarding = false; return .missing }
        return await afterAction()
    }

    func scroll(down: Bool) async {
        let sign = down ? "" : "-"
        _ = try? await view.evaluateJavaScript("window.scrollBy({ top: \(sign)window.innerHeight * 0.8, left: 0, behavior: 'instant' })")
        try? await Task.sleep(for: .milliseconds(300))
    }

    private func begin() {
        guarding = true
        guardHost = view.url?.host()?.lowercased()
        blockedURL = nil
    }

    /// Gives the page a moment to react, then says whether it tried to leave for another site (it was stopped).
    private func afterAction() async -> PageOutcome {
        try? await Task.sleep(for: .milliseconds(700))
        await waitUntilLoaded()
        guarding = false
        if let url = blockedURL { blockedURL = nil; return .blocked(url) }
        return .done
    }

    private func run(_ id: Int, _ body: String) async -> Bool {
        let script = "(function() { const el = document.querySelector('[data-bloub-id=\"\(id)\"]'); if (!el) return false; \(body); return true; })()"
        return (try? await view.evaluateJavaScript(script) as? Bool) ?? false
    }

    /// While he acts, a move to another site is stopped (not followed): he is asked first.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard guarding, navigationAction.targetFrame?.isMainFrame != false, let target = navigationAction.request.url,
              ["http", "https"].contains(target.scheme?.lowercased() ?? ""), let host = target.host()?.lowercased(),
              host != guardHost, !approved.contains(host) else { return .allow }
        blockedURL = target
        return .cancel
    }

    /// Signs you out of everything the browser remembers: cookies, sign-ins, saved site data (Settings → Data).
    static func forgetEverything() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    private static let pressEnter = """
        if (el.form) { if (el.form.requestSubmit) { el.form.requestSubmit(); } else { el.form.submit(); } }
        else { ['keydown', 'keypress', 'keyup'].forEach(t => el.dispatchEvent(new KeyboardEvent(t, { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }))); }
        """

    private static let highlight = """
        el.scrollIntoView({ block: 'center' });
        const oldOutline = el.style.outline, oldOffset = el.style.outlineOffset;
        el.style.outline = '3px solid #5c6bf2'; el.style.outlineOffset = '3px';
        setTimeout(() => { el.style.outline = oldOutline; el.style.outlineOffset = oldOffset; }, 1400)
        """

    private static let snapshotScript = #"""
        (function() {
          document.querySelectorAll('[data-bloub-id]').forEach(e => e.removeAttribute('data-bloub-id'));
          const out = [];
          const nodes = document.querySelectorAll('a[href], button, input, textarea, select, summary, [role=button], [role=link], [role=textbox], [role=searchbox]');
          for (const el of nodes) {
            if (out.length >= 80) break;
            const r = el.getBoundingClientRect();
            const s = getComputedStyle(el);
            if (r.width < 4 || r.height < 4 || s.visibility === 'hidden' || s.display === 'none') continue;
            const tag = el.tagName.toLowerCase();
            const type = (tag === 'button' ? el.type : (el.getAttribute('type') || '')).toLowerCase();
            if (tag === 'input' && type === 'hidden') continue;
            const id = out.length + 1;
            el.setAttribute('data-bloub-id', String(id));
            const form = el.closest('form');
            const isField = tag === 'textarea' || tag === 'select' || (tag === 'input' && !['submit', 'button', 'reset', 'image'].includes(type));
            const own = el.labels && el.labels[0] ? el.labels[0].innerText : '';
            const text = isField ? own : (el.innerText || el.value || '');
            const label = (el.getAttribute('aria-label') || text || el.getAttribute('placeholder') || el.getAttribute('title') || el.getAttribute('alt') || el.getAttribute('name') || '').replace(/\s+/g, ' ').trim().slice(0, 80);
            const submits = (tag === 'button' && type === 'submit' && !!form) || (tag === 'input' && (type === 'submit' || type === 'image'));
            out.push({ id: id, tag: tag, type: type, role: el.getAttribute('role') || '', label: label, name: el.getAttribute('name') || '',
                       href: tag === 'a' ? el.href : null, inForm: !!form, submits: submits, autocomplete: el.getAttribute('autocomplete') || '' });
          }
          return JSON.stringify(out);
        })()
        """#
}
