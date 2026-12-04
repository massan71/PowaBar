import AppKit
import Combine
import CoreWLAN
import Network
import os

/// Switches to the space whose rules fit the situation: the network the Mac is on, the displays
/// connected, the day and time. It switches only when the situation changes, so picking a space by
/// hand sticks until you move to another network, plug in a display or a time window starts or ends.
final class ContextSpaces: ObservableObject {
    /// The network the Mac is on now (nil = offline or unknown).
    @Published private(set) var network: KnownNetwork?
    /// Names of the displays connected now.
    @Published private(set) var displays: [String] = []

    private let store: Store
    private let monitor = NWPathMonitor()
    private var timer: Timer?
    private var subs: Set<AnyCancellable> = []
    private var pendingNetwork: DispatchWorkItem?
    /// The space the rules picked last time (nil = none fit). A switch happens only when this changes.
    private var lastChoice: UUID?
    private var evaluated = false
    private static let log = Logger(subsystem: "io.github.massan71.powabar", category: "context")

    init(store: Store) { self.store = store }

    func start() {
        displays = Self.displayNames()
        monitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.refreshNetwork(after: 1.5) }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let now = Self.displayNames()
            if now != self.displays { self.displays = now; self.evaluate() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshNetwork(after: 3)
        }
        // Time windows start and end on the minute.
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.evaluate() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // Edited rules apply right away.
        store.$library.map { $0.spaces.map(\.rules) }.removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.lastChoice = nil; self?.evaluate() }
        }.store(in: &subs)
        refreshNetwork(after: 0)
    }

    func refreshNetwork(after delay: Double) {
        pendingNetwork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            DispatchQueue.global(qos: .utility).async {
                let n = Self.currentNetwork()
                DispatchQueue.main.async {
                    guard let self else { return }
                    if n?.id != self.network?.id || !self.evaluated {
                        Self.log.info("network \(n?.id ?? "none", privacy: .public) \(n?.name ?? "", privacy: .public)")
                    }
                    self.network = n
                    self.evaluate()
                }
            }
        }
        pendingNetwork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The space the rules pick now, if any: the most specific match; on a tie, the first in order.
    func bestSpace(at date: Date = Date()) -> Space? {
        var best: (Space, Int)?
        for sp in store.library.spaces {
            guard let r = sp.rules, !r.isEmpty, r.matches(network: network?.id, displays: displays, date: date) else { continue }
            if best == nil || r.specificity > best!.1 { best = (sp, r.specificity) }
        }
        return best?.0
    }

    func evaluate() {
        evaluated = true
        guard Prefs.contextSpaces else { return }
        let best = bestSpace()
        guard best?.id != lastChoice else { return }
        lastChoice = best?.id
        guard let best, store.currentSpaceID != best.id else { return }
        Self.log.info("switching to \(best.name, privacy: .public)")
        store.currentSpaceID = best.id
        Toast.show(best.name, symbol: best.symbol)
    }

    // MARK: Reading the situation

    static func displayNames() -> [String] {
        var seen = Set<String>()
        return NSScreen.screens.map(\.localizedName).filter { seen.insert($0).inserted }
    }

    /// The network is recognised by its router's hardware address, which needs no permission (unlike
    /// the Wi-Fi name, which macOS hides from apps without Location access) and also works on Ethernet.
    static func currentNetwork() -> KnownNetwork? {
        guard let route = run("/sbin/route", ["-n", "get", "default"]),
              let gateway = value(after: "gateway:", in: route) else { return nil }
        let iface = value(after: "interface:", in: route) ?? ""
        let id = routerMAC(gateway: gateway, iface: iface).map { "mac:" + $0 }
            ?? dhcpSignature(iface: iface, gateway: gateway)
        let ssid = CWWiFiClient.shared().interface(withName: iface)?.ssid()
        let name = ssid ?? (iface.hasPrefix("en") && CWWiFiClient.shared().interface(withName: iface) == nil ? "Ethernet" : "Network") + " (\(gateway))"
        return KnownNetwork(id: id, name: name)
    }

    /// The router's hardware address: from the ARP table when macOS shows it (it hides it from apps
    /// without Local Network access), else from the router's IPv6 announcement, whose link-local
    /// address usually embeds it (EUI-64). Same format either way, so a saved network keeps matching.
    static func routerMAC(gateway: String, iface: String) -> String? {
        func norm(_ parts: [String]) -> String { parts.map { $0.count == 1 ? "0" + $0 : $0 }.joined(separator: ":").lowercased() }
        if let arp = run("/usr/sbin/arp", ["-n", gateway]),
           let r = arp.range(of: #" at ([0-9a-fA-F]{1,2}(:[0-9a-fA-F]{1,2}){5}) "#, options: .regularExpression) {
            return norm(arp[r].dropFirst(4).trimmingCharacters(in: .whitespaces).split(separator: ":").map(String.init))
        }
        guard !iface.isEmpty, let summary = run("/usr/sbin/ipconfig", ["getsummary", iface]),
              let r = summary.range(of: #"RouterAdvertisement : from fe80::[0-9a-fA-F:]+"#, options: .regularExpression) else { return nil }
        let addr = summary[r].components(separatedBy: "fe80::").last ?? ""
        var groups = addr.split(separator: ":").map { String($0) }
        guard groups.count <= 4 else { return nil }
        groups = Array(repeating: "0", count: 4 - groups.count) + groups
        var bytes: [UInt8] = []
        for g in groups {
            guard let v = UInt16(g, radix: 16) else { return nil }
            bytes += [UInt8(v >> 8), UInt8(v & 0xff)]
        }
        guard bytes[3] == 0xff, bytes[4] == 0xfe else { return nil }   // not EUI-64 (a random address)
        let mac = [bytes[0] ^ 0x02, bytes[1], bytes[2], bytes[5], bytes[6], bytes[7]]
        return norm(mac.map { String($0, radix: 16) })
    }

    /// Fallback: what the network's DHCP server says about itself.
    private static func dhcpSignature(iface: String, gateway: String) -> String {
        var parts = [gateway]
        if !iface.isEmpty, let packet = run("/usr/sbin/ipconfig", ["getpacket", iface]) {
            for key in ["server_identifier (ip):", "subnet_mask (ip):", "domain_name (string):"] {
                parts.append(value(after: key, in: packet) ?? "")
            }
        }
        return "net:" + parts.joined(separator: "|")
    }

    private static func value(after key: String, in text: String) -> String? {
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(key) { return t.dropFirst(key.count).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    private static func run(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        return p.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil
    }
}
