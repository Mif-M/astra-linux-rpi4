#!/usr/bin/env bash
configure_ssh() {
    [[ $INSTALL_SSH == yes ]] || return 0
    local dir=/home/$TARGET_USER/.ssh auth=no file=/etc/ssh/sshd_config
    install_packages openssh-server libpam-systemd
    if [[ -n $SSH_PUBLIC_KEY ]]; then
        inside install -d -m700 -o "$TARGET_USER" "$dir"
        install -m600 "$SSH_PUBLIC_KEY" "$ROOT$dir/authorized_keys"
        inside chown "$TARGET_USER" "$dir/authorized_keys"
    else
        # Разрешение на вход по паролю получено в prepare_install.
        auth=yes
    fi
    # OpenSSH обычно применяет первое значение до Include. Проверяем также Match.
    {
        printf 'PermitRootLogin no\nPermitEmptyPasswords no\nPubkeyAuthentication yes\nPasswordAuthentication %s\nKbdInteractiveAuthentication no\nUsePAM yes\n' "$auth"
        cat "$ROOT$file"
    } >"$ROOT$file.new"
    mv "$ROOT$file.new" "$ROOT$file"
    inside ssh-keygen -A
    inside systemctl enable ssh.service
}
verify_ssh() {
    [[ $INSTALL_SSH == yes ]] || return 0
    local user expected=yes
    installed openssh-server libpam-systemd
    inside systemctl is-enabled ssh.service
    inside /usr/sbin/sshd -t
    if [[ -n $SSH_PUBLIC_KEY ]]; then
        expected=no
        cmp "$SSH_PUBLIC_KEY" "$ROOT/home/$TARGET_USER/.ssh/authorized_keys"
    fi
    for user in root "$TARGET_USER"; do
        inside /usr/sbin/sshd -T -C "user=$user,host=localhost,addr=127.0.0.1" >"$WORK/effective"
        require grep -Fxq 'permitrootlogin no' "$WORK/effective"
        require grep -Fxq 'permitemptypasswords no' "$WORK/effective"
        require grep -Fxq 'usepam yes' "$WORK/effective"
        require grep -Fxq 'pubkeyauthentication yes' "$WORK/effective"
        require grep -Fxq "passwordauthentication $expected" "$WORK/effective"
        grep -E '^(port|allow|deny|authenticationmethods|passwordauthentication|permitrootlogin)' "$WORK/effective"
    done
    require test -s "$ROOT/etc/pam.d/sshd"
    [[ ! -e $ROOT/etc/ssh/sshd_not_to_be_run ]] || die "Запрет запуска ssh.service"
    local pam
    for pam in cap aud mac; do
        require grep -Fq "pam_parsec_$pam.so" "$ROOT/etc/pam.d/sshd"
        inside test -s "/lib/security/pam_parsec_$pam.so"
    done
    inside ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
    cat "$ROOT/etc/pam.d/sshd"
    inside systemctl list-unit-files 'nftables*' 'ufw*' 'firewalld*' 'iptables*' || :
    log "Проверка PAM, фильтрации и входа с реального адреса требует запуска платы"
}
