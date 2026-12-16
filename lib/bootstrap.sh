#!/usr/bin/env bash
bootstrap() {
    # shellcheck disable=SC2034 # FW используется в lib/firmware.sh
    ROOT=$WORK/stage FW=$WORK/stage/boot/firmware
    mkdir "$ROOT"
    # Две стадии одинаковы для нативной и кросс-установки.
    DEBOOTSTRAP_DIR="$BOOTSTRAP_DIR" "$BOOTSTRAP_BIN" --arch=arm64 --foreign \
        --force-check-gpg --keyring="$ASTRA_KEYRING" --components="$COMPONENTS" \
        --include=ca-certificates "$TARGET_RELEASE" "$ROOT" "$MIRROR"
    chroot "$ROOT" /debootstrap/debootstrap --second-stage
    attach_chroot
    printf '#!/bin/sh\nexit 101\n' >"$ROOT/usr/sbin/policy-rc.d"
    chmod 755 "$ROOT/usr/sbin/policy-rc.d"
    rm -f "$ROOT/etc/resolv.conf"
    install -m644 /etc/resolv.conf "$ROOT/etc/resolv.conf"
    install -Dm644 "$ASTRA_KEYRING" "$ROOT/etc/apt/keyrings/rpi-astra.gpg"
    printf '%s' "$SOURCES" >"$ROOT/etc/apt/sources.list"
    check_sources
    printf '%s\n' "$TARGET_HOSTNAME" >"$ROOT/etc/hostname"
    printf '127.0.0.1 localhost\n127.0.1.1 %s\n::1 localhost ip6-localhost\n' "$TARGET_HOSTNAME" >"$ROOT/etc/hosts"
    inside apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update
    install_packages systemd-sysv sudo locales keyboard-configuration console-setup tzdata \
        bash-completion nano less kmod busybox initramfs-tools iproute2 network-manager iputils-ping \
        ethtool usbutils pciutils procps util-linux device-tree-compiler file zstd xz-utils diffutils e2fsprogs dosfstools "$TIME_PACKAGE"
    printf 'ru_RU.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n' >"$ROOT/etc/locale.gen"
    inside locale-gen
    inside update-locale LANG=ru_RU.UTF-8
    inside ln -snf /usr/share/zoneinfo/Europe/Moscow /etc/localtime
    echo Europe/Moscow >"$ROOT/etc/timezone"
    printf 'XKBMODEL="pc105"\nXKBLAYOUT="us,ru"\nXKBOPTIONS="grp:alt_shift_toggle"\n' >"$ROOT/etc/default/keyboard"
}
check_sources() {
    printf '%s' "$SOURCES" | cmp - "$ROOT/etc/apt/sources.list"
    # base-files Astra создаёт astra-hotfix.list даже при отключённых
    # обновлениях. Комментарии и пустые строки не подключают репозиторий.
    local dir=$ROOT/etc/apt/sources.list.d file rc
    [[ -d $dir && ! -L $dir && -r $dir && -x $dir ]] || die "Недоступен sources.list.d"
    for file in "$dir"/*.list "$dir"/*.sources; do
        [[ ! -L $file ]] || die "Ссылка в sources.list.d: ${file##*/}"
        [[ -e $file ]] || continue
        [[ -f $file ]] || die "Необычный файл в sources.list.d: ${file##*/}"
        if grep -Eqv '^[[:space:]]*(#.*)?$' "$file"; then
            die "Дополнительные записи APT в /etc/apt/sources.list.d/${file##*/}"
        else
            rc=$?
            ((rc == 1)) || die "Не удалось прочитать ${file##*/}"
        fi
    done
}
finish_base() {
    # Не оставляем DNS, идентификатор машины и правила запуска служб станции.
    rm -f "$ROOT/usr/sbin/policy-rc.d" "$ROOT/etc/resolv.conf"
    install -m644 /dev/null "$ROOT/etc/resolv.conf"
    : >"$ROOT/etc/machine-id"
    rm -f "$ROOT/var/lib/dbus/machine-id"
    mkdir -p "$ROOT/var/lib/dbus"
    inside ln -s /etc/machine-id /var/lib/dbus/machine-id
    mkdir -p "$ROOT/etc/network"
    inside systemctl disable networking.service systemd-networkd.service systemd-networkd.socket 2>/dev/null || :
    inside systemctl mask networking.service systemd-networkd.service systemd-networkd.socket
    printf 'auto lo\niface lo inet loopback\n' >"$ROOT/etc/network/interfaces"
    inside systemctl enable NetworkManager.service "$TIME_SERVICE.service" rpi-diagnostics.timer
    inside systemctl set-default "$DEFAULT_TARGET"
    inside apt-get clean
    check_sources
}
