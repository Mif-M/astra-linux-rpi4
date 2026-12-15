#!/usr/bin/env bash
create_user() {
    local group
    for group in $ADMIN_GROUPS; do
        if [[ $group == astra-admin ]] && ! inside getent group "$group" >/dev/null; then
            inside groupadd astra-admin
        fi
        inside getent group "$group" >/dev/null || die "Отсутствует штатная группа $group. Уточните пакет администрирования"
    done
    inside useradd -m -s /bin/bash -G "${ADMIN_GROUPS// /,}" "$TARGET_USER"
    printf '%s ALL=(ALL:ALL) ALL\n' "$TARGET_USER" >"$ROOT/etc/sudoers.d/90-rpi"
    chmod 440 "$ROOT/etc/sudoers.d/90-rpi"
    set_local_password
    inside passwd -l root
}
verify_user() {
    local group groups
    groups=$(inside id -nG "$TARGET_USER")
    for group in $ADMIN_GROUPS; do [[ " $groups " == *" $group "* ]] || die "Группа $group"; done
    inside passwd -S "$TARGET_USER" | awk '$2=="P"{ok=1} END{exit !ok}'
    inside visudo -c
    inside sudo -l -U "$TARGET_USER"
    require grep -Fxq "$TARGET_USER ALL=(ALL:ALL) ALL" "$ROOT/etc/sudoers.d/90-rpi"
}

# Встроенный printf пишет в канал. Пароль не попадает в argv или в файлы.
set_local_password() {
    [[ -n ${RPI_LOCAL_SECRET:-} ]] || die "Не получен пароль"
    if ! printf '%s:%s\n' "$TARGET_USER" "$RPI_LOCAL_SECRET" | inside /usr/sbin/chpasswd; then
        unset RPI_LOCAL_SECRET
        die "Система отклонила пароль. Диск не изменён"
    fi
    unset RPI_LOCAL_SECRET
}
