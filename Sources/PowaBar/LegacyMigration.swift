import Foundation

/// The app used to be called OpenSidebar: carry the library and the current space over once.
enum LegacyMigration {
    static func run() {
        let fm = FileManager.default
        if ProcessInfo.processInfo.environment["POWABAR_DATA_DIR"] == nil {
            let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let old = base.appendingPathComponent("OpenSidebar", isDirectory: true)
            let new = base.appendingPathComponent("PowaBar", isDirectory: true)
            if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) {
                try? fm.moveItem(at: old, to: new)
            }
        }
        let d = UserDefaults.standard
        guard !d.bool(forKey: "migratedFromOpenSidebar") else { return }
        d.set(true, forKey: "migratedFromOpenSidebar")
        // Permission prompts and the login item belong to the old app, so those flags stay behind.
        let skip: Set<String> = ["didAskAccessibility", "didAskScreenRecording", "didRegisterLoginItem"]
        for (k, v) in d.persistentDomain(forName: "io.github.opensidebar") ?? [:] where !skip.contains(k) && d.object(forKey: k) == nil {
            d.set(v, forKey: k)
        }
    }
}
