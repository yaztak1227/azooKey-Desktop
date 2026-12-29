@testable import Core
import Testing

@Test func candidatePageMapsNumbersWithinTheVisibleTenRows() {
    let first = CandidatePage(count: 23, selection: 9)
    #expect(first.pageNumber == 1)
    #expect(first.pageCount == 3)
    #expect(first.range == 0..<10)
    #expect(first.row(forNumber: 1) == 0)
    #expect(first.row(forNumber: 0) == 9)

    let middle = CandidatePage(count: 23, selection: 10)
    #expect(middle.pageNumber == 2)
    #expect(middle.range == 10..<20)
    #expect(middle.row(forNumber: 1) == 10)
    #expect(middle.row(forNumber: 0) == 19)

    let last = CandidatePage(count: 23, selection: 20)
    #expect(last.pageNumber == 3)
    #expect(last.range == 20..<23)
    #expect(last.row(forNumber: 3) == 22)
    #expect(last.row(forNumber: 4) == nil)
    #expect(last.row(forNumber: 0) == nil)
    #expect(last.row(forNumber: -1) == nil)
}

@Test func emptyCandidatePageHasNoRows() {
    let page = CandidatePage(count: 0, selection: 0)
    #expect(page.pageNumber == 0)
    #expect(page.pageCount == 0)
    #expect(page.range.isEmpty)
    #expect(page.row(forNumber: 1) == nil)
}

@Test(arguments: [1, 2, 9, 10, 11, 12, 19, 20, 21, 23, 100])
func candidatePageRoundTripsAtEveryRow(_ count: Int) throws {
    for row in 0..<count {
        let source = CandidatePage(count: count, selection: row)
        for delta in [-1, 1] {
            for cycle in [false, true] {
                let step = source.destination(delta: delta, byPage: false, preferredRow: nil, cycle: cycle)
                let expected = cycle ? (row + count + delta) % count : min(count - 1, max(row + delta, 0))
                #expect((step?.index ?? row) == expected)
                #expect((step == nil) == (expected == row))

                let page = source.destination(delta: delta, byPage: true, preferredRow: nil, cycle: cycle)
                let blocked = source.pageCount == 1 || (!cycle && !(1...source.pageCount).contains(source.pageNumber + delta))
                #expect((page == nil) == blocked)
                if let page {
                    let next = CandidatePage(count: count, selection: page.index)
                    #expect(next.pageNumber == (source.pageNumber - 1 + source.pageCount + delta) % source.pageCount + 1)
                    let back = next.destination(delta: -delta, byPage: true, preferredRow: page.preferredRow, cycle: cycle)
                    #expect(back?.index == row)
                }
            }
        }
    }
}
