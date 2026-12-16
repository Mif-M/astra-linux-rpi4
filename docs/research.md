# Проверка пакетов и ядра от 14 декабря 2026 года

## Архивы

В основном и расширенном архивах проверены Release и InRelease. Текст Release совпал с подписанным содержимым. gpgv подтвердил обе подписи ключом Astra 7A7A24A559D1F7A9C9FA1F9A7DB1E284F89C2962 из astra-archive-keyring станции. Suite stable, Codename 4.8_arm, Version 4.8.7.25, arm64, дата 23.11.2026.

На локальной копии подписанных индексов основного архива штатный debootstrap --print-debs для arm64 успешно проверил подпись и разрешил базовые зависимости без установки пакетов.

Проверены SHA256 восьми Packages.gz для main, contrib, non-free, non-free-firmware двух архивов. Оба non-free-firmware пусты. В основном архиве также есть mainplus, его индекс изучен отдельно, в установку он не включён. Поиск по Contents-arm64 и спискам dpkg-deb охватил пути внутри пакетов. Сетевой apt-get update прерывался по тайм-аутам. Для анализа индексы загружены отдельно и проверены по подписанным хешам. В обоих указанных hotfix для 4.8_arm-hotfix-main и 4.8_arm-hotfix-extended получены HTTP 404 на Release и InRelease. Эти источники оставлены закомментированными. Наличие исправлений в другом месте не проверено.

В изолированном APT с пустым status, архитектурой arm64 и двумя проверенными архивами выполнена симуляция apt-get -s --no-install-recommends install для выбранного набора. Результат — 1500 пакетов, без GRUB. Это оценка графа зависимостей без выполнения сценариев пакетов. На реальной базе число пакетов изменится.

| Пакет или группа | Результат |
|---|---|
| debootstrap | 1.0.132astra4+ci1, all. Сценарий 4.8_arm совпадает со станцией, использует debian-common. Ключ передаётся явно |
| linux-image и linux-astra-modules | Доступны пары 6.1.177-1-generic, 6.12.95-1-generic и 6.18.38-1-generic. Во всех трёх найден DTB платы и модули vc4, v3d |
| linux-image-latest-generic | Через linux-astra-modules выбирает 6.18.38-1-generic, точная зависимость Pre-Depends от linux-image. Другой срез может выбрать новый ABI |
| linux-firmware-raspi | 12-0ubuntu1+ci4 из **Astra non-free**. В usr/lib/linux-firmware-raspi найдены start4.elf (2 256 788 байт), fixup4.dat (5 434 байта) и другие варианты. DTB платы и vc4-kms-v3d.dtbo в пакете отсутствуют |
| tasksel-data | В задаче Fly перечислены fly-all-main, xorg-all-main и необязательные компоненты. Установщик использует задачу целиком через tasksel install Fly. На плате проверен результат i Fly после доустановки поверх прежней конфигурации. В DEB подтверждены usr/share/xsessions/fly.desktop и lib/systemd/system/fly-dm.service |
| Графическая диагностика | mesa-utils, libdrm-tests, x11-xserver-utils доступны. edid-decode отсутствует в проверенных индексах. Проверен Parse/EDID.pm из libparse-edid-perl 1.0.7-2b1 для чтения EDID из sysfs. decode-edid из i2c-tools работает иначе, к шине I²C скрипт не обращается |
| openssh-server | В DEB 1:9.6p1-2~deb10u1astra8se20+ci1 проверены ssh.service и PAM. Обязательные pam_parsec_cap, pam_parsec_aud и pam_parsec_mac поставляют parsec-cap, parsec-aud и parsec-mac |

## Проверенный образ 6.18.38-1-generic

Распакован DEB linux-image версии 6.18.38-1.astra1+ci1r40. gzip даёт 53 832 192 байта Image, little-endian, страницы 4 КиБ. DTB из lib/firmware/6.18.38-1-generic/device-tree/broadcom имеет размер 39 650 байт. В linux-astra-modules версии 6.18.38-1.astra1+ci57 присутствуют misc/parsec.ko, parsec-cifs.ko и digsig_verif.ko. vermagic parsec.ko соответствует ABI и aarch64. Загрузка модулей не проверена.

Фактический вывод tools/check-kernel.sh по файлу config из DEB. y означает встроенный драйвер, m означает модуль.

```text
CONFIG_ARM64=y
CONFIG_SECURITY_PARSEC=y
CONFIG_DEFAULT_SECURITY_PARSEC=y
CONFIG_ARCH_BCM2835=y
CONFIG_RASPBERRYPI_FIRMWARE=y
CONFIG_BCM2835_MBOX=y
CONFIG_MMC=y
CONFIG_MMC_BCM2835=y
CONFIG_MMC_SDHCI=y
CONFIG_MMC_SDHCI_PLTFM=y
CONFIG_MMC_SDHCI_IPROC=y
CONFIG_MMC_SDHCI_BRCMSTB=y
CONFIG_EXT4_FS=y
CONFIG_VFAT_FS=y
CONFIG_BCMGENET=m
CONFIG_BROADCOM_PHY=m
CONFIG_USB_XHCI_HCD=y
CONFIG_USB_XHCI_PCI=y
CONFIG_SERIAL_8250_BCM2835AUX=y
CONFIG_PCIE_BRCMSTB=y
CONFIG_MMC_BLOCK=y
CONFIG_DRM=y
CONFIG_DRM_VC4=m
CONFIG_DRM_V3D=m
CONFIG_DRM_SIMPLEDRM=y
CONFIG_FB_SIMPLE=n/отсутствует
CONFIG_DRM_FBDEV_EMULATION=y
CONFIG_CMA=y
CONFIG_DMA_CMA=y
CONFIG_BRCMFMAC=m
CONFIG_BLK_DEV_INITRD=y
CONFIG_SERIAL_AMBA_PL011_CONSOLE=y
CONFIG_SERIAL_8250_CONSOLE=y
```

