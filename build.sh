#!/bin/bash
# Runs INSIDE the podman container: /work/build.sh $KVER
# Kernel headers for the running kernel are already baked into the image.
# evdi sources and the DisplayLink manager binaries come from /work/vendor.
set -euo pipefail

KVER="$1"
STORE=/store

echo "==> Building evdi for kernel $KVER"

# 1. Unpack vendored evdi sources (bundled with the Synaptics driver).
rm -rf /src/evdi
mkdir -p /src/evdi
tar -xzf /work/vendor/evdi.tar.gz -C /src/evdi
echo "-- evdi tarball contents:"
ls -la /src/evdi

# 2. Locate the module directory (contains a Makefile with obj-m).
MODDIR=$(find /src/evdi -maxdepth 3 -type d -name module | head -1)
if [[ -z "$MODDIR" ]]; then
    MODDIR=$(find /src/evdi -maxdepth 4 -type f -name Makefile \
             -exec grep -l "^obj-m" {} \; | head -1 | xargs -r dirname)
fi
if [[ -z "$MODDIR" ]]; then
    echo "FATAL: cannot find evdi module dir under /src/evdi" >&2
    exit 2
fi
echo "-- MODDIR=$MODDIR"

# 3. Wire the baked-in headers to the requested kernel version.
HDR=$(find /usr/lib/modules -maxdepth 1 -mindepth 1 -type d | head -1)
mkdir -p "/lib/modules/$KVER"
ln -sfn "$HDR" "/lib/modules/$KVER/build"
sed -i "s|^#define UTS_RELEASE.*|#define UTS_RELEASE \"$KVER\"|" \
    "$HDR/build/include/generated/utsrelease.h"

# 4. Build the kernel module.
make -C "$MODDIR" KVER="$KVER" CONFIG_GCC_PLUGINS= clean >/dev/null
make -C "$MODDIR" KVER="$KVER" CONFIG_GCC_PLUGINS= -j"$(nproc)"

# 5. Build libevdi.so.1 (the userspace library the Manager dlopens).
LIBDIR=$(find /src/evdi -maxdepth 3 -type d -name library | head -1)
BUILT_LIB=""
if [[ -n "$LIBDIR" ]]; then
    echo "-- LIBDIR=$LIBDIR"
    if (cd "$LIBDIR" && make KVER="$KVER" -j"$(nproc)"); then
        BUILT_LIB=$(find "$LIBDIR" -maxdepth 1 -name 'libevdi.so*' | head -1)
    else
        echo "-- make for library failed, falling back to direct gcc"
        gcc -shared -fPIC -O2 \
            -I"$MODDIR" \
            -I"$HDR/build/include" \
            -o "$LIBDIR/libevdi.so.1" "$LIBDIR/libevdi.c" || true
        BUILT_LIB="$LIBDIR/libevdi.so.1"
    fi
fi

# 6. Install everything into the store.
mkdir -p "$STORE/lib/modules/$KVER" "$STORE/opt" "$STORE/lib"
cp "$MODDIR/evdi.ko" "$STORE/lib/modules/$KVER/evdi.ko"
if [[ -n "$BUILT_LIB" && -f "$BUILT_LIB" ]]; then
    cp "$BUILT_LIB" "$STORE/lib/libevdi.so.1"
else
    echo "WARNING: libevdi.so.1 was not built" >&2
fi
cp /work/vendor/DisplayLinkManager "$STORE/opt/"
chmod +x "$STORE/opt/DisplayLinkManager"
cp /work/vendor/libusb-1.0.so.0.6.0 "$STORE/lib/"
ln -sfn libusb-1.0.so.0.6.0 "$STORE/lib/libusb-1.0.so.0"
cp /work/vendor/*.spkg "$STORE/opt/" 2>/dev/null || true

echo "-- installed files:"
ls -la "$STORE/lib/modules/$KVER/evdi.ko"
ls -la "$STORE/opt" "$STORE/lib"
echo "==> DONE"
