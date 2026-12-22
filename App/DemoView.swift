import SwiftUI

struct DemoView: View {
    @State private var space: DemoSpace?
    @State private var engine: SyncEngine?
    @State private var preview: Preview?
    @State private var notes: [(name: String, text: String)] = []
    @State private var message: String?
    @State private var working = false

    var body: some View {
        Form {
            Section {
                Label("Demo", systemImage: "testtube.2").font(.headline).foregroundStyle(.orange)
                Text("Sample notes and sample health values. Your real folder, Apple Health and your Mac are not used. Nothing leaves this iPhone.")
            }
            if let engine {
                Section {
                    Button("Preview changes") { run { preview = try await engine.preview() } }.disabled(working)
                }
                if let preview { changes(preview, engine) }
            } else {
                Section { Button("Create sample notes") { create() } }
            }
            if let message { Section { Text(message) } }
            if !notes.isEmpty {
                Section("Sample notes") {
                    ForEach(notes, id: \.name) { note in
                        DisclosureGroup(note.name) { Text(note.text).font(.system(.footnote, design: .monospaced)) }
                    }
                }
            }
            Section { Button("Reset demo", role: .destructive) { reset() } } footer: {
                Text("Removes the sample notes and the demo state from this iPhone.")
            }
        }
        .navigationTitle("Demo")
    }

    @ViewBuilder private func changes(_ preview: Preview, _ engine: SyncEngine) -> some View {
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
                Button("Apply \(preview.changeCount) changes") {
                    run {
                        let report = try await engine.apply(preview)
                        self.preview = nil
                        message = (["Days updated: \(report.applied)."] + report.problems).joined(separator: "\n")
                        notes = try space?.files() ?? []
                    }
                }.disabled(working)
            } else {
                Text("Nothing to apply.")
            }
        }
    }

    private func create() {
        do {
            let made = try DemoSpace.create()
            space = made
            engine = SyncEngine(demo: made)
            preview = nil
            message = nil
            notes = try made.files()
        } catch { message = error.localizedDescription }
    }

    private func reset() {
        do {
            try DemoSpace.reset()
            (space, engine, preview, notes) = (nil, nil, nil, [])
            message = "The demo was reset."
        } catch { message = error.localizedDescription }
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
