#!/usr/bin/env bash
# Операции только в каталоге теста. Проверяем отказ между заменами файлов.
set -euo pipefail
cd "$(dirname "$0")/.."
source lib/common.sh
source lib/boot-sync.sh
BASE=$PWD
ROOT=$(mktemp -d)
trap 'rm -r -- "$ROOT"' EXIT
FW=$ROOT/boot/firmware
mkdir -p "$FW"
KERNEL_VERSION=auto
boot_hook_files install
boot_hook_files verify
for dir in kernel/postinst.d initramfs/post-update.d; do
    run-parts --test "$ROOT/etc/$dir" | grep -Fxq "$ROOT/etc/$dir/zz-rpi-boot-sync"
done
touch "$ROOT/boot/vmlinuz-6.9" "$ROOT/boot/vmlinuz-6.10"
[[ $(boot_abi auto) == 6.10 && $(boot_abi 6.9) == 6.9 ]]
KVER=6.10
files=(initrd.img bcm2711-rpi-4-b.dtb kernel8.img)
for file in "${files[@]}"; do echo old >"$FW/$file"; done
echo keep >"$FW/config.txt"
# shellcheck disable=SC2317,SC2329
prepare_boot_set() { for f in "${files[@]}"; do echo final >"$WORK/$f"; done; }
exercise_publish() (
    set -e
    local WORK
    WORK=$(mktemp -d "$ROOT/work.XXXXXXXX")
    trap finish_boot_sync EXIT
    for file in "${files[@]}"; do echo new >"$WORK/$file"; done
    if [[ $1 == fail ]]; then
        mv() {
            if [[ $2 == "$FW/.rpi-update/kernel8.img" ]]; then return 1; fi
            command mv "$@"
        }
    fi
    publish_boot_set "$1"
)
set +e
exercise_publish check
rc=$?
exercise_publish fail
failure=$?
set -e
((rc != 0 && failure != 0))
[[ ! -e $FW/.rpi-update ]]
for file in "${files[@]}"; do grep -Fxq old "$FW/$file"; done
exercise_publish sync
exercise_publish check
for file in "${files[@]}"; do grep -Fxq new "$FW/$file"; done
grep -Fxq keep "$FW/config.txt"
[[ $(find "$ROOT/boot" -name 'rpi-backup.*' | wc -l) == 2 ]]
# При пересборке только initramfs остальные файлы не заменяются.
before=$(stat -c %i "$FW/kernel8.img" "$FW/bcm2711-rpi-4-b.dtb")
echo changed >"$FW/initrd.img"
exercise_publish sync
grep -Fxq new "$FW/initrd.img"
[[ $before == "$(stat -c %i "$FW/kernel8.img" "$FW/bcm2711-rpi-4-b.dtb")" ]]
# Следы прерванной записи запрещают даже подтверждение готовности.
mkdir "$FW/.rpi-update"
set +e
exercise_publish check
rc=$?
set -e
((rc != 0))
[[ -d $FW/.rpi-update ]]

# Эмулируем postinst до настройки модулей и завершение транзакции APT.
rmdir "$FW/.rpi-update"
pending=$ROOT/boot/.rpi-sync-pending
apt-config -c "$ROOT/etc/apt/apt.conf.d/99-rpi-boot-sync" dump | grep 'rpi-boot-sync --finalize' >/dev/null
# shellcheck disable=SC2317,SC2329
dpkg-query() { echo "install ok $module_state"; }
# shellcheck disable=SC2317,SC2329
check_boot_mount() { :; }
module_state=unpacked
begin_boot_sync kernel
[[ $(<"$pending") == "$KVER" ]]
if (begin_boot_sync check) || (begin_boot_sync finalize); then exit 1; fi
[[ -f $pending && $(<"$FW/initrd.img") == new ]]
module_state=installed
(begin_boot_sync finalize)
[[ ! -e $pending && $(<"$FW/initrd.img") == final ]]
(begin_boot_sync check)
