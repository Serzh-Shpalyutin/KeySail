/// Selection observations may precede or follow delivery of the Space event.
/// Never edit text at an unrelated caret, or when later letters already arrived.
public enum BoundaryTiming {
    /// Retries concern observing Space only. Planning consumes the pending
    /// boundary before any edit. Key-up alone is not a renderer acknowledgement.
    public static func delays(remote: Bool) -> [Int] {
        remote ? [7, 9, 15, 24, 35] : [7, 9, 15]
    }

    public enum State: Equatable { case waiting, ready, discard }
    public static func state(anchor: Int, cursor: Int, endsInSpace: Bool) -> State {
        guard anchor >= 0, cursor >= anchor, cursor - anchor <= 1 else { return .discard }
        if endsInSpace { return .ready }
        return cursor == anchor ? .waiting : .discard
    }

    /// AX can report the caret just before or just after Space. Only the next
    /// word (up to 32 letters plus both boundary events) can supply evidence.
    public static func spellingRetry(anchor: Int, cursor: Int, elapsed: Double) -> ClosedRange<Int>? {
        guard anchor >= 0, cursor > anchor, (2...34).contains(cursor - anchor),
              (0...3).contains(elapsed) else { return nil }
        return anchor...(anchor + 1)
    }

    /// Earlier repairs must leave the layout alone. A quoted word can
    /// have several closing marks between its last letter and Space.
    public static func endsAtBoundary(_ span: TextSpan, cursor: Int, suffix: String = "") -> Bool {
        let trailing = cursor - span.location - span.length
        if trailing == 1 || trailing == 2 { return true }
        guard (3...5).contains(trailing), suffix.last == " ", suffix.utf16.count >= trailing else { return false }
        return suffix.dropLast().suffix(trailing - 1).allSatisfy { ".,!?;:…)»”\"“".contains($0) }
    }

    /// An explicit undo wins over a later contextual retry, even when
    /// persistent learning is off. Only ranges are needed for this check.
    public static func overlapsUndo(_ span: TextSpan, undone: TextSpan) -> Bool {
        span.location < undone.location + undone.length && undone.location < span.location + span.length
    }
}
