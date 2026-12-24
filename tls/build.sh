#!/bin/sh
# Compiles tls/ and what it needs of Mbed TLS into a library:
#   tls/build.sh OUT.a "COMPILER AND FLAGS" [ROOTS.pem]
# build.sh calls it for the kernel, test/tls_test.rb for the host. The objects
# are in OUT.a.d, and made again when the sources, the roots or the flags change.
set -e
cd "$(dirname "$0")/.."
OUT=$1; CC=$2; ROOTS=${3:-tls/roots.pem}
MBED=vendor/mbedtls
CRYPTO=$MBED/tf-psa-crypto
B=$OUT.d
export CFLAGS="-O2 -ffunction-sections -fdata-sections -w -Itls -I$MBED/include -I$MBED/library -I$CRYPTO/include \
  -I$CRYPTO/core -I$CRYPTO/dispatch -I$CRYPTO/extras -I$CRYPTO/platform -I$CRYPTO/utilities \
  -I$CRYPTO/drivers/builtin/include -I$CRYPTO/drivers/builtin/src"
export CC B
mkdir -p "$B"
stamp=$(cat tls/*.c tls/*.h tls/build.sh vendor/mbedtls/.version "$ROOTS" | cksum; echo "$CC")
if [ -f "$OUT" ] && [ "$(cat "$B/stamp" 2>/dev/null)" = "$stamp" ]; then exit 0; fi
ruby tools/roots.rb "$ROOTS" "$B/roots.c"
ls tls/*.c "$B/roots.c" "$MBED"/library/*.c "$CRYPTO"/core/*.c "$CRYPTO"/extras/*.c "$CRYPTO"/platform/*.c \
  "$CRYPTO"/utilities/*.c "$CRYPTO"/drivers/builtin/src/*.c | grep -v '/net_sockets\.c$' |
  xargs -P "$(nproc)" -I{} sh -c '$CC $CFLAGS "-DMBEDTLS_CONFIG_FILE=\"mbedtls_config.h\"" \
    "-DTF_PSA_CRYPTO_CONFIG_FILE=\"crypto_config.h\"" -c {} -o "$B/$(basename {} .c).o"'
[ ! -f "$OUT" ] || rm "$OUT"
ar rcs "$OUT" "$B"/*.o
echo "$stamp" > "$B/stamp"
