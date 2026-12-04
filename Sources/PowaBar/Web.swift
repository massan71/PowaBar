import AppKit
import Security

/// Fetches a page's <title>, used to name links added by URL only.
enum PageTitle {
    static func fetch(_ url: URL) async -> String? {
        guard url.scheme == "http" || url.scheme == "https" else { return nil }
        guard let (data, _) = try? await LocalTrustDelegate.session.data(from: url) else { return nil }
        let html = String(decoding: data.prefix(400_000), as: UTF8.self)
        guard let r = html.range(of: "<title[^>]*>[\\s\\S]*?</title>", options: [.regularExpression, .caseInsensitive]) else { return nil }
        var s = String(html[r])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&#x27;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : String(s.prefix(200))
    }
}

/// URLSession for fetching titles and icons of the user's own pages. Servers on the local network
/// (home lab, NAS, router, Home Assistant, Proxmox…) usually have self-signed certificates, so for
/// private addresses only those are accepted; public sites get normal certificate checks.
final class LocalTrustDelegate: NSObject, URLSessionDelegate {
    static let session = URLSession(configuration: {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) PowaBar"]
        return c
    }(), delegate: LocalTrustDelegate(), delegateQueue: nil)

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, Self.isPrivate(space.host),
           let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /// 10/8, 172.16/12, 192.168/16, 127/8, 169.254/16, IPv6 local, .local / .lan / .home.arpa / single-label names.
    static func isPrivate(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || !h.contains(".") && !h.contains(":") { return true }
        for suffix in [".local", ".lan", ".home.arpa", ".internal", ".localhost"] where h.hasSuffix(suffix) { return true }
        if h.contains(":") { return h == "::1" || h.hasPrefix("fe80") || h.hasPrefix("fc") || h.hasPrefix("fd") }
        let o = h.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return false }
        return o[0] == 10 || o[0] == 127 || (o[0] == 172 && (16...31).contains(o[1]))
            || (o[0] == 192 && o[1] == 168) || (o[0] == 169 && o[1] == 254)
    }
}

/// Favicons, fetched from the site itself (no third-party icon service). Keyed by origin
/// (scheme, host and port), so services on different ports of one machine get their own icon.
/// Reads the page's <link rel="icon"> tags first, then tries the usual paths; kept in memory and
/// in ~/Library/Caches/PowaBar/Favicons.
@MainActor
final class FaviconCache {
    static let shared = FaviconCache()
    private var images: [String: NSImage] = [:]
    private var failed: Set<String> = []
    private var tasks: [String: Task<NSImage?, Never>] = [:]