Контроллер microSD brcm,bcm2711-emmc2 обслуживается SDHCI IPROC, MMC_BLOCK и ext4 встроены. Для Ethernet найдены genet.ko и broadcom.ko. Установщик добавляет их в initramfs и проверяет через lsinitramfs. Сам initramfs ещё не создан. В DTB подтверждены активные PCIe, GENET и USB 2.0. Встроенный узел xHCI на 7e9c0000 отключён. Внешний контроллер на PCIe нужно проверить по lspci и lsusb на плате.

## Данные из DTB до правок firmware

```text
raspberrypi,4-model-b brcm,bcm2711
stdout-path: serial1:115200n8
serial0 -> /soc/serial@7e201000 arm,pl011 arm,primecell
serial1 -> /soc/serial@7e215040 brcm,bcm2835-aux-uart
ethernet0 -> /scb/ethernet@7d580000 brcm,bcm2711-genet-v5
/soc/serial@7e201000 arm,pl011 arm,primecell status=okay
/soc/serial@7e215040 brcm,bcm2835-aux-uart status=okay
/soc/mmc@7e300000 brcm,bcm2835-sdhci status=okay
/soc/hvs@7e400000 brcm,bcm2711-hvs status=okay
/soc/usb@7e980000 brcm,bcm2835-usb status=okay
/soc/serial@7e201400 arm,pl011 arm,primecell status=disabled
/soc/serial@7e201600 arm,pl011 arm,primecell status=disabled
/soc/serial@7e201800 arm,pl011 arm,primecell status=disabled
/soc/serial@7e201a00 arm,pl011 arm,primecell status=disabled
/soc/pixelvalve@7e206000 brcm,bcm2711-pixelvalve0 status=okay
/soc/pixelvalve@7e207000 brcm,bcm2711-pixelvalve1 status=okay
/soc/pixelvalve@7e20a000 brcm,bcm2711-pixelvalve2 status=okay
/soc/pixelvalve@7e216000 brcm,bcm2711-pixelvalve4 status=okay
/soc/pixelvalve@7ec12000 brcm,bcm2711-pixelvalve3 status=disabled
/soc/hdmi@7ef00700 brcm,bcm2711-hdmi0 status=okay
/soc/i2c@7ef04500 brcm,bcm2711-hdmi-i2c status=okay
/soc/hdmi@7ef05700 brcm,bcm2711-hdmi1 status=okay
/soc/i2c@7ef09500 brcm,bcm2711-hdmi-i2c status=okay
/phy usb-nop-xceiv status=okay
/gpu brcm,bcm2711-vc5 status=okay
/emmc2bus/mmc@7e340000 brcm,bcm2711-emmc2 status=okay
/scb/pcie@7d500000 brcm,bcm2711-pcie status=okay
/scb/ethernet@7d580000 brcm,bcm2711-genet-v5 status=okay
/scb/ethernet@7d580000/mdio@e14 brcm,genet-mdio-v5 status=okay
/scb/usb@7e9c0000 brcm,bcm2711-xhci brcm,xhci-brcm-v2 status=disabled
/scb/gpu@7ec00000 brcm,2711-v3d status=okay
/wifi-pwrseq mmc-pwrseq-simple status=okay
```

## SHA256 проверенных файлов

```text
9fce60aecef9c3f67a086a08e4f1032e4af1790c819071734469cb6b8a653f01  linux-image-6.18.38-1-generic.deb
7f9e373e8fd5f90a4cc2d933e6218cca1e8f5978e56f62a84d976d002c9c1b9f  linux-astra-modules-6.18.38-1-generic.deb
d3ca39bfde94900f94153bc5aec4cae470577c96e2471113d17ff2ebbefeadd7  linux-firmware-raspi.deb
aecc7aa60ca8cd0f023bac0aeafe838f7ec27cb71cb44fb2cce6cce913a60f85  kernel8.img
7e90de1b39a60ef62930b68d3e9930676777a9df14f0167dfe868e1e64c13091  bcm2711-rpi-4-b.dtb
b83ef7a0155493be5ab73b3f355d3517f5cad6763525e29b72a9951ac8c3690d  start4.elf
deb44d91f654ee85c618bcff2855c4ff48c93d31fdf49d49ca879fcb22d2db40  fixup4.dat
```

Внешние зависимости целевой системы не добавлялись. Версия firmware содержит обозначение исходной упаковки Ubuntu, сам пакет проверен по индексу Astra. Данные не являются свидетельством успешной загрузки или соблюдения требований сертификации.
