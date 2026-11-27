import SwiftUI

struct SettingsView: View {

    @EnvironmentObject private var store: FlightStore
    @State private var showProfileEditor = false
    @State private var showTemplateManager = false

    @State private var urlInput: String = ""
    @State private var anonKeyInput: String = ""
    @State private var showKey = false
    @State private var savedBadge = false
    @State private var testResult: TestResult? = nil
    @State private var isTesting = false

    private enum TestResult {
        case success(Int)
        case failure(String)
    }

    var body: some View {
        Form {

            // MARK: Pilot
            Section("Pilot") {
                LabeledContent("Name") {
                    Text(store.pilotProfile.name.isEmpty ? "—" : store.pilotProfile.name)
                        .foregroundStyle(store.pilotProfile.name.isEmpty ? .secondary : .primary)
                }
                LabeledContent("Licence") {
                    Text(store.pilotProfile.summary).foregroundStyle(.secondary)
                }
                if !store.pilotProfile.ratings.isEmpty {
                    LabeledContent("Ratings") {
                        Text(store.pilotProfile.ratings.map(\.name).filter { !$0.isEmpty }.joined(separator: ", "))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if let m = store.pilotProfile.medicalValidUntil {
                    LabeledContent("Medical") { ExpiryBadge(date: m) }
                }
                Button {
                    showProfileEditor = true
                } label: {
                    Label("Edit pilot & licences…", systemImage: "person.text.rectangle")
                }
            }

            // MARK: Flight Templates
            Section {
                Picker("Default for new flights", selection: Binding(
                    get: { store.defaultTemplateID },
                    set: { store.setDefaultTemplate($0) }
                )) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.templates) { t in
                        Text(t.name.isEmpty ? t.menuLabel : t.name).tag(UUID?.some(t.id))
                    }
                }
                Button {
                    showTemplateManager = true
                } label: {
                    Label("Manage templates…", systemImage: "square.on.square")
                }
            } header: {
                Text("Flight Templates")
            } footer: {
                Text("The default template's category and crew role are pre-filled automatically on every new flight.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            // MARK: Synchronization
            Section {
                Picker("Backend", selection: backendBinding) {
                    ForEach(SyncBackend.allCases) { backend in
                        Label(backend.label, systemImage: backend.symbol).tag(backend)
                    }
                }
            } header: {
                Text("Synchronization")
            } footer: {
                Text(backendFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // MARK: iCloud
            if store.syncBackend == .iCloud {
                Section("iCloud") {
                    Button {
                        Task { await store.syncNow() }
                    } label: {
                        Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(store.isLoading || store.isSyncing)

                    if let last = store.lastSyncDate {
                        HStack {
                            Text("Last sync")
                            Spacer()
                            Text(last.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if store.pendingCount > 0 {
                        HStack {
                            Text("Pending changes")
                            Spacer()
                            Text("\(store.pendingCount)").foregroundStyle(.secondary)
                        }
                    }
                    if let err = store.errorMessage {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                    }
                }
            }

            // MARK: Supabase
            if store.syncBackend == .supabase {
            Section {
                FieldRow(label: "Project URL", placeholder: "https://xxxx.supabase.co", text: $urlInput)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Anon Key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        if showKey {
                            TextField("eyJhbGciOi...", text: $anonKeyInput)
                                .font(.system(.body, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                        } else {
                            SecureField("eyJhbGciOi...", text: $anonKeyInput)
                                .textFieldStyle(.roundedBorder)
                        }
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)

                HStack(spacing: 10) {
                    Button("Save credentials") {
                        saveCredentials()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(urlInput.isEmpty || anonKeyInput.isEmpty)

                    Button("Test connection") {
                        Task { await testConnection() }
                    }
                    .disabled(!hasCredentials)

                    Button("Clear", role: .destructive) {
                        clearCredentials()
                    }

                    if isTesting {
                        ProgressView().controlSize(.small)
                    }

                    Spacer()

                    if savedBadge {
                        Label("Saved", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                    }

                    if let result = testResult {
                        switch result {
                        case .success(let count):
                            Label("\(count) flights found", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green).font(.caption)
                        case .failure(let msg):
                            Label(msg, systemImage: "xmark.circle.fill")
                                .foregroundStyle(.red).font(.caption)
                        }
                    }
                }
                .padding(.top, 4)

            } header: {
                Text("Supabase")
            } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Get URL and Anon Key from supabase.com → Project Settings → API")
                    if !storedURL.isEmpty {
                        Label("Connected: \(storedURL)", systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            } // end Supabase

            // MARK: Info
            Section("Info") {
                HStack {
                    Text("Version")
                    Spacer()
                    Text(appVersion).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Flights loaded")
                    Spacer()
                    Text("\(store.flights.count)").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .frame(minWidth: 500)
        .onAppear { loadCredentials() }
        .sheet(isPresented: $showProfileEditor) {
            PilotProfileView(profile: store.pilotProfile)
        }
        .sheet(isPresented: $showTemplateManager) {
            TemplateManagerView(templates: store.templates)
        }
    }

    // MARK: - Helpers

    private var backendBinding: Binding<SyncBackend> {
        Binding(
            get: { store.syncBackend },
            set: { store.reconfigureBackend($0) }
        )
    }

    private var backendFooter: String {
        switch store.syncBackend {
        case .none:
            return "Data stays on this Mac only. No cloud sync."
        case .iCloud:
            return "Syncs flights and aircraft to your private iCloud database. No setup required — just be signed in to iCloud on this Mac."
        case .supabase:
            return "Sync via your own Supabase project, configured below."
        }
    }

    private var storedURL: String {
        UserDefaults.standard.string(forKey: "supabaseURL") ?? ""
    }

    private var hasCredentials: Bool {
        !storedURL.isEmpty && Keychain.load(for: Keychain.supabaseAnonKey) != nil
    }

    private func loadCredentials() {
        urlInput     = storedURL
        anonKeyInput = Keychain.load(for: Keychain.supabaseAnonKey) ?? ""
    }

    private func saveCredentials() {
        let url = urlInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let key = anonKeyInput.trimmingCharacters(in: .whitespaces)

        UserDefaults.standard.set(url, forKey: "supabaseURL")
        UserDefaults.standard.synchronize()
        Keychain.save(key, for: Keychain.supabaseAnonKey)

        urlInput   = url
        testResult = nil
        withAnimation { savedBadge = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation { savedBadge = false }
        }
    }

    private func clearCredentials() {
        UserDefaults.standard.removeObject(forKey: "supabaseURL")
        UserDefaults.standard.synchronize()
        Keychain.delete(for: Keychain.supabaseAnonKey)
        urlInput     = ""
        anonKeyInput = ""
        testResult   = nil
    }

    private func testConnection() async {
        isTesting  = true
        testResult = nil
        defer { isTesting = false }
        do {
            let flights = try await SupabaseProvider().fetchFlights()
            testResult = .success(flights.count)
        } catch {
            testResult = .failure(error.localizedDescription)
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }
}

// MARK: - FieldRow

private struct FieldRow: View {
    let label: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
        }
        .padding(.vertical, 2)
    }
}