    private static let diskDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("PowaBar/Favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// "https://host:port" for web pages, "" otherwise.
    nonisolated static func key(_ url: String?) -> String {
        guard let s = url, let c = URLComponents(string: s), let scheme = c.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = c.host, !host.isEmpty else { return "" }
        return "\(scheme)://\(host.lowercased())" + (c.port.map { ":\($0)" } ?? "")
    }

    private static func diskURL(_ key: String) -> URL {
        let name = key.replacingOccurrences(of: "[^A-Za-z0-9.-]", with: "_", options: .regularExpression)
        return diskDir.appendingPathComponent(name + ".png")
    }

    func cached(_ key: String) -> NSImage? {
        if let i = images[key] { return i }
        guard !key.isEmpty, let i = NSImage(contentsOf: Self.diskURL(key)), i.isValid else { return nil }
        images[key] = i
        return i
    }

    func load(_ key: String) async -> NSImage? {
        if let i = cached(key) { return i }
        if failed.contains(key) || key.isEmpty { return nil }
        if let t = tasks[key] { return await t.value }
        let t = Task { await Self.fetch(origin: key) }
        tasks[key] = t
        let img = await t.value
        tasks[key] = nil
        if let img {
            images[key] = img
            if let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: Self.diskURL(key))
            }
        } else {
            failed.insert(key)
        }
        return img
    }

    nonisolated private static func fetch(origin: String) async -> NSImage? {
        guard let base = URL(string: origin + "/") else { return nil }
        var candidates = await linkedIcons(base)
        for path in ["/favicon.ico", "/apple-touch-icon.png", "/favicon.png"] {
            if let u = URL(string: path, relativeTo: base)?.absoluteURL, !candidates.contains(u) { candidates.append(u) }
        }
        for u in candidates {
            guard let (d, r) = try? await LocalTrustDelegate.session.data(from: u),
                  (r as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: d), img.isValid, img.size.width >= 8 else { continue }
            return img
        }
        return nil
    }

    /// Icons declared by the home page, best first: apple-touch-icon, then the largest "icon".
    nonisolated private static func linkedIcons(_ page: URL) async -> [URL] {
        guard let (data, response) = try? await LocalTrustDelegate.session.data(from: page) else { return [] }
        let finalURL = response.url ?? page
        let html = String(decoding: data.prefix(300_000), as: UTF8.self)
        var found: [(score: Int, url: URL)] = []
        let tags = html.matches(of: try! Regex("<link\\b[^>]*>").ignoresCase())
        for m in tags {
            let tag = String(html[m.range])
            func attr(_ name: String) -> String? {
                guard let r = tag.firstMatch(of: try! Regex("\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']").ignoresCase()) else { return nil }
                return r.output[1].substring.map(String.init)
            }
            guard let rel = attr("rel")?.lowercased(), rel.contains("icon"), !rel.contains("mask"),
                  let href = attr("href"), !href.lowercased().hasSuffix(".svg"),
                  let u = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: finalURL)?.absoluteURL else { continue }
            let size = attr("sizes").flatMap { $0.split(separator: "x").first.flatMap { Int($0) } } ?? 0
            let score = (rel.contains("apple-touch") ? 1000 : 0) + min(size, 512)
            found.append((score, u))
        }
        return found.sorted { $0.score > $1.score }.map(\.url)
    }
}

enum Keychain {
    static let service = "PowaBar"

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ account: String, _ value: String?) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Minimal streaming client for the Claude Messages API (raw HTTP: there is no official Swift SDK).
enum ClaudeClient {
    struct APIError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let keyAccount = "anthropic-api-key"

    static var apiKey: String? {
        if let k = Keychain.get(keyAccount), !k.isEmpty { return k }
        if let k = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !k.isEmpty { return k }
        return nil
    }

    /// Models that accept the server-side refusal fallback (`fallbacks: "default"`).
    private static let fallbackModels: Set<String> = [
        "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5", "claude-fable-5-1", "claude-fable-5-2",
    ]

    static func stream(question: String, context: String?, onText: @escaping @MainActor (String) -> Void) async throws {
        guard let key = apiKey else {
            throw APIError(message: "No API key yet. Add your Anthropic API key in Settings › AI (or set ANTHROPIC_API_KEY).")
        }
        let model = Prefs.aiModel
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")

        var system = """
        You are the assistant built into PowaBar, a macOS sidebar for saved links and browser tabs. \
        Answer directly and concisely, in the language the user writes in. Use only inline Markdown (bold, italics, code, links).
        """
        if let context, !context.isEmpty { system += "\n\nWhat the user is looking at right now:\n\(context)" }

        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "stream": true,
            "system": system,
            "messages": [["role": "user", "content": question]],
        ]
        if !model.contains("haiku-4") { body["output_config"] = ["effort": "low"] }   // quick chat answers
        if fallbackModels.contains(model) {
            req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var raw = ""
            for try await line in bytes.lines { raw += line }
            let msg = (try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String }
            throw APIError(message: msg.map { "Claude API (\(status)): \($0)" } ?? "Claude API returned HTTP \(status)")
        }

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
                  let type = obj["type"] as? String else { continue }
            switch type {
            case "content_block_delta":
                if let delta = obj["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let t = delta["text"] as? String {
                    await onText(t)
                }
            case "message_delta":
                if let delta = obj["delta"] as? [String: Any], delta["stop_reason"] as? String == "refusal" {
                    await onText("\n\n_Claude declined to answer this request._")
                }
            case "error":
                let msg = (obj["error"] as? [String: Any])?["message"] as? String ?? "Stream error"
                throw APIError(message: msg)
            default:
                break
            }
        }
    }
}
