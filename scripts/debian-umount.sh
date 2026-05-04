#!/bin/sh
# debian-umount.sh — desmonta los pseudo-fs del chroot, en orden inverso.
# Idempotente.

set -u

CHROOT="${CHROOT_DIR:-/mnt/usb/debian}"

umount_if() {
    target="$1"
    if mountpoint -q "$target" 2>/dev/null; then
        umount "$target" 2>/dev/null || umount -l "$target" 2>/dev/null || true
    fi
}

umount_if "$CHROOT/etc/resolv.conf"
umount_if "$CHROOT/run"
umount_if "$CHROOT/dev/pts"
umount_if "$CHROOT/dev"
umount_if "$CHROOT/sys"
umount_if "$CHROOT/proc"

echo "Binds desmontados de $CHROOT"
