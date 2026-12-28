#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Connessione del telefono a se stesso tramite la libreria idevice.
///
/// Flusso: pairing file RPPairing (RemotePairing) -> tunnel_create_rppairing
/// verso 10.7.0.1 sulla porta RemotePairing (49152 o quella annunciata via
/// Bonjour, via LocalDevVPN) -> handshake RSD -> elenco dei servizi RSD.
/// Su iOS 26.4+ il vecchio pairing lockdown (porta 62078) viene chiuso subito
/// dal telefono (Broken pipe).
///
/// I metodi bloccano: chiamarli da un thread di background.
@interface BSConnection : NSObject

/// YES quando il tunnel e l'handshake RSD sono attivi.
@property (nonatomic, readonly, getter=isConnected) BOOL connected;

/// Nomi dei servizi RSD annunciati dal telefono (es. com.apple.coredevice...).
@property (nonatomic, copy, readonly) NSArray<NSString *> *serviceNames;

/// Avvia la connessione. `port` e la porta del servizio RemotePairing del
/// telefono. Restituisce nil se ok, oppure il messaggio di errore.
- (nullable NSString *)connectWithPairingFile:(NSString *)pairingPath
                                           ip:(NSString *)ip
                                         port:(uint16_t)port;

/// Chiude handshake RSD e tunnel.
- (void)disconnect;

/// Prova di iniezione completa: avvia il display stream (serve ad autenticare i
/// tocchi sintetici), aspetta che il telefono riconosca le superfici HID, si
/// collega a com.apple.coredevice.hid.universalhidservice, invia uno swipe dal
/// bordo destro verso il centro e chiude stream e client HID.
/// Restituisce nil se lo swipe e stato inviato, oppure il messaggio di errore.
- (nullable NSString *)sendTestSwipeFromRightEdge;

/// Seconda prova, da confrontare con la prima: stessa sequenza (display stream,
/// attesa, chiusura) ma usa il servizio Indigo con edge destro
/// (IndigoDigitizerEvent: start, 10 posizioni, end).
/// Restituisce nil se gli eventi sono stati inviati, oppure il messaggio di errore.
- (nullable NSString *)sendTestSwipeWithIndigoFromRightEdge;

/// Gesto "indietro" vero e proprio: display stream + client HID universale,
/// poi swipe dal bordo sinistro esatto (x = 0) verso destra (~61% della
/// larghezza) in ~0,2 s. Su iOS il gesto indietro e lo swipe dal bordo
/// sinistro: il bordo destro non ha un gesto di sistema, quindi BackSwipe
/// trasformera lo swipe destro dell'utente in questo swipe sinistro.
/// Restituisce nil se lo swipe e stato inviato, oppure il messaggio di errore.
- (nullable NSString *)sendBackSwipeFromLeftEdge;

@end

NS_ASSUME_NONNULL_END
