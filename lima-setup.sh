#!/bin/sh
# lima-setup.sh — orquestador de instalación de Debian armhf en chroot
# Lima Ultra (Rockchip RK3128, Yocto Poky 2.1.1, kernel 3.10).
#
# Uso (en el Lima, como root):
#   ./lima-setup.sh phase1    # reparar fstab + formatear USB + montar
#   ./lima-setup.sh phase2    # instalar debootstrap + correr debootstrap
#   ./lima-setup.sh phase3    # configurar chroot (locales, hostname, init, launcher)
#   ./lima-setup.sh verify    # verificar el estado final
#   ./lima-setup.sh all       # las 3 fases en secuencia (con confirmaciones)
#
# Cada paso destructivo (mkfs, sobreescritura de fstab, reboot) pide confirmacion.

set -eu

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
USB_DEV="${USB_DEV:-/dev/sda1}"
USB_MNT="${USB_MNT:-/mnt/usb}"
USB_LABEL="${USB_LABEL:-LIMA-DATA}"
CHROOT_DIR="${CHROOT_DIR:-$USB_MNT/debian}"
SUITE_PRIMARY="${SUITE_PRIMARY:-bookworm}"
SUITE_FALLBACK="${SUITE_FALLBACK:-bullseye}"
MIRROR="${MIRROR:-http://deb.debian.org/debian/}"
ARCH="${ARCH:-armhf}"
DEBOOTSTRAP_PREFIX="${DEBOOTSTRAP_PREFIX:-/opt}"

LOG_DIR="/var/log/lima-setup"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/setup-$(date +%Y%m%d-%H%M%S).log"

