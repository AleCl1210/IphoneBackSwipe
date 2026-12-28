# IphoneBackSwipe

Obiettivo: un'app per iPhone che aggiunge lo swipe "indietro" da entrambi i bordi dello schermo, come il gesto back di Android, in tutte le app.

Ispirata al video di Stockdroid: <https://www.youtube.com/shorts/CdFh74Ct4eE>

> **Stato del progetto:** app in `BackSwipe/` (ponte Objective-C su `idevice` +
> app SwiftUI + workflow GitHub Actions). L'IPA e compilato da GitHub Actions ed e stato
> installato su un iPhone con iOS 27. Il tunnel RPPairing funziona; i pulsanti danno
> `ServiceNotFound` perche manca la DDI 27 (il telefono mostra 64 servizi invece di ~221):
> va montata con StikDebug 3.2.2. Nell'IPA nuovo (run 52190690747, commit `37a288a`) c'e
> anche il gesto indietro sintetico (swipe dal bordo sinistro) e il keep-alive in background;
> da reinstallare e provare dopo il mount della DDI.
> Ricerca sul canale tocchi: [docs/ios27-swipe-detection.md](docs/ios27-swipe-detection.md).

---

## 1. Cosa dice il video (riassunto)

- L'app si chiama **BackSwipe**, non e pubblica: ogni persona deve crearne una copia da se.
- Funziona **senza jailbreak**, su iPhone aggiornato (nel video: iOS 27.2).
- L'idea: un'app iOS non puo toccare altre app. Ma un computer con gli strumenti di sviluppo si.
  Quindi l'iPhone si collega a se stesso e finge di essere quel computer.
- Passi mostrati nel video:
  1. Attivare la **Modalita sviluppatore** (Impostazioni > Privacy e sicurezza).
  2. Sul Mac aprire **Xcode** (gratis) e accedere con il proprio Apple ID.
  3. Sull'iPhone attivare **LocalDevVPN**, la VPN che collega il telefono a se stesso.
     Apple l'ha tolta dall'App Store; chi la aveva la trova in "Acquisti".
  4. Creare l'app partendo da **idevice** di jkcoxson su GitHub.
  5. Installarla con cavo e autorizzarla in Impostazioni > Generali > VPN e gestione dispositivo.
  6. Dal Mac creare la **chiave di pairing** e inserirla nell'app.
  7. Aprire BackSwipe, scollegare il cavo: resta attiva in secondo piano.
- Limiti dichiarati nel video:
  - Con un Apple ID gratuito l'app va reinstallata ogni **7 giorni**.
  - Ogni tanto uno swipe non funziona.
  - Un aggiornamento di iOS puo bloccare tutto.
  - Legge i tocchi su tutto il telefono: mai installare l'app di uno sconosciuto.
- Nel video lo swipe vero viene riconosciuto dal telefono e l'app lo "rimanda" come gesto back.
- Il telefono che il creatore ha usato e iOS 27.2: la parte che tocca il sistema (HID) richiede
  iOS 27 o successivo.

## 2. Come e fatta l'app (architettura)

Pezzi necessari:

| Pezzo | A cosa serve | Progetto aperto di riferimento |
| --- | --- | --- |
| `idevice` (Rust) | Parla con i servizi interni di iOS: lockdown, tunnel CoreDevice, HID | <https://github.com/jkcoxson/idevice> |
| Tunnel su se stesso | L'app raggiunge `10.7.0.1` (servizio RemotePairing, porta 49152 o via Bonjour) e i servizi RSD | LocalDevVPN (app esterna) |
| Pairing file | Chiave che autorizza il telefono a fidarsi di se stesso: serve il formato RemotePairing (RPPairing) | iloader / StikDebug |
| Iniezione tocco | Manda un tocco sintetico "bordo -> centro" che iOS legge come gesto back | `core_device/hid.rs` di idevice, oppure XCTest come in TouchSynthesis |
| Rilevamento swipe | Capire che l'utente ha strisciato dal bordo mentre e in un'altra app | da verificare (vedi sotto) |
| App SwiftUI | Interfaccia: importa pairing file, avvia/ferma, sta in secondo piano | TouchSynthesis, StikDebug |

