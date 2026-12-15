#!/usr/bin/env bash
# Штатный parsecfs_mount_initramfs передаёт флаги после точки монтирования.
# klibc mount такой порядок отвергает. Выбираем штатный BusyBox Astra.
enable_busybox() {
    inside /bin/busybox --list | grep -Fx mount
    mkdir -p "$ROOT/etc/initramfs-tools/conf.d"
    printf 'BUSYBOX=y\n' >"$ROOT/etc/initramfs-tools/conf.d/zz-rpi-busybox"
}

verify_early_mount() {
    local unpack tree mount_bin
    unpack=$(mktemp -d "$WORK/unpack.XXXXXX")
    unmkinitramfs "$1" "$unpack"
    tree=$unpack
    if [[ -d $unpack/main ]]; then tree=$unpack/main; fi
    require test -x "$tree/scripts/init-bottom/parsecfs_mount_initramfs"
    mount_bin=$tree/usr/bin/mount
    if [[ ! -e $mount_bin ]]; then mount_bin=$tree/bin/mount; fi
    cmp -s "$mount_bin" "$ROOT/bin/busybox" || die "В initramfs команда mount не из BusyBox"
    lsinitramfs "$1" | grep -F "/modules/$KVER/" | grep -E '/parsec\.ko(\.(xz|gz|zst))?$' ||
        die "В initramfs не найден parsec.ko текущего ядра"
    log "Проверены mount BusyBox, parsec.ko и сценарий parsecfs"
}

install_repair_busybox() {
    local uri filename digest archive=$WORK/busybox.deb info
    if inside test -x /bin/busybox; then return 0; fi
    # Берём хеш из сохранённых индексов целевой системы, без APT станции.
    info=$(inside apt-get --print-uris download busybox)
    read -r uri filename _ digest <<<"$info"
    uri=${uri//\'/}
    [[ $digest =~ ^SHA256:[[:xdigit:]]{64}$ && $filename == busybox_*_arm64.deb ]] ||
        die "Проверьте индекс busybox ARM64"
    if [[ -n $BUSYBOX_DEB && -f $BUSYBOX_DEB ]]; then
        cp -- "$BUSYBOX_DEB" "$archive"
    else
        [[ $uri == https://* ]] || die "Для загрузки busybox нужен HTTPS или BUSYBOX_DEB"
        wget -O "$archive" -- "$uri"
    fi
    printf '%s  %s\n' "${digest#SHA256:}" "$archive" | sha256sum -c -
    install -m644 "$archive" "$ROOT/run/rpi-busybox.deb"
    inside dpkg -i /run/rpi-busybox.deb
}

# Получаем исключительно vmlinuz из той же версии DEB. Никакие сценарии
# пакета ядра не запускаются. Подготовка проходит на станции до записи на SD.
prepare_repair_kernel() {
    local pkg="linux-image-$KVER" version
    REPAIR_SRC="$ROOT/boot/vmlinuz-$KVER"
    [[ ! -L $REPAIR_SRC ]] || die "Неожиданная ссылка вместо vmlinuz"
    if [[ ! -s $REPAIR_SRC ]]; then
        [[ -f $KERNEL_DEB && $KERNEL_DEB_HASH =~ ^[0-9a-f]{64}$ ]] ||
            die "Нужны KERNEL_DEB и KERNEL_DEB_HASH из проверенного индекса Astra"
        cp -- "$KERNEL_DEB" "$WORK/kernel.deb"
        printf '%s  %s\n' "$KERNEL_DEB_HASH" "$WORK/kernel.deb" | sha256sum -c -
        # shellcheck disable=SC2016 # поле обрабатывает dpkg-query
        version=$(dpkg-query --admindir="$ROOT/var/lib/dpkg" -W -f='${Version}' "$pkg")
        [[ $(dpkg-deb -f "$WORK/kernel.deb" Package) == "$pkg" &&
           $(dpkg-deb -f "$WORK/kernel.deb" Architecture) == arm64 &&
           $(dpkg-deb -f "$WORK/kernel.deb" Version) == "$version" ]] ||
            die "Пакет ядра не совпадает с установленной версией"
        REPAIR_SRC=$WORK/vmlinuz
        dpkg-deb --fsys-tarfile "$WORK/kernel.deb" | tar -xOf - "./boot/vmlinuz-$KVER" >"$REPAIR_SRC"
    fi
    kernel_image "$REPAIR_SRC"
    cmp "$WORK/Image" "$FW/kernel8.img" || die "Ядро не совпадает с FAT"
}

repair_initramfs() {
    local answer backup action=-c
    check_sources
    attach_chroot
    select_kernel repair
    prepare_repair_kernel
    require test -s "$FW/initrd.img"
    [[ ! -L $INITRD ]] || die "Неожиданная ссылка вместо initramfs"
    inventory
    printf 'Восстановить ядро и пересобрать initramfs на %s без форматирования? Введите REPAIR %s: ' "$TARGET_DEVICE" "$TARGET_DEVICE" >/dev/tty
    IFS= read -r answer </dev/tty
    [[ $answer == "REPAIR $TARGET_DEVICE" ]] || die "Отменено"
    backup=$(mktemp -d "$ROOT/boot/rpi-backup.XXXXXXXX")
    log "Копии на корневом разделе: /boot/${backup##*/}"
    cp "$FW/initrd.img" "$backup/initrd.img"
    cmp "$FW/initrd.img" "$backup/initrd.img"
    if [[ -f $INITRD ]]; then cp "$INITRD" "$backup/initrd.img-$KVER"; fi
    sync
    if [[ $REPAIR_SRC == "$WORK/vmlinuz" ]]; then
        install -m644 "$REPAIR_SRC" "$backup/vmlinuz.new"
        mv "$backup/vmlinuz.new" "$ROOT/boot/vmlinuz-$KVER"
        cmp "$REPAIR_SRC" "$ROOT/boot/vmlinuz-$KVER"
        log "Восстановлен vmlinuz-$KVER"
    fi
    install_repair_busybox
    enable_busybox
    if [[ -s $INITRD ]]; then action=-u; fi
    inside update-initramfs "$action" -k "$KVER"
    kernel_packages verify
    inside dpkg --audit >"$WORK/repair-audit"
    cat "$WORK/repair-audit"
    [[ ! -s $WORK/repair-audit ]] || die "Ошибка dpkg"
    # До успешной проверки не заменяем файл, который читает firmware.
    cp "$INITRD" "$FW/initrd.img.new"
    sync
    cmp "$INITRD" "$FW/initrd.img.new"
    mv -f "$FW/initrd.img.new" "$FW/initrd.img"
    sync
    cmp "$INITRD" "$FW/initrd.img"
    sha256sum "$ROOT/boot/vmlinuz-$KVER" "$INITRD" "$FW/initrd.img"
    log "initramfs обновлён. Проверьте запуск на плате."
}
