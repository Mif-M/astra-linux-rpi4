#!/usr/bin/env bash
# Не трассировать и не экспортировать секреты даже при запуске bash -x/-a.
set +x +a
set -Eeuo pipefail
ulimit -c 0
export PATH="$PATH:/usr/sbin:/sbin"
export LC_ALL=C
BASE=$(cd "$(dirname "$0")" && pwd -P)
cd "$BASE"
if [[ ${1-} != --non-interactive && ${1-} != --resume ]] && (( $# > 1 )); then exit 2; fi
case ${1-} in
    --resume)
        [[ $# == 2 && $2 =~ ^/var/tmp/astra-rpi4\.[a-zA-Z0-9]{8}$ ]] ||
            { echo "Укажите каталог сборки из журнала установки" >&2; exit 2; }
        MODE=install ;;
    --non-interactive)
        [[ $# == 5 && $2 == --erase && $4 == --diskseq && $5 =~ ^[0-9]+$ ]] ||
            { echo "Ожидается --non-interactive --erase ДИСК --diskseq НОМЕР" >&2; exit 2; }
        MODE=install ;;
    --help) cat <<'HELP'
sudo ./install.sh                    все вопросы до начала сборки
sudo ./install.sh --non-interactive --erase ДИСК --diskseq НОМЕР
    Пароль из stdin. Диск из install.conf, номер подключения из --dry-run.
    После проверки сборки все данные на указанном диске будут уничтожены.
sudo ./install.sh --resume КАТАЛОГ  повторная запись готовой сборки с новой разметкой и подтверждением
sudo ./install.sh --check            окружение и готовность настроек установки
sudo ./install.sh --dry-run          план без записи
sudo ./install.sh --configure-network  только профиль SD
sudo ./install.sh --repair-initramfs  обновить initramfs на карте без разметки
sudo ./install.sh --validate         проверка доверенной SD
    Только доверенные карты! --validate монтирует с записью и запускает код карты от root в chroot.
Настройки в config/*.conf и config/repositories.list
HELP
        exit 0 ;;
    '') MODE=install ;;
    --check|--dry-run|--configure-network|--repair-initramfs|--validate) MODE=${1#--} ;;
    *) echo "См. --help" >&2; exit 2 ;;
esac
for lib in lib/*.sh; do
    # shellcheck disable=SC1090
    source "$lib"
done
load_settings
case $MODE in
    dry-run)
        printf 'Диск: %s. MBR, FAT32 %s МиБ с 1 МиБ, ext4 до конца.\n' "${TARGET_DEVICE:-не задан}" "$BOOT_SIZE_MIB"
        printf 'Сначала debootstrap %s, %s. Ядро: %s, PARSEC: %s, firmware: %s.\n' "$TARGET_RELEASE" "$TARGET_ARCH" "${KERNEL_PACKAGE:-не выбрано}" "${PARSEC_PACKAGES:-не выбраны}" "${FIRMWARE_PACKAGES:-не выбраны}"
        printf 'Сеть %s (%s), SSH %s, Fly %s, %s. Подтверждение до сборки, проверка, запись, контроль, sync.\n' "$NETWORK_MODE" "$NETWORK_INTERFACE" "$INSTALL_SSH" "$INSTALL_DESKTOP" "$DEFAULT_TARGET"
        if [[ $NETWORK_MODE == static ]]; then printf "IPv4 %s, шлюз %s, DNS %s\n" "$IP_ADDRESS" "$GATEWAY" "$DNS_SERVERS"; fi
        echo "VideoCore: подписанный start4.elf Astra и пересобранный fixup4.dat, gpu_mem=64. HDMI: VC4/KMS по EDID."
        if [[ $INSTALL_DESKTOP == yes ]]; then echo "tasksel install Fly, Mesa V3D, Xorg modesetting, программный курсор."; fi
        printf "NTP %s\n" "${NTP_SERVER:-по умолчанию}"
        if [[ -n $TARGET_DEVICE ]]; then
            guard_disk
            inventory
            printf 'diskseq для %s: %s\n' "$TARGET_DEVICE" "$(disk_sequence)"
        fi
        exit 0 ;;
    check) preflight; exit 0 ;;
esac
[[ -n $TARGET_DEVICE ]] || die "Задайте TARGET_DEVICE в config/install.conf"
preflight
if [[ $MODE != configure-network ]]; then read_repos; package_settings; fi
# Собственное пространство монтирования. Станцию и chroot разделяет private.
if [[ $(readlink /proc/self/ns/mnt) == "$(readlink /proc/1/ns/mnt)" ]]; then
    exec unshare --mount --propagation private -- "$BASE/install.sh" "$@"
fi
exec 9>/run/lock/astra-rpi4.lock
flock -n 9 || die "Установщик уже запущен"
# shellcheck disable=SC2034 # используется в lib/partition.sh
IDENTITY=$(disk_identity)
umask 077
if [[ ${1-} == --resume ]]; then
    WORK=$2
    check_saved_build
else
    WORK=$(mktemp -d /var/tmp/astra-rpi4.XXXXXXXX)
fi
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'log "Ошибка в ${BASH_SOURCE[0]}:$LINENO"' ERR
mkdir -p reports
REPORT=$(mktemp "reports/$(date +%Y%m%d-%H%M%S).XXXXXX")
log "Протокол: $BASE/$REPORT"
exec > >(tee -a "$REPORT") 2>&1
umask 022
if [[ $MODE == install ]]; then
    prepare_install "$@"
    # Последующие команды не должны читать ответы с терминала или из канала.
    exec </dev/null
    export DEBIAN_FRONTEND=noninteractive
    if [[ ${1-} == --resume ]]; then
        ROOT=$WORK/stage FW=$WORK/stage/boot/firmware
        attach_chroot
        kernel_packages verify
        boot_files verify
    else
        build_inputs >"$WORK/inputs"
        bootstrap
        desktop install
        create_user
        configure_ssh
        install_diagnostics
        configure_network
        kernel_packages install
        boot_files install
        finish_base
        boot_hook_files install
    fi
    verify_system
    detach_chroot
    build_inputs | cmp - "$WORK/inputs" || die "Параметры сборки изменились"
    touch "$WORK/ready"
    format_card
fi
guard_disk
if [[ $MODE == install ]]; then
    verify_written_disk "перед монтированием"
else
    verify_disk_identity "перед монтированием"
fi
mount_card
if [[ $MODE == repair-initramfs ]]; then
    repair_initramfs
    exit 0
fi
if [[ $MODE == configure-network ]]; then
    configure_network
    log "Настройки сети записаны"
    exit 0
fi
if [[ $MODE == install ]]; then
    rsync -aHAXx --numeric-ids --exclude=/boot/firmware/ "$WORK/stage/" "$ROOT/"
    copy_boot_files
    render cmdline.txt >"$FW/cmdline.txt"
    render fstab >"$ROOT/etc/fstab"
    echo "$ROOT_ID" >"$ROOT/etc/astra-rpi4"
    sync
fi
validate_card
