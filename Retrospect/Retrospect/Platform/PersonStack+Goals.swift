import Foundation

extension Platform.PersonStack {
    @MainActor
    final class Goals: Group {
        let data: LiveGoalsData

        private init(data: LiveGoalsData) {
            self.data = data
        }

        static func open(client: any Backend.Sending) -> Goals {
            Goals(data: LiveGoalsData(repository: Platform.Repositories.Goals(client: client)))
        }

        func close() async {
            await data.stop()
        }
    }

    var goalsData: LiveGoalsData {
        group(Goals.self).data
    }
}
