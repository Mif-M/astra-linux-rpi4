#!/usr/bin/env bash
# Сборка fixup4.dat для подписанного start4.elf Astra без изменения ELF.
# Берёт только проверенную пару из пакета Astra. Временные файлы удаляются.
set -euo pipefail
export LC_ALL=C
umask 077
output=''
if [[ $# == 3 && $2 == --output && -n $3 && $3 != */ ]]; then
    # Разрешаем путь до перехода во временный каталог. Конечную ссылку
    # не раскрываем, существующие файлы и ссылки оставляем нетронутыми.
    parent=$(cd -- "$(dirname -- "$3")" && pwd -P)
    output=$parent/$(basename -- "$3")
    [[ ! -e $output && ! -L $output ]] || { echo "Уже существует: $output" >&2; exit 1; }
elif [[ $# != 1 ]]; then
    echo "Использование: $0 каталог-с-парой-Astra [--output новый-файл.dat]" >&2
    exit 2
fi
tools=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d)
pending=''
cleanup_fixup() {
    if [[ -n $pending ]]; then rm -f -- "$pending"; fi
    rm -r -- "$tmp"
}
trap cleanup_fixup EXIT
cp -- "$1/start4.elf" "$1/fixup4.dat" "$tmp/"
cd "$tmp"
# Смещения проверены только для linux-firmware-raspi 12-0ubuntu1+ci4.
sha256sum -c - <<'HASH'
b83ef7a0155493be5ab73b3f355d3517f5cad6763525e29b72a9951ac8c3690d  start4.elf
deb44d91f654ee85c618bcff2855c4ff48c93d31fdf49d49ca879fcb22d2db40  fixup4.dat
HASH
# Сначала показываем исходное расхождение на том же подписанном ELF.
# Для другого расположения полей этот пересчёт не применяется.
echo 'Исходный DAT из пакета Astra'
"$tools/inspect-fixup.sh" fixup4.dat start4.elf >before.txt
cat before.txt
grep -Fxq 'records=5205+4 inferred_size=2256224 ELF_size=2256788 delta=+564' before.txt
grep -Fxq 'section_table=0x22663c sh_addr=0 sh_name=43' before.txt

# Преобразуем шаги в абсолютные позиции. Тип 0 сохраняем отдельно,
# не приписывая ему неподтверждённую семантику EEPROM.
decode() {
    od -An -v -tu1 -- "$1" | awk '
    {for(j=1;j<=NF;j++) d[++len]=$j}
    END {
        for(i=1;i<=len;) {
            code=d[i++]
            if(code<=1) {
                if(i+2>len) exit 2
                n=d[i]+256*d[i+1]+65536*d[i+2]
                i+=3
            } else n=code-1
            if(!n) exit 2
            pos+=2*n
            print (code==0 ? 0 : 1),pos
        }
    }'
}
# Восстанавливаем шаги из абсолютных позиций. Короткая форма доступна
# для шагов 1..254 при обычном типе записи.
encode() {
    awk '{
        n=($2-prev)/2
        if(n!=int(n) || n<1 || n>16777215) exit 2
        if($1==1 && n<=254) printf "%c",n+1
        else printf "%c%c%c%c",$1,n%256,int(n/256)%256,int(n/65536)
        prev=$2
    }' "$1"
}
decode fixup4.dat >original.txt
encode original.txt >roundtrip.dat
cmp fixup4.dat roundtrip.dat
echo 'Повторное кодирование совпало побайтно'
sha256sum fixup4.dat roundtrip.dat

# Для этой пары поля sh_addr секций 1..43 сдвинуты на 12 байт.
# Границы обоих потоков учитывают увеличение файла на 564 байта.
# Выход второго потока представлен здесь в сквозных координатах.
awk '
    NR>=5162 && NR<=5204 {
        if($2!=2254384+40*(NR-5161)+16) exit 2
        $2+=12
    }
    NR==5205 || NR==5209 {if($2!=(NR==5205 ? 2256226 : 4512452)) exit 2}
    NR>=5205 {$2+=564}
    NR==5209 {$2+=564}
    {print $1,$2}
    END {if(NR!=5209) exit 2}
' original.txt >rebuilt.txt
encode rebuilt.txt >rebuilt.dat
decode rebuilt.dat >checked.txt
cmp rebuilt.txt checked.txt
echo 'Пересобранный DAT для подписанного ELF Astra'
wc -c rebuilt.dat
sha256sum rebuilt.dat
"$tools/inspect-fixup.sh" rebuilt.dat start4.elf >result.txt
cat result.txt
grep -Fq 'records=5205+4 inferred_size=2256788 ELF_size=2256788 delta=+0' result.txt
grep -Fq 'sh_addr=43 sh_name=0' result.txt

# Контрольная сумма DAT, с которым проверена загрузка платы Rev 1.2.
expected=01700819558dc1a4229b4e080f9e3292a1f022a7ec5a6d548e7a3452a6e9c794
printf '%s  rebuilt.dat\n' "$expected" | sha256sum -c -
if [[ -n $output ]]; then
    pending=$(mktemp -- "$parent/.fixup4.XXXXXXXX")
    cp -- rebuilt.dat "$pending"
    cmp rebuilt.dat "$pending"
    mv -nT -- "$pending" "$output"
    [[ ! -e $pending ]] || { echo "Файл не заменён: $output" >&2; exit 1; }
    pending=''
    printf 'Сохранён DAT: %s\n' "$output"
fi
