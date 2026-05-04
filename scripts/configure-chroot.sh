#!/bin/bash
# configure-chroot.sh — corre DENTRO del chroot Debian.
# Args: $1 = suite (bookworm | bullseye)

set -eu

SUITE="${1:-bookworm}"

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C

echo "[chroot] Configurando suite=$SUITE"

# ---- sources.list ----
case "$SUITE" in
    bookworm)
        cat > /etc/apt/sources.list <<EOF
deb http://deb.debian.org/debian/ bookworm main contrib non-free non-free-firmware
deb http://deb.debian.org/debian/ bookworm-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security/ bookworm-security main contrib non-free non-free-firmware
EOF
        ;;
    bullseye)
        cat > /etc/apt/sources.list <<EOF
deb http://deb.debian.org/debian/ bullseye main contrib non-free
deb http://deb.debian.org/debian/ bullseye-updates main contrib non-free
deb http://security.debian.org/debian-security/ bullseye-security main contrib non-free
EOF
        ;;
    *)
        echo "[chroot] Suite desconocida: $SUITE" >&2
        exit 1
        ;;
esac

# ---- hostname ----
echo "lima-debian" > /etc/hostname
if ! grep -q "lima-debian" /etc/hosts 2>/dev/null; then
    cat > /etc/hosts <<EOF
127.0.0.1   localhost lima-debian
::1         localhost ip6-localhost ip6-loopback
ff02::1     ip6-allnodes
ff02::2     ip6-allrouters
EOF
fi

# ---- timezone ----
ln -sf /usr/share/zoneinfo/America/Mexico_City /etc/localtime
echo "America/Mexico_City" > /etc/timezone
if command -v dpkg-reconfigure >/dev/null 2>&1; then
    dpkg-reconfigure -f noninteractive tzdata || true
fi

# ---- locales ----
if [ -f /etc/locale.gen ]; then
    sed -i 's/^# *\(en_US.UTF-8\)/\1/' /etc/locale.gen
    sed -i 's/^# *\(es_MX.UTF-8\)/\1/' /etc/locale.gen
    grep -q '^en_US.UTF-8' /etc/locale.gen || echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen
    grep -q '^es_MX.UTF-8' /etc/locale.gen || echo "es_MX.UTF-8 UTF-8" >> /etc/locale.gen
fi
if command -v locale-gen >/dev/null 2>&1; then
    locale-gen || true
fi
update-locale LANG=es_MX.UTF-8 LC_ALL=es_MX.UTF-8 || true

# ---- apt update + upgrade ----
echo "[chroot] apt update..."
apt-get update

echo "[chroot] apt upgrade..."
apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" upgrade

# ---- root: deshabilitar password (login solo via chroot desde host) ----
passwd -l root || true

echo "[chroot] Configuracion completa."
echo "[chroot] /etc/os-release:"
cat /etc/os-release
