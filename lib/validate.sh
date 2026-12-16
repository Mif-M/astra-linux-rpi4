#!/usr/bin/env bash
install_diagnostics() {
    install -Dm755 "$BASE/tools/diagnostics.sh" "$ROOT/usr/local/sbin/rpi-diagnostics"
    install -m644 "$BASE"/templates/rpi-diagnostics.* "$ROOT/etc/systemd/system/"
    mkdir -p "$ROOT/var/log/journal" "$ROOT/etc/systemd/journald.conf.d"
    printf '[Journal]\nStorage=persistent\n' >"$ROOT/etc/systemd/journald.conf.d/90-rpi.conf"
}
verify_system() {
    local service
    inside cat /etc/os-release >"$WORK/os-release"
    require grep -E '^ID="?astra"?$' "$WORK/os-release"
    require grep -E '^VERSION_ID="?4\.8([._"]|$)' "$WORK/os-release"
    [[ $(inside dpkg --print-architecture) == arm64 ]] || die "Архитектура"
    inside dpkg --audit >"$WORK/audit"
    cat "$WORK/audit"
    [[ ! -s $WORK/audit ]] || die "Ошибка dpkg"
    inside apt-get check
    check_sources
    require grep -Fxq "$TARGET_HOSTNAME" "$ROOT/etc/hostname"
    installed network-manager sudo initramfs-tools
    installed device-tree-compiler file zstd xz-utils diffutils
    boot_hook_files verify
    require test -d "$ROOT/var/log/journal"
    require grep -Fxq Storage=persistent "$ROOT/etc/systemd/journald.conf.d/90-rpi.conf"
    verify_user
    verify_ssh
    verify_network
    desktop verify
    for service in NetworkManager.service "$TIME_SERVICE.service" rpi-diagnostics.timer; do
        inside systemctl is-enabled "$service"
    done
    [[ $(inside systemctl get-default) == "$DEFAULT_TARGET" ]] || die "Неверная цель systemd"
    require test -x "$ROOT/usr/local/sbin/rpi-diagnostics"
}
validate_card() {
    [[ ! -e $ROOT/boot/.rpi-sync-pending && ! -e $ROOT/boot/firmware/.rpi-update ]] ||
        die "Незавершённое обновление FAT. См. docs/updates.md"
    check_table
    blkid -c /dev/null "$P1" "$P2"
    render fstab | cmp - "$ROOT/etc/fstab"
    render cmdline.txt | cmp - "$FW/cmdline.txt"
    [[ $(wc -l <"$FW/cmdline.txt") == 1 ]] || die "cmdline.txt"
    attach_chroot
    verify_system
    kernel_packages verify
    boot_files verify
    log "Проверка файлов завершена"
}
