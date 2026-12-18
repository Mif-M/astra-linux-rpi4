#!/usr/bin/env bash
# Важна активная регистрация в ядре. Файл пакета может уже содержать F,
# пока ядро использует старое правило. Службы станции здесь не меняем.
check_arm64_binfmt() {
    local dir=$1 entry=$1/qemu-aarch64
    if ! grep -qsx enabled "$dir/status"; then
        log "binfmt_misc отключён или недоступен. Проверьте systemctl status systemd-binfmt"
    elif ! grep -qsx enabled "$entry"; then
        log "Обработчик qemu-aarch64 отсутствует или отключён. Проверьте пакеты QEMU и systemd-binfmt"
    elif ! grep -qs '^flags: .*F' "$entry"; then
        log "В активном правиле qemu-aarch64 нет флага F для ARM64 chroot"
        log "На Astra 1.8.4 с QEMU 8.2 оставьте qemu-user-static. Пакет qemu-user-binfmt с ним конфликтует"
        log "Проверьте правило: cat /usr/lib/binfmt.d/qemu-aarch64.conf"
        log "Если в конце правила есть F, перечитайте его: sudo systemctl restart systemd-binfmt"
        log "Сверьте флаги: cat $entry"
    else
        return 0
    fi
    log "См. docs/installation.md, раздел «Регистрация QEMU». После исправления повторите sudo ./install.sh --check"
    return 1
}

preflight() {
    local cmd missing=0
    local -a cmds=(lsblk ls awk sfdisk blkid blockdev swapon findmnt mount umount unshare flock sync)
    if [[ $MODE != configure-network ]]; then
        cmds+=(chroot dpkg-deb file dtc fdtget lsinitramfs unmkinitramfs cpio gzip xz zstd od dd head sha256sum ssh-keygen)
        cmds+=(cmp stat mktemp)
        [[ -x $BASE/fixup4/build-fixup.sh && -x $BASE/fixup4/inspect-fixup.sh ]] || { log "Нет утилит сборки fixup4.dat"; missing=1; }
        case $(uname -m) in
            aarch64) ;;
            x86_64)
                check_arm64_binfmt /proc/sys/fs/binfmt_misc || missing=1 ;;
            *) die "Архитектура станции не поддерживается" ;;
        esac
    fi
    if [[ $MODE == check || $MODE == install ]]; then
        cmds+=(mkfs.vfat mkfs.ext4 udevadm rsync wget gpgv ar tar "$BOOTSTRAP_BIN")
        [[ -s $BOOTSTRAP_DIR/scripts/$TARGET_RELEASE ]] || { log "Нет сценария debootstrap Astra"; missing=1; }
        [[ -s $ASTRA_KEYRING ]] || { log "Проверьте ASTRA_KEYRING"; missing=1; }
    fi
    if [[ $MODE == repair-initramfs ]]; then cmds+=(wget tar dpkg-query); fi
    for cmd in "${cmds[@]}"; do
        command -v "$cmd" >/dev/null || { log "Не найден $cmd"; missing=1; }
    done
    if [[ $MODE != configure-network ]] && { ! command -v dtc >/dev/null || ! command -v fdtget >/dev/null; }; then
        log "Для dtc и fdtget выполните на рабочей станции sudo apt install device-tree-compiler"
    fi
    log "Станция $(uname -m), цель $TARGET_RELEASE"
    ((EUID==0)) || { log "Требуется root"; missing=1; }
    if [[ $MODE == check ]]; then
        if ((missing==0)); then log "Инструменты станции проверены"; fi
        [[ -n $TARGET_DEVICE ]] || { log "Не задан TARGET_DEVICE"; missing=1; }
        ( read_repos ) || missing=1
        ( package_settings ) || missing=1
        ((missing==0)) || die "Установка не готова. Проверьте сообщения выше"
    fi
    ((missing==0)) || die "Окружение не готово"
    guard_disk
    if [[ $MODE == check ]]; then
        log "Локальные настройки и диск проверены. Для восстановления нужен доступ к точной версии DEB по HTTPS, доступность пакетов не проверялась"
    fi
}
package_settings() {
    package_list "$KERNEL_PACKAGE"
    package_list "$PARSEC_PACKAGES"
    package_list "$FIRMWARE_PACKAGES"
    package_list "$TIME_PACKAGE"
    [[ $TIME_SERVICE =~ ^[a-z][a-z0-9-]+$ && $ADMIN_GROUPS =~ ^[a-z][a-z0-9-]*(\ [a-z][a-z0-9-]*)*$ ]] || die "Служба или группы"
    if [[ -n $SSH_PUBLIC_KEY ]]; then
        [[ -f $SSH_PUBLIC_KEY && $(awk 'END{print NR}' "$SSH_PUBLIC_KEY") == 1 ]] || die "Нужен один открытый ключ"
        require grep -Eq '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/=]+( |$)' "$SSH_PUBLIC_KEY"
        ssh-keygen -lf "$SSH_PUBLIC_KEY"
    fi
}
