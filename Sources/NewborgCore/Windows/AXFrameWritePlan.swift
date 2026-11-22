import CoreGraphics

/// One AX attribute write made while applying a frame.
public enum AXFrameWrite: Equatable, Sendable {
    case size, position
}

/// Write order and retry rule for `AXWindow.setFrame`, kept free of Accessibility so it can be tested.
///
/// Size goes first so a tall window is already short enough for its target before it moves
/// (otherwise the window server clamps or shifts it against the display edge / Dock). The final
/// write pair repeats size *and* position because many apps restore or ignore AXSize when
/// AXPosition is applied afterwards, especially after a long vertical move.
public enum AXFrameWritePlan {
    public static let sequence: [AXFrameWrite] = [.size, .position, .size, .position]
    /// The sequence runs once, plus one retry when the read-back is still off.
    public static let maxPasses = 2
    /// Allowed read-back error, in points, per edge/dimension.
    public static let tolerance: CGFloat = 1

    /// True when the read-back frame is more than `tolerance` off in x, y, width or height.
    /// A nil read-back (frame unreadable) never retries: more writes cannot help.
    public static func needsRetry(actual: CGRect?, target: CGRect) -> Bool {
        guard let a = actual else { return false }
        return abs(a.minX - target.minX) > tolerance || abs(a.minY - target.minY) > tolerance
            || abs(a.width - target.width) > tolerance || abs(a.height - target.height) > tolerance
    }

    /// Runs `sequence`, reads back, and repeats the sequence once if `needsRetry`.
    /// Returns the last read-back frame.
    @discardableResult
    public static func apply(target: CGRect, write: (AXFrameWrite) -> Void, read: () -> CGRect?) -> CGRect? {
        var got: CGRect?
        for pass in 0..<maxPasses {
            sequence.forEach(write)
            got = read()
            if pass + 1 < maxPasses, !needsRetry(actual: got, target: target) { break }
        }
        return got
    }
}
