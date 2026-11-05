import Foundation
@testable import Retrospect
import Testing

@MainActor
struct SamplePodcastsManyTests {
    @Test("many has 500 ready episodes over 500 days; cursor paging ends")
    func manyPages() async {
        let data = SamplePodcastsData(scenario: .many)
        var cursor: String?
        var episodes: [Flows.Podcasts.EpisodeSummary] = []
        for pageIndex in 0 ..< 10 {
            let page = data.page(cursor: cursor)
            #expect(page.items.count == 50)
            for item in page.items {
                guard case let .episode(episode) = item else {
                    Issue.record("many must contain ready episodes only")
                    continue
                }
                #expect(episode.hasAudio)
                episodes.append(episode)
            }
            cursor = page.nextCursor
            #expect((cursor == nil) == (pageIndex == 9))
        }
        #expect(episodes.count == 500)
        #expect(Set(episodes.map(\.id)).count == 500)
        #expect(zip(episodes, episodes.dropFirst()).allSatisfy { $0.createdAt.timeIntervalSince($1.createdAt) == 86400 })
        await data.refresh()
        for _ in 0 ..< 9 {
            data.loadMore()
        }
        #expect(data.state.library?.items.count == 500)
        #expect(data.state.library?.nextCursor == nil)
    }
}
