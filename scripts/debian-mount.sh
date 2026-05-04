#!/bin/sh
# debian-mount.sh — monta los pseudo-fs necesarios dentro del chroot.
# Idempotente: si algo ya esta montado, lo deja.

set -eu

CHROOT="${CHROOT_DIR:-/mnt/usb/debian}"

[ -d "$CHROOT" ] || { echo "ERROR: $CHROOT no existe"; exit 1; }

bind_if_needed() {
    src="$1"; dst="$2"; type="$3"
    mkdir -p "$dst"
    if mountpoint -q "$dst"; then
        return 0
    fi
    case "$type" in
        bind)    mount --bind "$src" "$dst" ;;
        rbind)   mount --rbind "$src" "$dst" ;;
        proc)    mount -t proc proc "$dst" ;;
        sysfs)   mount -t sysfs sys "$dst" ;;
        devpts)  mount -t devpts devpts "$dst" ;;
        tmpfs)   mount -t tmpfs tmpfs "$dst" ;;
    esac
}

bind_if_needed proc      "$CHROOT/proc"     proc
bind_if_needed sys       "$CHROOT/sys"      sysfs
bind_if_needed /dev      "$CHROOT/dev"      rbind
bind_if_needed devpts    "$CHROOT/dev/pts"  devpts
bind_if_needed run       "$CHROOT/run"      tmpfs
bind_if_needed /etc/resolv.conf "$CHROOT/etc/resolv.conf" bind 2>/dev/null || \
    cp -L /etc/resolv.conf "$CHROOT/etc/resolv.conf"

echo "Binds montados en $CHROOT"