log()  { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG_FILE"; }
warn() { printf '[%s] WARN: %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG_FILE" >&2; }
die()  { printf '[%s] ERROR: %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG_FILE" >&2; exit 1; }

confirm() {
    # confirm "mensaje" — devuelve 0 si el usuario teclea exactamente: si
    printf '\n>>> %s\n>>> Escribe exactamente "si" para continuar: ' "$1"
    read -r answer
    [ "$answer" = "si" ] || die "Cancelado por el usuario."
}

require_root() {
    [ "$(id -u)" = "0" ] || die "Se requiere root. Ejecuta con: sudo $0 $*"
}

require_cmd() {
    for cmd in "$@"; do
        command -v "$cmd" >/dev/null 2>&1 || die "Falta comando requerido: $cmd"
    done
}

# ---------------------------------------------------------------------------
# FASE 1 — Reparar fstab + formatear USB + montar
# ---------------------------------------------------------------------------
phase1() {
    log "===== FASE 1: reparar fstab, formatear $USB_DEV, montar en $USB_MNT ====="
    require_root
    require_cmd blkid mkfs.ext4 mount umount mkdir cp grep awk

    [ -b "$USB_DEV" ] || die "No existe el dispositivo $USB_DEV"

    log "Estado actual de discos:"
    lsblk 2>&1 | tee -a "$LOG_FILE"
    log "blkid actual de $USB_DEV:"
    blkid "$USB_DEV" 2>&1 | tee -a "$LOG_FILE" || true
    log "fstab actual:"
    nl -ba /etc/fstab | tee -a "$LOG_FILE"

    # Backup fstab
    BACKUP="/etc/fstab.backup.$(date +%Y%m%d-%H%M%S)"
    cp -p /etc/fstab "$BACKUP"
    log "Backup creado: $BACKUP"

    # Limpiar lineas que mencionen el dispositivo o el punto de montaje
    log "Limpiando entradas previas de $USB_DEV y $USB_MNT en /etc/fstab..."
    awk -v dev="$USB_DEV" -v mnt="$USB_MNT" '
        $0 ~ dev || $0 ~ mnt { next }
        { print }
    ' /etc/fstab > /etc/fstab.new
    mv /etc/fstab.new /etc/fstab
    log "fstab tras limpieza:"
    nl -ba /etc/fstab | tee -a "$LOG_FILE"

    confirm "Voy a FORMATEAR $USB_DEV como ext4 (label $USB_LABEL). Esto BORRA todo el contenido. ¿Continuo?"

    # Desmontar si estuviera montado
    if mountpoint -q "$USB_MNT" 2>/dev/null; then
        log "$USB_MNT esta montado, desmontando..."
        umount "$USB_MNT" || die "No pude desmontar $USB_MNT"
    fi
    if mount | grep -q "^$USB_DEV "; then
        log "$USB_DEV esta montado en otro lugar, desmontando..."
        umount "$USB_DEV" || die "No pude desmontar $USB_DEV"
    fi

    log "Formateando $USB_DEV..."
    mkfs.ext4 -F -L "$USB_LABEL" "$USB_DEV" 2>&1 | tee -a "$LOG_FILE"

    UUID="$(blkid -s UUID -o value "$USB_DEV")"
    [ -n "$UUID" ] || die "No pude obtener UUID de $USB_DEV"
    log "UUID nuevo: $UUID"

    # Agregar entrada limpia
    printf 'UUID=%s  %s  ext4  defaults,noatime,nofail  0  2\n' "$UUID" "$USB_MNT" >> /etc/fstab
    log "Entrada agregada a /etc/fstab:"
    tail -n 1 /etc/fstab | tee -a "$LOG_FILE"

    mkdir -p "$USB_MNT"
    log "Montando $USB_MNT..."
    mount "$USB_MNT"

    log "Estado final:"
    df -h "$USB_MNT" 2>&1 | tee -a "$LOG_FILE"
    blkid "$USB_DEV" 2>&1 | tee -a "$LOG_FILE"
    log "===== FASE 1 OK ====="
}

# ---------------------------------------------------------------------------
# FASE 2 — Instalar debootstrap (desde tarball de salsa) + ejecutarlo
# ---------------------------------------------------------------------------
phase2() {
    log "===== FASE 2: instalar debootstrap + bootstrap de Debian $SUITE_PRIMARY ====="
    require_root
    require_cmd wget tar mountpoint

    mountpoint -q "$USB_MNT" || die "$USB_MNT no esta montado. Corre fase1 primero."

    # 2a. Instalar debootstrap si falta
    if ! command -v debootstrap >/dev/null 2>&1; then
        log "debootstrap no encontrado, instalando desde tarball..."
        sh "$REPO_DIR/scripts/install-debootstrap.sh"
    else
        log "debootstrap ya disponible: $(debootstrap --version)"
    fi

    # 2b. Ejecutar debootstrap (con fallback a bullseye si bookworm no arranca)
    mkdir -p "$CHROOT_DIR"

    SUITE="$SUITE_PRIMARY"
    log "Ejecutando debootstrap para $SUITE/$ARCH en $CHROOT_DIR ..."
    log "(esto descarga ~400 MB y tarda 20-40 min, es resumible si se corta)"

    if ! run_debootstrap "$SUITE"; then
        warn "debootstrap fallo con $SUITE."
        warn "Probable causa: kernel 3.10 demasiado viejo para glibc de $SUITE."
        confirm "¿Limpio $CHROOT_DIR y reintento con $SUITE_FALLBACK?"
        rm -rf "${CHROOT_DIR:?}"/* "${CHROOT_DIR:?}"/.[!.]* 2>/dev/null || true
        SUITE="$SUITE_FALLBACK"
        run_debootstrap "$SUITE" || die "debootstrap tambien fallo con $SUITE"
    fi

    # Test minimo: ejecutar /bin/true dentro del chroot
    log "Probando que el chroot arranque procesos..."
    if ! chroot "$CHROOT_DIR" /bin/true 2>>"$LOG_FILE"; then
        warn "El chroot $SUITE no puede ejecutar procesos (kernel demasiado viejo)."
        if [ "$SUITE" = "$SUITE_PRIMARY" ]; then
            confirm "¿Limpio y reintento con $SUITE_FALLBACK?"
            rm -rf "${CHROOT_DIR:?}"/* "${CHROOT_DIR:?}"/.[!.]* 2>/dev/null || true
            run_debootstrap "$SUITE_FALLBACK" || die "debootstrap fallo con $SUITE_FALLBACK"
            chroot "$CHROOT_DIR" /bin/true || die "chroot $SUITE_FALLBACK tampoco arranca"
            SUITE="$SUITE_FALLBACK"
        else
            die "Ni $SUITE_PRIMARY ni $SUITE_FALLBACK arrancan en este kernel."
        fi
    fi

    echo "$SUITE" > "$USB_MNT/.debian-suite"
    log "Suite instalada con exito: $SUITE"
    log "===== FASE 2 OK ====="
}

run_debootstrap() {
    suite="$1"
    # Usamos archivo temporal para capturar exit code real (PIPESTATUS no es POSIX)
    rc_file="$(mktemp)"
    ( debootstrap \
        --arch="$ARCH" \
        --no-check-gpg \
        --include=ssh,sudo,nano,htop,curl,wget,ca-certificates,locales,tzdata,less,vim,git,tree,rsync \
        "$suite" "$CHROOT_DIR" "$MIRROR" 2>&1; echo $? > "$rc_file" ) | tee -a "$LOG_FILE"
    rc="$(cat "$rc_file")"
    rm -f "$rc_file"
    return "$rc"
}

# ---------------------------------------------------------------------------
# FASE 3 — Configurar chroot, instalar scripts y servicio init
# ---------------------------------------------------------------------------
phase3() {
    log "===== FASE 3: configurar chroot + instalar scripts/servicio ====="
    require_root
    [ -d "$CHROOT_DIR/etc" ] || die "$CHROOT_DIR no parece un sistema Debian. Corre fase2 primero."

    SUITE="$(cat "$USB_MNT/.debian-suite" 2>/dev/null || echo bookworm)"
    log "Suite detectada: $SUITE"

    # Instalar helpers en /mnt/usb
    log "Instalando scripts auxiliares en $USB_MNT/..."
    install -m 0755 "$REPO_DIR/scripts/debian-mount.sh"  "$USB_MNT/debian-mount.sh"
    install -m 0755 "$REPO_DIR/scripts/debian-umount.sh" "$USB_MNT/debian-umount.sh"

    # Launcher /usr/local/bin/debian
    log "Instalando launcher /usr/local/bin/debian ..."
    install -m 0755 "$REPO_DIR/scripts/debian-launcher.sh" /usr/local/bin/debian

    # Init script SysV
    log "Instalando /etc/init.d/debian-chroot ..."
    install -m 0755 "$REPO_DIR/scripts/debian-chroot.init" /etc/init.d/debian-chroot
    if command -v update-rc.d >/dev/null 2>&1; then
        update-rc.d debian-chroot defaults
    else
        warn "update-rc.d no disponible; activa el servicio manualmente."
    fi

    # Copiar resolv.conf
    log "Copiando /etc/resolv.conf al chroot..."
    cp -L /etc/resolv.conf "$CHROOT_DIR/etc/resolv.conf"

    # Montar binds para correr configure-chroot.sh
    log "Montando binds para correr configuracion interna..."
    sh "$USB_MNT/debian-mount.sh"

    # Copiar y ejecutar configure-chroot.sh dentro del chroot
    install -m 0755 "$REPO_DIR/scripts/configure-chroot.sh" "$CHROOT_DIR/root/configure-chroot.sh"
    log "Ejecutando configuracion interna del chroot (locales, hostname, apt update)..."
    if chroot "$CHROOT_DIR" /root/configure-chroot.sh "$SUITE" 2>&1 | tee -a "$LOG_FILE"; then
        log "Configuracion interna OK."
    else
        warn "La configuracion interna fallo. Revisa $LOG_FILE."
    fi

    log "Desmontando binds..."
    sh "$USB_MNT/debian-umount.sh" || warn "Algunos binds no se desmontaron."

    log "===== FASE 3 OK ====="
}

# ---------------------------------------------------------------------------
# Verify
# ---------------------------------------------------------------------------
verify() {
    log "===== VERIFICACION ====="
    log "df -h:"; df -h | tee -a "$LOG_FILE"
    log "free -h:"; free -h | tee -a "$LOG_FILE"
    log "blkid:"; blkid | tee -a "$LOG_FILE"
    log "/etc/fstab:"; nl -ba /etc/fstab | tee -a "$LOG_FILE"
    log "Mount status de $USB_MNT:"; mountpoint "$USB_MNT" | tee -a "$LOG_FILE" || true
    if [ -x /usr/local/bin/debian ]; then
        log "Launcher /usr/local/bin/debian: OK"
    else
        warn "Launcher /usr/local/bin/debian: FALTA"
    fi
    if [ -d "$CHROOT_DIR/etc" ]; then
        log "Contenido de $CHROOT_DIR/etc/os-release:"
        cat "$CHROOT_DIR/etc/os-release" 2>/dev/null | tee -a "$LOG_FILE" || true
    fi
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
case "${1:-}" in
    phase1)  phase1 ;;
    phase2)  phase2 ;;
    phase3)  phase3 ;;
    verify)  verify ;;
    all)
        phase1
        confirm "Fase 1 OK. ¿Continuo con fase 2 (debootstrap, ~30 min)?"
        phase2
        confirm "Fase 2 OK. ¿Continuo con fase 3 (configuracion del chroot)?"
        phase3
        verify
        log "TODO COMPLETO. Recomiendo reiniciar para validar el init script:"
        log "  reboot"
        ;;
    *)
        cat <<EOF
Uso: $0 {phase1|phase2|phase3|verify|all}

  phase1   Repara /etc/fstab, formatea $USB_DEV (ext4), monta en $USB_MNT
  phase2   Instala debootstrap y bootstrap Debian $SUITE_PRIMARY armhf
           (fallback automatico a $SUITE_FALLBACK si el kernel es muy viejo)
  phase3   Configura el chroot, instala /usr/local/bin/debian y init script
  verify   Imprime estado de discos, memoria, fstab y chroot
  all      Las 3 fases en secuencia con confirmaciones

Variables de entorno (opcionales):
  USB_DEV=$USB_DEV
  USB_MNT=$USB_MNT
  USB_LABEL=$USB_LABEL
  CHROOT_DIR=$CHROOT_DIR
  SUITE_PRIMARY=$SUITE_PRIMARY
  SUITE_FALLBACK=$SUITE_FALLBACK
  MIRROR=$MIRROR
EOF
        exit 1
        ;;
esac
