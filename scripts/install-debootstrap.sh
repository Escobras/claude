#!/bin/sh
# install-debootstrap.sh — descarga e instala debootstrap desde el tarball
# de salsa.debian.org. Pensado para Yocto (sin apt, sin zstd).
#
# Resultado: /opt/debootstrap-X.Y.Z + symlink /usr/local/bin/debootstrap
# y DEBOOTSTRAP_DIR exportado por wrapper.

set -eu

PREFIX="${DEBOOTSTRAP_PREFIX:-/opt}"
# Version pinneada conocida estable. Override con DEBOOTSTRAP_VERSION=...
VERSION="${DEBOOTSTRAP_VERSION:-1.0.134}"
# Probamos HTTP primero porque busybox wget en Yocto viejo a veces no tiene TLS.
URL_HTTP="http://ftp.debian.org/debian/pool/main/d/debootstrap/debootstrap_${VERSION}.tar.gz"
URL_HTTPS="https://salsa.debian.org/installer-team/debootstrap/-/archive/${VERSION}/debootstrap-${VERSION}.tar.gz"

mkdir -p "$PREFIX"
cd "$PREFIX"

# El tarball de Debian extrae a debootstrap-<version>/ (igual que salsa)
if [ ! -d "debootstrap-${VERSION}" ]; then
    echo "Descargando debootstrap ${VERSION} (HTTP)..."
    if ! wget -O "debootstrap-${VERSION}.tar.gz" "$URL_HTTP"; then
        echo "HTTP fallo, intentando salsa via HTTPS..."
        wget -O "debootstrap-${VERSION}.tar.gz" "$URL_HTTPS" || \
            { echo "ERROR: no pude descargar debootstrap"; rm -f "debootstrap-${VERSION}.tar.gz"; exit 1; }
    fi
    tar -xzf "debootstrap-${VERSION}.tar.gz"
    rm -f "debootstrap-${VERSION}.tar.gz"
    # Si el tarball de Debian extrae con otro nombre, normalizar:
    if [ ! -d "debootstrap-${VERSION}" ]; then
        # buscar directorio recien extraido
        candidate=$(ls -dt debootstrap-* 2>/dev/null | head -1)
        [ -n "$candidate" ] && [ "$candidate" != "debootstrap-${VERSION}" ] && \
            mv "$candidate" "debootstrap-${VERSION}"
    fi
fi

DBS_DIR="$PREFIX/debootstrap-${VERSION}"
[ -x "$DBS_DIR/debootstrap" ] || { echo "ERROR: $DBS_DIR/debootstrap no es ejecutable"; exit 1; }

# Wrapper que exporta DEBOOTSTRAP_DIR para que encuentre scripts/ y functions
cat > /usr/local/bin/debootstrap <<EOF
#!/bin/sh
export DEBOOTSTRAP_DIR="$DBS_DIR"
exec "$DBS_DIR/debootstrap" "\$@"
EOF
chmod 0755 /usr/local/bin/debootstrap

echo "debootstrap ${VERSION} instalado:"
debootstrap --version
