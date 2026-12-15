#!/usr/bin/env bash
ipv4_number() {
    local octet n=0
    local -a octets
    [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    IFS=. read -ra octets <<<"$1"
    for octet in "${octets[@]}"; do
        [[ $octet == 0 || $octet != 0* ]] && ((octet<256)) || return 1
        n=$((n*256+octet))
    done
    ((n>0 && n<3758096384)) || return 1
    printf '%d' "$n"
}
check_network() {
    local ip gw prefix mask dns
    local -a servers
    [[ $NETWORK_INTERFACE =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,14}$ ]] || die "Имя интерфейса"
    if [[ -n ${NTP_SERVER:-} ]]; then
        [[ $TIME_SERVICE == systemd-timesyncd ]] || die "NTP_SERVER требует systemd-timesyncd"
        ipv4_number "$NTP_SERVER" >/dev/null || die "Неверный IPv4 сервера NTP"
    fi
    case $NETWORK_MODE in
        manual|dhcp) return 0 ;;
        static) ;;
        *) die "Режим сети" ;;
    esac
    prefix=${IP_ADDRESS##*/}
    [[ $IP_ADDRESS == */* && $prefix =~ ^([1-9]|[12][0-9]|3[01])$ ]] || die "Ожидается IPv4/1..31"
    ip=$(ipv4_number "${IP_ADDRESS%/*}") || die "IPv4"
    gw=$(ipv4_number "$GATEWAY") || die "Шлюз"
    mask=$(( (1<<(32-prefix))-1 ))
    ((ip!=gw && (ip|mask)==(gw|mask) && (ip>>24)!=127 &&
       (prefix==31 || ((ip&mask)!=0 && (ip&mask)!=mask && (gw&mask)!=0 && (gw&mask)!=mask)))) ||
        die "Проверьте адрес хоста и шлюз в той же подсети"
    read -ra servers <<<"$DNS_SERVERS"
    (("${#servers[@]}")) || die "Нужен DNS"
    for dns in "${servers[@]}"; do ipv4_number "$dns" >/dev/null || die "DNS"; done
    [[ -z $SEARCH_DOMAIN || ( ${#SEARCH_DOMAIN} -le 253 &&
        $SEARCH_DOMAIN =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$ ) ]] || die "Домен"
}
profile() {
    local dns
    printf '[connection]\nid=rpi-wired\ntype=ethernet\ninterface-name=%s\nautoconnect=true\n\n[ipv4]\n' "$NETWORK_INTERFACE"
    if [[ $NETWORK_MODE == static ]]; then
        printf 'method=manual\naddress1=%s,%s\ndns=' "$IP_ADDRESS" "$GATEWAY"
        for dns in $DNS_SERVERS; do printf '%s;' "$dns"; done
        printf '\n'
        if [[ -n $SEARCH_DOMAIN ]]; then printf 'dns-search=%s;\n' "$SEARCH_DOMAIN"; fi
    else
        printf 'method=auto\n'
    fi
    printf '\n[ipv6]\nmethod=auto\n'
}
# Сбрасываем список из основного файла, не меняя его и чужие дополнения.
ntp_profile() {
    printf '[Time]\nNTP=\nNTP=%s\n' "$NTP_SERVER"
}
configure_ntp() {
    local dir=$ROOT/etc/systemd/timesyncd.conf.d tmp
    if [[ -z ${NTP_SERVER:-} ]]; then
        rm -f "$dir/90-rpi.conf"
        return
    fi
    mkdir -p "$dir"
    tmp=$(mktemp "$dir/.rpi.XXXXXX")
    ntp_profile >"$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$dir/90-rpi.conf"
}
# Управляем только собственным профилем. Сначала пишем временный файл.
configure_network() {
    local nm=$ROOT/etc/NetworkManager dir tmp
    dir=$nm/system-connections
    mkdir -p "$dir" "$nm/conf.d"
    printf '[main]\nno-auto-default=*\ndns=default\nrc-manager=file\n' >"$nm/conf.d/90-rpi.conf"
    tmp=$(mktemp "$dir/.rpi.XXXXXX")
    profile >"$tmp"
    if [[ $NETWORK_MODE == manual ]]; then
        mv -f "$tmp" "$nm/rpi-wired.example"
        rm -f "$dir/rpi-wired.nmconnection"
    else
        mv -f "$tmp" "$dir/rpi-wired.nmconnection"
    fi
    configure_ntp
    verify_network
}
verify_network() {
    local nm=$ROOT/etc/NetworkManager f ntp=$ROOT/etc/systemd/timesyncd.conf.d/90-rpi.conf
    if [[ -n ${NTP_SERVER:-} ]]; then
        ntp_profile | cmp - "$ntp"
    else
        [[ ! -e $ntp ]] || die "Обнаружена прежняя настройка NTP"
    fi
    f=$nm/system-connections/rpi-wired.nmconnection
    require grep -Fxq 'no-auto-default=*' "$nm/conf.d/90-rpi.conf"
    if [[ $NETWORK_MODE == manual ]]; then
        [[ ! -e $f ]] || die "Найден активный профиль"
        f=$nm/rpi-wired.example
    fi
    [[ $(stat -c '%u:%a' "$f") == 0:600 ]] || die "Права профиля"
    profile | cmp - "$f"
}