Progetti aperti utili da cui partire:

- <https://github.com/willfaust/TouchSynthesis> - app iOS che fa da sola da "runner" XCTest e
  sintetizza tocchi e swipe sul telefono, senza Mac e senza jailbreak (iOS 26+). E la base piu
  vicina a BackSwipe.
- <https://github.com/StikDebug/StikDebug> - tunneI + pairing + uso di `idevice` su telefono.
- <https://github.com/jkcoxson/idevice> - libreria Rust; contiene `UniversalHidServiceClient`
  (`com.apple.coredevice.hid.universalhidservice`) e `IndigoHidClient`. Su iOS 27 i tocchi
  sintetici passano solo se c'e anche un flusso video (display stream) attivo.

### Punto aperto: come l'app vede lo swipe fatto in un'altra app

Risposta dalla ricerca (dettagli e fonti in [docs/ios27-swipe-detection.md](docs/ios27-swipe-detection.md)):

- **Inviare** tocchi a tutto il sistema si puo: CoreDevice HID di iOS 27
  (`universalhidservice` / `indigo`), con un flusso video attivo. In `idevice` i metodi sono
  solo `send_*`.
- **Leggere** i tocchi fisici fatti in un'altra app: con i canali noti, no. Il telefono non
  manda eventi di ritorno (nessun ack, nessun flusso di input); il display stream e solo
  video/audio.
- Il video dice "legge i tocchi su tutto il telefono" ma non mostra il meccanismo e BackSwipe
  non e pubblico. Gli esperimenti per verificarlo su un iPhone reale sono nella nota.

## 3. Come si compila (serve un Mac o GitHub Actions)

Serve macOS con Xcode 27 o successivo, XcodeGen e Rust (`rustup target add aarch64-apple-ios`).
Lo script `scripts/build-idevice.sh` di TouchSynthesis compila `libidevice_ffi.a` per iOS.
Poi `xcodegen generate` e `xcodebuild -sdk iphoneos build`.

Alternativa senza Mac: un workflow di GitHub Actions su runner `macos-*` che genera un IPA
**non firmato** (come fa StikDebug con `CODE_SIGNING_ALLOWED=NO`).

