import SwiftUI

/// Check only this fork. Installation always requires an explicit download.
@MainActor
final class IslandUpdates: ObservableObject {
    static let shared = IslandUpdates()
    static let preference = "checkIslandReleases"
    static let releases = URL(string: "https://github.com/Ramez-Ibrahim/BoringNotch-Island/releases")!
    @Published private(set) var checking = false

    struct Release: Decodable {
        let tag_name: String
        func isNewer(than current: String) throws -> Bool {
            let version = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name
            guard version.wholeMatch(of: #/[0-9]+\.[0-9]+\.[0-9]+/#) != nil else {
                throw URLError(.cannotParseResponse)
            }
            return version.compare(current, options: .numeric) == .orderedDescending
        }
    }

    func check(automatic: Bool) async {
        guard !checking, !automatic || UserDefaults.standard.bool(forKey: Self.preference) else { return }
        checking = true
        defer { checking = false }
        let alert = NSAlert()
        do {
            let url = URL(string: "https://api.github.com/repos/Ramez-Ibrahim/BoringNotch-Island/releases/latest")!
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
            if try release.isNewer(than: current) {
                alert.messageText = "Boring Notch Island \(release.tag_name) is available"
            } else {
                guard !automatic else { return }
                alert.messageText = "Boring Notch Island is up to date"
            }
        } catch {
            guard !automatic else { return }
            alert.messageText = "Couldn’t check for updates"
            alert.informativeText = "Check your connection or view the available releases on GitHub."
        }
        alert.addButton(withTitle: "View Releases")
        alert.addButton(withTitle: "Close")
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Self.releases) }
    }
}

struct CheckForUpdatesView: View {
    @ObservedObject private var updates = IslandUpdates.shared
    var body: some View {
        Button("Check for Updates…") { Task { await updates.check(automatic: false) } }
            .disabled(updates.checking)
    }
}

struct UpdaterSettingsView: View {
    @AppStorage(IslandUpdates.preference) private var automatic = false
    var body: some View {
        Section("Software updates") {
            Toggle("Check GitHub for Island updates at launch", isOn: $automatic)
            Link("View Island releases", destination: IslandUpdates.releases)
        }
    }
}
