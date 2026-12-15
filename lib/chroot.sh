#!/usr/bin/env bash
inside() {
    chroot "$ROOT" /usr/bin/env -i HOME=/root TERM="${TERM:-linux}" PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C DEBIAN_FRONTEND=noninteractive SYSTEMD_OFFLINE=1 "$@"
}
attach_chroot() {
    local sub
    # Не подключаем /run станции с сокетами systemd и D-Bus.
    for sub in dev proc sys; do
        mount --rbind "/$sub" "$ROOT/$sub"
        mount --make-rslave "$ROOT/$sub"
    done
    mount -t tmpfs -o mode=755 tmpfs "$ROOT/run"
    mkdir -p "$ROOT/run/sshd"
}
install_packages() { inside apt-get -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold install "$@"; }
installed() {
    local p s
    for p in "$@"; do
        # shellcheck disable=SC2016 # подстановка средствами dpkg-query
        s=$(inside dpkg-query -W -f='${Status}' "$p")
        [[ $s == 'install ok installed' ]] || die "Не установлен $p"
    done
}
