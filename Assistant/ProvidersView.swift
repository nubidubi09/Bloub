import SwiftUI

/// Settings → AI (mockup approved 26 Nov): one row per provider; open one for its key and models.
struct ProvidersSettings: View {
    @Bindable var settings: SettingsStore
    @State private var open: Provider? = Self.first

    private static var first: Provider {
        let args = CommandLine.arguments // for pictures: -openProvider gemini
        return args.firstIndex(of: "-openProvider").flatMap { args.indices.contains($0 + 1) ? Provider(rawValue: args[$0 + 1]) : nil } ?? .claude
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Provider.allCases) { provider in
                row(provider)
                if open == provider {
                    VStack(alignment: .leading, spacing: 10) {
                        if provider == .claude { claude } else if provider == .claudeCode { PlanForm(settings: settings) } else { ProviderForm(settings: settings, provider: provider) }
                    }
                    .padding(.leading, 28)
                    .padding(.trailing, 4)
                    .padding(.bottom, 14)
                }
                if provider != .own { Divider() }
            }
        }
    }

    private func row(_ provider: Provider) -> some View {
        let shown = open == provider
        let setup = settings.providers[provider] ?? ProviderSetup()
        let ready = provider == .claude ? !settings.key.isEmpty : provider == .claudeCode ? ClaudeCode.executable != nil
            : !setup.models.isEmpty && (setup.hasKey || provider == .own)
        let count = provider == .claude ? AIModel.claude.count : setup.models.count
        let state = provider == .claudeCode ? (ready ? "Claude Code found" : "Needs Claude Code")
            : ready ? "\(count) \(count == 1 ? "model" : "models")\(provider == .own ? "" : " · key saved")"
            : provider == .own ? "Add" : "Add a key"
        return Button { withAnimation(.spring(duration: 0.3)) { open = shown ? nil : provider } } label: {
            HStack(spacing: 10) {
                InkIcon("chevron-right", size: 11).rotationEffect(.degrees(shown ? 90 : 0)).foregroundStyle(.secondary)
                Text(provider.name).font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 8)
                Text(state).font(.system(size: 13)).foregroundStyle(ready ? Color.green : Color.secondary)
            }
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(provider.name), \(state)")
        .accessibilityHint(shown ? "Closes it" : "Opens it")
    }

    @ViewBuilder private var claude: some View {
        GlassField(title: "Your Claude key", text: $settings.key, secret: true)
        Text("Kept in the Mac's Keychain, never in a file.")
            .font(.system(size: 14)).foregroundStyle(.secondary)
        GlassPicker(selection: $settings.model, options: AIModel.claude.map { ($0, $0.name) })
        if settings.model.isClaude { Text(settings.model.about).font(.system(size: 14)).foregroundStyle(.secondary) }
    }
}

/// Your Claude plan through Claude Code (Ben, 3 Dec): you log in there yourself; Bloub only checks whether you did.
private struct PlanForm: View {
    @Bindable var settings: SettingsStore
    @State private var login: String?

    var body: some View {
        Text("Chat answers use your Claude plan (Pro, Max…) instead of a key, through the Claude Code app on this Mac. You sign in there, not in Bloub: Bloub never sees your login. Code mode, connectors and working on his own still need a key.")
            .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if ClaudeCode.executable == nil {
            Text("Claude Code isn't installed. Get it at claude.com/code, then log in once.").font(.system(size: 14)).foregroundStyle(.orange)
        } else {
            HStack {
                Text(login ?? "Log in once: open Terminal, type claude, then /login.").font(.system(size: 14))
                    .foregroundStyle(login == "Logged in." ? Color.green : Color.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Check") { Task { login = await Self.status() } }.buttonStyle(SolidButtonStyle()).fixedSize()
            }
            GlassPicker(selection: $settings.model, options: AIModel.plan.map { ($0, $0.modelID.capitalized) })
        }
    }

    /// Asks Claude Code whether you are logged in (it answers with JSON; nothing about your login reaches Bloub but yes or no).
    static func status() async -> String {
        guard let executable = ClaudeCode.executable else { return "Claude Code isn't installed." }
        return await Task.detached {
            let process = Process(), out = Pipe()
            process.executableURL = executable
            process.arguments = ["auth", "status"]
            (process.standardOutput, process.standardError) = (out, FileHandle.nullDevice)
            guard (try? process.run()) != nil else { return "Claude Code couldn't start." }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            return json?["loggedIn"] as? Bool == true ? "Logged in." : ClaudeCode.loginHelp
        }.value
    }
}

/// A provider that speaks the OpenAI format: its key, its models and their prices.
private struct ProviderForm: View {
    @Bindable var settings: SettingsStore
    let provider: Provider
    @State private var found: [String] = [] // what "Load list" got
    @State private var problem: String?
    @State private var loading = false

