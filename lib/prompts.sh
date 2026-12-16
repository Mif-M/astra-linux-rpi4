#!/usr/bin/env bash
# Операция стирания привязана к диску и его текущему подключению.
# Для автоматического запуска подтверждение действительно только в этом процессе.
check_batch_target() {
    [[ $1 == "$TARGET_DEVICE" && $2 =~ ^[0-9]+$ && $2 == "$3" ]] ||
        die "Путь или diskseq не совпадает. Сверьте --dry-run и подключённое устройство"
    [[ $INSTALL_SSH != yes || -n $SSH_PUBLIC_KEY ]] ||
        die "При автоматической установке с SSH нужен публичный ключ"
}

read_install_password() {
    local mode=$1 repeated
    # Значение остаётся переменной Bash в памяти до выполнения chpasswd.
    unset RPI_LOCAL_SECRET
    if [[ $mode == batch ]]; then
        [[ ! -t 0 ]] || die "Передайте пароль одной строкой через канал или защищённый файл"
        IFS= read -r -s RPI_LOCAL_SECRET || [[ -n ${RPI_LOCAL_SECRET:-} ]] || die "Не получен пароль"
        [[ -n $RPI_LOCAL_SECRET && $RPI_LOCAL_SECRET != *$'\r'* ]] || die "Пустой пароль или CR в строке"
        return 0
    fi
    while true; do
        printf 'Локальный пароль для %s и sudo: ' "$TARGET_USER" >&2
        IFS= read -r -s RPI_LOCAL_SECRET || die "Ввод пароля прерван"
        printf '\nПовторите пароль: ' >&2
        IFS= read -r -s repeated || die "Ввод пароля прерван"
        printf '\n' >&2
        if [[ -n $RPI_LOCAL_SECRET && $RPI_LOCAL_SECRET == "$repeated" ]]; then return 0; fi
        log "Пароль пуст или значения не совпадают. Повторите ввод."
    done
}

prepare_install() {
    local answer seq
    guard_disk
    seq=$(disk_sequence)
    verify_disk_identity "до подтверждения"
    inventory
    sfdisk --list "$TARGET_DEVICE"
    ORIGINAL_LAYOUT=$(disk_layout)
    log "Диск $TARGET_DEVICE, diskseq $seq. Пользователь $TARGET_USER, сеть $NETWORK_MODE, Fly $INSTALL_DESKTOP, SSH $INSTALL_SSH"
    if [[ ${1-} == --resume ]]; then
        log "Сохранённая сборка содержит прежние учётные записи и ключи. Карта будет размечена заново."
        confirm_erase "$TARGET_DEVICE" </dev/tty >/dev/tty || die "Повторная запись отменена"
    elif [[ ${1-} == --non-interactive ]]; then
        check_batch_target "$3" "$5" "$seq"
        log "Подтверждена автоматическая перезапись $TARGET_DEVICE. Все данные на диске будут уничтожены."
        read_install_password batch
    else
        if [[ $INSTALL_SSH == yes && -z $SSH_PUBLIC_KEY ]]; then
            printf 'Нет ключа. Для разрешения SSH по паролю введите PASSWORD: ' >/dev/tty
            IFS= read -r answer </dev/tty
            [[ $answer == PASSWORD ]] || die "Добавьте публичный SSH-ключ"
        fi
        read_install_password interactive </dev/tty
        confirm_erase "$TARGET_DEVICE" </dev/tty >/dev/tty || die "Отменено до сборки"
    fi
    verify_approved_disk
    log "Ввод завершён. После проверки сборки начнётся запись без повторного запроса."
}
verify_approved_disk() {
    guard_disk
    verify_disk_identity "перед разметкой"
    [[ -n ${ORIGINAL_LAYOUT:-} &&
       $(disk_layout) == "$ORIGINAL_LAYOUT" ]] || die "Носитель или его разметка изменились. Запись отменена"
}
