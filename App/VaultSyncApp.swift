import SwiftUI
import VaultSyncCore

@main
struct VaultSyncApp: App {
    var body: some Scene { WindowGroup { HomeView() } }
}

struct HomeView: View {
    @State private var settings: Settings?
    @State private var preview: Preview?
    @State private var message: String?
    @State private var choosingFolder = false
    @State private var working = false
    private let engine = SyncEngine()

    var body: some View {
        NavigationStack {
            Group {
                if let bound = Binding($settings) {
                    if bound.wrappedValue.hasAgreed { form(bound) } else { ConsentView { bound.wrappedValue.privacyVersion = PrivacyText.version } }
                } else { ContentUnavailableView("Settings cannot be read", systemImage: "lock", description: Text(message ?? "")) }
            }
            .navigationTitle("Vault Sync")
        }
        .task { load() }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            attempt { settings?.bookmark = try Vault.bookmark(for: result.get()) }
        }
        .onChange(of: settings) { _, new in
            preview = nil
            if let new { attempt { try engine.save(new) } }
        }
    }

    private func form(_ settings: Binding<Settings>) -> some View {
        Form {
            Section {
                Button(settings.wrappedValue.bookmark == nil ? "Choose daily notes folder" : "Change daily notes folder") { choosingFolder = true }
            } footer: {
                Text("Notes must be named like 2030-05-10.md. Nothing leaves this iPhone, except to your own Mac if you link it.")
            }
            Section {
                NavigationLink("Sync vaults with your Mac (optional)") { LinkView() }
                NavigationLink("Try with sample notes") { DemoView() }
                NavigationLink("Privacy") { PrivacyView() }
            }
            Section("Copy to the note") {
                Toggle("Health summary", isOn: settings.healthToNote)
                Toggle("Calendar", isOn: settings.calendar)
                if settings.wrappedValue.calendar { Toggle("Show event titles", isOn: settings.showEventTitles) }
                Toggle("Reminders", isOn: settings.reminders)
            }
            Section {
                Toggle("Sync weight both ways", isOn: settings.weight)
                if settings.wrappedValue.weight {
                    LabeledContent("Property") {
                        TextField("weight", text: settings.weightKey).multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Picker("Unit", selection: settings.unit) { ForEach(WeightUnit.allCases, id: \.self) { Text($0.rawValue) } }
                }
            } header: { Text("Weight") } footer: {
                Text("If reading weight is not allowed, Health looks empty here. Allow both reading and writing.")
            }
            Section {
                Picker("Days", selection: settings.days) { ForEach([1, 7, 30, 90], id: \.self) { Text("Last \($0)") } }
                Button("Preview changes") { run { try await makePreview() } }.disabled(working || !canPreview(settings.wrappedValue))
            }
            if let preview { changes(preview) }
            if let message { Section { Text(message) } }
            Section {
                Toggle("Allow the Shortcuts action", isOn: settings.automatic)
            } footer: {
                Text("In Shortcuts, create an automation: when Obsidian is closed, run Sync Daily Notes. It applies clear changes only.")
            }
        }
    }

    @ViewBuilder private func changes(_ preview: Preview) -> some View {
        Section("Preview") {
            ForEach(preview.notices, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
            ForEach(preview.days) { day in
                VStack(alignment: .leading, spacing: 6) {
                    Text(day.id).font(.headline)
                    ForEach(day.changes, id: \.self) { Text($0) }
                    ForEach(day.notices, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
                }
            }
            if preview.days.contains(where: \.hasWork) {
                Button("Apply \(preview.changeCount) changes") { run { try await apply(preview) } }.disabled(working)
            } else {
                Text("Nothing to apply.")
            }
        }
    }

    private func canPreview(_ s: Settings) -> Bool {
        s.bookmark != nil && (s.healthToNote || s.calendar || s.reminders || s.weight) && s.weightKey.range(of: #"^[A-Za-z][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil
    }

    private func load() { attempt { settings = try engine.load().settings } }

    private func makePreview() async throws {
        guard let settings else { return }
        try await engine.requestAccess(settings)
        preview = try await engine.preview()
    }

    private func apply(_ current: Preview) async throws {
        let report = try await engine.apply(current)
        settings = try engine.load().settings
        preview = nil
        message = (["Days updated: \(report.applied)."] + report.problems).joined(separator: "\n")
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { message = error.localizedDescription }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        message = nil
        Task {
            do { try await work() } catch { message = error.localizedDescription }
            working = false
        }
    }
}
