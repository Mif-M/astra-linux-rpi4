#!/usr/bin/env bash
# Запускаем настоящую цепочку проверок на обычных файлах. Изменяем пути
# только в копии библиотеки. Никаких устройств, монтирований и sudo.
set -euo pipefail
cd "$(dirname "$0")/.."
source lib/common.sh
source lib/prompts.sh
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
sed -e 's@/sys/@./sys/@g;s@/proc/@./proc/@g;s@-b \$@-f $@g' \
    -e 's@\^/dev/@^dev/@g' lib/partition.sh >"$tmp/partition.sh"
cd "$tmp"
# shellcheck source=lib/partition.sh
source ./partition.sh
mkdir -p dev sys/dev/block/{8:0,8:1,8:2,8:9}/holders proc/{1,self} stage/boot/firmware
touch dev/test{,1,2}
echo 1 >sys/dev/block/8:1/partition
echo 2 >sys/dev/block/8:2/partition
echo '1 0 8:9 / / rw - ext4 root rw' | tee proc/1/mountinfo >proc/self/mountinfo
TARGET_DEVICE=dev/test ROOT=stage FW=stage/boot/firmware BOOT_SIZE_MIB=1024
export TARGET_DEVICE ROOT FW BOOT_SIZE_MIB
export IDENTITY=ok ORIGINAL_LAYOUT=stable
# shellcheck disable=SC2317,SC2329
{
    findmnt() { echo 8:9; }
    swapon() { case $fault in swap) echo dev/test1;; swap-error) return 1;; esac; }
    disk_identity() { echo ok; }
    disk_layout() { echo stable; }
    lsblk() {
        case ${2-} in
            TYPE) echo disk ;;
            RO) echo 0 ;;
            NAME,TYPE,MAJ:MIN)
                printf 'dev/test disk 8:0\ndev/test1 part 8:1\ndev/test2 part 8:2\n'
                case $fault in raid|lvm) echo "dev/test1 $fault 8:1";; tree) return 1;; esac ;;
            MOUNTPOINTS)
                case $fault in mounts) return 1;; auto) if [[ -f table ]]; then echo /media; fi;; esac ;;
            LOG-SEC) echo 512 ;;
            SIZE) echo 8000000000 ;;
        esac
    }
    blockdev() { echo 8000000000; }
    sfdisk() { if [[ $1 != --list ]]; then touch table; fi; }
    udevadm() { :; }
    check_table() { :; }
    blkid() { echo "$NEW_MBR"; }
    mkfs.vfat() { touch fat; }
    mkfs.ext4() { touch ext; }
    mount() { echo "$*" >>mounted; }
    tag() {
        case $1:$2 in
            dev/test1:TYPE) echo vfat;; dev/test1:LABEL) echo SYSTEM-BOOT;;
            dev/test2:TYPE) echo ext4;; dev/test2:LABEL) echo writable;;
            *:PARTUUID) echo "12345678-0${1: -1}";;
        esac
    }
}
fault=none
guard_disk
refuse() {
    if ( "$@" ) >/dev/null 2>&1; then echo "Пропущен отказ $fault"; exit 1; fi
}
for fault in swap swap-error raid lvm tree mounts; do refuse guard_disk; done
fault=none
touch sys/dev/block/8:1/holders/dm-0
refuse guard_disk
rm sys/dev/block/8:1/holders/dm-0
rmdir sys/dev/block/8:1/holders
refuse guard_disk
mkdir sys/dev/block/8:1/holders
mv proc/1/mountinfo saved
refuse guard_disk
sed 's/8:9/8:2/' saved >proc/1/mountinfo
refuse guard_disk
mv saved proc/1/mountinfo
IDENTITY=changed refuse format_card
[[ ! -e table ]]
fault=auto refuse format_card
[[ -e table && ! -e fat && ! -e ext ]]
export WORK=. MODE=install
format_card
guard_disk
verify_written_disk test
mount_card
[[ -e fat && -e ext && $(wc -l <mounted) == 2 ]]
