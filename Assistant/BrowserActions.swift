import Foundation

/// One thing on a page Bloub can use (P4c): a link, a button or a field, numbered so he can say "click 3".
nonisolated struct PageElement: Codable, Equatable, Sendable {
    var id: Int
    var tag: String           // a, button, input, textarea, select, summary ...
    var type = ""             // an input's type: text, password, file ...
    var role = ""
    var label = ""            // what a person reads: its text, aria-label, placeholder
    var name = ""
    var href: String?         // a link's address
    var inForm = false
    var submits = false       // a button or input that sends its form
    var autocomplete = ""
    var editable = false      // a contenteditable element (a "fill in the blank" span): typed into differently from an input
    var scripted = false      // a link that is really a button: href "#" or javascript:, role=button or an onclick

    var isLink: Bool { tag == "a" || role == "link" }
    var isTextField: Bool {
        if editable { return true }
        guard tag == "input" || tag == "textarea" || role == "textbox" || role == "searchbox" else { return false }
        return !["checkbox", "radio", "button", "submit", "image", "reset", "range", "color", "file", "hidden"].contains(type)
    }

    /// The short way to name it in lines and questions.
    var shortLabel: String { label.isEmpty ? (name.isEmpty ? tag : name) : label }
}

/// What the app decides before Bloub clicks or types (P4c, Ben 25 Nov). Typing and every click ask; only scrolling and a
/// plain link to a page on the same site run freely (a "Weiter" button can place an order, so no list of words is enough).
/// The app looks at the element; Bloub's own opinion about it never counts.
nonisolated enum PageRisk: Equatable, Sendable {
    case free                                  // runs without asking
    case asks(why: String, host: String?)      // waits for Allow; `host` when it is a move to another site
    case never(String)                         // not done at all, the user is told why
}

nonisolated enum PageRules {
    /// Only used to say why a click asks ("Looks like pay"): every button asks anyway. English and German.
    static let riskyWords = ["buy", "pay", "order", "purchase", "checkout", "check out", "send", "post", "publish", "delete", "remove",
                             "sign in", "log in", "login", "sign up", "subscribe", "confirm", "submit", "transfer", "donate",
                             "kaufen", "bestellen", "bezahlen", "zahlen", "senden", "absenden", "veröffentlichen", "löschen",
                             "entfernen", "anmelden", "einloggen", "registrieren", "abonnieren", "bestätigen", "überweisen", "spenden"]

    private static let cardWords = ["card number", "cardnumber", "card-number", "cvv", "cvc", "iban", "security code", "kartennummer", "prüfziffer"]

    static func clickRisk(_ e: PageElement, current: URL?) -> PageRisk {
        if e.type == "file" { return .never("I can't pick files for you. Choose the file yourself.") }
        if e.isLink, let href = e.href, let url = URL(string: href), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           let host = url.host?.lowercased(), host != current?.host?.lowercased() {
            return .asks(why: "Different site", host: host)
        }
        if e.submits { return .asks(why: "Submits a form", host: nil) }
        let words = [e.label, e.name].joined(separator: " ").lowercased()
        if let word = riskyWords.first(where: { words.contains($0) }) { return .asks(why: "Looks like “\(word)”", host: nil) }
        // shortcut: a plain-looking link can still have a script attached that the page does not show; ask for every link if that matters
        if e.isLink, !e.scripted, let href = e.href, let url = URL(string: href), ["http", "https", "file"].contains(url.scheme?.lowercased() ?? ""),
           url.host?.lowercased() == current?.host?.lowercased() { return .free }
        return .asks(why: e.isLink ? "A link that runs something" : e.tag == "button" || e.role == "button" ? "Button" : "Click", host: nil)
    }

    /// Characters that reverse or hide text are shown as "�", so a question reads the way it will run.
    static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { [.format, .control].contains($0.properties.generalCategory) && !"\n\t".unicodeScalars.contains($0) ? "\u{FFFD}" : $0 }))
    }

    static func typeRisk(_ e: PageElement) -> PageRisk {
        if e.type == "password" { return .never("I won't type into a password field. Sign in yourself, then tell me when you're done.") }
        if e.autocomplete.lowercased().hasPrefix("cc-") || cardWords.contains(where: { [e.label, e.name].joined(separator: " ").lowercased().contains($0) }) {
            return .never("I won't type card numbers. Type them yourself.")
        }
        guard e.isTextField else { return .never("That isn't a text field.") }
        return .asks(why: "Typing", host: nil)
    }

    /// What one element looks like in the list Bloub reads: "3 link “Docs” → example.com".
    static func line(_ e: PageElement) -> String {
        let kind: String
        if e.isLink { kind = "link" + (URL(string: e.href ?? "")?.host().map { " → \($0)" } ?? "") }
        else if e.tag == "button" || e.role == "button" || e.submits { kind = e.submits ? "button (sends a form)" : "button" }
        else if e.isTextField { kind = "field" + (e.type.isEmpty || e.type == "text" ? "" : " (\(e.type))") }
        else { kind = e.type.isEmpty ? e.tag : "\(e.tag) (\(e.type))" }
        return "\(e.id) \(kind) “\(e.label.prefix(60))”"
    }
}

/// How a click or typing ended.
nonisolated enum PageOutcome: Equatable, Sendable {
    case done
    case missing           // the element is gone: the page changed since he looked
    case blocked(URL)      // it would have taken the page to another site: stopped, he is asked
    case failed(String)    // the page refused or the script failed: why, so he does not just try again
}

/// The page Bloub works in. The browser column is one; tests use a stand-in, so no web view and no real Claude is needed.
@MainActor protocol PageDriver: AnyObject {
    var url: URL? { get }
    var title: String { get }
    var driving: Bool { get set }   // Bloub is using the page: the column says so and offers Stop
    func look() async -> (text: String, picture: Data?)
    func snapshot() async -> [PageElement]
    func click(_ id: Int) async -> PageOutcome
    func type(_ id: Int, _ text: String, enter: Bool) async -> PageOutcome
    func scroll(down: Bool) async
    func allow(host: String)        // he may go to this site now (you said yes)
    func openPage(_ url: URL)
}
