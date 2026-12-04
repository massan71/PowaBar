import Foundation
import Combine

/// Live state for the pinned tiles: whether each pinned service answers (checked every minute) and
/// the unread count its open tab shows in the title, e.g. "Inbox (3)".
final class PinStatus: ObservableObject {
    enum Health: Equatable { case unknown, up, down }

    @Published private(set) var health: [UUID: Health] = [:]

    private let store: Store
    private var timer: Timer?
    private var subs: Set<AnyCancellable> = []
    private var checking: Set<UUID> = []

    init(store: Store) { self.store = store }

    func start() {
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.checkAll() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // New or edited pins are checked right away.
        store.$library.map(\.pinned).removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.checkAll() }
        }.store(in: &subs)
    }

    func checkAll() {
        let pins = store.library.pinned
        let ids = Set(pins.map(\.id))
        health = health.filter { ids.contains($0.key) }
        for p in pins { check(p) }
    }

    /// Any HTTP answer counts as up (a login page, 401, 403, 404 are all the service talking),
    /// except 502–504 which a reverse proxy returns when the service behind it is down.
    private func check(_ node: Node) {
        guard !checking.contains(node.id), let s = node.url, let url = URL(string: s),
              url.scheme == "http" || url.scheme == "https" else { return }
        checking.insert(node.id)
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "HEAD"
        LocalTrustDelegate.session.dataTask(with: req) { [weak self] _, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let up = error == nil && code > 0 && !(502...504).contains(code)
            DispatchQueue.main.async {
                guard let self else { return }
                self.checking.remove(node.id)
                let h: Health = up ? .up : .down
                if self.health[node.id] != h { self.health[node.id] = h }
            }
        }.resume()
    }

    /// Unread count from a tab title, in the two forms sites use: "(3) Home / X" at the start, or
    /// "Inbox (1,234) - name - Gmail" before a separator. Four digits in a row ("Report (2024)") are a year, not a count.
    static func badge(fromTitle title: String) -> Int? {
        for pattern in [#"^\((\d{1,3}(,\d{3})*)\+?\)\s"#, #"\((\d{1,3}(,\d{3})*)\+?\)\s+[-–—|·]"#] {
            guard let r = title.range(of: pattern, options: .regularExpression) else { continue }
            if let n = Int(title[r].filter(\.isNumber)), n > 0 { return n }
        }
        return nil
    }
}
