# Lima Ultra → Debian armhf en chroot

Artefactos para instalar Debian (Bookworm con fallback a Bullseye) dentro de un
chroot en una USB de 128 GB conectada a un Lima Ultra rooteado (Rockchip RK3128,
Yocto Poky 2.1.1, kernel 3.10).

## Hardware objetivo

- CPU Rockchip RK3128, ARMv7 Cortex-A7, 4 cores @ 1.5 GHz
- 512 MB RAM
- eMMC 8 GB con `/` en `mmcblk0p7` (Yocto Poky 2.1.1)
- USB 128 GB en `/dev/sda1` (a formatear como ext4)
- Hostname Lima: `Lima-02GVK`, IP `192.168.0.231`

## Por qué Bookworm con fallback a Bullseye

El kernel 3.10 está al límite de lo que tolera glibc 2.36 (Bookworm). En la
práctica suele cargar pero hay syscalls que pueden faltar (`statx`,
`renameat2`, etc.). El script `lima-setup.sh phase2` intenta primero Bookworm y
si `chroot ... /bin/true` falla, pide confirmación y reintenta con Bullseye
(glibc 2.31, kernel mínimo 3.2 — seguro con 3.10).

## Estructura del repo

```
lima-setup.sh                  # orquestador (corre en el Lima)
scripts/
  install-debootstrap.sh       # baja debootstrap desde salsa.debian.org
  debian-mount.sh              # binds /proc /sys /dev /dev/pts /run
  debian-umount.sh             # desmonta los binds
  debian-launcher.sh           # se instala como /usr/local/bin/debian
  debian-chroot.init           # /etc/init.d/debian-chroot (SysV)
  configure-chroot.sh          # corre DENTRO del chroot
windows/
  ssh-config                   # snippet para C:\Users\migue\.ssh\config
```

## Flujo de ejecución

### 0. Conectarse al Lima (desde el ROG)

Por ahora con flags largos:

```powershell
ssh -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedKeyTypes=+ssh-rsa `
    -i $env:USERPROFILE\.ssh\id_rsa_lima root@192.168.0.231
```

(Después de la fase 5 podrás usar simplemente `ssh lima`.)

### 1. Subir el repo al Lima

Desde tu ROG, en el directorio donde clonaste el repo:

```powershell
scp -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedKeyTypes=+ssh-rsa `
    -i $env:USERPROFILE\.ssh\id_rsa_lima -r . root@192.168.0.231:/root/lima-setup/
```

O alternativamente clona en el Lima si tiene git/curl:

```sh
mkdir -p /root/lima-setup && cd /root/lima-setup
# (subes los archivos via scp / rsync / curl)
```

### 2. Pre-flight check (en el Lima)

```sh
cd /root/lima-setup
chmod +x lima-setup.sh scripts/*.sh
cat /etc/fstab
blkid /dev/sda1
lsblk
free -h
df -h
```

Confirma que:
- `/dev/sda1` existe
- `/etc/fstab` no tiene la línea corrupta de `/mnt/usb` (si la tiene, Fase 1 la limpia)
- Hay >2 GB libres en `/` (debootstrap descarga paquetes en `/var/tmp` durante extracción)

### 3. Fase 1 — fstab + formato + montaje

```sh
./lima-setup.sh phase1
```

Hace:
1. Backup `/etc/fstab` → `/etc/fstab.backup.YYYYMMDD-HHMMSS`
2. Limpia toda línea que mencione `/dev/sda1` o `/mnt/usb`
3. **Pide confirmación ("si")** antes de `mkfs.ext4 -F -L LIMA-DATA /dev/sda1`
4. Captura UUID limpio y agrega:
   `UUID=...  /mnt/usb  ext4  defaults,noatime,nofail  0  2`
5. Monta `/mnt/usb` y muestra `df -h`

Verifica: `df -h /mnt/usb` debe mostrar ~115 GB disponibles.

### 4. Fase 2 — debootstrap

```sh
./lima-setup.sh phase2
```

Hace:
1. Si falta `debootstrap`, lo baja desde `salsa.debian.org` (tarball,
   versión `1.0.134` por defecto), lo extrae en `/opt/debootstrap-1.0.134/`,
   y crea wrapper `/usr/local/bin/debootstrap` con `DEBOOTSTRAP_DIR` exportado.
2. Corre `debootstrap --arch=armhf --no-check-gpg --include=ssh,sudo,nano,htop,curl,wget,ca-certificates,locales,tzdata,less,vim,git,tree,rsync bookworm /mnt/usb/debian http://deb.debian.org/debian/`
3. Prueba `chroot /mnt/usb/debian /bin/true`
4. Si falla → pide confirmación y reintenta con `bullseye`
5. Guarda la suite final en `/mnt/usb/.debian-suite`

