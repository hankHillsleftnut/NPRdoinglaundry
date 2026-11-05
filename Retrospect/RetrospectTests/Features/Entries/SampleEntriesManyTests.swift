import Foundation
@testable import Retrospect
import Testing

@MainActor
struct SampleEntriesManyTests {
    @Test("many has 500 rows over 120 days, newest first, in ten pages")
    func manyPages() async throws {
        let data = SampleEntriesData(scenario: .many)
        var cursor: String?
        var rows: [Flows.Journal.Entry] = []
        for pageIndex in 0 ..< 10 {
            let page = try await data.entries(cursor: cursor, query: nil).get()
            #expect(page.items.count == 50)
            rows += page.items
            cursor = page.nextCursor
            #expect((cursor == nil) == (pageIndex == 9))
        }
        #expect(rows.count == 500)
        #expect(Set(rows.map(\.id)).count == 500)
        #expect(Set(rows.map(\.day)).count == 120)
        #expect(zip(rows, rows.dropFirst()).allSatisfy { $0.createdAt > $1.createdAt })
    }
}
