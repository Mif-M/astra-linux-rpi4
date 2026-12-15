#!/usr/bin/env bash
# Не прерываем сбор, если какой-то драйвер или утилита отсутствует.
set -u
umask 077
dir=/var/log/rpi-diagnostics
mkdir -p "$dir" || exit 1
out=$(mktemp "$dir/$(date +%F-%H%M%S).XXXXXX") || exit 1
exec >"$out" 2>&1
collect() {
    printf '\n### %s\n' "$*"
    timeout 60 "$@" || echo "Код возврата $?"
}
export SYSTEMD_PAGER=cat
collect cat /etc/astra_version /etc/os-release
collect uname -a
collect cat /proc/device-tree/model /proc/cmdline /proc/meminfo
collect cat /proc/device-tree/chosen/stdout-path /proc/device-tree/aliases/serial* /proc/tty/driver/serial
collect cat /sys/class/tty/console/active
collect free -h
collect lsblk -f
collect findmnt
collect df -h
collect lsmod
collect lspci -nnk
collect lsusb
collect ip address
collect ip route
collect nmcli device
collect nmcli connection show
for path in /sys/class/net/*/device; do
    nic=${path%/device}
    collect ethtool "${nic##*/}"
done
collect systemctl status ssh
collect ss -lnt
collect systemctl --failed
collect nft list ruleset
collect iptables-save
collect dmesg
collect journalctl -b --no-pager
collect ls -l /dev/dri /sys/class/drm /dev/fb*
collect grep 'System RAM' /proc/iomem
collect grep -E 'MemTotal|CmaTotal|CmaFree' /proc/meminfo
collect cat /sys/class/hwmon/*/in0_lcrit_alarm
collect cat /proc/fb /sys/class/graphics/fb*/name
for status in /sys/class/drm/*/status; do
    [[ -e $status ]] || continue
    collect cat "$status" "${status%/*}/modes"
    if [[ -r ${status%/*}/enabled ]]; then collect cat "${status%/*}/enabled"; fi
    if [[ -r ${status%/*}/edid ]]; then
        collect wc -c "${status%/*}/edid"
        if command -v edid-decode >/dev/null; then collect edid-decode "${status%/*}/edid"
        else
            # shellcheck disable=SC2016 # выражение для Perl
            collect perl -MParse::EDID -MData::Dumper -0777 -ne 'print Dumper(parse_edid($_)) if length >= 128' "${status%/*}/edid"
        fi
    fi
done
collect modinfo vc4
collect modinfo v3d
collect cat /sys/kernel/security/lsm
collect set-fs-ilev status -v
collect ls -l /proc/parsec /etc/parsec
dmesg | grep -Ei 'firmware|parsec|vc4|v3d|hdmi|drm|framebuffer|genet|mmc' || :
exit 0
