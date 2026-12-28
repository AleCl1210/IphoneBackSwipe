#import "IdeviceBridge.h"
#import "idevice.h"

#import <arpa/inet.h>
#import <netinet/in.h>
#import <stdlib.h>
#import <string.h>

static NSString *BSErrorMessage(IdeviceFfiError *err) {
    if (err == NULL) {
        return @"errore sconosciuto";
    }
    NSString *msg = [NSString stringWithFormat:@"[%d/%d] %s",
                     err->code,
                     err->sub_code,
                     err->message != NULL ? err->message : "?"];
    idevice_error_free(err);
    return msg;
}

@implementation BSConnection {
    AdapterHandle *_adapter;
    RsdHandshakeHandle *_handshake;
    NSArray<NSString *> *_serviceNames;
}

- (BOOL)isConnected {
    return _handshake != NULL;
}

- (NSArray<NSString *> *)serviceNames {
    return _serviceNames != nil ? _serviceNames : @[];
}

- (nullable NSString *)connectWithPairingFile:(NSString *)pairingPath
                                           ip:(NSString *)ip
                                         port:(uint16_t)port {
    [self disconnect];

    // 1. Pairing file RPPairing (RemotePairing). Su iOS 26.4+ e iOS 27 il vecchio
    //    pairing lockdown (porta 62078) viene chiuso subito dal telefono.
    RpPairingFileHandle *pairingFile = NULL;
    IdeviceFfiError *err = rp_pairing_file_read(pairingPath.fileSystemRepresentation, &pairingFile);
    if (err != NULL) {
        return [@"pairing file RPPairing non valido: " stringByAppendingString:BSErrorMessage(err)];
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    if (inet_pton(AF_INET, ip.UTF8String, &addr.sin_addr) != 1) {
        rp_pairing_file_free(pairingFile);
        return [NSString stringWithFormat:@"indirizzo IP non valido: %@", ip];
    }

    // 2. Tunnel RemotePairing (pair-verify + tunnel TLS-PSK) e handshake RSD.
    AdapterHandle *adapter = NULL;
    RsdHandshakeHandle *handshake = NULL;
    err = tunnel_create_rppairing((const idevice_sockaddr *)&addr,
                                  (idevice_socklen_t)sizeof(addr),
                                  "BackSwipe",
                                  pairingFile,
                                  NULL,
                                  NULL,
                                  &adapter,
                                  &handshake);
    rp_pairing_file_free(pairingFile);
    if (err != NULL) {
        return [@"tunnel RPPairing fallito: " stringByAppendingString:BSErrorMessage(err)];
    }
    _adapter = adapter;
    _handshake = handshake;

    // 3. Elenco dei servizi RSD annunciati dal telefono.
    CRsdServiceArray *services = NULL;
    err = rsd_get_services(_handshake, &services);
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if (err != NULL) {
        idevice_error_free(err);
    } else if (services != NULL) {
        for (size_t i = 0; i < services->count; i++) {
            CRsdService *service = &services->services[i];
            if (service->name != NULL) {
                NSString *name = [NSString stringWithUTF8String:service->name];
                if (name != nil) {
                    [names addObject:name];
                }
            }
        }
        rsd_free_services(services);
    }
    _serviceNames = [names sortedArrayUsingSelector:@selector(compare:)];

    return nil;
}

- (nullable NSString *)swipeTouchscreenFromX:(uint16_t)startX
                                          toX:(uint16_t)endX
                                            y:(uint16_t)y
                                        steps:(uint32_t)steps
                                      delayMs:(uint64_t)delayMs {
    if (_adapter == NULL || _handshake == NULL) {
        return @"non connesso al telefono";
    }

    NSMutableArray<NSString *> *problems = [NSMutableArray array];
    IdeviceFfiError *err = NULL;

    // 1. Display stream: senza stream attivo il telefono scarta i tocchi sintetici.
    //    Se il servizio manca (DDI 27 non montata) si continua lo stesso: cosi il
    //    log mostra lo stato di entrambi i servizi, non solo del primo.
    MediaStreamHandle *stream = NULL;
    err = display_stream_start(_adapter, _handshake, 1, &stream);
    if (err != NULL) {
        [problems addObject:[@"display stream: " stringByAppendingString:BSErrorMessage(err)]];
    } else {
        // Il telefono deve riconoscere le superfici HID come autenticate.
        [NSThread sleepForTimeInterval:0.35];
    }

    // 2. Client HID universale (superficie 257 = touchscreen principale).
    UniversalHidHandle *hid = NULL;
    err = hid_universal_connect_rsd(_adapter, _handshake, &hid);
    if (err != NULL) {
        [problems addObject:[@"HID universalhidservice: " stringByAppendingString:BSErrorMessage(err)]];
    } else {
        // 3. Drag: coordinate normalizzate 0..65535 (0 = alto/sinistra, 65535 = basso/destra).
        err = hid_universal_drag(hid, startX, y, endX, y, steps, delayMs);
        if (err != NULL) {
            [problems addObject:[@"invio swipe: " stringByAppendingString:BSErrorMessage(err)]];
        }

        // 4. Lascia arrivare il rilascio del dito, poi chiudi il client.
        [NSThread sleepForTimeInterval:0.06];
        hid_universal_free(hid);
    }

    if (stream != NULL) {
        display_stream_free(stream);
    }
    return problems.count > 0 ? [problems componentsJoinedByString:@" | "] : nil;
}

- (nullable NSString *)sendTestSwipeFromRightEdge {
    // Bordo destro (~98,4%) verso il centro (~33,6%), ~0,25 s.
    return [self swipeTouchscreenFromX:64500 toX:22000 y:32768 steps:24 delayMs:10];
}

- (nullable NSString *)sendBackSwipeFromLeftEdge {
    // Gesto indietro di sistema: parte dal bordo sinistro esatto (x = 0) e va
    // verso destra (~61% della larghezza) in ~0,2 s, abbastanza veloce da
    // essere letto come "fling" e far scattare il back.
    return [self swipeTouchscreenFromX:0 toX:40000 y:32768 steps:20 delayMs:10];
}

- (nullable NSString *)sendTestSwipeWithIndigoFromRightEdge {
    if (_adapter == NULL || _handshake == NULL) {
        return @"non connesso al telefono";
    }

    NSMutableArray<NSString *> *problems = [NSMutableArray array];
    IdeviceFfiError *err = NULL;

    // 1. Display stream: senza stream attivo il telefono scarta gli eventi HID.
    //    Se il servizio manca si continua lo stesso per vedere anche lo stato di Indigo.
    MediaStreamHandle *stream = NULL;
    err = display_stream_start(_adapter, _handshake, 1, &stream);
    if (err != NULL) {
        [problems addObject:[@"display stream: " stringByAppendingString:BSErrorMessage(err)]];
    } else {
        [NSThread sleepForTimeInterval:0.35];
    }

    // 2. Client Indigo.
    IndigoHidHandle *indigo = NULL;
    err = hid_indigo_connect_rsd(_adapter, _handshake, &indigo);
    if (err != NULL) {
        [problems addObject:[@"HID indigo: " stringByAppendingString:BSErrorMessage(err)]];
    } else {
        // 3. Swipe Indigo con edge destro. Coordinate come frazioni dello schermo (0..1).
        const double startX = 0.98;
        const double endX = 0.35;
        const double y = 0.5;
        const uint64_t edgeRight = 4;   // DigitizerEdge::Right
        const uint64_t eventStart = 0;  // DigitizerEventType::Start
        const uint64_t eventPosition = 1;
        const uint64_t eventEnd = 2;
        const int steps = 10;           // come tools/src/hid.rs: 10 passi da 16 ms

        err = hid_indigo_send_digitizer(indigo, startX, y, eventStart, edgeRight, 0);
        for (int i = 1; i <= steps && err == NULL; i++) {
            double t = (double)i / (double)(steps + 1);
            double x = startX + (endX - startX) * t;
            err = hid_indigo_send_digitizer(indigo, x, y, eventPosition, edgeRight, 0);
            [NSThread sleepForTimeInterval:0.016];
        }
        if (err == NULL) {
            err = hid_indigo_send_digitizer(indigo, endX, y, eventEnd, edgeRight, 0);
        }
        if (err != NULL) {
            [problems addObject:[@"invio swipe Indigo: " stringByAppendingString:BSErrorMessage(err)]];
        }

        // 4. Lascia arrivare l'ultimo evento, poi chiudi il client.
        [NSThread sleepForTimeInterval:0.06];
        hid_indigo_free(indigo);
    }

    if (stream != NULL) {
        display_stream_free(stream);
    }
    return problems.count > 0 ? [problems componentsJoinedByString:@" | "] : nil;
}

- (void)disconnect {
    if (_handshake != NULL) {
        rsd_handshake_free(_handshake);
        _handshake = NULL;
    }
    if (_adapter != NULL) {
        adapter_free(_adapter);
        _adapter = NULL;
    }
    _serviceNames = @[];
}

- (void)dealloc {
    [self disconnect];
}

@end
