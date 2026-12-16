#!/usr/bin/env bash
set -euo pipefail
# Use already-built Alpine compatibility image from pinned independent kernel CI.
# This is not the raw OCI intake image; qualifying that is a later factory task.
mkdir -p qualified
image="$PWD/branded/alpine.erofs"
bundle="$PWD/kernel/unkernel.wasm"
sdk="$PWD/sdk/guest/tools/vm-run.ts"
node "$sdk" "$bundle" "$image" --timeout 120 'set -e; test "$(uname -m)" = aarch64; test "$(cat /usr/lib/kw-distro)" = alpine; apk --version; test "$(hostname)" = borzux; test -r /home/user/README; grep -q "Borzux" /home/user/README; test ! -e /dev/fb0; test ! -e /dev/dri/card0; echo ALPINE_OFFLINE_OK'
node "$sdk" "$bundle" "$image" --net --timeout 300 'set -e; apk update; apk add --no-cache ca-certificates; apk info -e ca-certificates; echo ALPINE_APK_OK'
cp "$image" qualified/alpine.erofs
sha256sum qualified/alpine.erofs > qualified/SHA256SUMS
printf '%s\n' '{"distro":"alpine","architecture":"aarch64","kernel_source":"5164cd981975274d0a8d585191bad15662a5eaa9","kernel_artifact":16975161798,"offline_boot":true,"apk_network":true,"android_validated":false,"persistence_validated":false}' > qualified/manifest.json
