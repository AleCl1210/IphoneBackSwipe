# Si possono leggere gli swipe fatti nelle altre app su iOS 27?

Domanda nata dal video di Stockdroid su BackSwipe. Stato: **ricerca fatta su codice e
documentazione pubblica; nessuna prova su un iPhone reale.**

## Risposta breve

Con i canali noti oggi, **no**. Su iOS 27 si possono **inviare** tocchi a tutto il sistema (e
questo basta per il gesto "indietro"). Non risulta invece un canale per **leggere** i tocchi
fisici dell'utente mentre sta usando un'altra app.

## Cosa e verificato

### 1. L'invio dei tocchi funziona (host -> telefono)

- `idevice` (Rust), file `idevice/src/services/core_device/hid.rs`:
  - `UniversalHidServiceClient`: `list_connected_services`, `send_report`, `send_digitizer`,
    `send_touchscreen`, `send_multitouch`, `multi_tap`, `tap`, `drag`.
  - `IndigoHidClient`: `send_button`, `send_keyboard`, `send_digitizer`, `send_scroll`,
    `send_vendor_defined`.
  - Tutti i metodi sono `send_*`: non esiste un `recv_*` per i tocchi.
  - Il commento in testa al file dice che il dispositivo **non risponde** ai report e che serve
    un **flusso video attivo** (display stream), altrimenti `backboardd` scarta gli eventi.
- `pymobiledevice3`, `remote/core_device/hid_service.py`: stessa struttura. "The device never
  acknowledges one." Il flusso `touch_session` apre il display stream e invia soltanto.
- `go-ios` PR #849: "The device never returns a response, so a nil error means it was sent".
- I servizi sono `com.apple.coredevice.hid.universalhidservice` (superficie touchscreen
  `_ServiceID = 257`, report da 58 byte) e `com.apple.coredevice.hid.indigo`.
