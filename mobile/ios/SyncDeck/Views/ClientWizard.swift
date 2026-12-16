import SwiftUI

/// Three-step "new client" flow, like the desktop wizard: connection type,
/// credentials and name, then create (OAuth providers authorize in the browser
/// as part of creating).
struct ClientWizard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var choice: Choice?

    /// A protocol/backend as rclone names it, or a well-known service on it.
    struct Choice: Hashable {
        var type: BackendType
        var preset: Preset?
    }

    var body: some View {
        NavigationStack {
            ProviderList { choice = $0 }
                .navigationTitle("New client")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .navigationDestination(item: $choice) { choice in
                    ClientForm(type: choice.type, preset: choice.preset) { dismiss() }
                }
        }
        .task {
            if store.backendTypes.isEmpty { await store.reloadClients() }
        }
    }

    /// Providers the desktop app puts first.
    static let featured = ["drive", "onedrive", "dropbox", "b2", "pcloud", "box", "protondrive", "sftp", "smb", "ftp", "crypt"]

    /// Covered by the S3 and WebDAV service groups (including their "other
    /// compatible service" entries), so not listed again on their own.
    static let coveredByPresets: Set<String> = ["s3", "webdav"]

    static func isOAuth(_ type: BackendType) -> Bool {
        let names = Set(type.options.map(\.name))
        return names.contains("token") && names.contains("client_id")
    }

    /// Hand-picked fields for common providers (labels like the desktop
    /// wizard); everything else is generated from the engine's option list.
    static let curatedFields: [String: [String]] = [
        "s3": ["provider", "access_key_id", "secret_access_key", "region", "endpoint"],
        "b2": ["account", "key"],
        "sftp": ["host", "user", "port", "pass"],
        "webdav": ["url", "vendor", "user", "pass"],
        "crypt": ["remote", "password", "password2"],
        "smb": ["host", "user", "pass", "port", "domain"],
        "ftp": ["host", "user", "pass", "port", "tls", "explicit_tls"],
        "protondrive": ["username", "password", "2fa"],
    ]
}

private struct ProviderList: View {
    @Environment(AppStore.self) private var store
    let onSelect: (ClientWizard.Choice) -> Void
    @State private var query = ""

    private var catalog: PresetCatalog { .shared }

