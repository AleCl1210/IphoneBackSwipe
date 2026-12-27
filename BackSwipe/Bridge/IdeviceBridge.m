#import "IdeviceBridge.h"
#import "idevice.h"

#import <arpa/inet.h>
#import <netinet/in.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>

/// Stato del thread di heartbeat. Il thread libera client e contesto da solo,
/// cosi disconnect non libera memoria ancora in uso.
typedef struct {
    HeartbeatClientHandle *client;
    atomic_bool stop;
} BSHeartbeatContext;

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
    IdeviceProviderHandle *_provider;
    AdapterHandle *_adapter;
    RsdHandshakeHandle *_handshake;
    BSHeartbeatContext *_heartbeat;
    NSArray<NSString *> *_serviceNames;
}

- (BOOL)isConnected {
    return _handshake != NULL;
}

- (NSArray<NSString *> *)serviceNames {
    return _serviceNames != nil ? _serviceNames : @[];
}

// Ciclo marco/polo: tiene viva la sessione con lockdownd in background.
+ (void)heartbeatLoop:(NSValue *)boxed {
    BSHeartbeatContext *ctx = (BSHeartbeatContext *)[boxed pointerValue];
    uint64_t interval = 15;

    while (!atomic_load(&ctx->stop)) {
        uint64_t newInterval = 0;
        IdeviceFfiError *err = heartbeat_get_marco(ctx->client, interval, &newInterval);
        if (err != NULL) {
            idevice_error_free(err);
            break;
        }
        if (atomic_load(&ctx->stop)) {
            break;
        }
        err = heartbeat_send_polo(ctx->client);
        if (err != NULL) {
            idevice_error_free(err);
            break;
        }
        interval = newInterval + 5;
    }

    heartbeat_client_free(ctx->client);
    free(ctx);
}

