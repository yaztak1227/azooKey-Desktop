/// A ten-row view into a candidate list. Selection and range use indices in the full list.
public struct CandidatePage: Sendable, Equatable {
    public static let size = 10

    public let count: Int
    public let selection: Int

    public init(count: Int, selection: Int) {
        self.count = max(0, count)
        self.selection = max(0, min(selection, max(0, count - 1)))
    }

    public var pageNumber: Int { count == 0 ? 0 : selection / Self.size + 1 }
    public var pageCount: Int { count == 0 ? 0 : (count - 1) / Self.size + 1 }

    public var range: Range<Int> {
        let start = (selection / Self.size) * Self.size
        return start..<(start + min(Self.size, count - start))
    }

    /// The number printed beside a candidate (1...9, then 0) on the current page.
    public func row(forNumber number: Int) -> Int? {
        guard (0...9).contains(number), !range.isEmpty else { return nil }
        let offset = number == 0 ? Self.size - 1 : number - 1
        return offset < range.count ? range.lowerBound + offset : nil
    }

    /// Return nil for a blocked move so it cannot mark the candidate as manually selected.
    func destination(delta: Int, byPage: Bool, preferredRow: Int?, cycle: Bool) -> (index: Int, preferredRow: Int)? {
        let limit = byPage ? pageCount : count
        guard limit > 1, delta != 0 else { return nil }
        let current = byPage ? pageNumber - 1 : selection
        let next: Int
        if cycle {
            let step = delta % limit
            if step < -current {
                next = limit + (current + step)
            } else if step >= limit - current {
                next = step - (limit - current)
            } else {
                next = current + step
            }
        } else {
            next = current + max(-current, min(delta, limit - 1 - current))
        }
        guard current != next else { return nil }
        guard byPage else { return (next, next % Self.size) }
        let offset = preferredRow ?? (selection % Self.size)
        let start = next * Self.size
        return (start + min(offset, count - 1 - start), offset)
    }
}
