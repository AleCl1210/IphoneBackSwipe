import Foundation
import Network

/// Trova la porta TCP del servizio RemotePairing del telefono.
///
/// iOS annuncia il servizio con Bonjour (`_remotepairing._tcp`) e la porta puo
/// cambiare a ogni riavvio. NWBrowser non espone la porta: serve una NWConnection
/// verso il servizio per leggere l'endpoint risolto. Se la ricerca non trova
/// nulla (per esempio senza Wi-Fi), si usa la porta classica 49152.
enum RemotePairingPortResolver {
    static let fallbackPort: UInt16 = 49152

    static func resolve(timeout: TimeInterval = 5) -> (port: UInt16, source: String) {
        let finder = Finder()
        finder.start()
        if let port = finder.wait(timeout: timeout) {
            return (port, "Bonjour")
        }
        return (fallbackPort, "fallback")
    }

    private final class Finder {
        private let queue = DispatchQueue(label: "com.alecl1210.backswipe.remotePairingDiscovery")
        private let semaphore = DispatchSemaphore(value: 0)
        private var browser: NWBrowser?
        private var connection: NWConnection?
        private var selectedEndpoint: NWEndpoint?
        private var selectedLoopback = false
        private var resolvedPort: UInt16?
        private var finished = false

        func start() {
            queue.async { [self] in startDiscovery() }
        }

        func wait(timeout: TimeInterval) -> UInt16? {
            _ = semaphore.wait(timeout: .now() + timeout)
            return queue.sync {
                finishDiscovery()
                return resolvedPort
            }
        }

        private func startDiscovery() {
            guard !finished else { return }
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let browser = NWBrowser(
                for: .bonjour(type: "_remotepairing._tcp", domain: "local."),
                using: parameters
            )
            self.browser = browser
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard let self, !self.finished else { return }
                let candidates = results.compactMap { result -> (endpoint: NWEndpoint, isLoopback: Bool)? in
                    guard case .service = result.endpoint else { return nil }
                    let isLoopback = result.interfaces.contains { $0.name.hasPrefix("lo") }
                    return (result.endpoint, isLoopback)
                }
                guard let selected = candidates.first(where: { $0.isLoopback }) ?? candidates.first else {
                    return
                }
                if self.selectedEndpoint != nil && (self.selectedLoopback || !selected.isLoopback) {
                    return
                }
                self.selectedEndpoint = selected.endpoint
                self.selectedLoopback = selected.isLoopback
                self.connection?.cancel()
                let connection = NWConnection(to: selected.endpoint, using: parameters)
                self.connection = connection
                connection.pathUpdateHandler = { [weak self, weak connection] path in
                    guard let self, let connection, self.connection === connection, !self.finished else { return }
                    if path.status == .satisfied {
                        self.recordResolvedPort(from: connection)
                    }
                }
                connection.stateUpdateHandler = { [weak self, weak connection] state in
                    guard let self, let connection, self.connection === connection, !self.finished else { return }
                    switch state {
                    case .ready, .waiting:
                        self.recordResolvedPort(from: connection)
                    case .failed:
                        self.finishDiscovery()
                    default:
                        break
                    }
                }
                connection.start(queue: self.queue)
            }
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    self?.finishDiscovery()
                }
            }
            browser.start(queue: queue)
        }

        private func recordResolvedPort(from connection: NWConnection) {
            guard case .hostPort(_, let port)? = connection.currentPath?.remoteEndpoint,
                  port.rawValue != 0 else { return }
            resolvedPort = port.rawValue
            finishDiscovery()
        }

        private func finishDiscovery() {
            guard !finished else { return }
            finished = true
            browser?.cancel()
            browser = nil
            connection?.cancel()
            connection = nil
            semaphore.signal()
        }
    }
}
