#!/usr/bin/env bash
# Внешние файлы не подмешиваются даже при отсутствии штатной пары.
firmware_pair() {
    local pkg path
    local -a pairs=()
    for pkg in $FIRMWARE_PACKAGES; do
        inside dpkg-query -L "$pkg" >"$WORK/files"
        while read -r path; do
            case $path in
                */start4.elf|*/fixup4.dat) log "$pkg: $path" ;;
            esac
            [[ $path == */start4.elf && -s $ROOT$path && -s $ROOT${path%/*}/fixup4.dat ]] || continue
            grep -Fxq "${path%/*}/fixup4.dat" <"$WORK/files" && pairs+=("$ROOT${path%/*}")
        done <"$WORK/files"
    done
    (("${#pairs[@]}"==1)) || die "Нужна одна согласованная пара start4.elf и fixup4.dat из одного DEB"
    PAIR=${pairs[0]}
}
kernel_image() {
    local src=${1:-$ROOT/boot/vmlinuz-$KVER} fmt
    fmt=$(file -b "$src")
    log "$fmt"
    case $fmt in
        *gzip*) gzip -dc "$src" ;;
        *XZ*) xz -dc "$src" ;;
        *Zstandard*) zstd -dc "$src" ;;
        *) cat "$src" ;;
    esac >"$WORK/Image"
    # Магия заголовка Linux Image arm64 по смещению 0x38.
    file "$WORK/Image"
    [[ $(od -An -tx1 -j56 -N4 "$WORK/Image" | tr -d ' \n') == 41524d64 ]] || die "Неизвестный формат ARM64 Image"
}
# Вызывается после kernel_image для того же исходника. На ранних картах
# оставляем только точную gzip-копию выбранного пакетного ядра.
exact_gzip_kernel() {
    [[ $(file -b "$1") == *gzip* ]] && cmp -s "$1" "$FW/kernel8.img"
}
verify_fat_kernel() {
    cmp -s "$WORK/Image" "$FW/kernel8.img" || exact_gzip_kernel "$1" ||
        die "Ядро не совпадает с FAT"
}
tree_report() {
    local dt=$1 key node status
    : >"$WORK/active-dt"
    dtc -q -I dtb -O dts -o "$WORK/tree.dts" "$dt"
    fdtget "$dt" / compatible | grep -F 'raspberrypi,4-model-b'
    printf "stdout-path: %s\n" "$(fdtget -d absent "$dt" /chosen stdout-path)"
    for key in serial0 serial1 ethernet0 mmc0 mmc1; do
        node=$(fdtget -d '' "$dt" /aliases "$key")
        if [[ -n $node ]]; then
            printf '%s -> %s ' "$key" "$node"
            fdtget "$dt" "$node" compatible
        else echo "Нет alias $key"; fi
    done
    # Печатаем статус каждого контроллера до исправлений firmware.
    while IFS= read -r node; do
        local comp
        comp=$(fdtget -t s -d '' "$dt" "$node" compatible)
        if [[ $comp =~ genet|ethernet|mmc|sdhci|emmc|uart|pl011|hdmi|vc4|vc5|v3d|pcie|usb|xhci|dwc|pixelvalve|hvs ]]; then
            status=$(fdtget -d okay "$dt" "$node" status)
            printf '%s %s status=%s\n' "$node" "$comp" "$status"
            if [[ $status == okay || $status == ok ]]; then printf '%s\n' "$comp" >>"$WORK/active-dt"; fi
        fi
    done < <(awk '/^[[:space:]]*[a-zA-Z0-9_,@.+-]+ \{$/{a[++i]=$1; for(j=1;j<=i;j++) printf "/%s",a[j];print ""} /^[[:space:]]*};/{if(i)i--}' "$WORK/tree.dts")
    require grep -Ei 'compatible.*genet' "$WORK/tree.dts"
    require grep -Ei 'compatible.*(sdhci|emmc|mmc)' "$WORK/tree.dts"
}
check_display_tree() {
    local comp
    for comp in brcm,bcm2711-vc5 brcm,2711-v3d brcm,bcm2711-hdmi0 brcm,bcm2711-hdmi1; do
        grep -Fxq "$comp" "$WORK/active-dt" || die "В DTB нет активного узла $comp"
    done
    require grep -Fq 'linux,cma-default;' "$WORK/tree.dts"
}
# Пересчитываем DAT из файлов пакета до разметки и при проверке карты.
# Сборка вне FAT позволяет проверять результат без записи в загрузочный раздел.
videocore_files() {
    local dir
    dir=$(mktemp -d "$WORK/videocore.XXXXXXXX")
    "$BASE/fixup4/build-fixup.sh" "$PAIR" --output "$dir/fixup4.dat" ||
        die "Ошибка сборки fixup4.dat. Проверьте версию linux-firmware-raspi и docs/bootloader.md"
    if [[ $1 == install ]]; then
        cp "$PAIR/start4.elf" "$dir/fixup4.dat" "$BASE/templates/config.txt" "$FW/"
    fi
    require cmp "$PAIR/start4.elf" "$FW/start4.elf"
    require cmp "$dir/fixup4.dat" "$FW/fixup4.dat"
    require cmp "$BASE/templates/config.txt" "$FW/config.txt"
}
# Состав FAT проверяется ещё при сборке, до первого обращения к разметке.
copy_boot_files() {
    local file
    for file in start4.elf fixup4.dat kernel8.img initrd.img bcm2711-rpi-4-b.dtb config.txt; do
        cp "$WORK/stage/boot/firmware/$file" "$FW/"
    done
}
boot_files() {
    local name src
    local -a trees
    name=bcm2711-rpi-4-b.dtb
    firmware_pair
    mkdir -p "$FW"
    videocore_files "$1"
    kernel_image "$ROOT/boot/vmlinuz-$KVER"
    mapfile -t trees < <(find "$ROOT/usr/lib" "$ROOT/boot" "$ROOT/lib/" -type f -name "$name" -path "*/*$KVER/*" -exec realpath {} + | sort -u)
    (("${#trees[@]}"==1)) || die "Нужен единственный DTB версии $KVER"
    src=${trees[0]}
    inside dpkg-query -S "${src#"$ROOT"}" || inside dpkg-query -S "*/$KVER/*/$name"
    tree_report "$src"
    check_display_tree
    require grep -Fq "brcm,bcm2711-emmc2" "$WORK/tree.dts"
    if [[ $UART_CONSOLE == ttyS1 ]]; then
        require grep -Fxq "CONFIG_SERIAL_8250_BCM2835AUX=y" "$CFG"
        require grep -Fxq "CONFIG_SERIAL_8250_CONSOLE=y" "$CFG"
        fdtget "$src" /chosen stdout-path | grep -E "^serial1(:|$)" || die "Проверьте UART_CONSOLE и DTB"
    fi
    if [[ $1 == install ]]; then
        cp "$src" "$FW/"
        cp "$WORK/Image" "$FW/kernel8.img"
        cp "$INITRD" "$FW/initrd.img"
    fi
    cmp "$src" "$FW/$name"
    verify_fat_kernel "$ROOT/boot/vmlinuz-$KVER"
    cmp "$INITRD" "$FW/initrd.img"
    file "$FW/kernel8.img"
    sha256sum "$FW"/{kernel8.img,initrd.img,*.dtb,start4.elf,fixup4.dat}
}
