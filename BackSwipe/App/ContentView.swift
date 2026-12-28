import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = BackSwipeModel()
    @ObservedObject private var keepAlive = BackgroundKeepAlive.shared
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                pairingSection
                connectionSection
                backgroundSection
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

    private var backgroundSection: some View {
        Section("3. Restare attiva in background") {
            Toggle("Resta attiva in background", isOn: Binding(
                get: { model.backgroundKeepAlive },
                set: { model.setBackgroundKeepAlive($0) }
            ))
            Text(keepAlive.status)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Usa audio silenzioso e posizione (come StikDebug) per non essere sospesa quando cambi app. iOS mostra l'indicatore blu della posizione. La posizione non viene salvata ne inviata. Attivala prima di cambiare app.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var servicesSection: some View {
        Section("4. Servizi RSD utili") {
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
        Section("5. Prova swipe (HID)") {
            if !model.developerImageReady {
                Text("Manca la DDI 27 (Developer Disk Image). I servizi display e HID vivono dentro la DDI: senza, il telefono non li annuncia. Montala per esempio con StikDebug, poi premi Disconnetti e Connetti.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button {
                model.scheduleBackSwipe()
            } label: {
                HStack {
                    Text("Gesto indietro tra 5 secondi")
                    if model.backSwipeScheduled {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.runningTest != nil || model.backSwipeScheduled || model.isConnecting || !model.developerImageReady)

            Text("Toccalo, poi passa a un'altra app che ha una schermata precedente (Impostazioni > Generali, Note, Telegram) e aspetta 5 secondi. BackSwipe invia lo swipe indietro di sistema: dal bordo sinistro esatto verso destra, in ~0,2 s. Serve il keep-alive attivo, altrimenti iOS sospende BackSwipe appena cambi app.")
                .font(.caption2)
                .foregroundStyle(.secondary)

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
            .disabled(model.runningTest != nil || model.backSwipeScheduled || model.isConnecting || !model.developerImageReady)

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
            .disabled(model.runningTest != nil || model.backSwipeScheduled || model.isConnecting || !model.developerImageReady)

            Text("I due pulsanti con \"Swipe bordo destro\" provano l'invio senza effetto visibile (il bordo destro non ha un gesto di sistema): avviano il display stream, aspettano 0,35 s, mandano lo swipe sintetico dal bordo destro verso il centro e chiudono subito il stream. Il primo usa i report touchscreen (universalhidservice), il secondo gli eventi Indigo con edge destro.")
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
