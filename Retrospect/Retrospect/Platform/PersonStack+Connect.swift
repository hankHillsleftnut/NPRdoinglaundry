import Foundation

extension Platform.PersonStack {
    /// CN.google: ON-6's live data for this person. Built from the stack's own client, stopped with the stack, so
    /// one person's sources and meter never show for the next.
    @MainActor
    final class Connect: Group {
        let data: LiveConnectData
        let sources: LiveSourcesData
        /// Health's connector when the device has Health (CN.health); nil otherwise.
        let health: HealthConnector?

        private init(data: LiveConnectData, sources: LiveSourcesData, health: HealthConnector?) {
            self.data = data
            self.sources = sources
            self.health = health
        }

        /// `health` is the Health the platform has (the real one by default; nil on a device without it, and no
        /// Health row is then shown). The sync for the days since the last look starts here, when the stack opens.
        static func open(
            client: any Backend.Sending, reachability: any Backend.Reachability, outbox: Store.Outbox,
            signIn: (any AccountSignIn)? = nil, health: (any HealthSource)? = SystemHealthSource(),
            deviceConnectors: [any OnDeviceConnector] = []
        ) -> Connect {
            let connector = health.flatMap { $0.isAvailable() ? HealthConnector(source: $0, outbox: outbox) : nil }
            let connectors = deviceConnectors + (connector.map { [$0] } ?? [])
            if let connector {
                Task { await connector.syncIfDue() }
            }
            let data = LiveConnectData(
                client: client, signIn: signIn ?? SystemAccountSignIn(), reachability: reachability, deviceConnectors: connectors
            )
            return Connect(
                data: data,
                sources: LiveSourcesData(client: client, connect: data, reachability: reachability),
                health: connector
            )
        }

        /// Looks for new completed days (the app calls this on every foreground; it sends at most once every 6 hours).
        func syncHealthIfDue() async {
            _ = await health?.syncIfDue()
        }

        /// Erases the shown list, refuses any answer or sheet still on its way, and stops Health queueing.
        func close() async {
            sources.stop()
            data.stop()
            await health?.stop()
        }
    }

    /// The person's connect data; read it as `platform.person?.connectData`.
    var connectData: LiveConnectData {
        group(Connect.self).data
    }

    var sources: LiveSourcesData {
        group(Connect.self).sources
    }
}
