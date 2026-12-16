#!/usr/bin/env bash
preflight() {
    local cmd missing=0
    local -a cmds=(lsblk sfdisk blkid blockdev swapon findmnt mount umount unshare flock sync)
    if [[ $MODE != configure-network ]]; then
        cmds+=(chroot dpkg-deb file dtc fdtget lsinitramfs unmkinitramfs cpio gzip xz zstd od dd head sha256sum ssh-keygen)
        cmds+=(awk cmp stat mktemp)
        [[ -x $BASE/fixup4/build-fixup.sh && -x $BASE/fixup4/inspect-fixup.sh ]] || { log "Нет утилит сборки fixup4.dat"; missing=1; }
        case $(uname -m) in
            aarch64) ;;
            x86_64)
                # F закрепляет статический интерпретатор и в другом корне.
                if [[ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]] || ! grep -qx enabled /proc/sys/fs/binfmt_misc/status ||
                   ! grep -qx enabled /proc/sys/fs/binfmt_misc/qemu-aarch64 ||
                   ! grep -q '^flags: .*F' /proc/sys/fs/binfmt_misc/qemu-aarch64; then
                    log "Требуется активный binfmt qemu-aarch64 с флагом F"; missing=1
                fi ;;
            *) die "Архитектура станции не поддерживается" ;;
        esac
    fi
    if [[ $MODE == check || $MODE == install ]]; then
        if [[ -s $BASE/config/repositories.list ]]; then read_repos; package_settings; fi
        cmds+=(mkfs.vfat mkfs.ext4 udevadm rsync wget gpgv ar tar "$BOOTSTRAP_BIN")
        [[ -s $BOOTSTRAP_DIR/scripts/$TARGET_RELEASE && -s $ASTRA_KEYRING ]] ||
            { log "Проверьте debootstrap Astra и keyring"; missing=1; }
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
    if [[ -n $TARGET_DEVICE ]]; then guard_disk; else log "Диск не задан"; fi
    ((missing==0)) || die "Окружение не готово"
    if [[ $MODE == check ]]; then log "Проверка окружения пройдена"; fi
}
package_settings() {
    package_list "$KERNEL_PACKAGE"
    package_list "$PARSEC_PACKAGES"
    package_list "$FIRMWARE_PACKAGES"
    if [[ $INSTALL_DESKTOP == yes ]]; then package_list "$FLY_PACKAGES"; fi
    package_list "$TIME_PACKAGE"
    [[ $TIME_SERVICE =~ ^[a-z][a-z0-9-]+$ && $ADMIN_GROUPS =~ ^[a-z][a-z0-9-]*(\ [a-z][a-z0-9-]*)*$ ]] || die "Служба или группы"
    if [[ -n $SSH_PUBLIC_KEY ]]; then
        [[ -f $SSH_PUBLIC_KEY && $(awk 'END{print NR}' "$SSH_PUBLIC_KEY") == 1 ]] || die "Нужен один открытый ключ"
        require grep -Eq '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/=]+( |$)' "$SSH_PUBLIC_KEY"
        ssh-keygen -lf "$SSH_PUBLIC_KEY"
    fi
}