- (nullable NSString *)connectWithPairingFile:(NSString *)pairingPath
                                           ip:(NSString *)ip
                                         port:(uint16_t)port {
    [self disconnect];

    IdevicePairingFile *pairingFile = NULL;
    IdeviceFfiError *err = idevice_pairing_file_read(pairingPath.fileSystemRepresentation, &pairingFile);
    if (err != NULL) {
        return [@"pairing file non valido: " stringByAppendingString:BSErrorMessage(err)];
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    if (inet_pton(AF_INET, ip.UTF8String, &addr.sin_addr) != 1) {
        idevice_pairing_file_free(pairingFile);
        return [NSString stringWithFormat:@"indirizzo IP non valido: %@", ip];
    }

    // Su successo il pairing file viene consumato dal provider.
    IdeviceProviderHandle *provider = NULL;
    err = idevice_tcp_provider_new((idevice_sockaddr *)&addr, pairingFile, "BackSwipe", &provider);
    if (err != NULL) {
        idevice_pairing_file_free(pairingFile);
        return [@"provider TCP fallito: " stringByAppendingString:BSErrorMessage(err)];
    }
    _provider = provider;

    HeartbeatClientHandle *heartbeat = NULL;
    err = heartbeat_connect(_provider, &heartbeat);
    if (err != NULL) {
        NSString *msg = BSErrorMessage(err);
        [self disconnect];
        return [@"heartbeat fallito: " stringByAppendingString:msg];
    }

    BSHeartbeatContext *ctx = calloc(1, sizeof(BSHeartbeatContext));
    if (ctx == NULL) {
        heartbeat_client_free(heartbeat);
        [self disconnect];
        return @"memoria esaurita";
    }
    ctx->client = heartbeat;
    atomic_init(&ctx->stop, false);
    _heartbeat = ctx;
    [NSThread detachNewThreadSelector:@selector(heartbeatLoop:)
                             toTarget:[BSConnection class]
                           withObject:[NSValue valueWithPointer:ctx]];

    AdapterHandle *adapter = NULL;
    RsdHandshakeHandle *handshake = NULL;
    err = tunnel_create_usb(_provider, &adapter, &handshake);
    if (err != NULL) {
        NSString *msg = BSErrorMessage(err);
        [self disconnect];
        return [@"tunnel CoreDevice fallito: " stringByAppendingString:msg];
    }
    _adapter = adapter;
    _handshake = handshake;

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

- (nullable NSString *)sendTestSwipeFromRightEdge {
    if (_adapter == NULL || _handshake == NULL) {
        return @"non connesso al telefono";
    }

    // 1. Display stream: senza stream attivo il telefono scarta i tocchi sintetici.
    MediaStreamHandle *stream = NULL;
    IdeviceFfiError *err = display_stream_start(_adapter, _handshake, 1, &stream);
    if (err != NULL) {
        return [@"display stream fallito: " stringByAppendingString:BSErrorMessage(err)];
    }

    // 2. Il telefono deve riconoscere le superfici HID come autenticate.
    [NSThread sleepForTimeInterval:0.35];

    // 3. Client HID universale (superficie 257 = touchscreen principale).
    UniversalHidHandle *hid = NULL;
    err = hid_universal_connect_rsd(_adapter, _handshake, &hid);
    if (err != NULL) {
        NSString *message = BSErrorMessage(err);
        display_stream_free(stream);
        return [@"HID universalhidservice fallito: " stringByAppendingString:message];
    }

    // 4. Swipe: coordinate normalizzate 0..65535 (0 = alto/sinistra, 65535 = basso/destra).
    const uint16_t startX = 64500;  // ~98,4%: vicino al bordo destro
    const uint16_t endX = 22000;    // ~33,6%: verso il centro dello schermo
    const uint16_t y = 32768;       // ~50% dell'altezza
    const uint32_t steps = 24;      // ~0,25 s in tutto
    const uint64_t delayMs = 10;

    err = hid_universal_drag(hid, startX, y, endX, y, steps, delayMs);
    NSString *result = nil;
    if (err != NULL) {
        result = [@"invio swipe fallito: " stringByAppendingString:BSErrorMessage(err)];
    }

    // 5. Lascia arrivare il rilascio del dito, poi chiudi tutto.
    [NSThread sleepForTimeInterval:0.06];
    hid_universal_free(hid);
    display_stream_free(stream);
    return result;
}

- (nullable NSString *)sendTestSwipeWithIndigoFromRightEdge {
    if (_adapter == NULL || _handshake == NULL) {
        return @"non connesso al telefono";
    }

    // 1. Display stream: senza stream attivo il telefono scarta gli eventi HID.
    MediaStreamHandle *stream = NULL;
    IdeviceFfiError *err = display_stream_start(_adapter, _handshake, 1, &stream);
    if (err != NULL) {
        return [@"display stream fallito: " stringByAppendingString:BSErrorMessage(err)];
    }

    // 2. Il telefono deve riconoscere le superfici HID come autenticate.
    [NSThread sleepForTimeInterval:0.35];

    // 3. Client Indigo.
    IndigoHidHandle *indigo = NULL;
    err = hid_indigo_connect_rsd(_adapter, _handshake, &indigo);
    if (err != NULL) {
        NSString *message = BSErrorMessage(err);
        display_stream_free(stream);
        return [@"HID indigo fallito: " stringByAppendingString:message];
    }

    // 4. Swipe Indigo con edge destro. Coordinate come frazioni dello schermo (0..1).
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

    NSString *result = nil;
    if (err != NULL) {
        result = [@"invio swipe Indigo fallito: " stringByAppendingString:BSErrorMessage(err)];
    }

    // 5. Lascia arrivare l'ultimo evento, poi chiudi tutto.
    [NSThread sleepForTimeInterval:0.06];
    hid_indigo_free(indigo);
    display_stream_free(stream);
    return result;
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
    if (_heartbeat != NULL) {
        atomic_store(&_heartbeat->stop, true);
        _heartbeat = NULL;
    }
    if (_provider != NULL) {
        idevice_provider_free(_provider);
        _provider = NULL;
    }
    _serviceNames = @[];
}

- (void)dealloc {
    [self disconnect];
}

@end
