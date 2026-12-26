public enum EnglishShortcut: String, CaseIterable {
    case system, eitherShift, leftShift, rightShift, controlSpace

    public var observesShift: Bool {
        self == .eitherShift || self == .leftShift || self == .rightShift
    }
}

public struct ShiftTap {
    public enum Side { case left, right }
    private var pressed: Side?

    public init() {}
    public mutating func cancel() { pressed = nil }

    public mutating func changed(side: Side?, shift: Bool, otherModifiers: Bool, shortcut: EnglishShortcut) -> Bool {
        let previous = pressed
        pressed = nil
        guard let side, !otherModifiers, shortcut == .eitherShift ||
              (shortcut == .leftShift && side == .left) || (shortcut == .rightShift && side == .right)
        else { return false }
        if shift, previous == nil { pressed = side }
        return !shift && previous == side
    }
}
