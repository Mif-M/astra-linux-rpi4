#!/usr/bin/env bash
# Этот тест запускается из run.sh в изолированном каталоге с примерами.
# Заглушки исключают доступ к дискам и паролям реальных пользователей.
set -euo pipefail
for lib in lib/*.sh; do
    # shellcheck disable=SC1090
    source "$lib"
done
reject() {
    if ( "$@" ) >/dev/null 2>&1; then echo "Ожидался отказ: $1"; exit 1; fi
}
export TARGET_DEVICE=/dev/test TARGET_USER=fixture INSTALL_SSH=yes SSH_PUBLIC_KEY=fake.pub
export NETWORK_MODE=manual INSTALL_DESKTOP=yes
check_batch_target /dev/test 14 14
reject check_batch_target /dev/other 14 14
reject check_batch_target /dev/test 13 14
SSH_PUBLIC_KEY='' reject check_batch_target /dev/test 14 14
reject read_install_password batch </dev/null
reject read_install_password batch <<<""
reject read_install_password batch <<<$'bad\r'
reject read_install_password interactive <<<$'first\nsecond'
read_install_password interactive <<<$'a\nb\ngood\ngood' 2>prompts.log
[[ $RPI_LOCAL_SECRET == good ]]
unset RPI_LOCAL_SECRET
guard_disk() { :; }
disk_identity() { echo mock-id; }
disk_layout() { echo "${MOCK_LAYOUT:-mock-layout}"; }
disk_sequence() { echo 14; }
inventory() { :; }
sfdisk() { [[ $1 == --list && $2 == /dev/test ]]; }
export IDENTITY=mock-id
# Проверяем спецсимволы, отсутствие пароля в argv, окружении и журнале.
# shellcheck disable=SC2016
marker='X-tesT! $pass\* :!'
inside() {
    [[ $# == 1 && $1 == /usr/sbin/chpasswd ]] || return 1
    if env | grep -q '^RPI_LOCAL_SECRET='; then return 1; fi
    local data
    IFS= read -r data || return 1
    [[ $data == "fixture:$marker" ]]
}
prepare_install --non-interactive --erase /dev/test --diskseq 14 <<<"$marker" >batch.log 2>&1
set_local_password >>batch.log 2>&1
[[ ! -v RPI_LOCAL_SECRET ]]
if grep -Fq "$marker" batch.log; then exit 1; fi
verify_approved_disk
IDENTITY=other reject verify_approved_disk
export MOCK_LAYOUT=changed
reject verify_approved_disk
echo "Ввод, скрытая передача пароля и контроль смены диска проверены"
