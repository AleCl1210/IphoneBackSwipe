#!/usr/bin/env bash
# Compila la libreria Rust "idevice" come libreria statica per iOS (arm64)
# e copia libidevice_ffi.a + idevice.h in BackSwipe/idevice/.
#
# Requisiti: Rust (https://rustup.rs). Su Linux/macOS funziona con il target iOS.
# La compilazione finale dell'app richiede comunque macOS + Xcode.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IDEVICE_DIR="$ROOT/vendor/idevice"
FFI_DIR="$IDEVICE_DIR/ffi"
OUT_DIR="$ROOT/BackSwipe/idevice"
PATCH="$ROOT/patches/idevice-ffi-hid-display.patch"
TARGET="aarch64-apple-ios"

# Feature di idevice-ffi che servono a BackSwipe:
#   tcp              -> provider TCP (connessione a 10.7.0.1:62078 via LocalDevVPN)
#   heartbeat        -> heartbeat marco/polo (tiene viva la sessione)
#   tunnel_tcp_stack -> tunnel CoreDeviceProxy + RSD
#   core_device      -> client dei servizi CoreDevice
#   display_stream   -> binding HID (universalhidservice, indigo) + display stream
#   ring             -> crittografia (aws-lc non compila per iOS)
FEATURES="tcp,heartbeat,tunnel_tcp_stack,core_device,display_stream,ring"

if ! command -v cargo >/dev/null 2>&1; then
  echo "Errore: Rust non installato. Vedi https://rustup.rs" >&2
  exit 1
fi

if [ ! -f "$FFI_DIR/Cargo.toml" ]; then
  echo "Inizializzo il submodule vendor/idevice..."
  git -C "$ROOT" submodule update --init --recursive
fi

# Applica la patch con i binding HID + display stream (idempotente).
if [ ! -f "$PATCH" ]; then
  echo "Errore: patch $PATCH non trovata" >&2
  exit 1
fi
if git -c safe.directory='*' -C "$IDEVICE_DIR" apply --reverse --check "$PATCH" >/dev/null 2>&1; then
  echo "Patch HID/display gia applicata."
elif git -c safe.directory='*' -C "$IDEVICE_DIR" apply --check "$PATCH" >/dev/null 2>&1; then
  echo "Applico la patch HID/display a idevice-ffi..."
  git -c safe.directory='*' -C "$IDEVICE_DIR" apply "$PATCH"
else
  echo "Errore: la patch HID/display non si applica a vendor/idevice" >&2
  exit 1
fi

if ! rustup target list --installed | grep -q "$TARGET"; then
  echo "Aggiungo il target $TARGET..."
  rustup target add "$TARGET"
fi

echo "Compilo idevice-ffi per $TARGET (feature: $FEATURES)..."
(cd "$FFI_DIR" && cargo build --release --target "$TARGET" --no-default-features --features "$FEATURES")

LIB="$IDEVICE_DIR/target/$TARGET/release/libidevice_ffi.a"
HEADER="$FFI_DIR/idevice.h"

if [ ! -f "$LIB" ]; then
  echo "Errore: $LIB non trovato" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
cp "$LIB" "$OUT_DIR/libidevice_ffi.a"
cp "$HEADER" "$OUT_DIR/idevice.h"
echo "OK: $OUT_DIR/libidevice_ffi.a e $OUT_DIR/idevice.h"
