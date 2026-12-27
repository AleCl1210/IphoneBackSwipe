#import "IdeviceBridge.h"
#import "idevice.h"

#import <arpa/inet.h>
#import <netinet/in.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>
#import <unistd.h>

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

    // Sessione HID: display stream attivo + client universalhidservice.
    MediaStreamHandle *_mediaStream;
    UniversalHidHandle *_hid;
    NSArray<NSString *> *_hidSurfaceDescriptions;
}

- (BOOL)isConnected {
    return _handshake != NULL;
}

- (NSArray<NSString *> *)serviceNames {
    return _serviceNames != nil ? _serviceNames : @[];
}

- (NSArray<NSString *> *)hidSurfaceDescriptions {
    return _hidSurfaceDescriptions != nil ? _hidSurfaceDescriptions : @[];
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

#pragma mark - Sessione HID (display stream + universalhidservice)

- (void)stopTouchSession {
    if (_hid != NULL) {
        hid_universal_free(_hid);
        _hid = NULL;
    }
    if (_mediaStream != NULL) {
        display_stream_free(_mediaStream);
        _mediaStream = NULL;
    }
    _hidSurfaceDescriptions = @[];
}

- (nullable NSString *)startTouchSession {
    if (_adapter == NULL || _handshake == NULL) {
        return @"non connesso al telefono";
    }
    if (_mediaStream != NULL && _hid != NULL) {
        return nil;
    }
    [self stopTouchSession];

    // 1. Display stream: senza stream attivo il telefono scarta i tocchi sintetici.
    MediaStreamHandle *stream = NULL;
    IdeviceFfiError *err = display_stream_start(_adapter, _handshake, 1, &stream);
    if (err != NULL) {
        return [@"display stream fallito: " stringByAppendingString:BSErrorMessage(err)];
    }
    _mediaStream = stream;

    // 2. Il telefono deve riconoscere le superfici HID come autenticate.
    usleep(350 * 1000);

    // 3. Client HID universale.
    UniversalHidHandle *hid = NULL;
    err = hid_universal_connect_rsd(_adapter, _handshake, &hid);
    if (err != NULL) {
        NSString *msg = BSErrorMessage(err);
        [self stopTouchSession];
        return [@"HID universalhidservice fallito: " stringByAppendingString:msg];
    }
    _hid = hid;

    // 4. Elenco superfici (informativo).
    HidSurfaceC *surfaces = NULL;
    size_t count = 0;
    err = hid_universal_list_surfaces(_hid, &surfaces, &count);
    NSMutableArray<NSString *> *descriptions = [NSMutableArray array];
    if (err != NULL) {
        idevice_error_free(err);
    } else if (surfaces != NULL) {
        for (size_t i = 0; i < count; i++) {
            HidSurfaceC *s = &surfaces[i];
            NSString *product = s->product != NULL
                ? [NSString stringWithUTF8String:s->product]
                : nil;
            [descriptions addObject:[NSString stringWithFormat:@"[%llu] %@ (usage %llu/%llu)",
                                     (unsigned long long)s->service_id,
                                     product != nil ? product : @"(senza nome)",
                                     (unsigned long long)s->primary_usage_page,
                                     (unsigned long long)s->primary_usage]];
        }
        hid_universal_free_surfaces(surfaces, count);
    }
    _hidSurfaceDescriptions = descriptions;

    return nil;
}

- (nullable NSString *)swipeBackFromRightEdge {
    if (_hid == NULL) {
        return @"sessione tocco non avviata";
    }

    // Coordinate normalizzate 0..65535: 0 = alto/sinistra, 65535 = basso/destra.
    const uint16_t startX = 64500;  // ~98,4% della larghezza: vicino al bordo destro
    const uint16_t endX = 22000;    // ~33,6%: verso il centro dello schermo
    const uint16_t y = 32768;       // ~50% dell'altezza
    const uint32_t steps = 24;      // ~0,25 s in tutto
    const uint64_t delayMs = 10;

    IdeviceFfiError *err = hid_universal_drag(_hid, startX, y, endX, y, steps, delayMs);
    if (err != NULL) {
        return [@"invio swipe fallito: " stringByAppendingString:BSErrorMessage(err)];
    }
    return nil;
}

- (void)disconnect {
    [self stopTouchSession];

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
