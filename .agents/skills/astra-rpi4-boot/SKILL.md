---
name: astra-rpi4-boot
description: Диагностика загрузки Raspberry Pi 4 с Astra Linux, согласованности ABI, модулей PARSEC, initramfs, FAT, CMA, HDMI и ускорения VC4/V3D.
---
# Проверка загрузки

Разделяй файлы на ext4, активную пару на FAT и состояние запущенного ядра. Сначала установи, что именно проверяется. См. [обновление](../../../docs/updates.md) и [графику](../../../docs/graphics.md).

1. Проверь PARTUUID и фактическое монтирование FAT, строки config.txt и cmdline.txt. В chroot определяй ABI по dpkg, vmlinuz и /lib/modules. uname в chroot сообщает версию ядра станции.
2. Сверь DTB, драйверы и linux-astra-modules с выбранным ABI. В архиве ищи parsec.ko, parsecfs_mount_initramfs и mount BusyBox. При установке linux-image до настройки модулей возможен промежуточный initramfs.
3. Для хуков проверь пропуск чужого ABI, сохранение прежнего комплекта и возврат при ошибке замены. На плате для проверки без записи на FAT есть `sudo rpi-boot-sync --check`. Сжатый kernel8.img на ранней карте может совпадать с пакетным vmlinuz.
4. При чёрном экране проверь журналы разных загрузок, диапазоны RAM, CmaTotal, DRM, EDID и рендерер Fly. Не подменяй диагностику блокировкой vc4, v3d или simpledrm. При несовпадении пары VideoCore переходи к [анализу прошивки](../astra-rpi4-rea/SKILL.md).
