#!/usr/bin/env bash
set -euo pipefail

SOPS_VERSION="v3.13.1"
K3S_VERSION="v1.31.5+k3s1"
GPOC_VERSION="3.2.0"

cp -av /ctx/system_files/. /

# Pin the GID so dumpcap's group ownership matches the existing /etc/group on deployed hosts
getent group wireshark >/dev/null || groupadd -r -g 936 wireshark

DESKTOP_PKGS=('qt6-*' 'kf6-*' 'kwin*' 'plasma-*' 'libplasma*' 'kcm-plasma*' 'sddm*')

desktop_versions() { rpm -qa "${DESKTOP_PKGS[@]}" | LC_ALL=C sort; }

# 桌面（Qt、KDE）的版本只由 Aurora 決定，這一層不准升級它。
# 2026-12：安裝套件時只有一部分 KDE 被升級，kf6-kio 6.33 配到
# kf6-kcoreaddons 6.32，登入畫面黑屏。
# best=False：最新版裝不上時，改用和 Aurora 目前的 Qt 相容的舊版。
DNF_ARGS=(
  --disablerepo="*" --enablerepo="fedora" --enablerepo="updates"
  --setopt=zchunk=False --setopt=minrate=0 --setopt=best=False
  --exclude="$(IFS=,; echo "${DESKTOP_PKGS[*]}")"
)

desktop_before="$(desktop_versions)"

dnf install -y \
  "${DNF_ARGS[@]}" \
  nodejs python3 gcc git gh htop chezmoi age nix restic rclone \
  avr-binutils avr-gcc avr-libc wireshark \
  fcitx5 fcitx5-chewing fcitx5-qt fcitx5-gtk fcitx5-configtool fcitx5-autostart
dnf install -y \
  "${DNF_ARGS[@]}" \
  "https://github.com/yuezk/GlobalProtect-openconnect/releases/download/v${GPOC_VERSION}/globalprotect-openconnect-${GPOC_VERSION}-1.x86_64.rpm"
dnf clean all

# 原有的桌面套件只要有一個被換掉，就讓 build 失敗。
desktop_changed="$(LC_ALL=C comm -23 <(echo "$desktop_before") <(desktop_versions))"
if [ -n "$desktop_changed" ]; then
  echo "錯誤：這些 Aurora 桌面套件被換掉了：" >&2
  echo "$desktop_changed" >&2
  exit 1
fi

# 這次黑屏的直接原因：函式庫找不到需要的功能。
if ldd -r /usr/lib64/libKF6KIOWidgets.so.6 2>&1 | grep -E "undefined symbol|not found"; then
  echo "錯誤：KDE 函式庫版本不相容" >&2
  exit 1
fi

printf 'int main(void) { return 0; }\n' | \
  avr-gcc -mmcu=atmega328p -x c -o /tmp/avr-smoke.elf -
avr-size /tmp/avr-smoke.elf

test "$(stat -c%g /usr/bin/dumpcap)" = 936
getcap /usr/bin/dumpcap | grep -q cap_net_raw

test -x /usr/bin/fcitx5
test -f /usr/lib64/fcitx5/libchewing.so

curl -fL -o /usr/bin/sops \
  "https://github.com/getsops/sops/releases/download/${SOPS_VERSION}/sops-${SOPS_VERSION}.linux.amd64"
chmod +x /usr/bin/sops
test "$(stat -c%s /usr/bin/sops)" -gt 1000000
sops --version

curl -fL -o /usr/bin/k3s \
  "https://github.com/k3s-io/k3s/releases/download/${K3S_VERSION}/k3s"
chmod +x /usr/bin/k3s
test "$(stat -c%s /usr/bin/k3s)" -gt 10000000
k3s --version

chmod +x /usr/bin/backup.sh
systemctl enable nix.mount nix-daemon.socket backup.timer
