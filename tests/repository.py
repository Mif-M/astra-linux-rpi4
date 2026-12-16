"""Проверки CI. Читаем только файлы индекса Git, включая скрытые каталоги."""
import posixpath
import re
import subprocess
import tomllib
from pathlib import Path
from urllib.parse import unquote, urlsplit

import yaml


def fail(path, reason):
    raise SystemExit(f"{path}: {reason}")


index = subprocess.check_output(["git", "ls-files", "-s", "-z"]).decode()
files = {}
for entry in index.rstrip("\0").split("\0"):
    meta, name = entry.split("\t", 1)
    if meta.split()[0] not in ("100644", "100755"):
        fail(name, "ожидался обычный файл")
    path = Path(name)
    if (path.suffix.lower() in {
        ".deb", ".iso", ".img", ".dtb", ".dtbo", ".elf", ".dat", ".bin",
        ".ko", ".log", ".key", ".pem", ".pub", ".gpg", ".xz", ".gz", ".zip",
    } or path.name.startswith(("id_", ".env", "vmlinuz", "initrd"))
            or name.startswith(("reports/", "work/", "rootfs/"))
            or (name.startswith("config/") and not name.endswith(".example"))
            or name == ".codex/config.toml"):
        fail(name, "локальный файл или запрещённое расширение")
    blob = subprocess.check_output(["git", "cat-file", "blob", meta.split()[1]])
    if b"\0" in blob:
        fail(name, "двоичные данные")
    try:
        text = blob.decode()
    except UnicodeError:
        fail(name, "ожидался текст UTF-8")
    files[name] = text
    if name.endswith((".toml", ".toml.example")):
        tomllib.loads(text)
    if name.endswith((".yaml", ".yml")):
        data = yaml.safe_load(text)
        if not isinstance(data, dict):
            fail(name, "ожидался объект YAML")
        if name.endswith("/openai.yaml"):
            for key in ("display_name", "short_description", "default_prompt"):
                if not data.get("interface", {}).get(key):
                    fail(name, f"нет interface.{key}")
    if name.endswith("/SKILL.md"):
        header = yaml.safe_load(text.split("---", 2)[1])
        if header["name"] != path.parent.name or not header["description"]:
            fail(name, "проверьте имя и описание навыка")

links = 0
for name, text in files.items():
    if not name.endswith(".md"):
        continue
    for target in re.findall(r"\]\(([^)\s]+)\)", text):
        url = urlsplit(target)
        if url.scheme or url.netloc:
            continue
        dest = posixpath.normpath(posixpath.join(posixpath.dirname(name), unquote(url.path))) if url.path else name
        if dest not in files and not any(p.startswith(dest + "/") for p in files):
            fail(name, f"нет файла {dest}")
        if url.fragment:
            headings = re.findall(r"^#+\s+(.+)$", files[dest], re.M)
            anchors = {re.sub(r"[^\w -]", "", h.lower()).replace(" ", "-") for h in headings}
            if unquote(url.fragment) not in anchors:
                fail(name, f"нет раздела {target}")
        links += 1
print(f"Проверено файлов {len(files)}, внутренних ссылок {links}")
