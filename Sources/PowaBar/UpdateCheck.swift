import AppKit
import SwiftUI

/// Asks GitHub once a day whether there is a newer PowaBar. It only tells; it never downloads or installs.
final class UpdateCheck: ObservableObject {
    struct Release: Equatable { let version: String; let page: URL }

    @Published private(set) var available: Release?
    @Published private(set) var status = ""
    private var timer: Timer?
    private static let latest = URL(string: "https://api.github.com/repos/massan71/PowaBar/releases/latest")!

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Installed with Homebrew, which does the updating.
    static var usesHomebrew: Bool {
        ["/opt/homebrew", "/usr/local"].contains { FileManager.default.fileExists(atPath: $0 + "/Caskroom/powabar") }
    }
    static let brewCommand = "brew upgrade --cask powabar"

    func start() {
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.checkIfDue() }
    }

    private func checkIfDue() {
        guard Prefs.updateCheck else { available = nil; return }
        let last = UserDefaults.standard.object(forKey: "updateCheckedAt") as? Date
        // The result isn't kept across launches, so look once after each launch too.
        guard status.isEmpty || last.map({ Date().timeIntervalSince($0) > 86_400 }) ?? true else { return }
        check()
    }

    func check(byHand: Bool = false) {
        status = "Checking…"
        var req = URLRequest(url: Self.latest, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        LocalTrustDelegate.session.dataTask(with: req) { [weak self] data, _, _ in
            let found = data.flatMap(Self.parse)
            DispatchQueue.main.async {
                guard let self else { return }
                UserDefaults.standard.set(Date(), forKey: "updateCheckedAt")
                guard let found else { self.status = "Couldn't reach GitHub."; return }
                let newer = Self.isNewer(found.version, than: Self.current)
                self.status = newer ? "PowaBar \(found.version) is available." : "PowaBar \(Self.current) is the latest version."
                let skipped = UserDefaults.standard.string(forKey: "updateSkipped") == found.version
                self.available = newer && (byHand || !skipped) ? found : nil
            }
        }.resume()
    }

    func skip() {
        UserDefaults.standard.set(available?.version, forKey: "updateSkipped")
        available = nil
    }

    static func parse(_ data: Data) -> Release? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = j["tag_name"] as? String,
              let page = (j["html_url"] as? String).flatMap(URL.init(string:)), page.scheme == "https", page.host == "github.com" else { return nil }
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, page: page)
    }

    static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }
}

/// At the bottom of the sidebar: the last deletion with an Undo button, or news of a newer PowaBar.
struct NoticeBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var updates: UpdateCheck

    var body: some View {
        if let step = state.undo.offer {
            bar("arrow.uturn.backward", step.label) {
                Button("Undo") { state.undoLast() }.help("⌘Z")
            }
        } else if let r = updates.available {
            bar("arrow.down.circle", "PowaBar \(r.version) is out") {
                if UpdateCheck.usesHomebrew {
                    Button("Copy Command") { state.copyClip(UpdateCheck.brewCommand) }.help("Paste in Terminal: \(UpdateCheck.brewCommand)")
                } else {
                    Button("See") { NSWorkspace.shared.open(r.page) }.help("Opens the release page")
                }
                Button { updates.skip() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .help("Don't show this version again")
            }
        }
    }

    private func bar<B: View>(_ symbol: String, _ text: String, @ViewBuilder _ buttons: () -> B) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(text).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            buttons().buttonStyle(.plain).foregroundStyle(Color.accentColor).fontWeight(.medium)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))
        .padding(.horizontal, 10)
        .padding(.top, 4)
    }
}
