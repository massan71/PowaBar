import Foundation

/// The last things done to the library, so they can be taken back with ⌘Z. Each step undoes only what
/// it did: links added meanwhile (by Claude, a sync tool or a page title arriving) are kept.
final class UndoHistory: ObservableObject {
    struct Step: Identifiable {
        let id = UUID()
        let label: String
        let undo: () -> Void
    }

    static let limit = 30
    @Published private(set) var steps: [Step] = []
    /// Shown at the bottom of the sidebar for a few seconds, with an Undo button.
    @Published private(set) var offer: Step?
    private var hide: DispatchWorkItem?

    var last: Step? { steps.last }

    /// `offered`: show the Undo button too (for deletions; moving something is visible by itself).
    func add(_ label: String, offered: Bool = false, _ undo: @escaping () -> Void) {
        let step = Step(label: label, undo: undo)
        steps.append(step)
        if steps.count > Self.limit { steps.removeFirst() }
        hide?.cancel()
        offer = offered ? step : nil
        guard offered else { return }
        let w = DispatchWorkItem { [weak self] in self?.offer = nil }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: w)
    }

    /// Gives the last step a fuller undo.
    func replaceLast(_ undo: @escaping () -> Void) {
        guard let last = steps.popLast() else { return }
        steps.append(Step(label: last.label, undo: undo))
    }

    /// Takes back the last step and returns what it was.
    @discardableResult
    func undo() -> String? {
        guard let step = steps.popLast() else { return nil }
        hide?.cancel()
        offer = nil
        step.undo()
        return step.label
    }
}
