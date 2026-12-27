import Foundation
import Combine

/// Un servizio RSD da controllare, con l'esito della ricerca.
struct ServiceCheck: Identifiable {
    let name: String
    let present: Bool
    var id: String { name }
}

@MainActor
final class BackSwipeModel: ObservableObject {
    @Published var hasPairingFile: Bool = PairingStore.hasPairingFile
    @Published var isConnecting: Bool = false
    @Published var connected: Bool = false
    @Published var status: String = "Importa il pairing file per iniziare."
    @Published var log: [String] = []
    @Published var services: [String] = []
    @Published var interesting: [ServiceCheck] = []

    // Sessione HID (display stream + universalhidservice).
    @Published var touchSessionActive: Bool = false
    @Published var isStartingTouch: Bool = false
    @Published var isSwiping: Bool = false

    /// Indirizzo e porta di lockdownd quando LocalDevVPN e attiva.
    let deviceIP = "10.7.0.1"
    let lockdownPort: UInt16 = 62078

    private let connection = BSConnection()
    private let probeServices = [
        "com.apple.coredevice.hid.universalhidservice",
        "com.apple.coredevice.hid.indigo",
        "com.apple.coredevice.displayservice",
        "com.apple.coredevice.screencaptureservice",
        "com.apple.coredevice.appservice",
    ]

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    func appendLog(_ line: String) {
        let stamp = Self.timeFormatter.string(from: Date())
        log.append("[\(stamp)] \(line)")
    }

    func importPairing(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            try PairingStore.importFile(from: url)
            hasPairingFile = true
            status = "Pairing file pronto. Premi Connetti."
            appendLog("Pairing file importato: \(url.lastPathComponent)")
        } catch {
            appendLog("Import fallito: \(error.localizedDescription)")
        }
    }

    func removePairing() {
        connection.disconnect()
        PairingStore.remove()
        hasPairingFile = false
        connected = false
        touchSessionActive = false
        services = []
        interesting = []
        status = "Pairing file rimosso."
        appendLog("Pairing file rimosso")
    }

    func connect() {
        guard !isConnecting, hasPairingFile else { return }
        isConnecting = true
        status = "Connessione a \(deviceIP):\(lockdownPort)..."
        appendLog("Connessione a \(deviceIP):\(lockdownPort)")

        let path = PairingStore.fileURL.path
        let ip = deviceIP
        let port = lockdownPort

        Task.detached(priority: .userInitiated) { [connection] in
            let error = connection.connect(withPairingFile: path, ip: ip, port: port)
            let services = connection.serviceNames
            await MainActor.run {
                self.finishConnect(error: error, services: services)
            }
        }
    }

    private func finishConnect(error: String?, services: [String]) {
        isConnecting = false
        if let error {
            connected = false
            status = "Connessione fallita."
            appendLog("Errore: \(error)")
            return
        }
        connected = true
        self.services = services
        interesting = probeServices.map { ServiceCheck(name: $0, present: services.contains($0)) }
        let found = interesting.filter { $0.present }.count
        status = "Connesso. \(services.count) servizi RSD, \(found) su \(probeServices.count) utili presenti."
        appendLog("Tunnel RSD attivo: \(services.count) servizi")
        for check in interesting {
            appendLog("\(check.present ? "OK " : "NO ") + check.name")
        }
    }

    func disconnect() {
        connection.disconnect()
        connected = false
        touchSessionActive = false
        status = "Disconnesso."
        appendLog("Disconnesso")
    }

    // MARK: - Sessione HID

    func startTouchSession() {
        guard connected, !isStartingTouch else { return }
        isStartingTouch = true
        appendLog("Avvio display stream + HID universale...")

        Task.detached(priority: .userInitiated) { [connection] in
            let error = connection.startTouchSession()
            let surfaces = connection.hidSurfaceDescriptions
            await MainActor.run {
                self.isStartingTouch = false
                if let error {
                    self.touchSessionActive = false
                    self.appendLog("Sessione tocco fallita: \(error)")
                } else {
                    self.touchSessionActive = true
                    self.appendLog("Display stream attivo, HID universale connesso")
                    for surface in surfaces {
                        self.appendLog("Superficie HID: \(surface)")
                    }
                }
            }
        }
    }

    func stopTouchSession() {
        connection.stopTouchSession()
        touchSessionActive = false
        appendLog("Sessione tocco chiusa")
    }

    func swipeBackFromRightEdge() {
        guard touchSessionActive, !isSwiping else { return }
        isSwiping = true

        Task.detached(priority: .userInitiated) { [connection] in
            let error = connection.swipeBackFromRightEdge()
            await MainActor.run {
                self.isSwiping = false
                if let error {
                    self.appendLog("Swipe fallito: \(error)")
                } else {
                    self.appendLog("Swipe inviato: bordo destro -> centro (x 98% -> 34%)")
                }
            }
        }
    }
}
