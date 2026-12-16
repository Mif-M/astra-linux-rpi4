#!/usr/bin/env bash
# Статическая проверка гипотезы о формате fixup*.dat. Не меняет файлы.
# Границу между двумя потоками ищем только по DAT, до сравнения с ELF.
set -euo pipefail
export LC_ALL=C
(( $# >= 2 )) || { echo "Использование: $0 fixup4.dat start4.elf [second.elf]" >&2; exit 2; }
dat=$1
shift
[[ -f $dat && -s $dat && $(stat -Lc %s -- "$dat") -le 1048576 ]] || exit 2
for elf in "$@"; do
    [[ -f $elf ]] || exit 2
    printf '%s + %s\n' "${dat##*/}" "${elf##*/}"
    {
        od -An -v -tu1 -N52 -- "$elf"
        printf 'DAT\n'
        od -An -v -tu1 -- "$dat"
    } | awk -v bytes="$(stat -Lc %s -- "$elf")" '
    function fail(msg) {print msg > "/dev/stderr"; exit 2}
    function le(i,n,  j,v) {
        v=0
        for(j=i+n-1;j>=i;j--) v=v*256+h[j]
        return v
    }
    /^DAT$/ {data=1; next}
    {for(j=1;j<=NF;j++) if(data) d[++len]=$j; else h[nh++]=$j}
    END {
        if(nh!=52 || le(0,4)!=1179403647 || h[4]!=1 || h[5]!=1 || le(18,2)!=137)
            fail("Ожидается ELF32 LE VideoCore")
        for(i=1;i<=len;) {
            code=d[i++]
            if(code<=1) {
                if(i+2>len) fail("Неполная длинная запись")
                step=d[i]+256*d[i+1]+65536*d[i+2]
                i+=3
            } else step=code-1
            if(step<=0) fail("Нулевой шаг")
            pos+=2*step
            endpos[++count]=pos
        }
        splitpos=pos/2
        for(k=1;k<count;k++) if(endpos[k]==splitpos) break
        if(k>=count || splitpos<=2) fail("Нет двух равных диапазонов")
        expected=splitpos-2
        printf "records=%d+%d inferred_size=%d ELF_size=%d delta=%+d\n",k,count-k,expected,bytes,bytes-expected
        sh=le(32,4); stride=le(46,2); num=le(48,2)
        if(stride!=40 || sh+stride*num>bytes) fail("Некорректная таблица секций")
        # Конец 32-битного слова минус четыре даёт его начало.
        # Проверяем координаты sh_addr и sh_name независимо от значений полей.
        for(i=1;i<k;i++) {
            off=endpos[i]-4
            if(off<sh || off>=sh+stride*num) continue
            if((off-sh)%stride==12) addr++
            if((off-sh)%stride==0) name++
        }
        printf "section_table=0x%x sh_addr=%d sh_name=%d\n",sh,addr,name
    }'
done
