import AppKit

/// Three states for the menu-bar item: a small ring by default, the capsule
/// while the pointer is over it, and the popover after a click.
///
/// Kept separate from `AppDelegate` so the enter/exit decisions (delay, the
/// "still expanded while the popover is open" rule) can be exercised from the
/// `--hover-test` self test.
@MainActor
final class MenuBarHover {
    private(set) var expanded = false

    /// Whether the pointer is over the status item right now.
    var pointerInside: () -> Bool = { false }
    /// While the popover is open the capsule stays put, even if the pointer is
    /// inside the panel instead of the menu bar.
    var keepExpanded: () -> Bool = { false }
    var onChange: (() -> Void)?

    var expandDelay: TimeInterval = 0.12
    var collapseDelay: TimeInterval = 0.3

    private var timer: Timer?

    func pointerEntered() {
        schedule(expand: true)
    }

    func pointerExited() {
        schedule(expand: false)
    }

    /// Re-evaluate after something other than mouse movement changed the state.
    func recheck() {
        if expanded {
            evaluate(false)
        } else if pointerInside() {
            evaluate(true)
        }
    }

    /// The whole decision, without timers. `expanded` only changes when the
    /// pointer really is inside (expand) or outside and the panel is closed
    /// (collapse).
    func evaluate(_ target: Bool) {
        timer?.invalidate()
        timer = nil
        if target {
            guard !expanded, pointerInside() else { return }
            setExpanded(true)
        } else {
            guard expanded, !keepExpanded(), !pointerInside() else { return }
            setExpanded(false)
        }
    }

    private func schedule(expand: Bool) {
        timer?.invalidate()
        let delay = expand ? expandDelay : collapseDelay
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.evaluate(expand)
            }
        }
    }

    private func setExpanded(_ value: Bool) {
        guard expanded != value else { return }
        expanded = value
        onChange?()
    }
}
