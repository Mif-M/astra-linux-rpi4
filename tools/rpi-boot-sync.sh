#!/usr/bin/env bash
# Запуск на установленной плате вручную либо через run-parts.
set -euo pipefail
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077
[[ $EUID == 0 ]] || { echo "Требуются права root" >&2; exit 1; }
# shellcheck source=lib/common.sh
source /usr/local/lib/astra-rpi4/common.sh
# shellcheck source=lib/boot-sync.sh
source /usr/local/lib/astra-rpi4/boot-sync.sh
for lib in firmware kernel repair; do
    # shellcheck disable=SC1090
    source "/usr/local/lib/astra-rpi4/$lib.sh"
done
# В целевой системе общие проверки драйверов выполняются напрямую.
inside() { "$@"; }
ROOT=''
FW=/boot/firmware
mode=sync
case $0 in
    */kernel/postinst.d/*) mode=kernel ;;
    */initramfs/post-update.d/*)
        # Восстановление с рабочей станции имеет собственную запись на FAT.
        if [[ ${RPI_REPAIR:-} == 1 ]]; then exit 0; fi
        # Вложенный вызов из kernel/postinst.d обработает наш поздний хук.
        if [[ ${DPKG_MAINTSCRIPT_PACKAGE:-} == "linux-image-${1:-}" && -n ${DEB_MAINT_PARAMS:-} ]]; then exit 0; fi
        mode=initrd ;;
    *)
        if [[ $# == 1 && $1 == --check ]]; then mode=check
        elif (( $# )); then die "Использование: rpi-boot-sync [--check]"; fi ;;
esac
exec 8>/run/lock/rpi-boot-sync.lock
flock -w 120 8 || die "Занята блокировка обновления FAT"
KVER=$(boot_abi "$(< /etc/astra-rpi4-kernel)")
[[ $KVER =~ ^[a-zA-Z0-9][a-zA-Z0-9.+_-]*$ ]] || die "Нет подходящего ABI"
if [[ $mode == kernel || $mode == initrd ]]; then
    [[ -n ${1:-} ]] || die "Хук не получил ABI"
    if [[ $1 != "$KVER" ]]; then log "Пропуск $1, выбран $KVER"; exit 0; fi
    if [[ $mode == initrd && ${2:-} != "/boot/initrd.img-$KVER" ]]; then
        log "Пропуск нестандартного пути initramfs"; exit 0
    fi
fi
check_boot_mount
# В Astra postinst пакета linux-astra-modules выполняет depmod и повторно
# вызывает update-initramfs. До этого момента сохраняем прежний комплект.
# shellcheck disable=SC2016
if [[ $mode == kernel ]] && ! dpkg-query -W -f='${Status}' "linux-astra-modules-$KVER" 2>/dev/null | grep -Fxq 'install ok installed'; then
    log "FAT не обновлена. Нужен linux-astra-modules-$KVER. После установки проверьте rpi-boot-sync --check до перезагрузки"
    exit 0
fi
WORK=$(mktemp -d /var/tmp/rpi-boot.XXXXXXXX)
STAGE=''
trap finish_boot_sync EXIT
trap 'exit 130' INT TERM HUP
prepare_boot_set
publish_boot_set "$mode"
