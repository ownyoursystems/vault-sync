import SwiftUI

enum PrivacyText {
    /// Raise this when the text below changes, so people agree again.
    static let version = 1

    /// Read from the PrivacyPolicyURL key of Info.plist. Empty or unset means no link.
    static var policyURL: URL? {
        let text = (Bundle.main.object(forInfoDictionaryKey: "PrivacyPolicyURL") as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !text.isEmpty, !text.hasPrefix("$("), let url = URL(string: text), url.scheme == "https" else { return nil }
        return url
    }

    static let items: [(title: String, body: String)] = [
        ("Read from Apple Health", "Only what you switch on. Weight, when weight sync or the Health summary is on. Steps, sleep, resting heart rate and heart rate variability, when the Health summary is on."),
        ("Written to Apple Health", "Weight only, and only when you switch on weight sync and a note holds a weight. You see every change before it is applied."),
        ("Calendar, Reminders and camera", "Events and reminders are read only when you switch them on, and are never changed. The camera only scans the pairing code of your Mac, and no picture is kept."),
        ("Where the values go", "Into the notes folder you pick, and nowhere else. Weight and a marked section of a note are the only parts of a note this app changes."),
        ("Mac link (optional)", "If you set it up, files of the chosen folder are copied only between this iPhone and your own paired Mac, over your local network, encrypted. It needs the companion tool on your Mac."),
        ("Developer, ads and third parties", "The developer receives nothing: no account, no analytics, no server. Nothing is used for advertising, tracking or shared with third parties."),
        ("Not medical", "This app is not a medical device and gives no medical advice."),
    ]
}

struct PrivacyContent: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(PrivacyText.items, id: \.title) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline)
                    Text(item.body)
                }
            }
            if let url = PrivacyText.policyURL { Link("Privacy policy", destination: url) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shown after the first start, before any Health request. Nothing syncs until the person agrees.
struct ConsentView: View {
    let agree: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Before you start").font(.title2.bold())
                PrivacyContent()
                Button("I agree", action: agree).buttonStyle(.borderedProminent)
                Divider()
                Text("You can look around without Health, a folder or a Mac.")
                NavigationLink("Try with sample notes") { DemoView() }
            }
            .padding()
        }
        .navigationTitle("Privacy")
    }
}

struct PrivacyView: View {
    var body: some View {
        ScrollView { PrivacyContent().padding() }.navigationTitle("Privacy")
    }
}
