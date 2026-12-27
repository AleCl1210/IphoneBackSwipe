#!/usr/bin/env bash
# Compila la libreria Rust "idevice" come libreria statica per iOS (arm64)
# e copia libidevice_ffi.a + idevice.h in BackSwipe/idevice/.
#
# Requisiti: Rust (https://rustup.rs). Su Linux/macOS funziona con il target iOS.
# La compilazione finale dell'app richiede comunque macOS + Xcode.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FFI_DIR="$ROOT/vendor/idevice/ffi"
OUT_DIR="$ROOT/BackSwipe/idevice"
TARGET="aarch64-apple-ios"

# Feature di idevice-ffi che servono a BackSwipe:
#   tcp              -> provider TCP (connessione a 10.7.0.1:62078 via LocalDevVPN)
#   heartbeat        -> heartbeat marco/polo (tiene viva la sessione)
#   tunnel_tcp_stack -> tunnel CoreDeviceProxy + RSD
#   core_device      -> client dei servizi CoreDevice
#   ring             -> crittografia (aws-lc non compila per iOS)
FEATURES="tcp,heartbeat,tunnel_tcp_stack,core_device,ring"

if ! command -v cargo >/dev/null 2>&1; then
  echo "Errore: Rust non installato. Vedi https://rustup.rs" >&2
  exit 1
fi

if [ ! -f "$FFI_DIR/Cargo.toml" ]; then
  echo "Inizializzo il submodule vendor/idevice..."
  git -C "$ROOT" submodule update --init --recursive
fi

if ! rustup target list --installed | grep -q "$TARGET"; then
  echo "Aggiungo il target $TARGET..."
  rustup target add "$TARGET"
fi

echo "Compilo idevice-ffi per $TARGET (feature: $FEATURES)..."
(cd "$FFI_DIR" && cargo build --release --target "$TARGET" --no-default-features --features "$FEATURES")

LIB="$ROOT/vendor/idevice/target/$TARGET/release/libidevice_ffi.a"
HEADER="$FFI_DIR/idevice.h"

if [ ! -f "$LIB" ]; then
  echo "Errore: $LIB non trovato" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
cp "$LIB" "$OUT_DIR/libidevice_ffi.a"
cp "$HEADER" "$OUT_DIR/idevice.h"
echo "OK: $OUT_DIR/libidevice_ffi.a e $OUT_DIR/idevice.h"
