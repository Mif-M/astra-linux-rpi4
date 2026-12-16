#!/usr/bin/env bash
# Сопоставление ELF32 VideoCore без запуска образов и записи в каталог прошивок.
set -euo pipefail
export LC_ALL=C
[[ $# == 2 ]] || { echo "Использование: $0 start4.elf second.elf" >&2; exit 2; }
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
index=0
for file in "$@"; do
    index=$((index+1))
    [[ -f $file && -r $file ]] || exit 2
    sha256sum -- "$file"
    stat -Lc 'bytes=%s' -- "$file"
    readelf -Wh -- "$file" > "$tmp/header"
    grep -E 'Machine:|Entry point|Number of section|Start of section' "$tmp/header"
    grep -q 'Machine:.*VideoCore' "$tmp/header" || exit 2
    readelf -Wl -- "$file" > "$tmp/ph"
    # Сравниваем адреса, размеры, флаги, выравнивание и точку входа.
    awk '/Entry point|^  LOAD /' "$tmp/ph" > "$tmp/load$index"
    readelf -WS -- "$file" | grep -E ' (signature|\.bss|\.shstrtab) '
done
diff -u "$tmp/load1" "$tmp/load2"
total=0
count=0
limit=$(stat -Lc '%s' -- "$1")
other=$(stat -Lc '%s' -- "$2")
while read -r tag offset _ _ size mem _; do
    [[ $tag == LOAD ]] || continue
    [[ $offset =~ ^0x[0-9a-fA-F]+$ && $size =~ ^0x[0-9a-fA-F]+$ && $mem =~ ^0x[0-9a-fA-F]+$ ]] || exit 2
    ((offset+size<=limit && offset+size<=other && mem>=size)) || exit 2
    if ((size)); then cmp -i "$((offset))" -n "$((size))" -- "$1" "$2"; fi
    printf 'PT_LOAD offset=%#x filesz=%d memsz=%d OK\n' "$offset" "$size" "$mem"
    total=$((total+mem))
    count=$((count+1))
done < "$tmp/load1"
((count>0)) || exit 2
printf 'PT_LOAD: %d / sum(p_memsz)=%d bytes per file\n' "$count" "$total"