    private var setup: Binding<ProviderSetup> {
        Binding(get: { settings.providers[provider] ?? ProviderSetup() }, set: { settings.providers[provider] = $0 })
    }

    var body: some View {
        let own = provider == .own
        if own {
            label("Name")
            GlassField(title: "For example: My Mac", text: setup.name)
            label("Address")
            GlassField(title: "https://…/v1", text: setup.address)
            let typed = !setup.wrappedValue.address.isEmpty
            note(typed && ProviderRegistry.address(setup.wrappedValue.address) == nil
                 ? "This address can't be used. It must start with https, except for a model running on this Mac."
                 : "Must start with https, except for a model running on this Mac.",
                 warning: typed && ProviderRegistry.address(setup.wrappedValue.address) == nil)
        }
        label(own ? "Key · if the service needs one" : "Key · kept in the Mac's Keychain")
        GlassField(title: own ? "Optional" : "Your \(provider.name) key",
                   text: Binding(get: { settings.providerKeys[provider] ?? "" }, set: { settings.providerKeys[provider] = $0 }), secret: true)
        if !setup.wrappedValue.models.isEmpty {
            HStack(spacing: 8) {
                Text("Model").frame(maxWidth: .infinity, alignment: .leading)
                Text("$ in / million").frame(width: 100, alignment: .leading)
                Text("$ out / million").frame(width: 100, alignment: .leading)
                Color.clear.frame(width: 24, height: 1)
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        ForEach(setup.wrappedValue.models.indices, id: \.self) { i in model(i) }
        HStack(spacing: 8) {
            Button("Add model") { setup.wrappedValue.models.append(CustomModel(id: "")) }.buttonStyle(PillButtonStyle())
            Button(loading ? "Loading…" : "Load list") { load() }.buttonStyle(PillButtonStyle()).disabled(loading)
        }
        if let problem { note(problem, warning: true) }
        if !found.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(found.filter { name in !setup.wrappedValue.models.contains { $0.id == name } }, id: \.self) { name in
                        Button(name) { setup.wrappedValue.models.append(CustomModel(id: name)) }
                    }
                }
            }
            .buttonStyle(GlassMenuRow())
            .frame(maxHeight: 170)
            .solidCard(padding: 6)
        }
        note(own ? "Whoever runs this address receives your messages, files and what Bloub reads in Code."
                 : "With these models, your messages, files and what Bloub reads in Code go to \(provider.name). A model without a price is not counted in your monthly limit.",
             warning: own)
    }

    private func model(_ i: Int) -> some View {
        let one = Binding<CustomModel>(
            get: { setup.wrappedValue.models.indices.contains(i) ? setup.wrappedValue.models[i] : CustomModel(id: "") },
            set: { if setup.wrappedValue.models.indices.contains(i) { setup.wrappedValue.models[i] = $0 } })
        return HStack(spacing: 8) {
            GlassField(title: "Model name", text: one.id)
            price(one.priceIn, "Price per million tokens in")
            price(one.priceOut, "Price per million tokens out")
            Button { if setup.wrappedValue.models.indices.contains(i) { setup.wrappedValue.models.remove(at: i) } } label: {
                InkIcon("close", size: 11).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Remove this model")
        }
    }

    private func price(_ value: Binding<Double?>, _ spoken: String) -> some View {
        TextField("price", value: value, format: .number)
            .textFieldStyle(.plain).font(.system(size: 15))
            .padding(.horizontal, 12).frame(width: 100, height: 38).solidField()
            .accessibilityLabel(spoken)
    }

    private func load() {
        loading = true
        problem = nil
        Task {
            do { found = try await Compatible.models(provider); if found.isEmpty { problem = "\(provider.name) sent no models." } }
            catch { problem = (error as? Claude.Failure)?.message ?? "The list couldn't be loaded." }
            loading = false
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, -5)
    }
    private func note(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(warning ? Color.orange : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
