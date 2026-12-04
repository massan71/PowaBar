import AppKit
import Security

/// Fetches a page's <title>, used to name links added by URL only.
enum PageTitle {
    static func fetch(_ url: URL) async -> String? {
        guard url.scheme == "http" || url.scheme == "https" else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) PowaBar", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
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

/// In-memory favicon cache. Icons are fetched from the site itself (no third-party icon service).
@MainActor
final class FaviconCache {
    static let shared = FaviconCache()
    private var images: [String: NSImage] = [:]
    private var failed: Set<String> = []
    private var tasks: [String: Task<NSImage?, Never>] = [:]

    func cached(_ host: String) -> NSImage? { images[host] }

    func load(_ host: String) async -> NSImage? {
        if let i = images[host] { return i }
        if failed.contains(host) || host.isEmpty { return nil }
        if let t = tasks[host] { return await t.value }
        let t = Task { () -> NSImage? in
            for path in ["https://\(host)/favicon.ico", "https://\(host)/apple-touch-icon.png", "https://\(host)/favicon.png"] {
                guard let u = URL(string: path),
                      let (d, r) = try? await URLSession.shared.data(from: u),
                      (r as? HTTPURLResponse)?.statusCode == 200,
                      let img = NSImage(data: d), img.isValid else { continue }
                return img
            }
            return nil
        }
        tasks[host] = t
        let img = await t.value
        tasks[host] = nil
        if let img { images[host] = img } else { failed.insert(host) }
        return img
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
