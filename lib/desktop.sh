#!/usr/bin/env bash
# Курсор рисует Xorg. Ускорение glamor и выбор HDMI по EDID сохраняются.
cursor_config() {
    local file=41-rpi-vc4-cursor.conf dest
    dest=$ROOT/etc/X11/xorg.conf.d/$file
    if [[ $1 == install ]]; then
        install -Dm644 "$BASE/templates/$file" "$dest"
    fi
    require cmp "$BASE/templates/$file" "$dest"
}
desktop() {
    [[ $INSTALL_DESKTOP == yes ]] || return 0
    local -a task_tools=(tasksel tasksel-data dialog debconf-utils)
    local -a packages=(xserver-xorg-core libgl1-mesa-dri mesa-utils libdrm-tests libparse-edid-perl x11-xserver-utils)
    if inside apt-cache show edid-decode >/dev/null 2>&1; then packages+=(edid-decode); fi
    if [[ $1 == install ]]; then
        # pkgs_conflicts в Astra вызывает debconf-get-selections. Установим
        # его до первого запуска tasksel. inside задаёт noninteractive.
        install_packages "${task_tools[@]}"
        check_sources
        log "Устанавливаю рабочий стол через tasksel install Fly"
        inside tasksel install Fly || die "Не удалось установить задачу Fly"
        check_sources
        install_packages "${packages[@]}"
    fi
    # Fly-ssh и другие задачи не подтверждают наличие рабочего стола.
    installed "${task_tools[@]}" fly-wm fly-dm "${packages[@]}"
    inside tasksel --list-tasks >"$WORK/tasksel.list"
    require grep -E '^i[[:space:]]+Fly([[:space:]]|$)' "$WORK/tasksel.list"
    cursor_config "$1"
    # Ссылки Mesa разрешаем внутри ARM64-системы.
    local driver
    for driver in vc4 v3d; do
        inside test -s "/usr/lib/aarch64-linux-gnu/dri/${driver}_dri.so" || die "Нет драйвера Mesa $driver"
    done
    [[ -n $(find "$ROOT/usr/share/xsessions" -iname '*fly*.desktop' -print) ]] || die "Не найдена сессия Fly"
}
