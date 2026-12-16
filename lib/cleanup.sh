#!/usr/bin/env bash
# Размонтирование в обратном порядке. Не удаляем дерево при любом сбое
# umount, даже если исходная команда закончилась успешно.
detach_chroot() {
    local sub
    for sub in run sys proc dev; do
        if mountpoint -q "$ROOT/$sub"; then umount -R "$ROOT/$sub" || return 1; fi
    done
}
# В защищённом каталоге root оставляем только проверенную сборку.
# Локальные настройки и ключ должны совпадать при повторной записи.
build_inputs() {
    local file
    for file in config/install.conf config/network.conf config/repositories.list config/*.example templates/*; do
        if [[ -f $file ]]; then sha256sum -- "$file" || return 1; fi
    done
    if [[ -n $SSH_PUBLIC_KEY ]]; then sha256sum -- "$SSH_PUBLIC_KEY"; fi
}
check_saved_build() {
    [[ ! -L $WORK && -d $WORK && $(stat -c '%u:%a' "$WORK") == 0:700 &&
       -f $WORK/ready && -f $WORK/inputs && -d $WORK/stage && ! -L $WORK/stage ]] ||
        die "Нет готовой сборки в защищённом каталоге root"
    local mounts
    mounts=$(findmnt -rn -o TARGET) || die "Не удалось проверить монтирования"
    if grep -Eq "^$WORK(/|$)" <<<"$mounts"; then die "В сборке остались монтирования"; fi
    build_inputs | cmp - "$WORK/inputs" || die "Изменились настройки, ключ или шаблоны"
    if [[ -d $WORK/card ]]; then rmdir "$WORK/card" || die "Каталог монтирования карты не пуст"; fi
}
cleanup() {
    local rc=$? child
    trap - EXIT INT TERM
    set +e
    sync
    for child in card stage; do
        ROOT=$WORK/$child
        detach_chroot || rc=1
        if mountpoint -q "$ROOT/boot/firmware"; then umount "$ROOT/boot/firmware" || rc=1; fi
        if mountpoint -q "$ROOT"; then umount "$ROOT" || rc=1; fi
    done
    sync
    if ! findmnt -rn -o TARGET >"$WORK/mounts" || grep -Fq "$WORK/" "$WORK/mounts"; then
        log "Проверьте оставшиеся монтирования в $WORK"
        rc=1
    elif ((rc != 0)) && [[ $MODE == install && -f $WORK/ready ]]; then
        log "Проверенная сборка сохранена для root. Повторная запись с форматированием:"
        log "sudo ./install.sh --resume $WORK"
    else
        rm -rf --one-file-system -- "$WORK" || rc=1
    fi
    if ((rc==0)); then log "Карта размонтирована, её можно извлечь. Загрузка платы ещё не проверена."
    else log "Операция прервана, готовность карты не подтверждена"; fi
    exit "$rc"
}