**Tarda 20–40 min.** Es resumible: si se corta, vuelve a correr el comando.

> **Nota sobre `--variant=standard`:** la lista oficial de debootstrap **no
> incluye** `standard` como variant; las válidas son `minbase`, `buildd`,
> `fakechroot`, `scratchbox`. La instalación "standard" (priority standard) es
> el comportamiento por defecto cuando NO se pasa `--variant`. Por eso el
> script lo omite — corregido vs el plan original.

### 5. Fase 3 — configurar chroot

```sh
./lima-setup.sh phase3
```

Hace:
1. Instala `debian-mount.sh` y `debian-umount.sh` en `/mnt/usb/`
2. Instala `/usr/local/bin/debian` (launcher)
3. Instala `/etc/init.d/debian-chroot` y `update-rc.d debian-chroot defaults`
4. Copia `/etc/resolv.conf` al chroot
5. Monta binds y corre `configure-chroot.sh` adentro:
   - sources.list (main, contrib, non-free, non-free-firmware, security, updates)
   - hostname = `lima-debian`
   - timezone = `America/Mexico_City`
   - locales = `en_US.UTF-8` y `es_MX.UTF-8` (default `es_MX.UTF-8`)
   - `apt update && apt upgrade -y`
   - `passwd -l root` (login al chroot solo desde el host vía `chroot`)
6. Desmonta binds

### 6. Verificación

```sh
./lima-setup.sh verify
```

Imprime `df -h`, `free -h`, `blkid`, `/etc/fstab`, estado del mount y
`/etc/os-release` del chroot.

### 7. Reboot y validación

```sh
sync
reboot
```

Espera ~90 s y reconéctate. Luego:

```sh
mount | grep /mnt/usb        # debe estar montado
/etc/init.d/debian-chroot status
debian                       # entra al chroot
# dentro:
cat /etc/os-release          # debe decir Bookworm o Bullseye
apt --version
free -h
exit
```

### 8. SSH cómodo desde el ROG

En `C:\Users\migue\.ssh\config` agrega el snippet de `windows/ssh-config`.
Después podrás conectarte solo con `ssh lima`.

## Variables de entorno (override)

Todos opcionales:

```sh
USB_DEV=/dev/sda1
USB_MNT=/mnt/usb
USB_LABEL=LIMA-DATA
CHROOT_DIR=/mnt/usb/debian
SUITE_PRIMARY=bookworm
SUITE_FALLBACK=bullseye
MIRROR=http://deb.debian.org/debian/
ARCH=armhf
DEBOOTSTRAP_VERSION=1.0.134
```

Ejemplo:

```sh
SUITE_PRIMARY=bullseye ./lima-setup.sh phase2   # saltarse bookworm directo
```

## Troubleshooting

### `mkfs.ext4` se queja de que el disco está en uso
Algún proceso lo tiene abierto. `lsof /dev/sda1` o `fuser -m /mnt/usb` para
identificarlo. Si no encuentras nada, `umount -l /mnt/usb` (lazy).

### Yocto no tiene `ar` o `gpg`
`debootstrap --no-check-gpg` ya se pasa. `ar` viene en `binutils`. Si Yocto no
lo trae, una alternativa es usar `tar` directamente sobre los `.deb` (los `.deb`
son archivos `ar` con `debian-binary`, `control.tar.*`, `data.tar.*`). Si te
topas con esto, abre un issue y lo workaroundeamos.

### `chroot ... /bin/true` segfaultea con Bookworm
Es la incompatibilidad esperada con kernel 3.10. El script ya hace fallback a
Bullseye automáticamente.

### El init script no monta al boot
Yocto Poky 2.1.1 usa SysV init (no systemd). `update-rc.d debian-chroot
defaults` debería bastar. Verifica con `ls -l /etc/rc[2-5].d/ | grep
debian-chroot`. Si no aparece, corre manual: `update-rc.d debian-chroot defaults
99 01`.

### Quiero salir del chroot sin reboot
`exit` o `Ctrl-D`. Para desmontar binds: `/mnt/usb/debian-umount.sh`.

## Reglas de seguridad respetadas en el script

- **NO toca** `mmcblk0*` (eMMC interno). Solo `/dev/sda1`.
- Pide confirmación literal `si` antes de: `mkfs`, sobreescribir entradas de
  fstab, fallback de suite (que borra `/mnt/usb/debian`).
- Hace backup de `/etc/fstab` antes de modificarlo.
- Loggea todo a `/var/log/lima-setup/setup-YYYYMMDD-HHMMSS.log`.
- El `reboot` final NO está dentro del script — lo corres tú a mano.