Io (l'agente) giro su Linux: non posso compilare ne firmare un'app iOS qui.

## 4. Firma: perche 7 giorni e cosa si puo fare

### Cosa non posso fare

- Non posso firmare l'app al posto tuo: la firma vale solo con **il tuo account Apple**.
- Non esiste un modo legale per far scadere "mai" una firma con un Apple ID gratuito: e una
  regola di Apple, non un problema tecnico.
- Non pubblico e non posso pubblicare l'app sull'App Store (usa API private).

### Opzioni reali

| Opzione | Scadenza | Pro | Contro |
| --- | --- | --- | --- |
| Apple ID gratuito + Xcode | 7 giorni | Gratis | Reinstallazione ogni 7 giorni |
| Apple ID gratuito + SideStore / AltStore | 7 giorni, ma rinnovo **automatico** via Wi-Fi | Gratis, niente cavo dopo il setup | Sempre account gratuito, puo fallire; 3 app per volta |
| **Apple Developer Program** (99 $/anno) | Fino a 1 anno | Una firma, poi niente per ~1 anno | Costa; rinnovo annuale |
| TrollStore | Permanente | Nessuna scadenza | Solo iOS 14.0-16.6.1 / 17.0: non vale su iOS recenti |
| Certificati "enterprise" o siti di firma | Variabile | Sembra gratis | Contro i termini Apple, revocati senza preavviso, rischiosi |

Con un iPhone su iOS 27 il TrollStore non e disponibile. La scelta pratica e:

- **gratis:** SideStore con rinnovo automatico (7 giorni gestiti da solo);
- **senza scadenza settimanale:** Apple Developer Program a 99 $/anno, firma valida 1 anno.

Se si sceglie il programma a pagamento, il flusso e: creare certificato e profilo nel portale
Apple, firmare l'IPA con essi (Xcode, o `iloader`/SideStore), installare. Dopo, l'app resta
valida circa un anno.

## 5. Sicurezza

- Il pairing file da accesso completo al telefono: **non condividerlo** e non allegarlo a
  ticket o chat.
- L'app richiede la Modalita sviluppatore e LocalDevVPN attiva.
- Non installare app di questo tipo fatte da sconosciuti.

## 6. Cosa c'e nel repo e prossimi passi

Gia presente:

- `BackSwipe/` - app SwiftUI + ponte Objective-C `Bridge/IdeviceBridge.m` che usa `idevice-ffi`:
  pairing file RPPairing, tunnel RemotePairing (`tunnel_create_rppairing`) verso `10.7.0.1`
  (porta trovata con Bonjour, ripiego 49152), handshake RSD ed elenco servizi. Sezione
  "Prova swipe (HID)": un pulsante "Gesto indietro tra 5 secondi" (swipe sintetico dal bordo
  sinistro, il vero gesto indietro di iOS, da provare in un'altra app) e due pulsanti di prova
  che inviano uno swipe dal bordo destro verso il centro: il primo con i report touchscreen
  (`universalhidservice`), il secondo con gli eventi Indigo (edge destro), per confronto.
- `BackSwipe/App/BackgroundKeepAlive.swift` + `UIBackgroundModes` (`audio`, `location`) in
  `Info.plist`: audio silenzioso in loop e posizione a bassa precisione (come StikDebug) per
  restare attiva quando si cambia app; interruttore "Resta attiva in background".
- `patches/idevice-ffi-hid-display.patch` - binding FFI aggiunti a `idevice-ffi`: HID
  (`universalhidservice`, `indigo`) e display stream (`display_stream_start`/`free`).
- `scripts/build-idevice.sh` - applica la patch e compila `libidevice_ffi.a` per iOS.
- `.github/workflows/build-ipa.yml` - crea un IPA non firmato su runner `macos-15-intel`
  (l'artefatto `BackSwipe-unsigned-ipa` si scarica dalla pagina Actions della run; scade dopo
  90 giorni).
- `docs/ios27-swipe-detection.md` - ricerca sul canale dei tocchi.
- `vendor/idevice` - submodule di jkcoxson/idevice.

Prossimi passi:

1. **Montare la DDI 27 sull'iPhone** (Developer Disk Image). Su iPhone la connessione RPPairing
   ora funziona, ma i pulsanti danno `display stream fallito: [21/0] ServiceNotFound`: i servizi
   display e HID vivono dentro la DDI e senza DDI il telefono non li annuncia. Dopo la prima
   riconnessione BackSwipe mostra ancora `64 servizi attivi`, quindi la DDI non e montata. Da
   iOS 27 la DDI e un cryptex: si monta senza Mac con StikDebug 3.1.11 - 3.2.2 (serve internet
   la prima volta; la 3.3.0 non usa piu LocalDevVPN). In StikDebug: Wi-Fi e LocalDevVPN attive,
   poi `Enable JIT` su un'app per far partire il mount; se serve, Impostazioni -> Advanced ->
   `Redownload DDI`. Resta montata fino a un aggiornamento o a un reset.
2. Con la DDI montata e l'IPA nuovo: aprire BackSwipe, Connetti (la sezione 4 deve mostrare
   circa 221 servizi e `OK` su `displayservice`, `universalhidservice` e `hid.indigo`), attivare
   "Resta attiva in background", toccare "Gesto indietro tra 5 secondi" e passare a
   Impostazioni > Generali (o Note, Telegram): dopo 5 s la pagina deve tornare indietro.
   Se funziona, provare anche i due pulsanti "Swipe bordo destro".
3. Trovare il canale per leggere lo swipe fisico dell'utente nelle altre app (candidato: AXAudit
   selection mode, ma su iOS 27 consuma i tocchi; esperimenti nella nota) e capire come fare il
   back nelle app senza gesto nativo (Gmail).
4. Firmare l'IPA con il proprio account e installarlo (vedi paragrafo 4).
