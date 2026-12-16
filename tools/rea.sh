#!/usr/bin/env bash
# Локальная проверка поставки REA. Не скачивает пакеты и не участвует в установке ОС.
set -euo pipefail
base=$(cd "$(dirname "$0")/.." && pwd -P)
[[ $# == 1 ]] || { echo "Использование: $0 check|mcp|install-skill" >&2; exit 2; }
command -v node >/dev/null || { echo 'Не найден Node.js' >&2; exit 1; }
cli=$(command -v rea) || { echo 'Добавьте каталог с rea из rea-agents@7.1.0 в PATH' >&2; exit 1; }
entry=$(realpath -e "$cli")
pkg=$(dirname "$(dirname "$entry")")
[[ $entry == "$pkg/scripts/rea.mjs" ]] || { echo "Проверьте путь к rea" >&2; exit 1; }
# Для stdio MCP оставляем stdout только протоколу. Проверяем выбранные файлы,
# включая все инструкции навыка. Это не проверка всей цепочки зависимостей.
(cd "$pkg" && sha256sum --strict --quiet -c "$base/.agents/rea.sha256") >&2
command -v objdump >/dev/null || { echo "Нужен GNU binutils" >&2; exit 1; }
case $1 in
    check)
        echo 'rea-agents 7.1.0, reverse-engineer-anything 63. Контрольные суммы совпали.'
        ;;
    mcp) exec node "$entry" mcp ;;
    install-skill)
        # Только файлы из проверенного перечня. Не меняем глобальные навыки.
        dest=$base/.agents/skills/reverse-engineer-anything
        mkdir "$dest"
        while read -r _ path; do
            case $path in
                skills/reverse-engineer-anything/*)
                    install -Dm644 "$pkg/$path" "$dest/${path#skills/reverse-engineer-anything/}" ;;
                LICENSE) install -m644 "$pkg/LICENSE" "$dest/LICENSE" ;;
            esac
        done <"$base/.agents/rea.sha256"
        printf 'Установлено в %s\n' "$dest"
        ;;
    *) echo "Использование: $0 check|mcp|install-skill" >&2; exit 2 ;;
esac
