#!/usr/bin/env bash
log() { printf '[%(%F %T)T] %s\n' -1 "$*" >&2; }
die() { log "Ошибка: $*"; exit 1; }
require() { "$@" || die "Не выполнена проверка: $*"; }

# Локальные настройки не исполняются от root. Допускаются только знакомые
# ключи и литералы в двойных кавычках, без подстановки переменных.
read_conf() {
    local name=$1 path line key value allowed regex='^([A-Z_]+)="([^"]*)"$'
    path="$BASE/config/$name"
    allowed=$(cut -d= -f1 "${path%.example}.example")
    [[ -f $path ]] || { log "Использую $name.example"; path+=.example; }
    while IFS= read -r line || [[ -n $line ]]; do
        [[ -z $line || $line == '#'* ]] && continue
        [[ $line =~ $regex ]] || die "Ошибка формата $name"
        key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
        grep -Fxq "$key" <<<"$allowed" || die "Неизвестный параметр $key"
        printf -v "$key" '%s' "$value"
    done < "$path"
}
load_settings() {
    read_conf install.conf.example
    read_conf network.conf.example
    read_conf install.conf
    read_conf network.conf
    [[ $TARGET_ARCH == arm64 && $TARGET_RELEASE == 4.8_arm &&
       $DEFAULT_TARGET == multi-user.target && $ALLOW_EXTERNAL_FIRMWARE == no ]] ||
        die "Допускается только 4.8_arm, multi-user.target и штатная firmware"
    [[ $TARGET_HOSTNAME =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ &&
       $TARGET_USER =~ ^[a-z_][a-z0-9_-]{0,30}$ && $TARGET_USER != root &&
       $BOOT_SIZE_MIB =~ ^[1-9][0-9]{2,4}$ && $BOOT_SIZE_MIB -ge 512 &&
       $INSTALL_DESKTOP =~ ^(yes|no)$ && $INSTALL_SSH =~ ^(yes|no)$ &&
       $UART_CONSOLE =~ ^(ttyS[0-9]+|ttyAMA[0-9]+|serial[01])$ &&
       $KERNEL_VERSION =~ ^[a-zA-Z0-9][a-zA-Z0-9.+_-]*$ ]] || die "Проверьте install.conf"
    check_network
}
# Преобразуем только проверенные имена пакетов. Опции APT запрещены.
package_list() {
    [[ $1 =~ ^[a-z0-9][a-z0-9.+-]*(\ [a-z0-9][a-z0-9.+-]*)*$ ]] ||
        die "Задайте имена пакетов по результатам исследования архива"
}
read_repos() {
    local line kind url suite components
    MIRROR='' COMPONENTS='' SOURCES=''
    [[ -s $BASE/config/repositories.list ]] || die "Нужен config/repositories.list"
    while read -r line || [[ -n $line ]]; do
        [[ -z $line || $line == '#'* ]] && continue
        read -r kind url suite components <<<"$line"
        [[ $kind == deb && $url =~ ^https://[[:alnum:]._-]+(:[0-9]+)?(/[[:alnum:]._/+-]*)?$ &&
           $suite =~ ^4\.8_arm(-hotfix-(main|extended))?$ && $components =~ ^[a-z0-9-]+(\ +[a-z0-9-]+)*$ ]] ||
            die "Недопустимая строка repositories.list (требуется HTTPS)"
        if [[ -z $MIRROR ]]; then
            [[ $suite == "$TARGET_RELEASE" ]] || die "Первый источник должен быть основным 4.8_arm"
            MIRROR=$url
            # shellcheck disable=SC2034 # используется в lib/bootstrap.sh
            COMPONENTS=$(xargs <<<"$components" | tr ' ' ',')
        fi
        SOURCES+="deb [arch=arm64 signed-by=/etc/apt/keyrings/rpi-astra.gpg] $url $suite $components"$'\n'
    done < "$BASE/config/repositories.list"
    [[ -n $MIRROR && -s $ASTRA_KEYRING ]] || die "Проверьте репозитории и ключ Astra"
}
