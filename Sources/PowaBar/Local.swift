import SwiftUI
import Combine

/// View-local state, like @State, built on @StateObject.
/// Newer SDKs implement @State as a macro whose plugin ships only with Xcode;
/// this keeps the package buildable with the Command Line Tools alone.
final class LocalBox<V>: ObservableObject {
    @Published var value: V
    init(_ value: V) { self.value = value }
}

@propertyWrapper
struct Local<V>: DynamicProperty {
    @StateObject private var box: LocalBox<V>

    init(wrappedValue: V) {
        _box = StateObject(wrappedValue: LocalBox(wrappedValue))
    }

    var wrappedValue: V {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<V> {
        let box = self.box
        return Binding(get: { box.value }, set: { box.value = $0 })
    }
}
