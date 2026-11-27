import ServiceManagement
import SwiftUI

/// Customize (Ben, 24 Nov, like Claude's): what Bloub can do beyond his own: Skills and Connectors (yours, and how to
/// find more) and Plugins (not there yet, said honestly). A page like Settings and Memory, in the window's main area.
struct CustomizeView: View {
    let overlays: Overlays
    enum Tab: String, CaseIterable { case skills = "Skills", connectors = "Connectors", plugins = "Plugins" }
    private enum Scope: String, CaseIterable { case yours = "Yours", discover = "Discover" }
    @State private var tab = Tab.skills
    @State private var scope = CommandLine.arguments.contains("-tabDiscover") ? Scope.discover : Scope.yours // skills only
    @State private var query = ""
    @State private var link = ""
    private let store = SkillStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Customize").font(.system(size: 30, weight: .semibold))
                HStack(spacing: 14) {
                    let tabs = Segmented(options: Tab.allCases, selection: $tab) { $0.rawValue }.fixedSize()
                    let scopes = Group { if tab == .skills { Segmented(options: Scope.allCases, selection: $scope) { $0.rawValue }.fixedSize() } }
                    ViewThatFits(in: .horizontal) { // side by side, or one above the other in a narrow window
                        HStack(spacing: 14) { tabs; scopes }
                        VStack(alignment: .leading, spacing: 8) { tabs; scopes }
                    }
                    Spacer(minLength: 12)
                    if tab == .skills && scope == .yours {
                        SearchField(text: $query, prompt: "Search skills").frame(width: 220)
                    }
                    if tab != .connectors { Menu {
                        Button("Skill from a GitHub link…") { SlashActions.shared.addSkill() }
                        Button("Show the skills folder in Finder") { NSWorkspace.shared.open(store.folder) }
                        Divider()
                        Button("Sidebar layout…") { overlays.settings = .sidebar }
                    } label: {
                        Label("Add", ink: "plus", size: 15).font(.system(size: 15, weight: .medium))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize() }
                }
                switch tab {
                case .skills: if scope == .yours { yours } else { discover }
                case .connectors: ConnectorsPage(overlays: overlays)
                case .plugins:
                    soon("Plugins", icon: "plus",
                         "Plugins will bundle skills and connectors you can switch on together. They are not built yet.")
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            store.reload()
            tab = CommandLine.arguments.contains("-tabConnectors") ? .connectors : overlays.customizeTab // self-test pictures
            overlays.customizeTab = .skills
        }
    }

