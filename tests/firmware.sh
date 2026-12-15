#!/usr/bin/env bash
# Локальная проверка на реальной паре из DEB. Ничего не скачивает.
set -euo pipefail
[[ $# == 1 ]] || { echo "Использование: $0 каталог-пары-Astra" >&2; exit 2; }
BASE=$(cd "$(dirname "$0")/.." && pwd -P)
PAIR=$(cd "$1" && pwd -P)
export PAIR
WORK=$(mktemp -d)
trap 'rm -r -- "$WORK"' EXIT
FW=$WORK/firmware
mkdir "$FW"
# shellcheck source=lib/common.sh
source "$BASE/lib/common.sh"
# shellcheck source=lib/firmware.sh
source "$BASE/lib/firmware.sh"
videocore_files install
videocore_files verify
(
    cd "$FW"
    sha256sum -c - <<'HASH'
b83ef7a0155493be5ab73b3f355d3517f5cad6763525e29b72a9951ac8c3690d  start4.elf
01700819558dc1a4229b4e080f9e3292a1f022a7ec5a6d548e7a3452a6e9c794  fixup4.dat
HASH
)
# Возврат исходного DAT на FAT должен быть обнаружен без исправления на месте.
cp "$PAIR/fixup4.dat" "$FW/"
if (videocore_files verify) >/dev/null 2>&1; then
    die "Пропущена подмена DAT"
fi
cmp "$PAIR/fixup4.dat" "$FW/fixup4.dat"
echo "Проверка загрузочной пары пройдена"
