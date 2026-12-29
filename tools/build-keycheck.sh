#!/bin/sh
# keycheck.c から module/keycheck-arm64 と module/keycheck-arm を作る。
# libc を使わない静的バイナリゆえ、Android 上でそのまま動く。
set -eu
cd "$(dirname "$0")/.."
CFLAGS="-Os -nostdlib -static -fuse-ld=lld -fno-stack-protector -fno-builtin -Wl,--strip-all"
# shellcheck disable=SC2086
clang --target=aarch64-linux-gnu $CFLAGS tools/keycheck.c -o module/keycheck-arm64
# shellcheck disable=SC2086
clang --target=armv7-linux-gnueabihf $CFLAGS tools/keycheck.c -o module/keycheck-arm
chmod 755 module/keycheck-arm64 module/keycheck-arm
ls -l module/keycheck-arm64 module/keycheck-arm
