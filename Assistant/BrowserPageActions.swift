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
        if let early = Self.early(await run(id, Self.highlight)) { return early }
        try? await Task.sleep(for: .milliseconds(450)) // long enough to see what he is about to do
        begin()
        // click() does not focus a "fill in the blank" span, so focus it too
        if let early = Self.early(await run(id, "el.click(); if (el.focus) { el.focus(); }")) { guarding = false; return early }
        return await afterAction()
    }

    func type(_ id: Int, _ text: String, enter: Bool) async -> PageOutcome {
        if let early = Self.early(await run(id, Self.highlight)) { return early }
        try? await Task.sleep(for: .milliseconds(450))
        let literal = (try? JSONEncoder().encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        let submit = enter ? Self.pressEnter : ""
        begin()
        let body = """
            const text = \(literal);
            el.focus();
            if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') {
                const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
                const setter = Object.getOwnPropertyDescriptor(proto, 'value');
                if (setter && setter.set) { setter.set.call(el, text); } else { el.value = text; }
                el.dispatchEvent(new Event('input', { bubbles: true }));
                el.dispatchEvent(new Event('change', { bubbles: true }));
            } else if (el.isContentEditable) { // a "fill in the blank" span: replace what is in it
                const range = document.createRange(); range.selectNodeContents(el);
                const selection = window.getSelection(); selection.removeAllRanges(); selection.addRange(range);
                if (!document.execCommand('insertText', false, text)) { el.textContent = text; }
                el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }));
            } else { throw new Error('this is not something text can be typed into'); }
            \(submit)
            """
        if let early = Self.early(await run(id, body)) { guarding = false; return early }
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

    /// "ok", "missing" (the number is not on the page any more) or "error: why": the script never fails silently.
    private func run(_ id: Int, _ body: String) async -> String {
        let script = """
            (function() {
              const el = document.querySelector('[data-bloub-id="\(id)"]');
              if (!el) { return 'missing'; }
              try { \(body); return 'ok'; } catch (e) { return 'error: ' + e.message; }
            })()
            """
        return (try? await view.evaluateJavaScript(script) as? String) ?? "error: the page did not answer"
    }

    private static func early(_ result: String) -> PageOutcome? {
        switch result {
        case "ok": return nil
        case "missing": return .missing
        default: return .failed(String(result.dropFirst(7)))
        }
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
          const nodes = document.querySelectorAll('a[href], button, input, textarea, select, summary, [contenteditable], [role=button], [role=link], [role=textbox], [role=searchbox]');
          for (const el of nodes) {
            if (out.length >= 80) break;
            const r = el.getBoundingClientRect();
            const s = getComputedStyle(el);
            const editable = !!el.isContentEditable && el.getAttribute('contenteditable') !== null;
            if ((!editable && (r.width < 4 || r.height < 4)) || s.visibility === 'hidden' || s.display === 'none') continue; // an empty blank has no width yet
            const tag = el.tagName.toLowerCase();
            const type = (tag === 'button' ? el.type : (el.getAttribute('type') || '')).toLowerCase();
            if (tag === 'input' && type === 'hidden') continue;
            const id = out.length + 1;
            el.setAttribute('data-bloub-id', String(id));
            const form = el.closest('form');
            const isField = editable || tag === 'textarea' || tag === 'select' || (tag === 'input' && !['submit', 'button', 'reset', 'image'].includes(type));
            const own = el.labels && el.labels[0] ? el.labels[0].innerText : '';
            const text = isField ? own : (el.innerText || el.value || '');
            const placeholder = el.getAttribute('placeholder') || el.getAttribute('data-ph') || el.getAttribute('data-placeholder') || '';
            const by = (el.getAttribute('aria-labelledby') || '').split(' ').map(i => { const n = document.getElementById(i); return n ? n.innerText : ''; }).join(' ');
            const label = (el.getAttribute('aria-label') || text || placeholder || by || el.getAttribute('title') || el.getAttribute('alt') || el.getAttribute('name') || '').replace(/\s+/g, ' ').trim().slice(0, 80);
            const submits = (tag === 'button' && type === 'submit' && !!form) || (tag === 'input' && (type === 'submit' || type === 'image'));
            out.push({ id: id, tag: tag, type: type, role: el.getAttribute('role') || '', label: label, name: el.getAttribute('name') || '',
                       href: tag === 'a' ? el.href : null, inForm: !!form, submits: submits, autocomplete: el.getAttribute('autocomplete') || '', editable: editable,
                       scripted: tag === 'a' && (['', '#'].includes((el.getAttribute('href') || '').trim()) || /^\s*javascript:/i.test(el.getAttribute('href') || '') || el.getAttribute('role') === 'button' || el.hasAttribute('onclick')) });
          }
          return JSON.stringify(out);
        })()
        """#
}
