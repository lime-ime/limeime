/// Shift pressed and released alone switches 中文 and 英數. The caller cancels at a key.
public struct ShiftTap {
    public enum Side { case left, right }
    private var pressed: Side?

    public init() {}
    public mutating func cancel() { pressed = nil }

    public mutating func changed(side: Side?, shift: Bool, otherModifiers: Bool) -> Bool {
        let previous = pressed
        pressed = nil
        guard let side, !otherModifiers else { return false }
        // The same side again: its release did not come, for example after a change of the application.
        if shift, previous == nil || previous == side { pressed = side }
        return !shift && previous == side
    }
}
