#!/usr/bin/env bash
# Один набор файлов для штатных хуков и ручного запуска на плате.
boot_hook_files() {
    local mode=$1 file src dest
    for file in common firmware kernel repair boot-sync; do
        src=$BASE/lib/$file.sh
        dest=$ROOT/usr/local/lib/astra-rpi4/$file.sh
        if [[ $mode == install ]]; then install -Dm644 "$src" "$dest"; fi
        require cmp "$src" "$dest"
    done
    for dest in /usr/local/sbin/rpi-boot-sync /etc/kernel/postinst.d/zz-rpi-boot-sync /etc/initramfs/post-update.d/zz-rpi-boot-sync; do
        src=$BASE/tools/rpi-boot-sync.sh
        if [[ $mode == install ]]; then install -Dm755 "$src" "$ROOT$dest"; fi
        require test -x "$ROOT$dest"
        require cmp "$src" "$ROOT$dest"
    done
    if [[ $mode == install ]]; then
        printf '%s\n' "$KERNEL_VERSION" >"$ROOT/etc/astra-rpi4-kernel"
    fi
    require grep -Fxq "$KERNEL_VERSION" "$ROOT/etc/astra-rpi4-kernel"
}

check_boot_mount() {
    local id line
    id=$(< /etc/astra-rpi4)
    [[ $id =~ ^[0-9a-f]{8}-02$ && $(findmnt -rn -M / -o PARTUUID) == "$id" ]] ||
        die "Не найден корневой раздел установки Raspberry Pi"
    [[ $(findmnt -rn -M "$FW" -t vfat -O rw -o PARTUUID) == "${id%-02}-01" ]] ||
        die "Нужен смонтированный для записи FAT этой карты в $FW"
    grep -Fwq "root=PARTUUID=$id" "$FW/cmdline.txt" || die "Другой корень в cmdline.txt"
    for line in kernel=kernel8.img 'initramfs initrd.img followkernel' device_tree=bcm2711-rpi-4-b.dtb; do
        grep -Fxq "$line" "$FW/config.txt" || die "Нет $line в config.txt"
    done
}

# update-initramfs -k all вызывает хук для нескольких ABI. Старое ядро
# не должно перезаписать выбранное. Учитываем закрепление при установке.
boot_abi() {
    local pin=$1 image
    if [[ $pin == auto ]]; then
        for image in "$ROOT"/boot/vmlinuz-*; do
            [[ -f $image ]] || continue
            printf '%s\n' "${image##*/vmlinuz-}"
        done | sort -V | tail -1
    else
        printf '%s\n' "$pin"
    fi
}

prepare_boot_set() {
    local dt
    local -a trees
    CFG=$ROOT/boot/config-$KVER
    INITRD=$ROOT/boot/initrd.img-$KVER
    require test -s "$INITRD"
    require test -s "$CFG"
    require test -d "$ROOT/lib/modules/$KVER"
    dpkg-query -L "linux-image-$KVER" >"$WORK/package"
    require grep -Fxq "/boot/vmlinuz-$KVER" "$WORK/package"
    mapfile -t trees < <(grep -F "/$KVER/" "$WORK/package" | grep '/bcm2711-rpi-4-b\.dtb$')
    (( ${#trees[@]} == 1 )) || die "Нужен один DTB платы из пакета ядра $KVER"
    dt=$ROOT${trees[0]}
    kernel_image "$ROOT/boot/vmlinuz-$KVER"
    tree_report "$dt" >"$WORK/tree.log"
    check_display_tree
    require grep -Fq 'brcm,bcm2711-emmc2' "$WORK/tree.dts"
    graphics_drivers
    modinfo -k "$KVER" -F vermagic parsec | grep -F "$KVER "
    # Проверяем тот же снимок, который затем передадим на FAT.
    cp --reflink=auto "$INITRD" "$WORK/initrd.img"
    lsinitramfs "$WORK/initrd.img" >"$WORK/initrd"
    require grep -Exq '(\./)?init' "$WORK/initrd"
    drivers verify >"$WORK/drivers"
    verify_early_mount "$WORK/initrd.img"
    # На ранних картах уже работает gzip-копия vmlinuz. Если на FAT
    # ровно этот проверенный vmlinuz, оставляем его при обновлении initrd.
    if cmp -s "$ROOT/boot/vmlinuz-$KVER" "$FW/kernel8.img" &&
       [[ $(file -b "$FW/kernel8.img") == *gzip* ]]; then
        cp "$ROOT/boot/vmlinuz-$KVER" "$WORK/kernel8.img"
    else
        mv "$WORK/Image" "$WORK/kernel8.img"
    fi
    cp "$dt" "$WORK/bcm2711-rpi-4-b.dtb"
    require cmp "$INITRD" "$WORK/initrd.img"
}

# Сначала все новые файлы попадают во временный каталог на той же FAT.
# При ошибке переименования возвращаем старые файлы в обратном порядке.
finish_boot_sync() {
    local rc=$? f
    trap - EXIT
    trap '' INT TERM HUP
    set +e
    if [[ -n ${STAGE:-} ]]; then
        for f in kernel8.img bcm2711-rpi-4-b.dtb initrd.img; do
            if [[ -e $STAGE/$f.old ]]; then
                mv -fT "$STAGE/$f.old" "$FW/$f" || { log "Ошибка отката $f. Сохраните $STAGE"; rc=1; }
            fi
            if [[ -f $STAGE/$f ]]; then rm -- "$STAGE/$f"; fi
        done
        rmdir "$STAGE" || rc=1
        sync -f "$FW" || rc=1
    fi
    rm -r -- "$WORK"
    exit "$rc"
}

publish_boot_set() {
    local mode=$1 f backup
    local -a changed=()
    [[ ! -e $FW/.rpi-update ]] || die "Обнаружена незавершённая запись в $FW/.rpi-update"
    for f in initrd.img bcm2711-rpi-4-b.dtb kernel8.img; do
        require test -s "$FW/$f"
        if ! cmp -s "$WORK/$f" "$FW/$f"; then changed+=("$f"); fi
    done
    if (( ! ${#changed[@]} )); then log "FAT соответствует $KVER"; return; fi
    [[ $mode != check ]] || die "Требуется синхронизация: ${changed[*]}"

    mkdir "$FW/.rpi-update"
    STAGE=$FW/.rpi-update
    for f in "${changed[@]}"; do
        cp "$WORK/$f" "$STAGE/$f"
        require cmp "$WORK/$f" "$STAGE/$f"
    done
    backup=$(mktemp -d "$ROOT/boot/rpi-backup.XXXXXXXX")
    for f in initrd.img bcm2711-rpi-4-b.dtb kernel8.img; do
        cp "$FW/$f" "$backup/$f"
        require cmp "$FW/$f" "$backup/$f"
    done
    log "Предыдущий комплект сохранён в $backup"
    sync -f "$backup"
    sync -f "$FW"
    for f in "${changed[@]}"; do
        mv -T "$FW/$f" "$STAGE/$f.old"
        mv -T "$STAGE/$f" "$FW/$f"
        require cmp "$WORK/$f" "$FW/$f"
    done
    sync -f "$FW"
    # После успешной записи всего комплекта откат уже не требуется.
    STAGE=''
    for f in "${changed[@]}"; do rm -- "$FW/.rpi-update/$f.old"; done
    rmdir "$FW/.rpi-update"
    sync -f "$FW"
    log "Синхронизирован $KVER: ${changed[*]}"
}
