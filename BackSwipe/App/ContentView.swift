import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = BackSwipeModel()
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                pairingSection
                connectionSection
                if !model.services.isEmpty {
                    servicesSection
                }
                if model.connected {
                    touchSection
                }
                logSection
            }
            .navigationTitle("BackSwipe")
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        model.importPairing(from: url)
                    }
                case .failure(let error):
                    model.appendLog("Import fallito: \(error.localizedDescription)")
                }
            }
        }
    }

    private var pairingSection: some View {
        Section("1. Pairing file") {
            HStack(spacing: 10) {
                Image(systemName: model.hasPairingFile ? "checkmark.seal.fill" : "seal")
                    .foregroundStyle(model.hasPairingFile ? Color.green : Color.orange)
                Text(model.hasPairingFile ? "Pairing file pronto" : "Nessun pairing file")
            }
            Button("Importa pairing file") {
                showImporter = true
            }
            if model.hasPairingFile {
                Button("Rimuovi pairing file", role: .destructive) {
                    model.removePairing()
                }
            }
            Text("Serve il pairing file RemotePairing (RPPairing) del tuo iPhone, per esempio esportato da iloader.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var connectionSection: some View {
        Section("2. Connessione al telefono") {
            Text(model.status)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if model.connected {
                Button("Disconnetti", role: .destructive) {
                    model.disconnect()
                }
            } else {
                Button {
                    model.connect()
                } label: {
                    HStack {
                        Text("Connetti (\(model.deviceIP))")
                        if model.isConnecting {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(!model.hasPairingFile || model.isConnecting)
            }

            Text("Servono LocalDevVPN attiva, Wi-Fi attiva e la Modalita sviluppatore. Se iOS chiede l'accesso alla rete locale, tocca Consenti.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var servicesSection: some View {
        Section("3. Servizi RSD utili") {
            ForEach(model.interesting) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.present ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(item.present ? Color.green : Color.red)
                    Text(item.name)
                        .font(.caption.monospaced())
                }
            }
            NavigationLink("Tutti i servizi (\(model.services.count))") {
                ServiceListView(services: model.services)
            }
        }
    }

    private var touchSection: some View {
        Section("4. Prova swipe (HID)") {
            if !model.developerImageReady {
                Text("Manca la DDI 27 (Developer Disk Image). I servizi display e HID vivono dentro la DDI: senza, il telefono non li annuncia. Montala per esempio con StikDebug, poi premi Disconnetti e Connetti.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button {
                model.sendTestSwipe(.touchscreen)
            } label: {
                HStack {
                    Text("Swipe bordo destro: touchscreen")
                    if model.runningTest == .touchscreen {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.runningTest != nil || model.isConnecting || !model.developerImageReady)

            Button {
                model.sendTestSwipe(.indigo)
            } label: {
                HStack {
                    Text("Swipe bordo destro: Indigo (edge destro)")
                    if model.runningTest == .indigo {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.runningTest != nil || model.isConnecting || !model.developerImageReady)

            Text("Ogni pulsante avvia il display stream, aspetta 0,35 s, invia lo swipe sintetico dal bordo destro verso il centro e chiude subito il stream. Il primo usa i report touchscreen (universalhidservice), il secondo gli eventi Indigo con edge destro.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var logSection: some View {
        Section("Log") {
            if model.log.isEmpty {
                Text("Nessun evento")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.log.indices, id: \.self) { index in
                    Text(model.log[index])
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }
}

struct ServiceListView: View {
    let services: [String]

    var body: some View {
        List(services, id: \.self) { name in
            Text(name)
                .font(.caption.monospaced())
        }
        .navigationTitle("Servizi RSD")
    }
}

#Preview {
    ContentView()
}
