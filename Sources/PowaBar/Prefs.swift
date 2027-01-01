import Foundation

enum Side: String { case left, right }

/// Settings live in UserDefaults; SwiftUI views use @AppStorage with the same keys and defaults.
enum Prefs {
    private static var d: UserDefaults { .standard }

    static var side: Side { Side(rawValue: d.string(forKey: "side") ?? "left") ?? .left }
    /// Whole points: a fractional width left the attached sidebar a hair past the screen edge.
    static var width: Double { ((d.object(forKey: "width") as? Double) ?? 300).rounded() }
    static var attachMode: Bool { d.object(forKey: "attachMode") as? Bool ?? true }
    static var attachBrowser: String { d.string(forKey: "attachBrowser") ?? "" }
    static var matchBrowserColor: Bool { d.object(forKey: "matchBrowserColor") as? Bool ?? true }
    /// Attached: stay beside the browser window when another app is in front.
    static var attachSticky: Bool { d.object(forKey: "attachSticky") as? Bool ?? true }
    static var attachMakeRoom: Bool { d.object(forKey: "attachMakeRoom") as? Bool ?? true }
    static var edgeTrigger: Bool { d.object(forKey: "edgeTrigger") as? Bool ?? true }
    static var edgeDelay: Double { d.object(forKey: "edgeDelay") as? Double ?? 0.15 }
    static var autoHide: Bool { d.object(forKey: "autoHide") as? Bool ?? true }
    static var hideOnOutsideClick: Bool { d.object(forKey: "hideOnOutsideClick") as? Bool ?? true }
    static var liveTabs: Bool { d.object(forKey: "liveTabs") as? Bool ?? true }
    static var defaultBrowser: String { d.string(forKey: "defaultBrowser") ?? "" }
    /// Suggestions from the search engine while typing in the sidebar's search box.
    static var searchSuggestions: Bool { d.object(forKey: "searchSuggestions") as? Bool ?? true }
    /// Spaces switch by themselves when their conditions (network, display, time) hold.
    static var contextSpaces: Bool { d.object(forKey: "contextSpaces") as? Bool ?? true }
    /// Tab Parking: tabs not used for `parkAfterHours` are closed and kept in the sidebar's Parked list.
    static var parking: Bool { d.object(forKey: "parking") as? Bool ?? false }
    static var parkAfterHours: Double { d.object(forKey: "parkAfterHours") as? Double ?? 72 }
    /// Parked tabs are forgotten after this many days.
    static var parkKeepDays: Double { d.object(forKey: "parkKeepDays") as? Double ?? 30 }
    static var parkNotify: Bool { d.object(forKey: "parkNotify") as? Bool ?? true }
    /// Sites never parked: hosts separated by commas or spaces ("mail.google.com, youtube.com").
    static var parkExclude: [String] {
        (d.string(forKey: "parkExclude") ?? "").lowercased()
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map(String.init)
    }
    /// A live preview of a pinned page when the pointer rests on its tile.
    static var pinPreview: Bool { d.object(forKey: "pinPreview") as? Bool ?? true }
    /// Obsidian: page notes and notes in search. The vault is the one chosen, else the one open in Obsidian.
    static var obsidian: Bool { d.object(forKey: "obsidian") as? Bool ?? true }
    static var obsidianVault: String { d.string(forKey: "obsidianVault") ?? "" }
    /// Folder inside the vault for new page notes.
    static var obsidianFolder: String { d.string(forKey: "obsidianFolder") ?? "Web" }
    static var obsidianOpen: Bool { d.object(forKey: "obsidianOpen") as? Bool ?? true }
    static var obsidianQuote: Bool { d.object(forKey: "obsidianQuote") as? Bool ?? true }
    static var obsidianSearch: Bool { d.object(forKey: "obsidianSearch") as? Bool ?? true }
    /// Clipboard history (in memory only). Off unless the user turns it on: it would also see passwords.
    static var clipHistory: Bool { d.object(forKey: "clipHistory") as? Bool ?? false }
    static var clipsInBackup: Bool { d.object(forKey: "clipsInBackup") as? Bool ?? true }
    /// Looks at GitHub once a day for a newer PowaBar.
    static var updateCheck: Bool { d.object(forKey: "updateCheck") as? Bool ?? true }
    /// Notion: where pages are saved (Settings › Notion). The key itself is in the Keychain.
    static var notionTarget: String { d.string(forKey: "notionTarget") ?? "" }
    static var notionSearch: Bool { d.object(forKey: "notionSearch") as? Bool ?? true }
    static var notionOpen: Bool { d.object(forKey: "notionOpen") as? Bool ?? false }
    static var searchURL: String { d.string(forKey: "searchURL") ?? "https://www.google.com/search?q=%s" }
    static var aiModel: String { d.string(forKey: "aiModel") ?? "claude-opus-5-5" }
    static var aiShareCurrentPage: Bool { d.object(forKey: "aiShareCurrentPage") as? Bool ?? true }

    static func webSearchURL(_ query: String) -> URL? {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?"))) ?? query
        return URL(string: searchURL.replacingOccurrences(of: "%s", with: q))
    }
}
