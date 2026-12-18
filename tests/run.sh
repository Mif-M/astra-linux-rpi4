#!/usr/bin/env bash
# Только файлы в mktemp. Никогда не используем локальный конфиг пользователя.
set -euo pipefail
cd "$(dirname "$0")/.."
for script in install.sh lib/*.sh tools/*.sh fixup4/*.sh tests/*.sh; do bash -n "$script"; done
shellcheck install.sh lib/*.sh tools/*.sh fixup4/*.sh tests/*.sh
bash tests/boot-sync.sh
bash tests/disk.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -r lib tools fixup4 install.sh templates "$tmp/"
mkdir "$tmp/config"
cp config/*.example "$tmp/config/"
cp tests/prompts.sh "$tmp/"
cd "$tmp"
export BASE=$tmp WORK=$tmp
for lib in lib/*.sh; do
    # shellcheck disable=SC1090
    source "$lib"
done
reject() {
    if ( "$@" ) >/dev/null 2>&1; then echo "Ожидался отказ: $*"; exit 1; fi
}
# Моделируем регистрацию ядра без изменения binfmt_misc станции.
mkdir binfmt
reject check_arm64_binfmt binfmt
echo enabled >binfmt/status
reject check_arm64_binfmt binfmt
printf 'enabled\nflags: POC\n' >binfmt/qemu-aarch64
if check_arm64_binfmt binfmt 2>hint.log; then exit 1; fi
grep -Fq 'sudo systemctl restart systemd-binfmt' hint.log
grep -Fq 'qemu-user-static' hint.log
for flags in POF OCPF; do
    printf 'enabled\nflags: %s\n' "$flags" >binfmt/qemu-aarch64
    check_arm64_binfmt binfmt
done
printf 'disabled\nflags: OCPF\n' >binfmt/qemu-aarch64
reject check_arm64_binfmt binfmt
echo disabled >binfmt/status
printf 'enabled\nflags: OCPF\n' >binfmt/qemu-aarch64
reject check_arm64_binfmt binfmt
# Проверяем только чтение ответа, без обращения к устройствам.
confirm_erase /dev/test <<<"ERASE /dev/test" >/dev/null
confirm_erase /dev/test <<<$'ERASE\nERASE /dev/test' >/dev/null
reject confirm_erase /dev/test <<<"ERASE"
reject confirm_erase /dev/test <<<""
reject confirm_erase /dev/test <<<$'ERASE /dev/other\nERASE /dev/test'
./install.sh --help
./install.sh --dry-run
if ./install.sh --check >check.log 2>&1; then exit 1; fi
grep -q TARGET_DEVICE check.log
grep -q repositories.list check.log
reject ./install.sh --invalid
reject ./install.sh --resume
reject ./install.sh --resume /tmp/untrusted
reject ./install.sh --resume /var/tmp/astra-rpi4.12345678 extra
reject ./install.sh --non-interactive
reject ./install.sh --non-interactive --erase /dev/test --diskseq wrong
reject ./install.sh --password NOT_A_PASSWORD
bash prompts.sh
(
    # Модель USB-картридера. Смена содержимого базы udev не требуется.
    export TARGET_DEVICE=/dev/test
    usb=$tmp/usb
    sys=$usb/block/test
    mkdir -p "$sys/device"
    touch "$usb/idVendor"
    echo reader >"$usb/serial"
    echo card >"$sys/device/model"
    echo 8:0 >"$sys/dev"
    echo 4000000 >"$sys/size"
    echo 0 >"$sys/ro"
    echo 17 >"$sys/diskseq"
    # shellcheck disable=SC2317,SC2329
    disk_identity() { identity_from_sysfs "$sys"; }
    # shellcheck disable=SC2317,SC2329
    blkid() { echo 00123abc; }
    IDENTITY=$(disk_identity)
    export IDENTITY NEW_MBR=00123abc
    verify_written_disk test
    NEW_MBR=aaaaaaaa reject verify_written_disk test
    for field in "$usb/serial" "$sys/device/model" "$sys/size" "$sys/ro" "$sys/diskseq"; do
        original=$(cat "$field")
        echo 99 >"$field"
        reject verify_written_disk test
        echo "$original" >"$field"
    done
    verify_written_disk test
    rm "$sys/diskseq"
    reject verify_written_disk test
)
(
    WORK=$tmp/saved
    export WORK SSH_PUBLIC_KEY=''
    mkdir -p "$WORK/stage" "$WORK/card"
    touch "$WORK/ready"
    build_inputs >"$WORK/inputs"
    # shellcheck disable=SC2317,SC2329
    stat() { echo "${ownership:-0:700}"; }
    # shellcheck disable=SC2317,SC2329
    findmnt() { echo "${mounted:-/}"; }
    ownership=1000:700 reject check_saved_build
    mounted=$WORK/stage/proc reject check_saved_build
    touch config/network.conf
    reject check_saved_build
    rm config/network.conf
    check_saved_build
    [[ ! -e $WORK/card ]]
    rm "$WORK/ready"
    reject check_saved_build
)
reject ./install.sh
reject ./install.sh --configure-network
reject ./install.sh --validate
reject ./install.sh --repair-initramfs
# shellcheck disable=SC2016
printf 'TARGET_DEVICE=$(touch BAD)\n' >config/install.conf
reject ./install.sh --dry-run
[[ ! -e BAD ]]
rm config/install.conf
load_settings
[[ $(partition_path /dev/sdb 1) == /dev/sdb1 && $(partition_path /dev/mmcblk0 2) == /dev/mmcblk0p2 &&
   $(partition_path /dev/nvme0n1 1) == /dev/nvme0n1p1 ]]
ROOT_ID=abc12345-02 BOOT_ID=abc12345-01
export ROOT_ID BOOT_ID
render fstab | grep -q 'PARTUUID=abc12345-01 /boot/firmware'
[[ $(render cmdline.txt | wc -l) == 1 ]]
render cmdline.txt | grep -q 'root=PARTUUID=abc12345-02 '
NETWORK_MODE=dhcp
check_network
profile | grep -Fxq method=auto
NETWORK_MODE=static
IP_ADDRESS=192.0.2.10/24 GATEWAY=192.0.2.1 DNS_SERVERS='192.0.2.2 192.0.2.3'
export NETWORK_MODE IP_ADDRESS GATEWAY DNS_SERVERS
check_network
profile | grep -Fxq 'dns=192.0.2.2;192.0.2.3;'
for bad in 192.0.2.255/24 192.0.2.0/24 192.0.2.1/24 192.0.2.8/33 192.0.2.8 192.0.2.999/24; do
    IP_ADDRESS=$bad reject check_network
done
GATEWAY=198.51.100.1 reject check_network
DNS_SERVERS=1.2.3.400 reject check_network
SEARCH_DOMAIN='a..b' reject check_network
NETWORK_MODE=other reject check_network
ASTRA_KEYRING=$tmp/key
export ASTRA_KEYRING
echo test >key
echo 'deb http://example.invalid/ 4.8_arm main' >config/repositories.list
reject read_repos
echo 'deb https://example.invalid/ 4.8_arm main contrib' >config/repositories.list
read_repos
[[ $SOURCES == *signed-by=* && $COMPONENTS == main,contrib ]]
# Наличие файла со штатными комментариями Astra допустимо, записи запрещены.
ROOT=$tmp
parts=$ROOT/etc/apt/sources.list.d
mkdir -p "$parts"
printf '%s' "$SOURCES" >"$ROOT/etc/apt/sources.list"
check_sources
printf '%s\n' '#deb https://example.invalid/ 4.8_arm-hotfix-main main' '   # комментарий' '' >"$parts/astra-hotfix.list"
touch "$parts/empty.sources"
check_sources
echo '  deb https://example.invalid/ 4.8_arm main' >>"$parts/astra-hotfix.list"
reject check_sources
: >"$parts/astra-hotfix.list"
printf 'Types: deb\nURIs: https://example.invalid/\n' >"$parts/empty.sources"
reject check_sources
echo 'deb [trusted=yes] https://example.invalid/ 4.8_arm main' >config/repositories.list
reject read_repos
echo 'deb https://example.invalid/ bookworm main' >config/repositories.list
reject read_repos
cat >test.dts <<'DTS'
/dts-v1/;
/ {
    compatible = "raspberrypi,4-model-b", "brcm,bcm2711";
    aliases { serial0 = &uart; };
    soc {
        uart: serial { compatible = "arm,pl011"; };
        mmc { compatible = "brcm,bcm2711-emmc2"; };
        ethernet { compatible = "brcm,bcm2711-genet-v5"; };
        hdmi { compatible = "brcm,bcm2711-hdmi0"; status = "disabled"; };
    };
};
DTS
dtc -I dts -O dtb -o test.dtb test.dts
tree_report test.dtb >out
grep -Fq 'serial0 -> /soc/serial' out
grep -Fq 'hdmi0 status=disabled' out
ROOT=$tmp KVER=test
export ROOT KVER
mkdir boot
printf '%056dARM\x64' 0 >boot/vmlinuz-test
kernel_image
gzip -c Image >boot/vmlinuz-test
kernel_image
# Восстановление в тестовом каталоге из локального синтетического DEB.
mkdir -p fixture/{DEBIAN,boot} var/lib/dpkg fat
cat >fixture/DEBIAN/control <<'PKG'
Package: linux-image-test
Version: 1.0
Architecture: arm64
Maintainer: Test <test@example.invalid>
Description: synthetic image
PKG
{ echo 'Status: install ok installed'; cat fixture/DEBIAN/control; } >var/lib/dpkg/status
mv boot/vmlinuz-test fixture/boot/
cp Image fat/kernel8.img
dpkg-deb --build fixture test.deb
export FW=$tmp/fat
(
    # Подменяем только запрос метаданных APT и транспорт. Проверяем DEB
    # и извлекаем vmlinuz штатными командами без доступа к сети.
    hash=$(sha256sum test.deb | cut -d' ' -f1)
    # shellcheck disable=SC2317,SC2329
    inside() {
        [[ $* == 'apt-get --print-uris download linux-image-test=1.0' ]] || return 1
        printf "'https://example.invalid/test.deb' linux-image-test_1.0_arm64.deb 0 SHA256:%s\n" "$hash"
    }
    # shellcheck disable=SC2317,SC2329
    wget() {
        [[ $1 == -O && $3 == -- && $4 == https://example.invalid/test.deb ]] || return 1
        cp test.deb "$2"
    }
    prepare_repair_kernel
    cmp "$REPAIR_SRC" fixture/boot/vmlinuz-test
    [[ ! -e boot/vmlinuz-test ]]
    hash=$(printf '%064d' 0) reject prepare_repair_kernel
    cp "$REPAIR_SRC" fat/kernel8.img
    prepare_repair_kernel
    # Валидный gzip с другим содержимым, затем повреждённая копия.
    { cat Image; echo foreign-abi; } | gzip >fat/kernel8.img
    reject prepare_repair_kernel
    cp "$REPAIR_SRC" fat/kernel8.img
    truncate -s -1 fat/kernel8.img
    reject prepare_repair_kernel
    echo mismatch >fat/kernel8.img
    reject prepare_repair_kernel
)
echo garbage >boot/vmlinuz-test
reject kernel_image
(
    load_settings
    ROOT=$tmp/ntp-test
    export NTP_SERVER=192.0.2.1
    check_network
    configure_ntp
    configure_ntp
    file=$ROOT/etc/systemd/timesyncd.conf.d/90-rpi.conf
    printf '[Time]\nNTP=\nNTP=192.0.2.1\n' | cmp - "$file"
    NTP_SERVER=192.0.2.256
    reject check_network
    NTP_SERVER=''
    configure_ntp
    [[ ! -e $file ]]
)
# Проверяем всю цепочку подготовки файлов без карты и привилегий.
(
    ROOT=$tmp/stage
    FW=$ROOT/boot/firmware
    mkdir -p "$FW"
    cursor_config install
    cursor_config verify
    cursor=$ROOT/etc/X11/xorg.conf.d/41-rpi-vc4-cursor.conf
    grep -Fq 'Option "SWcursor" "true"' "$cursor"
    grep -Fq 'Driver "modesetting"' "$cursor"
    echo changed >>"$cursor"
    reject cursor_config verify
    cursor_config install
    cursor_config verify
    cp templates/config.txt "$FW/"
    for file in start4.elf fixup4.dat kernel8.img initrd.img bcm2711-rpi-4-b.dtb; do
        echo test >"$FW/$file"
    done
    # Неизвестные прошивки отбрасываются до записи на SD.
    reject fixup4/build-fixup.sh "$FW" --output "$tmp/new.dat"
    [[ ! -e $tmp/new.dat ]]
    reject fixup4/build-fixup.sh "$FW" --output "$FW/fixup4.dat"
    grep -Fxq test "$FW/fixup4.dat"
    FW=$tmp/target-fat
    mkdir "$FW"
    copy_boot_files
    diff -r "$ROOT/boot/firmware" "$FW"
    for line in start_file=start4.elf fixup_file=fixup4.dat gpu_mem=64 disable_fw_kms_setup=1; do
        grep -Fxq "$line" "$FW/config.txt"
    done
    ! grep -Eq '(^| )(video|modprobe.blacklist|module_blacklist)=' templates/cmdline.txt || exit 1
    tree_report test.dtb >out
    reject check_display_tree
    CFG=$tmp/test-config
    export CFG
    printf '%s\n' CONFIG_CMA=y CONFIG_DMA_CMA=y CONFIG_DRM_VC4=y CONFIG_DRM_V3D=y >"$CFG"
    # shellcheck disable=SC2317,SC2329 # graphics_drivers вызывает подмену chroot
    inside() { printf '%s\n' "${rules:-}"; }
    graphics_drivers
    rules='blacklist vc4' reject graphics_drivers
    rules='blacklist v3d' reject graphics_drivers
)
# Проверяем последовательность без обращения к APT станции или карты.
(
    ROOT=$tmp/desktop
    mkdir -p "$ROOT/usr/share/xsessions"
    touch "$ROOT/usr/share/xsessions/fly.desktop"
    log_file=$tmp/tasksel-calls
    : >"$log_file"
    # shellcheck disable=SC2317,SC2329
    inside() {
        echo "$*" >>"$log_file"
        case "$*" in
            "apt-cache show edid-decode"|"test -s "*) return 0 ;;
            "tasksel install Fly") return "${task_rc:-0}" ;;
            "tasksel --list-tasks") printf 'i Fly-ssh\tSSH server\n%s Fly\tFly desktop\n' "${fly_status:-i}" ;;
            *) exit 2 ;;
        esac
    }
    # shellcheck disable=SC2317,SC2329
    install_packages() { echo "install $*" >>"$log_file"; }
    # shellcheck disable=SC2317,SC2329
    installed() { echo "verify $*" >>"$log_file"; }
    # shellcheck disable=SC2317,SC2329
    check_sources() { echo sources >>"$log_file"; }
    INSTALL_DESKTOP=no desktop install
    [[ ! -s $log_file ]]
    export INSTALL_DESKTOP=yes
    desktop install
    grep -E '^install tasksel|^tasksel install|^sources$' "$log_file" | diff -u - <(printf '%s\n' \
        'install tasksel tasksel-data dialog debconf-utils' sources 'tasksel install Fly' sources)
    grep -q '^verify .*fly-wm fly-dm .*libgl1-mesa-dri .*edid-decode' "$log_file"
    : >"$log_file"
    desktop verify
    if grep -Eq '^install |^tasksel install ' "$log_file"; then exit 1; fi
    fly_status=u reject desktop verify
    task_rc=1 reject desktop install
)
echo 'Тесты пройдены'
