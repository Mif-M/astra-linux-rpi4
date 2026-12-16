#!/usr/bin/env bash
# Для уже установленной Astra на плате. Не изменяем FAT при установке хуков.
set -euo pipefail
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
BASE=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=lib/common.sh
source "$BASE/lib/common.sh"
# shellcheck source=lib/boot-sync.sh
source "$BASE/lib/boot-sync.sh"
[[ $EUID == 0 && $# == 0 && $(dpkg --print-architecture) == arm64 ]] ||
    die "Запустите без аргументов от root на установленной плате ARM64"
ROOT=''
FW=/boot/firmware
check_boot_mount
for cmd in dtc fdtget file gzip xz zstd cmp modinfo unmkinitramfs lsinitramfs; do
    command -v "$cmd" >/dev/null || die "Не найден $cmd. См. docs/updates.md"
done
KERNEL_VERSION=auto
if [[ -f /etc/astra-rpi4-kernel ]]; then KERNEL_VERSION=$(< /etc/astra-rpi4-kernel); fi
[[ $KERNEL_VERSION =~ ^[a-zA-Z0-9][a-zA-Z0-9.+_-]*$ ]] || die "Проверьте /etc/astra-rpi4-kernel"
boot_hook_files install
/usr/local/sbin/rpi-boot-sync --check