    private var filtered: [BackendType] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let listed = store.backendTypes.filter { !ClientWizard.coveredByPresets.contains($0.id) }
        guard !q.isEmpty else { return listed }
        return listed.filter {
            Friendly.providerName($0.id, fallback: $0.description).lowercased().contains(q) || $0.name.lowercased().contains(q)
        }
    }

    var body: some View {
        List {
            Section {
                Text("Choose the kind of cloud you want to connect. SyncDeck creates the matching configuration in the background.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if store.backendTypes.isEmpty {
                ProgressView()
            }
            let featured = filtered.filter { ClientWizard.featured.contains($0.id) }
                .sorted { (ClientWizard.featured.firstIndex(of: $0.id) ?? 99) < (ClientWizard.featured.firstIndex(of: $1.id) ?? 99) }
            let others = filtered.filter { !ClientWizard.featured.contains($0.id) }
            if !featured.isEmpty {
                Section("Popular") { ForEach(featured) { row($0) } }
            }
            ForEach(catalog.groups) { group in
                let items = catalog.presets(in: group.id).filter { preset in
                    preset.matches(query) && store.backendType(preset.backend) != nil
                }
                if !items.isEmpty {
                    Section(group.label.text) {
                        ForEach(items) { presetRow($0) }
                    }
                }
            }
            if !others.isEmpty {
                Section("More services") { ForEach(others) { row($0) } }
            }
        }
        .searchable(text: $query, prompt: Text("Search clients"))
    }

    private func row(_ type: BackendType) -> some View {
        Button {
            onSelect(.init(type: type))
        } label: {
            HStack(spacing: 12) {
                ProviderIcon(type: type.id)
                Text(Friendly.providerName(type.id, fallback: type.description))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func presetRow(_ preset: Preset) -> some View {
        Button {
            if let type = store.backendType(preset.backend) { onSelect(.init(type: type, preset: preset)) }
        } label: {
            HStack(spacing: 12) {
                ProviderIcon(type: preset.icon ?? preset.backend)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.displayName)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(preset.displayTag)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct ClientForm: View {
    @Environment(AppStore.self) private var store
    let type: BackendType
    var preset: Preset?
    let onDone: () -> Void

    @State private var name = ""
    @State private var values: [String: String] = [:]
    @State private var showAdvanced = false
    @State private var phase: Phase = .editing
    @State private var testResult: TestResult?
    @State private var question: RemoteService.ConfigQuestion?
    @State private var createdName: String?

    enum Phase: Equatable { case editing, testing, creating, done, failed(String), invalid(String) }
    enum TestResult: Equatable { case ok, failed(String) }

    private var oauth: Bool { ClientWizard.isOAuth(type) }

    private var mainOptions: [BackendOption] {
        if let preset { return preset.options(in: type) }
        if let curated = ClientWizard.curatedFields[type.id] {
            return curated.compactMap { key in type.options.first { $0.name == key } }
        }
        // OAuth providers only need the sign-in; their app id/secret are advanced.
        if oauth { return [] }
        return type.options.filter { $0.required && !Self.hidden.contains($0.name) }
    }

    private var advancedOptions: [BackendOption] {
        let hidden = Set(mainOptions.map(\.name)).union((preset?.set ?? [:]).keys)
        var seen: Set<String> = []
        // One entry per option name, in the variant meant for this service.
        return type.options.compactMap { option -> BackendOption? in
            guard !hidden.contains(option.name), !Self.hidden.contains(option.name), seen.insert(option.name).inserted else { return nil }
            return Presets.resolve(type.options, name: option.name, provider: preset?.provider)
        }
    }

    /// Managed by the OAuth flow itself.
    static let hidden: Set<String> = ["token", "auth_url", "token_url", "client_credentials", "config_is_local"]

    private var missingRequired: Bool {
        mainOptions.contains { $0.required && (values[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private var cleanName: String { RemoteService.sanitizeName(name) }

    var body: some View {
        Group {
            if let question, let createdName {
                ConfigQuestionForm(question: question, busy: phase == .creating) { answer in
                    Task { await respond(answer, to: question, name: createdName) }
                }
            } else {
                form
            }
        }
        .navigationTitle(providerName)
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(phase == .creating)
        .navigationBarBackButtonHidden(phase == .creating)
        .onDisappear {
            if oauth && phase == .creating { OAuthBroker.shared.cancel() }
        }
        .onAppear {
            if name.isEmpty { name = suggestedName() }
            if values.isEmpty, let prefill = preset?.prefill { values = prefill }
        }
    }

    private var providerName: String { preset?.displayName ?? Friendly.providerName(type.id, fallback: type.description) }

    private var form: some View {
        Form {
            Section {
                TextField("e.g. Work Drive", text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Name")
            } footer: {
                if !cleanName.isEmpty && cleanName != name {
                    Text("Saved as \(cleanName)")
                }
            }

            if !mainOptions.isEmpty {
                Section {
                    ForEach(mainOptions) { option in field(option) }
                } footer: {
                    Text("Credentials are stored only in the local engine config on this iPhone and are never sent anywhere else.")
                }
            }

            Section {
                if oauth {
                    Button {
                        Task { await create() }
                    } label: {
                        HStack {
                            Spacer()
                            if phase == .creating { ProgressView().padding(.trailing, 6) }
                            Text(phase == .creating ? String(localized: "Waiting for sign-in…") : String(localized: "Sign in with \(providerName)"))
                                .bold()
                            Spacer()
                        }
                    }
                    .disabled(phase == .creating || cleanName.isEmpty)
                    if phase == .creating {
                        Button("Cancel", role: .cancel) { OAuthBroker.shared.cancel() }
                    }
                } else {
                    Button {
                        Task { await create() }
                    } label: {
                        HStack {
                            Spacer()
                            if phase == .creating || phase == .testing { ProgressView().padding(.trailing, 6) }
                            Text(phase == .creating || phase == .testing ? String(localized: "Connecting…") : String(localized: "Connect"))
                                .bold()
                            Spacer()
                        }
                    }
                    .disabled(phase == .creating || phase == .testing || cleanName.isEmpty || missingRequired)
                }
                if case .failed(let message) = phase {
                    ErrorDetail(raw: message)
                }
                if case .invalid(let message) = phase {
                    Text(message).font(.footnote).foregroundStyle(.red)
                }
                if case .failed(let message) = testResult {
                    ErrorDetail(raw: message)
                }
                if phase == .done {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            } footer: {
                if oauth {
                    Text("You sign in on \(providerName)'s own page. SyncDeck never sees your password; it keeps only an access key on this iPhone.")
                }
            }

            if !advancedOptions.isEmpty {
                Section {
                    DisclosureGroup("Advanced options", isExpanded: $showAdvanced) {
                        ForEach(advancedOptions) { option in field(option) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func field(_ option: BackendOption) -> some View {
        let binding = Binding(
            get: { values[option.name] ?? "" },
            set: { values[option.name] = $0 }
        )
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(Friendly.fieldLabel(option.name) ?? option.name).font(.caption).foregroundStyle(.secondary)
                if !option.required { Text("optional").font(.caption2).foregroundStyle(.tertiary) }
                Spacer()
                if !option.examples.isEmpty {
                    Menu {
                        ForEach(option.examples, id: \.value) { example in
                            Button {
                                values[option.name] = example.value
                            } label: {
                                Text(example.help.isEmpty ? example.value : "\(example.value) · \(example.help.components(separatedBy: .newlines).first ?? "")")
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet").font(.caption)
                    }
                }
            }
            if type.id == "crypt" && option.name == "remote" && !store.clients.isEmpty {
                Picker("Client", selection: binding) {
                    Text("Choose…").tag("")
                    ForEach(store.clients) { client in
                        Text("\(client.name):").tag("\(client.name):")
                    }
                    if !(values[option.name] ?? "").isEmpty, !store.clients.contains(where: { "\($0.name):" == values[option.name] }) {
                        Text(values[option.name] ?? "").tag(values[option.name] ?? "")
                    }
                }
                TextField("archive:secret (existing remote:path)", text: binding)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else if option.type == "bool" {
                Toggle(option.shortHelp, isOn: Binding(
                    get: { (values[option.name] ?? option.defaultValue) == "true" },
                    set: { values[option.name] = $0 ? "true" : "false" }
                ))
                .font(.footnote)
            } else if option.secret {
                SecureField(preset?.hints?[option.name] ?? Friendly.fieldLabel(option.name) ?? option.shortHelp, text: binding)
            } else {
                TextField(preset?.hints?[option.name] ?? (option.defaultValue.isEmpty ? (Friendly.fieldLabel(option.name) ?? option.shortHelp) : option.defaultValue), text: binding)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(option.type == "int" || option.name == "port" ? .numbersAndPunctuation : .default)
            }
            if Friendly.fieldLabel(option.name) == nil, !option.shortHelp.isEmpty, option.type != "bool" {
                Text(option.shortHelp).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func suggestedName() -> String {
        let base = RemoteService.sanitizeName(preset?.displayName ?? Friendly.providerName(type.id, fallback: type.name))
        var candidate = base
        var n = 2
        while store.clients.contains(where: { $0.name == candidate }) {
            candidate = "\(base)\(n)"
            n += 1
        }
        return candidate
    }

    /// What the person entered plus the service's fixed settings.
    private var parameters: [String: String] {
        values.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
            .merging(preset?.set ?? [:]) { _, fixed in fixed }
    }

    private func test() async {
        phase = .testing
        testResult = nil
        defer { phase = .editing }
        var fields: [(String, String)] = []
        for (key, value) in parameters.sorted(by: { $0.key < $1.key }) {
            let secret = type.options.first { $0.name == key }?.secret ?? false
            let isPassword = secret && ["pass", "password", "password2", "key_file_pass"].contains(key)
            fields.append((key, isPassword ? ((try? await RcloneEngine.shared.obscure(value)) ?? value) : value))
        }
        let target = RcloneArgs.connectionString(type: type.id, fields: fields)
        if let failure = await RemoteService.test(target) {
            testResult = .failed(failure)
        } else {
            testResult = .ok
        }
    }

    private func create() async {
        let target = cleanName
        guard phase != .creating, phase != .testing, !target.isEmpty else { return }
        if store.clients.contains(where: { $0.name == target }) {
            phase = .invalid(String(localized: "A client named \(target) already exists."))
            return
        }
        // Check the details first so a typo never leaves a broken client.
        if !oauth {
            await test()
            if case .failed = testResult { return }
        }
        guard !oauth || OAuthBroker.shared.begin() else {
            phase = .failed("AUTH_BUSY")
            return
        }
        phase = .creating
        defer { if oauth { OAuthBroker.shared.end() } }
        do {
            createdName = target
            question = try await RemoteService.create(name: target, type: type.id, parameters: parameters)
            if question == nil { await finish() } else { phase = .editing; await store.reloadClients() }
        } catch {
            // A successful sign-in can be followed by failed drive discovery.
            // Retain that token so setup can resume without signing in twice.
            if oauth, !(await RemoteService.configSection(target))["token", default: ""].isEmpty {
                await store.reloadClients()
            } else {
                try? await RemoteService.delete(target)
            }
            createdName = nil
            phase = .failed((oauth ? OAuthBroker.shared.failure : nil) ?? error.localizedDescription)
        }
    }

    private func respond(_ answer: String, to current: RemoteService.ConfigQuestion, name: String) async {
        guard !oauth || OAuthBroker.shared.begin() else {
            phase = .failed("AUTH_BUSY")
            return
        }
        phase = .creating
        defer { if oauth { OAuthBroker.shared.end() } }
        do {
            question = try await RemoteService.reply(name: name, question: current, result: answer)
            if question == nil { await finish() } else { phase = .editing; await store.reloadClients() }
        } catch {
            question = nil
            phase = .failed((oauth ? OAuthBroker.shared.failure : nil) ?? RcloneArgs.firstMeaningfulLine(error.localizedDescription))
        }
    }

    private func finish() async {
        phase = .done
        await store.reloadClients()
        await store.refreshAdvisories()
        try? await Task.sleep(for: .milliseconds(600))
        onDone()
    }
}
