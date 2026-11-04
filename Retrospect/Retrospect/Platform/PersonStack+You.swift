import Foundation

extension Platform.PersonStack {
    @MainActor
    final class You: Group {
        let data: LiveYouData

        private init(data: LiveYouData) { self.data = data }

        static func open(client: any Backend.Sending) -> You {
            You(data: LiveYouData(repository: Platform.Repositories.You(client: client)))
        }

        func close() async { await data.stop() }
    }

    var youData: LiveYouData {
        group(You.self).data
    }
}
