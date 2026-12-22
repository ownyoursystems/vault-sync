import SwiftUI
import VaultLink
import VisionKit

struct LinkView: View {
    @State private var paired = PairingStore.load() != nil
    @State private var linked: [LinkedVault] = []
    @State private var offered: [String] = []
    @State private var code = ""
    @State private var scanning = false
    @State private var choosing: String?
    @State private var confirming: (vault: LinkedVault, count: Int)?
    @State private var message: String?
    @State private var working = false
    @State private var progress: (done: Int, total: Int)?
    private let engine = LinkEngine()

    var body: some View {
        Form {
            Section { Text("Optional. This needs the free companion tool vault-link, running on your own Mac. If you do not use it, leave this screen. The rest of the app works without it.") }
            if paired { vaultSections } else { pairingSection }
            if working { Section {
                if let progress { ProgressView("\(progress.done) of \(progress.total) files", value: Double(progress.done), total: Double(progress.total)) } else { ProgressView("Working") }
            } footer: { Text("Keep this app open. After an interruption, sync again to continue.") } }
            if let message { Section { Text(message) } }
        }
        .navigationTitle("Your Mac")
        .disabled(working)
        .task { reload() }
        .sheet(isPresented: $scanning) { CodeScanner { text in scanning = false; pair(text) } }
        .fileImporter(isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }), allowedContentTypes: [.folder]) { [choosing] result in
            guard let name = choosing else { return }
            run { try await engine.link(name, to: result.get()); reload() }
        }
        .alert("Move files to the trash folder?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { item in
            Button("Move \(item.count) files", role: .destructive) { sync(item.vault, allowRemovals: true) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("\(item.count) files were removed on one device. They stay in the hidden trash folder for 30 days.")
        }
    }

    private var pairingSection: some View {
        Section {
            if DataScannerViewController.isSupported { Button("Scan the code") { scanning = true } }
            SecureField("Or paste the code", text: $code)
            Button("Pair") { pair(code) }.disabled(code.isEmpty)
        } footer: {
            Text("On your Mac, run: vault-link pair my-phone. The connection is encrypted and goes straight to your Mac.")
        }
    }

    @ViewBuilder private var vaultSections: some View {
        ForEach(linked) { vault in
            Section(vault.name) {
                Button("Sync now") { sync(vault) }
                Button("Forget this link", role: .destructive) { attempt { try engine.unlink(vault); reload() } }
            }
        }
        Section {
            Button("Show vaults on the Mac") { run { offered = try await engine.available() } }
            ForEach(offered.filter { name in !linked.contains { $0.name == name } }, id: \.self) { name in
                Button("Choose a folder for \(name)") { choosing = name }
            }
            Button("Remove this pairing", role: .destructive) { PairingStore.delete(); paired = false; offered = [] }
        } footer: {
            Text("For Obsidian, first create a vault on this iPhone without iCloud, then choose its folder. Settings and plugins are not synced.")
        }
    }

    private func pair(_ text: String) {
        attempt {
            try PairingStore.save(PairingCode(text: text))
            code = ""
            paired = true
        }
    }

    private func sync(_ vault: LinkedVault, allowRemovals: Bool = false) {
        run {
            do {
                let r = try await engine.sync(vault, allowRemovals: allowRemovals) { done, total in
                    Task { @MainActor in if working { progress = (done, total) } }
                }
                message = (["Sent: \(r.sent). Received: \(r.fetched). Moved to trash: \(r.trashed). Conflict copies: \(r.conflicts)."]
                    + (r.skipped.isEmpty ? [] : ["Skipped (too large, unsupported name, or differs only by case): " + r.skipped.joined(separator: ", ")]) + r.problems).joined(separator: "\n")
            } catch LinkError.needsConfirmation(let count) { confirming = (vault, count) }
            reload()
        }
    }

    private func reload() { attempt { linked = try engine.vaults() } }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { message = error.localizedDescription }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        message = nil
        progress = nil
        Task {
            do { try await work() } catch { message = error.localizedDescription }
            working = false
        }
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) { try? scanner.startScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var found: ((String) -> Void)?
        init(_ found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                guard let text = code.payloadStringValue, text.hasPrefix("vaultlink") else { continue }
                scanner.stopScanning()
                found?(text)
                found = nil
            }
        }
    }
}
