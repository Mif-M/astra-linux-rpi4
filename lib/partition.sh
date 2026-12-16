#!/usr/bin/env bash
inventory() { lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TRAN,TYPE,FSTYPE,MOUNTPOINTS; }
partition_path() {
    if [[ $1 =~ [0-9]$ ]]; then printf '%sp%s' "$1" "$2"; else printf '%s%s' "$1" "$2"; fi
}
disk_sequence() { cat "/sys/class/block/${TARGET_DEVICE##*/}/diskseq"; }
disk_layout() { lsblk -bnrpo NAME,TYPE,SIZE,START,PARTUUID,UUID,FSTYPE "$TARGET_DEVICE"; }
# MODEL и SERIAL в выводе lsblk зависят от состояния базы udev.
# Разметка изменяет PTUUID, но не должна менять атрибуты диска в sysfs.
identity_from_sysfs() {
    local sys=$1 key parent seq value
    read -r seq <"$sys/diskseq" || return 1
    [[ $seq =~ ^[0-9]+$ ]] || return 1
    printf 'path=%s\ndiskseq=%s\n' "$sys" "$seq"
    for key in dev size ro device/model device/cid device/serial; do
        case $key in device/*) [[ -e $sys/$key ]] || continue ;; esac
        value=$(cat "$sys/$key") || return 1
        printf '%s=%s\n' "$key" "$value"
    done
    # Для USB берём серийный номер ближайшего устройства, не корневого хаба.
    parent=$sys
    while [[ $parent == */* && -n $parent ]]; do
        if [[ -e $parent/idVendor ]]; then
            if [[ -e $parent/serial ]]; then
                value=$(cat "$parent/serial") || return 1
                printf 'usb_serial=%s\n' "$value"
            fi
            break
        fi
        parent=${parent%/*}
    done
    [[ $(cat "$sys/diskseq") == "$seq" ]]
}
disk_identity() {
    local sys
    sys=$(realpath -e "/sys/class/block/${TARGET_DEVICE##*/}") || return 1
    identity_from_sysfs "$sys"
}
verify_disk_identity() {
    local current
    current=$(disk_identity) || die "Не удалось проверить $TARGET_DEVICE ($1)"
    if [[ -z $IDENTITY || $current != "$IDENTITY" ]]; then
        log "Расхождение параметров $TARGET_DEVICE ($1)"
        diff -u --label 'до' --label 'сейчас' <(printf '%s\n' "$IDENTITY") <(printf '%s\n' "$current") >&2 || :
        die "Носитель сменился или изменились его параметры. Запись остановлена"
    fi
}
# Получаем состояние отдельно от проверки значения. Пустой вывод при
# ошибке команды не доказывает, что устройство свободно.
disk_field() {
    local value
    value=$(lsblk -bdnro "$1" "$2") || die "Не удалось прочитать $1 для $2"
    printf '%s' "$value"
}
guard_disk() {
    local d=$TARGET_DEVICE node kind dev tree sys swap devices rootdev holders mounts mounted size field
    [[ $d =~ ^/dev/[a-zA-Z0-9_-]+$ && -b $d && ! -L $d ]] || die "Нужен путь к целому диску"
    field=$(disk_field TYPE "$d") || die "Тип диска неизвестен"
    [[ $field == disk ]] || die "Нужен целый диск"
    field=$(disk_field RO "$d") || die "Режим диска неизвестен"
    [[ $field == 0 ]] || die "Нужен доступный для записи диск"
    rootdev=$(findmnt -nro MAJ:MIN /) || die "Не определён корень"
    [[ $rootdev =~ ^[0-9]+:[0-9]+$ && -e /sys/dev/block/$rootdev ]] || die "Нельзя установить физический носитель корня"
    tree=$(lsblk -nrpo NAME,TYPE,MAJ:MIN "$d") || die "Ошибка чтения дерева диска"
    devices=$(swapon --show=NAME --noheadings --raw) || die "Не удалось проверить swap"
    [[ $tree == "$d disk "* ]] || die "Нет информации о диске"
    while read -r node kind dev; do
        [[ -b $node && $dev =~ ^[0-9]+:[0-9]+$ && ( $kind == disk || $kind == part ) && $dev != "$rootdev" ]] ||
            die "Системный диск или активный LVM/RAID: $node"
        sys=/sys/dev/block/$dev
        holders=$(ls -A "$sys/holders/") || die "Не удалось прочитать holders для $node"
        [[ -z $holders ]] || die "Устройство занято: $node"
        for mounts in /proc/{self,1}/mountinfo; do
            mounted=$(awk -v n="$dev" 'NF < 10 {exit 2} $3==n {found=1} END{if (!NR) exit 2; print found+0}' "$mounts") ||
                die "Ошибка чтения $mounts"
            [[ $mounted == 0 ]] || die "Раздел используется: $node"
        done
        mounted=$(disk_field MOUNTPOINTS "$node") || die "Не проверены монтирования $node"
        [[ -z $mounted ]] || die "Раздел используется: $node"
        while read -r swap; do
            [[ -z $swap || ! $node -ef $swap ]] || die "Активный swap"
        done <<< "$devices"
        if [[ $kind == part ]]; then
            [[ $(partition_path "$d" "$(cat "$sys/partition")") == "$node" ]] || die "Неизвестный раздел"
        fi
    done <<< "$tree"
    for sys in /sys/class/block/"${d##*/}"/*/partition; do
        [[ -e $sys ]] || continue
        node=$(partition_path "$d" "$(cat "$sys")")
        [[ $tree == *"$node part "* ]] || die "Неполный список разделов"
    done
    P1=$(partition_path "$d" 1)
    P2=$(partition_path "$d" 2)
    field=$(disk_field LOG-SEC "$d") || die "Размер сектора неизвестен"
    [[ $field == 512 ]] || die "Для SD требуется сектор 512 байт"
    size=$(disk_field SIZE "$d") || die "Размер диска неизвестен"
    [[ $size =~ ^[1-9][0-9]*$ && $size -lt 2199023255552 ]] || die "Некорректный размер диска для MBR"
}
# Только пропущенный путь даёт повторную попытку. Любой другой
# несовпадающий ответ, пустая строка и конец ввода отменяют запись.
confirm_erase() {
    local device=$1 answer
    while true; do
        printf 'ВСЕ данные на %s будут уничтожены. Для отмены нажмите Enter.\nВведите целиком «ERASE %s»: ' "$device" "$device"
        IFS= read -r answer || return 1
        case $answer in
            "ERASE $device") return 0 ;;
            ERASE) printf 'Пропущен путь к диску. Запись не начата.\n' ;;
            *) return 1 ;;
        esac
    done
}
# Сверяем номер подключения носителя до и после длительной подготовки.
format_card() {
    local size end=$((BOOT_SIZE_MIB+1))
    size=$(du -sx -B1 "$ROOT" | cut -f1)
    (( $(blockdev --getsize64 "$TARGET_DEVICE") > end*1048576+size+size/8+536870912 )) || die "Мало места на карте"
    (( $(du -sb "$FW" | cut -f1) < BOOT_SIZE_MIB*1000000 )) || die "Мало места на FAT"
    guard_disk
    inventory
    sfdisk --list "$TARGET_DEVICE"
    # Подтверждение получено до debootstrap. Проверяем, что диск всё тот же.
    verify_approved_disk
    # sfdisk удерживает блокировку при записи таблицы, отдельно ждём udev.
    # Отдельная метка этой операции позволяет распознать именно новую MBR.
    NEW_MBR=$(od -An -N4 -tx4 /dev/urandom | tr -d ' ')
    [[ $NEW_MBR =~ ^[0-9a-f]{8}$ && $NEW_MBR != 00000000 ]] || die "Не получен ID MBR"
    sfdisk --lock=yes --wipe always --wipe-partitions always "$TARGET_DEVICE" <<TABLE
label: dos
label-id: 0x$NEW_MBR
unit: sectors

start=2048, size=$((BOOT_SIZE_MIB*2048)), type=c, bootable
start=$((end*2048)), type=83
TABLE
    udevadm settle
    guard_disk
    check_table
    verify_written_disk "перед mkfs.vfat"
    mkfs.vfat -F 32 -n SYSTEM-BOOT "$P1"
    guard_disk
    verify_written_disk "перед mkfs.ext4"
    mkfs.ext4 -L writable "$P2"
    udevadm settle
    inventory
    blkid -c /dev/null "$P1" "$P2"
}
verify_written_disk() {
    verify_disk_identity "$1"
    # Читаем прямо с диска, независимо от кэша blkid и базы udev.
    [[ $(blkid -p -s PTUUID -o value "$TARGET_DEVICE") == "$NEW_MBR" ]] ||
        die "Не совпадает идентификатор записанной MBR ($1)"
}
check_table() {
    local d=$TARGET_DEVICE
    [[ $(lsblk -dnro PTTYPE "$d") == dos && $(lsblk -nrpo NAME "$d" | wc -l) == 3 &&
       $(lsblk -dnro START "$P1") == 2048 &&
       $(blockdev --getsz "$P1") == $((BOOT_SIZE_MIB*2048)) &&
       $(lsblk -dnro START "$P2") == $(((BOOT_SIZE_MIB+1)*2048)) &&
       $(blockdev --getsz "$P2") == $(($(blockdev --getsz "$d")-(BOOT_SIZE_MIB+1)*2048)) &&
       $(lsblk -dnro PARTFLAGS "$P1") == 0x80 ]] || die "Не совпадает разметка MBR"
    sfdisk --verify "$d"
}
tag() { blkid -c /dev/null -s "$2" -o value "$1"; }
mount_card() {
    check_table
    [[ $(tag "$P1" TYPE) == vfat && $(tag "$P1" LABEL) == SYSTEM-BOOT &&
       $(tag "$P2" TYPE) == ext4 && $(tag "$P2" LABEL) == writable ]] || die "Проверьте ФС"
    BOOT_ID=$(tag "$P1" PARTUUID)
    ROOT_ID=$(tag "$P2" PARTUUID)
    [[ $BOOT_ID =~ ^[0-9a-f]{8}-01$ && $ROOT_ID == "${BOOT_ID%-01}-02" ]] || die "Некорректные PARTUUID"
    ROOT=$WORK/card FW=$WORK/card/boot/firmware
    mkdir "$ROOT"
    mount -t ext4 "$P2" "$ROOT"
    if [[ $MODE != install ]]; then
        [[ -f $ROOT/etc/astra-rpi4 && $(<"$ROOT/etc/astra-rpi4") == "$ROOT_ID" ]] || die "Нет метки установки проекта"
        require grep -Fqx "PARTUUID=$ROOT_ID / ext4 defaults 0 1" "$ROOT/etc/fstab"
    else
        mkdir -p "$FW"
    fi
    mount -t vfat -o umask=0077 "$P1" "$FW"
}
render() { sed -e "s/@UART@/$UART_CONSOLE/g" -e "s/@ROOT@/$ROOT_ID/g" -e "s/@BOOT@/$BOOT_ID/g" "$BASE/templates/$1"; }
