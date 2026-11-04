import Foundation

extension Platform.PersonStack {
    /// CN.google: ON-6's live data for this person. Built from the stack's own client, stopped with the stack, so
    /// one person's sources and meter never show for the next.
    @MainActor
    final class Connect: Group {
        let data: LiveConnectData

        private init(data: LiveConnectData) {
            self.data = data
        }

        static func open(
            client: any Backend.Sending, reachability: any Backend.Reachability,
            signIn: (any AccountSignIn)? = nil, deviceConnectors: [any OnDeviceConnector] = []
        ) -> Connect {
            Connect(data: LiveConnectData(
                client: client, signIn: signIn ?? SystemAccountSignIn(), reachability: reachability, deviceConnectors: deviceConnectors
            ))
        }

        /// Erases the shown list and refuses any answer or sheet still on its way.
        func close() async {
            data.stop()
        }
    }

    /// The person's connect data; read it as `platform.person?.connectData`.
    var connectData: LiveConnectData {
        group(Connect.self).data
    }
}
