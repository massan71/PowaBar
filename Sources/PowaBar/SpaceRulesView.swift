import SwiftUI
import AppKit

/// "Switch Automatically…" for one space: network, displays, days and hours.
struct SpaceRulesView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: Store
    @ObservedObject var context: ContextSpaces
    let spaceID: UUID
    @AppStorage("contextSpaces") private var contextSpaces = true

    private var space: Space? { store.library.spaces.first { $0.id == spaceID } }

    private var rules: Binding<SpaceRules> {
        Binding(get: { space?.rules ?? SpaceRules() },
                set: { new in state.updateSpace(spaceID) { $0.rules = new.isEmpty ? nil : new } })
    }

    private static let weekdays: [(Int, String)] = {
        let f = DateFormatter()
        let names = f.veryShortStandaloneWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
        let first = Calendar.current.firstWeekday
        return (0..<7).map { i in let d = (first - 1 + i) % 7 + 1; return (d, names[d - 1]) }
    }()

    var body: some View {
        Form {
            if let space {
                Section {
                    Text("Switch to “\(space.name)” by itself when:").font(.headline)
                    if !contextSpaces {
                        Label("Switching spaces automatically is off in Settings › General.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).font(.caption)
                    }
                }
                networkSection
                displaySection
                timeSection
                Section {
                    Text("Every condition you set must hold. When several spaces fit, the one with more conditions wins. You can still change space by hand: PowaBar switches again only when the situation changes.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text(status).font(.caption)
                        Spacer()
                        Button("Remove All Conditions") { rules.wrappedValue = SpaceRules() }
                            .disabled(space.rules == nil)
                    }
                }
            } else {
                Text("This space no longer exists.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 560)
    }

    private var status: String {
        guard let r = space?.rules, !r.isEmpty else { return "No conditions: this space never turns on by itself." }
        let fits = r.matches(network: context.network?.id, displays: context.displays, date: Date())
        return fits ? "✓ The conditions hold right now." : "The conditions don't hold right now."
    }

    // MARK: Sections

    private var networkSection: some View {
        Section("Network") {
            ForEach(rules.wrappedValue.networks) { n in
                HStack {
                    Image(systemName: "wifi").foregroundStyle(.secondary)
                    Text(n.name)
                    if n.id == context.network?.id { Text("connected").font(.caption).foregroundStyle(.green) }
                    Spacer()
                    Button("Rename…") {
                        DispatchQueue.main.async {
                            guard let name = Prompt.text("Name this network", value: n.name) else { return }
                            var r = rules.wrappedValue
                            if let i = r.networks.firstIndex(of: n) { r.networks[i].name = name }
                            rules.wrappedValue = r
                        }
                    }
                    Button { rules.wrappedValue.networks.removeAll { $0 == n } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            if let cur = context.network, !rules.wrappedValue.networks.contains(where: { $0.id == cur.id }) {
                Button("Add the Network You're On…") {
                    DispatchQueue.main.async {
                        guard let name = Prompt.text("Name this network", message: "For example Home or Office.", value: cur.name) else { return }
                        rules.wrappedValue.networks.append(KnownNetwork(id: cur.id, name: name))
                    }
                }
            } else if context.network == nil {
                Text("Not connected to a network.").font(.caption).foregroundStyle(.secondary)
            }
            Text("A network is recognised by its router, so it works with Wi-Fi and Ethernet and needs no permission.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var displaySection: some View {
        Section("Display connected") {
            let names = (context.displays + rules.wrappedValue.displays).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            ForEach(names, id: \.self) { name in
                Toggle(isOn: Binding(
                    get: { rules.wrappedValue.displays.contains(name) },
                    set: { on in
                        var r = rules.wrappedValue
                        r.displays.removeAll { $0 == name }
                        if on { r.displays.append(name) }
                        rules.wrappedValue = r
                    })) {
                    HStack {
                        Text(name)
                        if !context.displays.contains(name) { Text("not connected").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    private var timeSection: some View {
        Section("Time") {
            Toggle("Only on some days", isOn: Binding(
                get: { !rules.wrappedValue.days.isEmpty },
                set: { rules.wrappedValue.days = $0 ? [2, 3, 4, 5, 6] : [] }))
            if !rules.wrappedValue.days.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Self.weekdays, id: \.0) { d, label in
                        let on = rules.wrappedValue.days.contains(d)
                        Button {
                            var r = rules.wrappedValue
                            if on { r.days.removeAll { $0 == d } } else { r.days.append(d); r.days.sort() }
                            rules.wrappedValue = r
                        } label: {
                            Text(label).font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 24)
                                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor : Color.primary.opacity(0.08)))
                                .foregroundStyle(on ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Toggle("Only at some hours", isOn: Binding(
                get: { rules.wrappedValue.hasTime },
                set: { on in
                    var r = rules.wrappedValue
                    r.fromMinute = on ? 9 * 60 : nil
                    r.toMinute = on ? 18 * 60 : nil
                    rules.wrappedValue = r
                }))
            if rules.wrappedValue.hasTime {
                DatePicker("From", selection: minuteBinding(\.fromMinute), displayedComponents: .hourAndMinute)
                DatePicker("To", selection: minuteBinding(\.toMinute), displayedComponents: .hourAndMinute)
            }
        }
    }

    private func minuteBinding(_ key: WritableKeyPath<SpaceRules, Int?>) -> Binding<Date> {
        Binding(
            get: {
                let m = rules.wrappedValue[keyPath: key] ?? 0
                return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
            },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                rules.wrappedValue[keyPath: key] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}
