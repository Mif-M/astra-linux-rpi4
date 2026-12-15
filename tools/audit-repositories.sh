#!/usr/bin/env bash
# Независимый кэш APT без состояния, ключей, хуков и источников станции.
set -euo pipefail
export LC_ALL=C
BASE=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$BASE"
# shellcheck source=lib/common.sh
source lib/common.sh
# shellcheck source=lib/network.sh
source lib/network.sh
load_settings
read_repos
((EUID!=0)) || die "Запускайте исследование без sudo"
umask 077
mkdir -p reports
dir=$(mktemp -d "$BASE/reports/archive.XXXXXXXX")
log "Аудит: $dir"
cd "$dir"
mkdir -p lists/partial archives/partial empty
touch status
cp "$ASTRA_KEYRING" archive.gpg
printf '%s' "${SOURCES//\/etc\/apt\/keyrings\/rpi-astra.gpg/$dir\/archive.gpg}" >sources.list
export APT_CONFIG=$dir/isolated.conf
cat >"$APT_CONFIG" <<APT
Dir::Etc::parts "$dir/empty";
Dir::Etc::main "/dev/null";
Dir::Etc::sourcelist "$dir/sources.list";
Dir::Etc::sourceparts "$dir/empty";
Dir::Etc::preferences "/dev/null";
Dir::Etc::preferencesparts "$dir/empty";
Dir::State "$dir";
Dir::State::status "$dir/status";
Dir::Cache "$dir";
Dir::Cache::pkgcache "";
Dir::Cache::srcpkgcache "";
APT::Architecture "arm64";
APT::Architectures { "arm64"; };
Acquire::Languages "none";
Acquire::Retries "2";
Acquire::https::Timeout "15";
APT::Update::Error-Mode "any";
APT
apt-get update 2>&1 | tee update.log
apt-get indextargets >indices
grep -Eh '^(Origin|Label|Architectures|Suite|Codename|Components|Date):' lists/*Release | tee release.txt
grep -Eq '^Architectures: .*arm64' release.txt || die "Нет arm64"
# Включаем Description и Task. В выбранных DEB проверяем все пути.
pattern='raspi|raspberry|bcm2711|bcm2835|broadcom|firmware|vc4|v3d|parsec|linux-(image|astra|dtb)|debootstrap|fly|device.tree|overlay'
apt-cache dumpavail | awk -v p="$pattern" 'BEGIN{RS=""; FS="\n"} tolower($0)~p{print $1}' | sort -u >candidates
cat candidates
if (($#)); then
    for pkg in "$@"; do
        [[ $pkg =~ ^[a-z0-9][a-z0-9.+-]*$ ]] || die "Имя пакета"
        apt-cache policy "$pkg" | tee -a versions
        apt-get download "$pkg"
    done
    for deb in ./*.deb; do
        dpkg-deb -I "$deb" >"$deb.control"
        dpkg-deb -c "$deb" >"$deb.files"
        grep -Ei "$pattern|start4\.elf|fixup4\.dat|\.dtbo?$|\.ko(\.|$)|vmlinuz" "$deb.files" >"$deb.matches" || :
        wc -l "$deb.matches"
    done
    sha256sum ./*.deb >SHA256SUMS
fi
