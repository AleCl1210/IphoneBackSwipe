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
                    .foregroundStyle(model.hasPairingFile ? .green : .orange)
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

            Text("Serve LocalDevVPN attiva e la Modalita sviluppatore.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var servicesSection: some View {
        Section("3. Servizi RSD utili") {
            ForEach(model.interesting) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.present ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(item.present ? .green : .red)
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
            if model.touchSessionActive {
                Button {
                    model.swipeBackFromRightEdge()
                } label: {
                    HStack {
                        Text("Invia swipe dal bordo destro")
                        if model.isSwiping {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.isSwiping)

                Button("Chiudi sessione tocco", role: .destructive) {
                    model.stopTouchSession()
                }
            } else {
                Button {
                    model.startTouchSession()
                } label: {
                    HStack {
                        Text("Avvia stream + HID")
                        if model.isStartingTouch {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.isStartingTouch || model.isConnecting)
            }

            Text("Prima avvia il display stream: senza flusso video il telefono scarta i tocchi sintetici. Poi invia lo swipe dal bordo destro verso il centro (circa 0,25 s).")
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
