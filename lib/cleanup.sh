#!/usr/bin/env bash
# Размонтирование в обратном порядке. Не удаляем дерево при любом сбое
# umount, даже если исходная команда закончилась успешно.
detach_chroot() {
    local sub
    for sub in run sys proc dev; do
        if mountpoint -q "$ROOT/$sub"; then umount -R "$ROOT/$sub" || return 1; fi
    done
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
    else
        rm -rf --one-file-system -- "$WORK" || rc=1
    fi
    if ((rc==0)); then log "Карта размонтирована, её можно извлечь. Загрузка платы ещё не проверена."
    else log "Операция прервана, готовность карты не подтверждена"; fi
    exit "$rc"
}