    private var yours: some View {
        let shown = store.skills.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.description.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(shown) { skill in
                HStack(alignment: .top, spacing: 14) {
                    InkIcon("bookmark", size: 20).frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(bloubTint.opacity(0.18)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("/" + skill.name).font(.system(size: 16, weight: .semibold))
                        if !skill.description.isEmpty { Text(skill.description).font(.system(size: 14.5)).foregroundStyle(.secondary).lineLimit(3).help(skill.description) }
                        Text(store.source(of: skill.name).map { "From \($0.link) · \($0.commit) · installed \($0.date.formatted(.dateTime.day().month(.abbreviated)))" }
                             ?? "Made on this Mac")
                            .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 10)
                    Button("Remove") { store.remove(skill.name) }.buttonStyle(SolidButtonStyle()).help("Delete this skill from this Mac")
                }
                .padding(14)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            }
            if shown.isEmpty {
                Text(store.skills.isEmpty ? "No skills yet. Find some under Discover, or type / in a chat." : "Nothing matches \u{201C}\(query)\u{201D}.")
                    .foregroundStyle(.secondary).padding(.vertical, 20)
            }
            Text("Type / in a chat or session to use one. A skill is text Bloub follows; nothing in it can run by itself.")
                .font(.system(size: 13.5)).foregroundStyle(.secondary).padding(.top, 6)
        }
    }

    private var discover: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add a skill from GitHub").font(.system(size: 17, weight: .semibold))
                Text("Paste the link to a skill folder. Public repositories need no login. Bloub reads it and shows you everything, "
                     + "including the full text, before anything is saved.")
                    .font(.system(size: 14.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    GlassField(title: "github.com/owner/repo/tree/main/skills/…", text: $link).onSubmit(read)
                    Button("Read it", action: read).buttonStyle(SolidButtonStyle(prominent: true))
                        .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(16)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            Button {
                NSWorkspace.shared.open(URL(string: "https://github.com/search?q=filename%3ASKILL.md&type=code")!)
            } label: {
                Label("Look for skills on GitHub", ink: "external", size: 16).font(.system(size: 15))
            }
            .buttonStyle(.plain)
            Text("Anyone can publish a skill, so read what Bloub shows you. He marks commands, private places, web addresses and anything that asks him to hide something.")
                .font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func read() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        link = ""
        overlays.customize = false
        SlashActions.shared.reviewLink(text)
    }

    private func soon(_ title: String, icon: String, _ words: String) -> some View {
        VStack(spacing: 10) {
            InkIcon(icon, size: 30).foregroundStyle(.secondary)
            Text("\(title) come later").font(.system(size: 17, weight: .semibold))
            Text(words).font(.system(size: 14.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
    }
}

/// A small row of choices in one soft container: the chosen one sits on a lighter tile (Claude's Skills / Connectors / Plugins).
struct Segmented<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                Button { withAnimation(.spring(duration: 0.25)) { selection = option } } label: {
                    Text(title(option))
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(selection == option ? .primary : .secondary)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(selection == option ? 0.1 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.primary.opacity(0.05)))
    }
}

/// Settings → General: how Bloub starts and behaves.
struct GeneralSettings: View {
    @Bindable var settings: SettingsStore
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(get: { atLogin }, set: setLogin)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open Bloub when you log in").font(.system(size: 15))
                    Text("So he is in your notch from the start.").font(.system(size: 13.5)).foregroundStyle(.secondary)
                }
            }
            if let loginProblem { Text(loginProblem).font(.system(size: 13.5)).foregroundStyle(.red) }
            Toggle(isOn: $settings.typewriter) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Type answers out").font(.system(size: 15))
                    Text("Answers appear letter by letter. Off: the whole answer at once.").font(.system(size: 13.5)).foregroundStyle(.secondary)
                }
            }
            Divider().padding(.vertical, 4)
            Text("Bloub \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") "
                 + "(\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                .font(.system(size: 13.5)).foregroundStyle(.secondary)
        }
        .toggleStyle(.switch)
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginProblem = nil
        } catch {
            loginProblem = "macOS didn't allow this: \(error.localizedDescription)"
        }
        atLogin = SMAppService.mainApp.status == .enabled
    }
}

/// Settings → Data: what is kept on this Mac, and how to take it out or clear it.
struct DataSettings: View {
    let chats: ChatStore
    let overlays: Overlays
    @Bindable var settings = SettingsStore.shared
    @State private var confirmForget = false
    @State private var forgotten = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your chats, sessions, memory and files are kept on this Mac only (and what you ask goes to Claude with your key).")
                .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $settings.lookBack) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Let Bloub look back through your history").font(.system(size: 15, weight: .semibold))
                    Text("He can search your old chats, and in Code the sessions of the same folder, when you refer to the past. He reads at most five short pieces each time; they are sent to Claude with your question. Your own search always works.")
                        .font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Forget the browser's sign-ins and data").font(.system(size: 15, weight: .semibold))
                    Text(forgotten ? "Done: the browser forgot everything." : "Bloub's browser keeps you signed in to sites, like a normal browser. This signs you out of all of them and clears cookies and saved site data.")
                        .font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Forget…") { confirmForget = true }.buttonStyle(RiskButtonStyle())
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            .confirmationDialog("Forget the browser's sign-ins and data?", isPresented: $confirmForget) {
                Button("Forget everything", role: .destructive) { Task { await Browser.forgetEverything(); forgotten = true } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("You will be signed out of every site. Your chats and files are not touched.") }
            Button("Export all chats…") { export() }.buttonStyle(SolidButtonStyle()).disabled(chats.chats.isEmpty)
            Button("Show the data folder in Finder") {
                NSWorkspace.shared.open(URL.applicationSupportDirectory.appending(path: "Assistant"))
            }.buttonStyle(SolidButtonStyle())
            Divider().padding(.vertical, 4)
            Button("Delete all chats…") { overlays.ask(.deleteAllChats) }
                .buttonStyle(SolidButtonStyle(destructive: true)).disabled(chats.chats.isEmpty)
            Text("Code sessions have their own menu: the … next to a session. Bloub's memory is under Memory.")
                .font(.system(size: 13.5)).foregroundStyle(.secondary)
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Bloub chats.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? chats.exportMarkdown().write(to: url, atomically: true, encoding: .utf8)
    }
}
