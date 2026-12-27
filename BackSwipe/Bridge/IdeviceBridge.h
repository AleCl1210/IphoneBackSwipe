#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Connessione del telefono a se stesso tramite la libreria idevice.
///
/// Flusso: pairing file -> provider TCP (10.7.0.1:62078 via LocalDevVPN)
/// -> heartbeat marco/polo in background -> tunnel CoreDeviceProxy
/// (tunnel_create_usb) -> handshake RSD -> elenco dei servizi RSD.
///
/// I metodi bloccano: chiamarli da un thread di background.
@interface BSConnection : NSObject

/// YES quando il tunnel e l'handshake RSD sono attivi.
@property (nonatomic, readonly, getter=isConnected) BOOL connected;

/// Nomi dei servizi RSD annunciati dal telefono (es. com.apple.coredevice...).
@property (nonatomic, copy, readonly) NSArray<NSString *> *serviceNames;

/// Descrizioni delle superfici HID lette dopo startTouchSession
/// (es. "[257] CoreDevice touchscreen(nil) (usage 0/0)").
@property (nonatomic, copy, readonly) NSArray<NSString *> *hidSurfaceDescriptions;

/// Avvia la connessione. Restituisce nil se ok, oppure il messaggio di errore.
- (nullable NSString *)connectWithPairingFile:(NSString *)pairingPath
                                           ip:(NSString *)ip
                                         port:(uint16_t)port;

/// Chiude sessione HID, tunnel, heartbeat e provider.
- (void)disconnect;

/// Avvia il display stream (serve ad autenticare i tocchi sintetici) e si
/// collega a com.apple.coredevice.hid.universalhidservice.
/// Restituisce nil se ok, oppure il messaggio di errore.
- (nullable NSString *)startTouchSession;

/// Invia uno swipe sintetico dal bordo destro verso il centro dello schermo.
/// Restituisce nil se inviato, oppure il messaggio di errore.
- (nullable NSString *)swipeBackFromRightEdge;

/// Chiude la sessione HID e ferma il display stream.
- (void)stopTouchSession;

@end

NS_ASSUME_NONNULL_END
