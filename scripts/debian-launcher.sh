#!/bin/sh
# /usr/local/bin/debian — entra al chroot Debian con un login shell.
# Asegura los binds antes de hacer chroot.

set -eu

CHROOT="${CHROOT_DIR:-/mnt/usb/debian}"
MOUNT_HELPER="${MOUNT_HELPER:-/mnt/usb/debian-mount.sh}"

[ -d "$CHROOT/etc" ] || { echo "ERROR: $CHROOT no parece un sistema Debian"; exit 1; }

if ! mountpoint -q "$CHROOT/proc" 2>/dev/null; then
    [ -x "$MOUNT_HELPER" ] || { echo "ERROR: falta $MOUNT_HELPER"; exit 1; }
    "$MOUNT_HELPER"
fi

exec chroot "$CHROOT" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm}" \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG="${LANG:-en_US.UTF-8}" \
    /bin/bash -l