- Stanno nella Developer Disk Image di Xcode 27 (`dtuhidd`) e sono annunciati solo da iOS 27
  con la DDI 27 montata (go-ios PR #849, issue pymobiledevice3 #2197).

### 2. La lettura dei tocchi non risulta da nessuna parte

- `idevice`: nessuna funzione di ricezione eventi in `hid.rs` e in `display_stream/`.
- Display stream (`display_stream/client.rs`): solo avvio/stop; il flusso e RTP video/audio
  (HEVC) e non contiene tocchi.
- L'unico canale "push" telefono -> host presente in `idevice` e la clipboard
  (`pasteboard_service.rs`: `set_change_notifications`, `recv_push`).
- `remoteAXService` (albero di accessibilita dell'app in primo piano) da elementi
  dell'interfaccia, non i tocchi.

### 3. Cosa dice il video, e cosa manca

- "Un computer con gli strumenti di sviluppo puo toccare le altre app; l'iPhone si collega a se
  stesso e finge di essere quel computer": combacia con l'invio tramite CoreDevice HID.
- "Legge i tocchi su tutto il telefono": il meccanismo non viene mostrato. BackSwipe non e
  pubblico e non c'e codice.
- Un'app in secondo piano viene sospesa da iOS: per restare attiva serve un trucco (per esempio
  il background mode `location` usato da TouchSynthesis, con indicatore blu).

## Cosa c'e davvero nel progetto adesso

| Pezzo | Dove | Verifica fatta |
| --- | --- | --- |
| Binding FFI: HID universale, Indigo, display stream | `patches/idevice-ffi-hid-display.patch` | `cargo check` ok su Linux; compilato per `aarch64-apple-ios` dalle build GitHub Actions (run 52141003690 e 52159489501, 27/12/2026) |
| Ponte Objective-C | `BackSwipe/Bridge/IdeviceBridge.h/.m` | compilato per iOS (run 52159489501, con tunnel RPPairing); non ancora eseguito su iPhone con RPPairing |
| App SwiftUI | `BackSwipe/App/` | compilata per iOS (run 52159489501, con `RemotePairingPortResolver` e `NSBonjourServices`); non ancora eseguita su iPhone con RPPairing |
| Workflow IPA non firmato | `.github/workflows/build-ipa.yml` | ultima run 52159489501 (27/12/2026, commit `c3a57c4`): successo, artefatto `BackSwipe-unsigned-ipa` (788 KB). Runner `macos-15-intel`: con `macos-15` (arm64) il job e stato annullato 2 volte dopo 15 min in coda (mancanza di runner) |

### Connessione: RPPairing, non piu lockdown (27/12/2026)

La prima prova su un iPhone reale con il pairing file esportato da iloader ha dato:
`Errore: heartbeat fallito: [1/0] Socket(Os { code: 32, kind: BrokenPipe, message: "Broken pipe" })`.

Causa: da iOS 26.4 il vecchio pairing "lockdown" (provider TCP su `10.7.0.1:62078`, heartbeat
marco/polo, `tunnel_create_usb`) non funziona attraverso la VPN di loopback: il telefono chiude
subito la connessione. Serve il pairing file **RemotePairing (RPPairing)** e il tunnel
`tunnel_create_rppairing` verso la porta del servizio RemotePairing.

Fonti:

- SideStore issue #1532 e #1720: con pairing lockdown -> `BrokenPipe`; con RPPairing ->
  `tunnel_create_rppairing` funziona.
- iLoaderX (`PairingTargets.swift`): da iOS 26.4 il solo tipo che si collega via VPN di loopback
  e RPPairing.
- SideInstaller (`NOTES.md`): ricetta StikDebug: `rp_pairing_file_read` ->
  `tunnel_create_rppairing(10.7.0.1:49152)` -> `(adapter, handshake)`.
- StikDebug: la porta RemotePairing puo cambiare a ogni riavvio; si trova con Bonjour
  (`_remotepairing._tcp`), con 49152 come ripiego.

Cosa fa ora BackSwipe:

1. `RemotePairingPortResolver` (Swift, `Network`) cerca `_remotepairing._tcp` con `NWBrowser` e
   legge la porta risolta; se non trova nulla usa 49152.
2. `BSConnection connectWithPairingFile:ip:port:` legge il pairing file con
   `rp_pairing_file_read`, chiama `tunnel_create_rppairing` (hostname "BackSwipe") e ottiene
   adapter + handshake RSD. Il codice heartbeat lockdown e stato tolto.
3. Il resto (elenco servizi RSD, display stream, HID) non cambia.

Servono Wi-Fi attiva (per Bonjour), LocalDevVPN attiva e il permesso "Rete locale"
(`NSBonjourServices` con `_remotepairing._tcp` in `Info.plist`).

Build del 27/12/2026 (run 52159489501, commit `c3a57c4`): successo. Nel binario ci sono
`tunnel_create_rppairing` e `rp_pairing_file_read`; in `Info.plist` c'e
`NSBonjourServices = _remotepairing._tcp`. IPA: 788.058 byte, sha256
`123f15c44f2de912f1b0a3192de2d2732ebf82609817e845c754e090d622afc0`. Prova su iPhone: da fare.

### Primo errore dei pulsanti: manca la DDI 27 (27/12/2026)

Con il tunnel RPPairing attivo i due pulsanti hanno dato:

```
Swipe touchscreen fallito: display stream fallito: [21/0] ServiceNotFound
Swipe Indigo edge destro fallito: display stream fallito: [21/0] ServiceNotFound
```

`[21/0]` e `ServiceNotFound`: il telefono non annuncia `com.apple.coredevice.displayservice`.
Non e un problema di codice o di pairing: da iOS 17 in poi i servizi `com.apple.coredevice.*`
(display, HID, screenshot, app, file) sono forniti dai daemon dentro la **Developer Disk Image**
(DDI), non dal sistema. La DDI si smonta a ogni riavvio e va montata di nuovo. Senza DDI il
tunnel RSD espone solo i servizi di base (circa 76) e `displayservice`, `hid.indigo`,
`hid.universalhidservice` e `screencaptureservice` non ci sono.

Fonti: pymobiledevice3, guida troubleshooting ("The `com.apple.coredevice.*` services ... are not
part of iOS: daemons inside the mounted DeveloperDiskImage provide them"); issue pymobiledevice3
#2197 (servizi assenti = DDI vecchia o non montata; con la DDI 27 i servizi RSD passano a 221).

Da iOS 27 la DDI e un **Cryptex1** (`com.apple.MobileAsset.DDI`) e si installa via `cryptexd`.
Si puo montare senza Mac con **StikDebug 3.1.11 o successivo** (installa la DDI cryptex
all'avvio di una sessione JIT); la prima volta serve internet. La DDI resta montata fino a un
aggiornamento o a un reset (non serve rimontarla a ogni riavvio).

Cambi in BackSwipe dopo questo errore:

- I due pulsanti provano **display stream e HID entrambi** e riportano l'esito di tutti i passaggi
  in una riga (`display stream: ... | HID ...: ...`), invece di fermarsi al primo errore.
- Se `displayservice` non c'e, l'app lo dice nella sezione 2 e 4 e disabilita i due pulsanti:
  "Manca la DDI 27 ... montala con StikDebug, poi Disconnetti e Connetti".

Prossimo passo: montare la DDI 27 sul telefono (StikDebug), riconnettersi e riprovare i pulsanti.

#### Prova dopo il primo avviso: ancora 64 servizi (27/12/2026)

Dopo aver riconnesso, BackSwipe mostra `64 servizi attivi`: meno dei ~76 di base e molto meno
dei 221 con la DDI 27. La DDI non e montata. Passi per montarla con StikDebug:

1. Usare **StikDebug 3.2.2** (o 3.1.11 - 3.2.2): usano LocalDevVPN come BackSwipe. La 3.3.0
   (10/12/2026) ha tolto LocalDevVPN e usa Clash Mi (loopback.yaml), quindi non va con questa
   configurazione. Il pairing file per StikDebug si mette con iloader (Manage Pairing File ->
   Place) o da Impostazioni -> Pair a Device in StikDebug.
2. Attivare Wi-Fi con internet, LocalDevVPN e Modalita sviluppatore. Aprire Safari e
   controllare che github.com si apra (la DDI si scarica da GitHub).
3. Aprire StikDebug: al primo avvio scarica e monta la DDI da solo. Se non lo fa, toccare
   `Enable JIT` e scegliere un'app (per esempio BackSwipe); il mount parte prima di
   agganciare l'app. Se compare un errore, Impostazioni -> Advanced -> `Redownload DDI`.
   La DDI resta montata fino a un aggiornamento o a un reset.
4. Chiudere StikDebug, aprire BackSwipe, toccare Disconnetti e poi Connetti. La sezione 4 deve
   mostrare circa 221 servizi e `OK` su `com.apple.coredevice.displayservice`,
   `com.apple.coredevice.hid.universalhidservice` e `com.apple.coredevice.hid.indigo`.

Se StikDebug non monta (errore `DDI Mount Failed` o simile): aggiornare/riscaricare StikDebug
3.2.2, controllare che il pairing file sia quello giusto, poi come ultimo tentativo spegnere e
riaccendere la Modalita sviluppatore con un riavvio (workaround dell'issue StikDebug #478).

Build con questi cambi: run 52166689735 (commit `60da4f7`), successo. IPA 789.917 byte,
sha256 `45176826081754bf4a84f5c9f14fe30bdd210de453f56e7f35f9cc41ad4f0c58`; nel binario c'e
la stringa "Manca la DDI 27".

### Cosa manca per arrivare al BackSwipe del video (27/12/2026)

La descrizione del video (YouTube, 26/12/2026) conferma cosa fa l'app di Stockdroid:
"legge i tocchi su tutto il telefono"; resta attiva in background; funziona dall'orlo destro e
sinistro; provata su iPhone 18 Pro con iOS 27.2 in Note, Gmail, Telegram e Amazon ("quasi
ovunque", con swipe che a volte falliscono); con Apple ID gratuito va reinstallata ogni 7 giorni.

Pezzi che servono e stato attuale:

1. **DDI 27 montata.** Bloccata qui: il telefono mostra 64 servizi (senza DDI). Serve StikDebug
   3.1.11 - 3.2.2 come scritto sopra. Senza DDI non si puo provare nulla di HID.
2. **Mandare il gesto indietro.** Su iPhone il gesto indietro e lo swipe dal **bordo sinistro**
   esatto (x = 0), veloce; il bordo destro non ha un gesto di sistema. Fonti: AXe
   (`docs/device-protocols.md`: edge 1 = left = back), DIYgod/pinky (`docs/notes/ios.md`: "Back
   is a left-edge swipe and works"; lo swipe deve partire da x = 0 e "lift moving", ~250 ms).
   Quindi BackSwipe deve: vedere lo swipe dell'utente dal bordo destro e inviare uno swipe
   sintetico dal bordo sinistro.
   - Nuovo metodo `sendBackSwipeFromLeftEdge` nel ponte: display stream, attesa 0,35 s, client
     HID universale, drag da (0, 32768) a (40000, 32768) = 0% -> 61% della larghezza, 20 passi
     da 10 ms (~0,2 s), rilascio.
   - Nuovo pulsante "Gesto indietro tra 5 secondi": si tocca, si passa a un'altra app
     (Impostazioni > Generali, Note, Telegram) e dopo 5 s parte lo swipe sintetico. Serve a
     vedere l'effetto in un'altra app senza avere ancora il rilevamento.
3. **Restare attiva in background.** Fatto nel codice: `UIBackgroundModes` = `audio` +
   `location`, `BackgroundKeepAlive.swift` (audio silenzioso in loop con AVAudioEngine +
   posizione a bassa precisione con CLLocationManager, come StikDebug 3.2.2), interruttore
   "Resta attiva in background". iOS mostra l'indicatore blu della posizione. Da provare su
   iPhone: BackSwipe deve restare viva e far partire lo swipe dopo il cambio app.
4. **Vedere lo swipe fisico dell'utente mentre e in un'altra app.** E il pezzo non ancora
   risolto. Candidati trovati il 27/12/2026:
   - **AXAudit selection mode**: servizio `com.apple.accessibility.axAuditDaemon.remoteserver`
     (DTX; anche come `.shim.remote` sul tunnel RSD), `deviceInspectorSetMonitoredEventType: 2`
     e il telefono manda `hostInspectorCurrentElementChanged:` sull'elemento sotto il dito (visto
     con un dito vero e con un tap sintetico, note ipb 2026-10-09). Ma su iOS 17+ e in
     particolare su iOS 27 la selection mode **consuma** i tocchi: l'app sotto il dito non li
     riceve (go-ios PR #823, commento in `accessibility_control.go`). Da provare: quali tipi di
     evento (0, 1, 2) sono ammessi da `deviceInspectorSupportedEventTypes`, se il tipo 1 osserva
     senza consumare, e cosa arriva in `hostInspectorNotificationReceived:`.
   - **Accessibilita (`remoteAXService`)**: push dell'albero AX (`clientNeedsAccessibility: YES`,
     come Device Hub); utile per sapere app in primo piano e albero, non manda i tocchi.
   - **syslog / os_trace** durante un tocco fisico: vedere se `backboardd` o `dtuhidd`
     scrivono eventi con coordinate (esperimento 3 sotto).
   - Lettura diretta IOHID (`IOHIDEventSystemClient` tipo Monitor) richiede
     `com.apple.private.hid.client.event-monitor`: un'app firmata con Apple ID gratuito non puo
     averlo.
5. **App senza back nativo** (Gmail apre il menu laterale sul bordo sinistro): nel video lo
   swipe destro torna indietro anche li. Da capire come: forse tap sul pulsante indietro in alto
   a sinistra (via HID, trovato con l'albero AX). Aperto.

Build con gesto indietro e keep-alive: run 52190690747 (commit `37a288a`), successo. IPA 799.390
byte, sha256 `c2f0fdf177ce2cc2dbe73bc44345e81a1a6a5aba4f5eef29628a9a5257d4701d`; nel binario ci sono
`sendBackSwipeFromLeftEdge`, "Gesto indietro tra 5 secondi" e "Resta attiva in background"; in
`Info.plist` `UIBackgroundModes` = `audio`, `location`. Da provare su iPhone dopo il mount della DDI.

### Binding aggiunti a `idevice-ffi`

Tutto e sotto la nuova feature Cargo `display_stream`
(`ffi/src/core_device/hid.rs`, `ffi/src/core_device/display_stream.rs`):

- `display_stream_start(provider, handshake, display_id, &stream)` e
  `display_stream_free(stream)`. Avvia audio + video stream sulla displayservice (stessa
  sequenza di `tools/src/coredevice_stream.rs`), tiene legati due socket UDP e ferma lo stream
  alla chiusura. `display_id` 1 = schermo principale.
- `hid_universal_connect_rsd` / `hid_universal_free`, `hid_universal_drag(handle, x1, y1, x2,
  y2, steps, delay_ms)`.
- `hid_indigo_connect_rsd` / `hid_indigo_free`, `hid_indigo_send_button`,
  `hid_indigo_send_digitizer`. `send_button` non e usato dall'app; `send_digitizer` si, nel
  secondo pulsante di prova.

### Pulsanti di prova nell'app

Due pulsanti nella sezione "4. Prova swipe (HID)", visibili quando la connessione RSD e
attiva. Un tocco esegue la sequenza su un thread di background; mentre una prova e in corso i
pulsanti sono disabilitati.

**1. "Swipe bordo destro: touchscreen"** (metodo A, report touchscreen)

1. `display_stream_start(..., display_id: 1, ...)`
2. attesa di 350 ms (il telefono deve riconoscere le superfici HID come autenticate)
3. `hid_universal_connect_rsd`
4. `hid_universal_drag(64500, 32768 -> 22000, 32768, 24 passi, 10 ms)` (~0,25 s)
5. attesa di 60 ms, poi `hid_universal_free` e `display_stream_free`

Coordinate normalizzate 0..65535: 0 = alto/sinistra, 65535 = basso/destra. 64500 = ~98,4%
(bordo destro), 22000 = ~33,6% (verso il centro), 32768 = ~50% in altezza.

**2. "Swipe bordo destro: Indigo (edge destro)"** (metodo B, per confronto)

1. `display_stream_start(..., display_id: 1, ...)`
2. attesa di 350 ms
3. `hid_indigo_connect_rsd`
4. `hid_indigo_send_digitizer` con edge destro (`DigitizerEdge::Right` = 4, target
   `MainScreen` = 0): evento Start a (0,98, 0,5), 10 eventi Position da 0,98 a 0,35 ogni
   16 ms, evento End a (0,35, 0,5). Coordinate come frazioni dello schermo (0..1), come
   in `pymobiledevice3` e `tools/src/hid.rs`.
5. attesa di 60 ms, poi `hid_indigo_free` e `display_stream_free`

Nota: in `tools/src/hid.rs` il comando `hid indigo swipe` e descritto come "doesn't seem to
work". Per questo il secondo pulsante e una prova: serve a vedere se su iOS 27.2 funziona
o no. Se funziona, `hid_indigo_send_button` puo coprire anche il gesto indietro di sistema
(che il metodo A forse non copre).

Per entrambi: il display stream resta acceso solo per la durata della prova (meno di un
secondo). Lo swipe parte mentre BackSwipe e in primo piano: l'effetto dipende dall'app in primo
piano. Nel log compare "Swipe <metodo> inviato" oppure "Swipe <metodo> fallito: <errore>".

### Cosa e stato tolto (semplificazione)

- `hid_universal_tap`, `hid_universal_send_touchscreen`, `hid_universal_list_surfaces` con
  `HidSurfaceC`: non servivano al pulsante di prova.
- I due pulsanti separati di sessione ("Avvia stream + HID" / "Chiudi sessione tocco"): ora
  stream e client HID si aprono e si chiudono dentro la stessa chiamata di prova.

## Limiti reali del display stream

- **Camera e microfono**: iOS non avvia il mirroring se un'app in primo piano usa camera o
  microfono; mentre il mirroring e attivo, camera e microfono non registrano (guida
  screen-mirroring di pymobiledevice3). Per questo la prova apre lo stream solo per il gesto.
  Un'app sempre in ascolto avrebbe questo problema.
- **DDI 27**: senza la Developer Disk Image di Xcode 27 montata, `dtuhidd`, `displayservice` e
  `universalhidservice` non compaiono nell'elenco RSD. Errore tipico: `[21/0] ServiceNotFound`.
  Su iOS 27 la DDI e un cryptex; si monta per esempio con StikDebug 3.1.11+.
- **Nessuna conferma**: i report HID non hanno risposta. "Inviato" non vuol dire "eseguito".
- **Aggiornamenti iOS**: i servizi sono privati e possono cambiare.
- **Background**: l'app in secondo piano viene sospesa; il keep-alive manca.

## Esperimenti aperti (lettura dei tocchi)

Servono: iPhone con iOS 27.2 o successivo, Mac con Xcode 27 (DDI 27), LocalDevVPN, pairing file.

1. Aprire display stream + `universalhidservice` e sniffare il traffico RemoteXPC
   (`pymobiledevice3` ha `misc/remotexpc_sniffer.py`) mentre si fa uno swipe fisico in Note.
   Cercare messaggi telefono -> host oltre a video/audio.
2. Provare `resetGestureState` / `createService` sul servizio HID universale: vedere se qualche
   richiesta abilita la ricezione di input report (non documentata in nessuna libreria).
3. Leggere il syslog (`syslog_relay`) durante un tocco fisico: vedere se `dtuhidd` registra
   eventi del touchscreen reale.
4. Provare una sessione XCTest self-runner (come TouchSynthesis): le API pubbliche di XCUITest
   non espongono i tocchi fisici, ma vale la pena controllare.

Se 1-3 non mostrano nulla, la lettura non esiste sui canali noti: BackSwipe usa un canale
privato non pubblicato, oppure il video esagera.

## Stato delle fasi

| Fase | Cosa serve | Stato |
| --- | --- | --- |
| 1. Tunnel + servizi | pairing file RPPairing, LocalDevVPN, Bonjour per la porta, `tunnel_create_rppairing`, RSD | Fatto nel codice; su iPhone il vecchio lockdown dava `Broken pipe`, RPPairing da riprovare |
| 2. Inviare lo swipe | binding FFI + pulsanti di prova (gesto indietro da sinistra, touchscreen, Indigo) + DDI 27 montata | Nel codice c'e anche il gesto indietro (`sendBackSwipeFromLeftEdge`, pulsante "Gesto indietro tra 5 secondi"); su iPhone il tunnel funziona ma i pulsanti danno `ServiceNotFound` perche la DDI 27 non e montata. Da riprovare dopo il mount |
| 3. Capire quando l'utente striscia | canale di lettura tocchi | **Non trovato**; candidato AXAudit selection mode (ma consuma i tocchi) |
| 4. Restare attiva in background | background mode `audio` + `location` + keep-alive | Fatto nel codice (`BackgroundKeepAlive.swift`); da provare su iPhone |

Piste per la fase 3, se nessun esperimento funziona:

- (a) innesco alternativo che non richiede di leggere lo schermo: difficile, iOS non permette a
  terzi di rimappare gesti di sistema (Back Tap, AssistiveTouch);
- (b) canale privato non documentato (da scoprire con gli esperimenti sopra);
- (c) iPhone con iOS vecchio + TrollStore/jailbreak: non vale per iOS 27.

## Fonti

- idevice, HID: <https://github.com/jkcoxson/idevice/blob/master/idevice/src/services/core_device/hid.rs>
- idevice, docs HID: <https://docs.rs/idevice/latest/idevice/services/core_device/hid/index.html>
- pymobiledevice3, HID: <https://github.com/doronz88/pymobiledevice3/blob/master/pymobiledevice3/remote/core_device/hid_service.py>
- go-ios, PR HID: <https://github.com/danielpaulus/go-ios/pull/849>
- pymobiledevice3, screen mirroring: <https://raw.githubusercontent.com/doronz88/pymobiledevice3/master/docs/guides/screen-mirroring.md>
- issue DDI iOS 27.2.1: <https://github.com/doronz88/pymobiledevice3/issues/2197>
- TouchSynthesis (self-runner XCTest): <https://github.com/willfaust/TouchSynthesis>
