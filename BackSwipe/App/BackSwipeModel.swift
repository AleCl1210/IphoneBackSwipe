import Foundation
import Combine

/// Un servizio RSD da controllare, con l'esito della ricerca.
struct ServiceCheck: Identifiable {
    let name: String
    let present: Bool
    var id: String { name }
}

/// I due metodi di iniezione da confrontare nella prova.
enum SwipeTest: Equatable {
    case touchscreen
    case indigo

    var title: String {
        switch self {
        case .touchscreen: return "touchscreen"
        case .indigo: return "Indigo edge destro"
        }
    }
}

@MainActor
final class BackSwipeModel: ObservableObject {
    @Published var hasPairingFile: Bool = PairingStore.hasPairingFile
    @Published var isConnecting: Bool = false
    @Published var connected: Bool = false
    @Published var runningTest: SwipeTest?
    /// Vero mentre e in corso l'attesa del "gesto indietro tra 5 secondi".
    @Published var backSwipeScheduled: Bool = false
    /// Vero quando il keep-alive in background (audio + posizione) e attivo.
    @Published var backgroundKeepAlive: Bool = false
    @Published var status: String = "Importa il pairing file per iniziare."
    @Published var log: [String] = []
    @Published var services: [String] = []
    @Published var interesting: [ServiceCheck] = []
    /// I servizi display e HID vivono nella Developer Disk Image (DDI).
    @Published var developerImageReady: Bool = false

    /// Indirizzo del telefono quando LocalDevVPN e attiva. La porta del servizio
    /// RemotePairing (di solito 49152) si trova con Bonjour a ogni connessione.
    let deviceIP = "10.7.0.1"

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
        services = []
        interesting = []
        developerImageReady = false
        status = "Pairing file rimosso."
        appendLog("Pairing file rimosso")
    }

    func connect() {
        guard !isConnecting, hasPairingFile else { return }
        isConnecting = true
        status = "Cerco la porta RemotePairing del telefono..."
        appendLog("Cerco la porta RemotePairing (Bonjour _remotepairing._tcp)...")

        let path = PairingStore.fileURL.path
        let ip = deviceIP

        Task.detached(priority: .userInitiated) { [connection] in
            let resolved = RemotePairingPortResolver.resolve()
            let error = connection.connect(withPairingFile: path, ip: ip, port: resolved.port)
            let services = connection.serviceNames
            await MainActor.run {
                self.appendLog("Connessione a \(ip):\(resolved.port) (porta: \(resolved.source))")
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
        developerImageReady = services.contains("com.apple.coredevice.displayservice")
        let found = interesting.filter { $0.present }.count
        appendLog("Tunnel RSD attivo: \(services.count) servizi")
        for check in interesting {
            appendLog("\(check.present ? "OK " : "NO ") + check.name")
        }
        if developerImageReady {
            status = "Connesso. \(services.count) servizi RSD, \(found) su \(probeServices.count) utili presenti."
        } else {
            status = "Connesso, ma manca la Developer Disk Image (DDI) 27: display e HID non sono disponibili."
            appendLog("Manca la DDI 27 (displayservice assente). Montala con StikDebug, poi riconnetti.")
        }
    }

    /// Accende o spegne il keep-alive in background (audio silenzioso + posizione).
    func setBackgroundKeepAlive(_ enabled: Bool) {
        backgroundKeepAlive = enabled
        if enabled {
            BackgroundKeepAlive.shared.start()
            appendLog("Keep-alive background avviato: \(BackgroundKeepAlive.shared.status)")
        } else {
            BackgroundKeepAlive.shared.stop()
            appendLog("Keep-alive background fermato")
        }
    }

    /// Invia il gesto indietro sintetico (swipe dal bordo sinistro) dopo `delay`
    /// secondi. Serve per provarlo in un'altra app: si tocca il pulsante, si
    /// passa per esempio a Impostazioni > Generali e si aspetta. Senza keep-alive
    /// iOS sospende BackSwipe appena si cambia app e lo swipe non parte.
    func scheduleBackSwipe(after delay: Double = 5) {
        guard connected, !backSwipeScheduled, runningTest == nil else { return }
        backSwipeScheduled = true
        appendLog("Gesto indietro tra \(Int(delay)) s: passa a un'altra app (per esempio Impostazioni > Generali)")

        Task.detached(priority: .userInitiated) { [connection] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            let error = connection.sendBackSwipeFromLeftEdge()
            await MainActor.run {
                self.backSwipeScheduled = false
                if let error {
                    self.appendLog("Gesto indietro fallito: \(error)")
                } else {
                    self.appendLog("Gesto indietro inviato: swipe dal bordo sinistro")
                }
            }
        }
    }

    func disconnect() {
        connection.disconnect()
        connected = false
        developerImageReady = false
        status = "Disconnesso."
        appendLog("Disconnesso")
    }

    /// Prova completa con il metodo scelto: display stream, client HID, swipe
    /// dal bordo destro verso il centro, poi chiusura di stream e client.
    func sendTestSwipe(_ test: SwipeTest) {
        guard connected, runningTest == nil else { return }
        runningTest = test
        appendLog("Prova swipe \(test.title): avvio display stream + HID...")

        Task.detached(priority: .userInitiated) { [connection] in
            let error: String?
            switch test {
            case .touchscreen:
                error = connection.sendTestSwipeFromRightEdge()
            case .indigo:
                error = connection.sendTestSwipeWithIndigoFromRightEdge()
            }
            await MainActor.run {
                self.runningTest = nil
                if let error {
                    self.appendLog("Swipe \(test.title) fallito: \(error)")
                } else {
                    self.appendLog("Swipe \(test.title) inviato: bordo destro -> centro")
                }
            }
        }
    }
}
