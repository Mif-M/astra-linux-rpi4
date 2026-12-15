#!/usr/bin/env bash
# Для auto берём старшую из действительно установленных версий с модулями.
select_kernel() {
    local dir v
    : >"$WORK/versions"
    for dir in "$ROOT"/lib/modules/*; do
        v=${dir##*/}
        [[ -d $dir && -s $ROOT/boot/config-$v ]] || continue
        [[ -s $ROOT/boot/vmlinuz-$v || ${1:-} == repair ]] || continue
        echo "$v" >>"$WORK/versions"
    done
    # KERNEL_VERSION позволяет закрепить ABI из выбранного пакета.
    KVER=$KERNEL_VERSION
    if [[ $KVER == auto ]]; then KVER=$(sort -V "$WORK/versions" | tail -1); fi
    require grep -Fxq "$KVER" "$WORK/versions"
    inside dpkg-query -S "/boot/vmlinuz-$KVER"
    CFG=$ROOT/boot/config-$KVER
    INITRD=$ROOT/boot/initrd.img-$KVER
    "$BASE/tools/check-kernel.sh" "$CFG"
}
# Встроенные драйверы не имеют .ko. Для модульных проверяем дерево
# установленного ABI и включение в раннюю загрузку.
drivers() {
    local name mod path
    for name in ARM64 SECURITY_PARSEC ARCH_BCM2835 BLK_DEV_INITRD; do
        require grep -Fxq "CONFIG_$name=y" "$CFG"
    done
    while read -r name mod; do
        if grep -Fxq "CONFIG_$name=y" "$CFG"; then continue; fi
        require grep -Fxq "CONFIG_$name=m" "$CFG"
        path=$(inside modinfo -k "$KVER" -F filename "$mod")
        [[ $path == */modules/"$KVER"/* && -s $ROOT$path ]] || die "Нет модуля $mod"
        if [[ $1 == prepare ]]; then
            printf '%s\n' "$mod"
        else
            require grep -F "/modules/$KVER/" "$WORK/initrd" | grep -F "/${path##*/}"
        fi
    done <<'DRIVERS'
RASPBERRYPI_FIRMWARE raspberrypi
BCM2835_MBOX bcm2835-mailbox
MMC mmc_core
MMC_BLOCK mmc_block
MMC_SDHCI sdhci
MMC_SDHCI_PLTFM sdhci-pltfm
MMC_SDHCI_IPROC sdhci-iproc
EXT4_FS ext4
VFAT_FS vfat
BCMGENET genet
BROADCOM_PHY broadcom
DRIVERS
}
# Драйверы экрана загружаются по DT после подключения корня.
# Не добавляем их в initramfs и не передаём modprobe ABI ядра станции.
graphics_drivers() {
    local mod path
    require grep -Fxq CONFIG_CMA=y "$CFG"
    require grep -Fxq CONFIG_DMA_CMA=y "$CFG"
    for mod in vc4 v3d; do
        if grep -Fxq "CONFIG_DRM_${mod^^}=y" "$CFG"; then continue; fi
        require grep -Fxq "CONFIG_DRM_${mod^^}=m" "$CFG"
        path=$(inside modinfo -k "$KVER" -F filename "$mod")
        [[ $path == */modules/"$KVER"/* && -s $ROOT$path ]] || die "Нет модуля $mod"
    done
    inside modprobe --showconfig >"$WORK/modprobe.conf"
    if grep -E '^blacklist[[:space:]]+(vc4|v3d|simpledrm)([[:space:]]|$)' "$WORK/modprobe.conf"; then
        die "Обнаружена блокировка графического драйвера"
    fi
}
kernel_packages() {
    local -a packages
    read -ra packages <<<"$KERNEL_PACKAGE $PARSEC_PACKAGES $FIRMWARE_PACKAGES"
    if [[ $1 == install ]]; then install_packages "${packages[@]}"; fi
    installed "${packages[@]}"
    select_kernel normal
    graphics_drivers
    # Проверяем привязку файлов модулей из выбранных пакетов PARSEC к ABI.
    : >"$WORK/parsec"
    inside dpkg-query -L "linux-astra-modules-$KVER" >"$WORK/parsec"
    inside modinfo -k "$KVER" -F vermagic parsec | grep -F "$KVER "
    grep -F "/modules/$KVER/" "$WORK/parsec" | grep -E '/parsec\.ko(\.(xz|gz|zst))?$' || die "Нет модулей PARSEC для $KVER"
    if [[ $1 == install ]]; then
        inside depmod -a "$KVER"
        drivers prepare >"$WORK/modules"
        cat "$WORK/modules" >>"$ROOT/etc/initramfs-tools/modules"
        local action=-c
        if [[ -f $INITRD ]]; then action=-u; fi
        enable_busybox
        inside update-initramfs "$action" -k "$KVER"
    fi
    lsinitramfs "$INITRD" >"$WORK/initrd"
    require grep -Ex '(\./)?init' "$WORK/initrd"
    drivers verify
    verify_early_mount "$INITRD"
}
